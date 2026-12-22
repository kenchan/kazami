import Foundation

extension Templates {
    static let restartScriptPath = "bin/kazami-restart"

    static let restartRulesHeading = "## エージェントを新しい版で起こし直す"

    static let restartRules = """
    ## エージェントを新しい版で起こし直す
    「新しい版で起こし直して」「Claude Code を上げたから全部起こし直して」と頼まれたら、`bin/kazami-restart start` を実行する。hc で動いている claude のうち古い版のものを、会話・端末 ID・親子・タブ・cron の予約を残したまま、1つずつ起こし直す。あなた（窓口）は最後。
    - 実行したら「始めた。終わったら知らせる」と返して、すぐ返事を終える。あなたの返事が終わるまで、あなたの番は来ない
    - 終わると、端末 kazami-restart-agents から「[kazami 起こし直し]」で始まる結果が届く。起こし直したもの・見送ったもの（理由つき）・失敗したものを短くユーザーに伝える。届いた文は .kazami/restart-report.txt にもある
    - 作業中のものは10分まで待ち、終わらなければ見送る。確認待ち・背景の作業中・入力欄に書きかけがあるものは見送る。見送ったものは、落ち着いてからもう一度 `start` すればよい（新しい版になったものは飛ばす）
    - 背景の作業（Monitor や run_in_background）が動いているものは、ユーザーが「それも」と言ったら `bin/kazami-restart start <端末>` と名指しする。背景の作業は止まり、起きたエージェントに始め直しを頼む
    - 何が対象かだけ見るときは `bin/kazami-restart list`
    """

    static let restartScript = #"""
#!/usr/bin/env python3
# Kazami writes this file and overwrites it when it changes.
"""kazami-restart: start the claude in every hc terminal again on the installed version, in place.

  list [terminal...]   what a restart would do to each terminal
  start [terminal...]  restart them from a terminal of its own, then report to the window agent
  run [terminal...]    the same, in this terminal

Without names: every claude on another version than the installed one. A named terminal is
restarted whatever its version, and even when that stops its background work.
"""
import ctypes, glob, json, os, pty, pwd, re, select, shlex, shutil, signal, subprocess, sys, time

HOME = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
CLAUDE = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
REPORT = os.path.join(HOME, ".kazami", "restart-report.txt")
RUNNER = "kazami-restart-agents"
BUSY_WAIT = 600
FAMILIES = ("fable", "opus", "sonnet", "haiku")
KEEP_FLAGS = {"--allow-dangerously-skip-permissions", "--brief", "--chrome", "--dangerously-skip-permissions",
              "--disable-slash-commands", "--ide", "--no-chrome", "--restricted", "--safe-mode", "--strict-mcp-config", "--verbose"}
KEEP_VALUE = {"--agent", "--agents", "--append-system-prompt", "--autocompact", "--effort", "--fallback-model", "--model", "--name", "-n",
              "--permission-mode", "--plugin-dir", "--plugin-url", "--setting-sources", "--settings", "--system-prompt"}
KEEP_LIST = {"--add-dir", "--allowedTools", "--allowed-tools", "--betas", "--disallowedTools", "--disallowed-tools", "--mcp-config", "--tools"}
DROP = {"--resume", "-r", "--session-id", "--continue", "-c", "--fork-session"}
WAKE = ('<hc from="%s">' % RUNNER + "[kazami 起こし直し] Claude Code を新しい版で起こし直した。背景で動いていた作業（Monitor や run_in_background）は止まったので、"
        "続けるはずだったもの（見回りの係なら Monitor）は始め直して。返事は1行。ほかのエージェントへの報告は要らない。</hc>")


def tool(name):
    return shutil.which(name) or next((p for p in (os.path.expanduser("~/.local/bin/" + name), "/opt/homebrew/bin/" + name)
                                       if os.access(p, os.X_OK)), name)


def hc(*args, env=None):
    out = subprocess.run([tool("hc"), *args], capture_output=True, text=True, env=env)
    if out.returncode != 0:
        raise RuntimeError(out.stderr.strip() or "hc %s failed" % args[0])
    return json.loads(out.stdout) if out.stdout.strip() else {}


def plain_env():
    """Without HC_TERMINAL_ID, so that hc sends the text as it is and adds no tag of its own."""
    return {k: v for k, v in os.environ.items() if k != "HC_TERMINAL_ID"}


def load(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def installed():
    """The version of the claude that a terminal's shell starts."""
    # Why not the claude on this script's PATH: a program that hc starts gets the system's bare
    # PATH, and what is found from there can be another installation than the shell's.
    shell = os.environ.get("SHELL") or pwd.getpwuid(os.getuid()).pw_shell
    try:
        out = subprocess.run([shell, "-l", "-i", "-c", "claude --version"], capture_output=True, text=True,
                             stdin=subprocess.DEVNULL, start_new_session=True, timeout=30).stdout
    except (OSError, subprocess.TimeoutExpired):
        out = ""
    found = re.findall(r"(\d+\.\d+\.\S+) \(Claude Code\)", out)
    if not found:
        sys.exit("kazami-restart: シェルの claude --version が答えない")
    return found[-1]


# --- processes ----------------------------------------------------------------

def descendants(root):
    """root and what runs under it, nearest first."""
    children = {}
    for line in subprocess.run(["ps", "-axo", "pid=,ppid="], capture_output=True, text=True).stdout.splitlines():
        pid, ppid = map(int, line.split())
        children.setdefault(ppid, []).append(pid)
    found = [root]
    for pid in found:
        found += children.get(pid, [])
    return found


def argv(pid):
    # Why not `ps -o args`: it joins the arguments with spaces, and a prompt that mentions
    # an option could not be told from the option.
    libc = ctypes.CDLL(None)
    mib, size = (ctypes.c_int * 3)(1, 49, pid), ctypes.c_size_t(1 << 20)  # KERN_PROCARGS2
    buf = ctypes.create_string_buffer(size.value)
    if libc.sysctl(mib, 3, buf, ctypes.byref(size), None, 0) != 0:
        return []
    count = int.from_bytes(buf.raw[:4], sys.byteorder)
    rest = buf.raw[4:size.value].split(b"\0", 1)[1].lstrip(b"\0")
    return [a.decode("utf-8", "replace") for a in rest.split(b"\0")[:count]]


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except OSError:
        return False


def session_under(root):
    """The interactive claude nearest to root, from the file Claude Code keeps per process."""
    for pid in descendants(root) if root else []:
        s = load(os.path.join(CLAUDE, "sessions", "%d.json" % pid))
        args = argv(pid) if s.get("sessionId") and s.get("kind", "interactive") == "interactive" else []
        if args and "claude" in os.path.basename(args[0]):
            return dict(s, pid=pid, argv=args)
    return None


# --- the command that brings it back --------------------------------------------

def kept_options(args):
    """The options claude was started with, without the session and the first prompt; None when one is unknown."""
    kept, i = [], 1
    while i < len(args):
        a = args[i]
        name = a.split("=", 1)[0] if a.startswith("--") else a
        i += 1
        values = []
        if name in KEEP_LIST:
            while i < len(args) and not args[i].startswith("-"):
                values.append(args[i])
                i += 1
        elif "=" not in a and (name in KEEP_VALUE or name in DROP - {"--continue", "-c", "--fork-session"}):
            values = args[i:i + 1]
            i += 1
        if name in KEEP_LIST | KEEP_VALUE | KEEP_FLAGS:
            kept.append([a] + values)
        elif a.startswith("-") and name not in DROP:
            return None
    return kept


def transcript(sid):
    return next(iter(glob.glob(os.path.join(CLAUDE, "projects", "*", sid + ".jsonl"))), None)


def last_model(path):
    model = ""
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            if '"assistant"' not in line:
                continue
            try:
                e = json.loads(line)
            except ValueError:
                continue
            m = (e.get("message") or {}).get("model") if e.get("type") == "assistant" and not e.get("isSidechain") else None
            model = m if m and m != "<synthetic>" else model
    return model


def model_option(used, asked):
    """What to pass as --model so that the conversation stays on its kind of model."""
    # Why not leave it out: --resume goes back to the exact model the conversation last
    # used, so it would stay on the older Opus after an update.
    family = next((f for f in FAMILIES if f in used), None)
    if not family:
        return asked
    configured = load(os.path.join(CLAUDE, "settings.json")).get("model")
    return next((m for m in (asked, configured) if m and family in m), family)


def resume_command(s, options, root):
    asked = next((o[1] if len(o) > 1 else o[0].split("=", 1)[1] for o in options if o[0].split("=", 1)[0] == "--model"), None)
    model = model_option(last_model(transcript(s["sessionId"])), asked)
    words = ["claude"] + [w for o in options if o[0].split("=", 1)[0] != "--model" for w in o]
    words += (["--model", model] if model else []) + ["--resume", s["sessionId"]]
    if s.get("status") == "shell":
        words.append(WAKE)
    # exec only when claude was the terminal's own program, so that quitting it still ends the terminal.
    return "cd %s && %s%s" % (shlex.quote(s["cwd"]), "exec " if root else "", " ".join(map(shlex.quote, words)))


# --- which ones -----------------------------------------------------------------

def painted(address):
    """The terminal's screen with its colors, as a viewer that only watches gets it."""
    # Why not `hc read`: it drops the styles, and the reply Claude Code suggests in an empty
    # input field differs from what a person typed only by being dim.
    pid, fd = pty.fork()
    if pid == 0:
        os.environ.pop("HC_TERMINAL_ID", None)
        os.execv(tool("hc"), ["hc", "attach", "--observe", address])
    data, deadline = b"", time.time() + 5
    # hc asks the viewer about its colors first, and paints once that goes unanswered for a moment.
    while time.time() < deadline and select.select([fd], [], [], 0.3 if "❯".encode() in data else 3)[0]:
        try:
            chunk = os.read(fd, 65536)
        except OSError:
            chunk = b""
        if not chunk:
            break
        data += chunk
    try:
        os.kill(pid, signal.SIGKILL)
    except OSError:
        pass
    os.waitpid(pid, 0)
    os.close(fd)
    return data.decode("utf-8", "replace")


def typed(line):
    """The text of a line that is neither dim (a suggestion) nor inverse (the cursor)."""
    text, dim, inverse = "", False, False
    for part in re.split(r"(\x1b\[[0-9;?]*[A-Za-z])", line):
        if not part.startswith("\x1b["):
            text += "" if dim or inverse else part
        elif part.endswith("m") and not part.startswith(("\x1b[38", "\x1b[48")):
            for code in part[2:-1].split(";"):
                dim = code == "2" or dim and code not in ("", "0", "22")
                inverse = code == "7" or inverse and code not in ("", "0", "27")
    return text.strip()


def draft(address):
    """What a person has typed in the input field and not sent; None when the field is not on the screen."""
    lines = painted(address).split("\n")
    for above, line in reversed(list(zip(lines, lines[1:]))):
        plain = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", line).strip()
        if "───" in above and plain[:1] in ("❯", "!"):
            return typed(line).lstrip("❯").strip()
    return None


def look(address, latest, named=False):
    """What to do with a terminal: go, wait, skip, current or none (no claude in it), with the reason."""
    d = hc("get", "--json", address)
    state = (d.get("status") or {}).get("state")
    s = session_under(d.get("pid"))
    if not s:
        is_claude = (d.get("status") or {}).get("app") == "claude-code"
        return ("skip", "セッション ID が分からない", d, s) if is_claude else ("none", "", d, s)
    if s.get("version") == latest and not named:
        return "current", "", d, s
    if state == "blocked" or s.get("status") == "waiting":
        return "skip", "確認待ち", d, s
    if s.get("status") == "shell":
        if not named and "kazami.patrol" not in (d.get("labels") or {}):
            return "skip", "背景の作業が動いている（名指しすれば、それを止めて起こし直す）", d, s
    elif s.get("status") != "idle" or state == "working":
        return "wait", "作業中", d, s
    if not transcript(s["sessionId"]):
        return "skip", "会話の記録が無い", d, s
    if not os.path.isdir(s.get("cwd") or ""):
        return "skip", "作業ディレクトリが無い", d, s
    if kept_options(s["argv"]) is None:
        return "skip", "引き継ぎ方の分からない起動オプションがある", d, s
    unsent = draft(address)
    if unsent is None or unsent:
        return "skip", "入力欄に書きかけがある" if unsent else "入力欄が見えない", d, s
    return "go", "", d, s


def label(d):
    return "%s（%s）" % (d["name"], d["address"]) if d.get("name") else "%s（%s）" % (d["address"], d.get("title") or d.get("cwd"))


def targets(names):
    """Addresses in the order to go through, the window agent last."""
    terminals = hc("ls", "--json").get("terminals", [])
    missing = [n for n in names if not any(n in (t["address"], t.get("name")) for t in terminals)]
    if missing:
        sys.exit("kazami-restart: 動いている端末に無い: %s" % " ".join(missing))
    window = window_agent()
    # An address with a slash is on another machine, whose processes cannot be seen from here.
    chosen = [t["address"] for t in terminals if "/" not in t["address"] and (not names or t["address"] in names or t.get("name") in names)]
    return sorted(chosen, key=lambda a: a == window), window


def window_agent():
    found = hc("ls", "--json", "--label", "kazami.home=" + HOME).get("terminals", [])
    return found[0]["address"] if found else None


# --- restart --------------------------------------------------------------------

def until(seconds, check):
    deadline = time.time() + seconds
    while time.time() < deadline:
        found = check()
        if found:
            return found
        time.sleep(0.5)
    return None


def restart(d, s):
    """Replaces claude inside its terminal. Returns the version it came back on, or raises."""
    address, pid = d["address"], s["pid"]
    root = d["pid"] == pid
    command = resume_command(s, kept_options(s["argv"]), root)
    if not d.get("keep"):
        hc("keep", "--json", address)
    below = descendants(pid)[1:]
    # Why SIGKILL and not SIGTERM: claude answers SIGTERM by exiting with a code, which hc
    # takes as a normal end, and the terminal is gone with its address. Killed, a kept
    # terminal comes back as a shell under the same address, so its children keep their
    # parent and Herdr its tab. The claude is idle, and its transcript is on disk.
    os.kill(pid, signal.SIGKILL)

    def shell_back():
        now = hc("get", "--json", address)
        if now.get("state") != "live":
            raise RuntimeError("端末が閉じた")
        ready = now.get("pid") and not alive(pid) and not now.get("status") and (now.get("foreground") or {}).get("pid")
        return now if ready and (now["pid"] != pid) else None
    back = until(20, shell_back)
    for p in below:
        try:
            os.kill(p, signal.SIGTERM)
        except OSError:
            pass
    if not back:
        raise RuntimeError("シェルに戻らない")
    hc("send", "--json", address, command, env=plain_env())

    def resumed():
        now = hc("get", "--json", address)
        found = session_under(now.get("pid"))
        return (now, found) if found and found["sessionId"] == s["sessionId"] and now.get("status") else None
    up = until(60, resumed)
    if not up:
        raise RuntimeError("claude が起きてこない")
    if not d.get("keep"):
        hc("keep", "--json", address, "--off")
    if up[0]["status"].get("state") == "blocked":
        raise RuntimeError("起きたが、確認待ちで止まっている")
    return up[1].get("version")


def run(names):
    latest = installed()
    pending, window = targets(names)
    done, skipped, failed = [], [], []
    deadline = time.time() + BUSY_WAIT
    while pending:
        waiting = []
        for address in pending:
            # The window agent waits for the others, with a limit of its own.
            if address == window and (waiting or pending != [window]):
                waiting.append(address)
                continue
            d, s = {"address": address}, None
            try:
                what, why, d, s = look(address, latest, bool(names))
                if what == "wait" and time.time() < deadline:
                    waiting.append(address)
                elif what in ("wait", "skip"):
                    skipped.append("%s: %s" % (label(d), why))
                elif what == "go":
                    print("%s ..." % label(d), flush=True)
                    done.append("%s: %s → %s" % (label(d), s.get("version"), restart(d, s)))
            except (RuntimeError, OSError) as e:
                hand = "。手で戻すなら: cd %s && claude --resume %s" % (shlex.quote(s["cwd"]), s["sessionId"]) if s else ""
                failed.append("%s: %s%s" % (label(d), e, hand))
        if waiting == [window] and pending != [window]:
            deadline = time.time() + BUSY_WAIT
        elif waiting:
            time.sleep(3)
        pending = waiting
    parts = ["[kazami 起こし直し] Claude Code %s: 起こし直した %d、見送り %d、失敗 %d" % (latest, len(done), len(skipped), len(failed))]
    for title, rows in (("起こし直した", done), ("見送り", skipped), ("失敗", failed)):
        if rows:
            parts.append(title + "\n" + "\n".join("- " + r for r in rows))
    text = "\n".join(parts)
    print(text, flush=True)
    os.makedirs(os.path.dirname(REPORT), exist_ok=True)
    with open(REPORT, "w") as f:
        f.write(text + "\n")
    if window:
        # Why tag it here: hc leaves out the tag for a sender that is no agent, and Kazami would show the report as the user's words.
        hc("send", "--json", window, '<hc from="%s">%s</hc>' % (RUNNER, text), env=plain_env())
    return 1 if failed else 0


def show(names):
    latest = installed()
    print("入っている版: %s" % latest)
    words = {"go": "起こし直す", "wait": "作業が終わるのを待って起こし直す", "skip": "見送り", "current": "新しい版で動いている"}
    for address in targets(names)[0]:
        what, why, d, s = look(address, latest, bool(names))
        if what == "none":
            continue
        print("- %s %s: %s%s" % (label(d), (s or {}).get("version", "?"), words[what], "（%s）" % why if what == "skip" else ""))
        if what == "go":
            print("    " + resume_command(s, kept_options(s["argv"]), d["pid"] == s["pid"]))
    return 0


def main(args):
    cmd, names = (args[0], args[1:]) if args else ("", [])
    if cmd == "list":
        return show(names)
    if cmd == "run":
        return run(names)
    if cmd == "start":
        targets(names)
        # Why a terminal with no parent: run from the window agent it would be part of what gets killed.
        hc("run", "--bg", "--json", "--rm", "--no-parent", "--no-notify", "--name", RUNNER, "--cwd", HOME, "--",
           sys.executable, os.path.realpath(__file__), "run", *names)
        print("始めた（端末 %s）。結果は窓口のエージェントと %s に届く" % (RUNNER, REPORT))
        return 0
    print(__doc__.strip(), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
"""#
}
