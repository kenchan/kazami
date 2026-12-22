import Foundation

extension Templates {
    static let restartScriptPath = "bin/kazami-restart"

    static let restartRulesHeading = "## エージェントを新しい版で起こし直す"

    static let restartRules = """
    ## エージェントを新しい版で起こし直す
    「新しい版で起こし直して」「Claude Code を上げたから全部起こし直して」と頼まれたら、`bin/kazami-restart start` を実行する。hc で動いている claude のうち、その作業ディレクトリで見つかる claude より古い版のものを、会話・端末 ID・親子・タブ・cron の予約を残したまま、1つずつ起こし直す。あなた（窓口）は最後。
    - 実行したら「始めた。終わったら知らせる」とだけ返して、すぐ返事を終える（待つのは結果なので、次の一手は足さない）。あなたの返事が終わるまで、あなたの番は来ない
    - 終わると、端末 kazami-restart-agents から「[kazami 起こし直し]」で始まる結果が届く。起こし直したもの・版が変わらないもの（理由つき）・見送ったもの（理由つき）・失敗したものを短くユーザーに伝える。届いた文は .kazami/restart-report.txt にもある
    - 作業中のものは10分まで待ち、終わらなければ見送る。確認待ち・背景の作業中（見回りの係は別で、起こし直して Monitor を始め直させる）・入力欄に書きかけがあるものは見送る。見送ったものは、落ち着いてからもう一度 `start` すればよい（新しい版になったものは飛ばす）。版が変わらないものは、「止めていない」とある行は、その場所で見つかる claude が古いので、何度 `start` しても新しくならない
    - 背景の作業（Monitor や run_in_background）が動いているものは、ユーザーが「それも」と言ったら `bin/kazami-restart start <端末>` と名指しする。背景の作業は止まり、起きたエージェントに始め直しを頼む。名指ししたものは、版が同じでも起こし直す（claude の入れ場所を変えたときなど）
    - 何が対象かだけ見るときは `bin/kazami-restart list`
    """

    static let restartScript = #"""
#!/usr/bin/env python3
# Kazami writes this file and overwrites it when it changes.
"""kazami-restart: start the claude in every hc terminal again on a newer installed version, in place.

  list [terminal...]   what a restart would do to each terminal
  start [terminal...]  restart them from a terminal of its own, then report to the window agent
  run [terminal...]    the same, in this terminal

Without names: every claude older than the one a shell finds in its directory, since directories
can have different ones. A named terminal is restarted on the same version too, and even when
that stops its background work, but never on an older version.
"""
import concurrent.futures, ctypes, glob, json, os, pty, pwd, re, select, shlex, shutil, signal, subprocess, sys, time

HOME = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
CLAUDE = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
REPORT = os.path.join(HOME, ".kazami", "restart-report.txt")
RUNNER = "kazami-restart-agents"
BUSY_WAIT = 600
FAMILIES = ("fable", "opus", "sonnet", "haiku")
KEEP_FLAGS = {"--allow-dangerously-skip-permissions", "--brief", "--chrome",
              "--disable-slash-commands", "--ide", "--no-chrome", "--restricted", "--safe-mode", "--strict-mcp-config", "--verbose"}
KEEP_VALUE = {"--agent", "--agents", "--append-system-prompt", "--autocompact", "--effort", "--fallback-model", "--model", "--name", "-n",
              "--plugin-dir", "--plugin-url", "--setting-sources", "--settings", "--system-prompt"}
KEEP_LIST = {"--add-dir", "--allowedTools", "--allowed-tools", "--betas", "--disallowedTools", "--disallowed-tools", "--mcp-config", "--tools"}
MODES = {"manual mode": "manual", "plan mode": "plan", "accept edits": "acceptEdits", "auto mode": "auto",
         "don't ask": "dontAsk", "bypass permissions": "bypassPermissions"}
SHELLS = {"bash", "dash", "fish", "ksh", "nu", "sh", "zsh"}
DROP = {"--resume", "-r", "--session-id", "--continue", "-c", "--fork-session"}
WAKE = ('<hc from="%s">' % RUNNER + "[kazami 起こし直し] Claude Code を新しい版で起こし直した。背景で動いていた作業（Monitor や run_in_background）は止まったので、"
        "続けるはずだったもの（見回りの係なら Monitor）は始め直して。返事は1行。ほかのエージェントへの報告は要らない。</hc>")


def tool(name):
    return shutil.which(name) or next((p for p in (os.path.expanduser("~/.local/bin/" + name), "/opt/homebrew/bin/" + name)
                                       if os.access(p, os.X_OK)), name)


class HCError(RuntimeError):
    def __init__(self, text, code):
        super().__init__(text)
        self.code = code


def hc(*args, env=None):
    out = subprocess.run([tool("hc"), *args], capture_output=True, text=True, env=env)
    if out.returncode != 0:
        raise HCError(out.stderr.strip() or "hc %s failed" % args[0], out.returncode)
    return json.loads(out.stdout) if out.stdout.strip() else {}


def hc_or_nothing(*args):
    try:
        return hc(*args)
    except RuntimeError:
        return {}


def plain_env():
    """Without HC_TERMINAL_ID, so that hc sends the text as it is and adds no tag of its own."""
    return {k: v for k, v in os.environ.items() if k != "HC_TERMINAL_ID"}


def load(path):
    try:
        with open(path) as f:
            value = json.load(f)
        return value if isinstance(value, dict) else {}
    except (OSError, ValueError):
        return {}


def number(version):
    return tuple(map(int, re.findall(r"\d+", str(version or ""))))


def installed(directory):
    """The version and the path of the claude that a terminal's shell starts in directory; None when it does not say."""
    # Why not the claude on this script's PATH: a program that hc starts gets the system's bare
    # PATH, and what is found from there can be another installation than the shell's.
    shell = os.environ.get("SHELL") or pwd.getpwuid(os.getuid()).pw_shell
    try:
        ran = subprocess.run([shell, "-l", "-i", "-c", "command -v claude; claude --version"], capture_output=True, text=True, cwd=directory,
                             stdin=subprocess.DEVNULL, start_new_session=True, timeout=30)
        out = ran.stdout if ran.returncode == 0 else ""
    except (OSError, ValueError, subprocess.TimeoutExpired):
        out = ""
    versions, paths = re.findall(r"^(\d+\.\d+\.\d+[\w.+-]*) \(Claude Code\)$", out, re.M), re.findall(r"^/.*", out, re.M)
    return (versions[-1], paths[-1] if paths else "claude") if versions else None


def survey(addresses):
    """What installed says for the home and for each directory that a claude in the terminals works in."""
    sessions = [session_under(hc_or_nothing("get", "--json", a).get("pid")) for a in addresses]
    directories = list({HOME} | {s["cwd"] for s in sessions if s and isinstance(s.get("cwd"), str)})
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        return dict(zip(directories, pool.map(installed, directories)))


def newest(found):
    return max((f[0] for f in found.values() if f), key=number, default="?")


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


def program(pid):
    """The file a process runs, which a path such as a version manager's shim does not tell."""
    buf = ctypes.create_string_buffer(4096)
    return os.fsdecode(buf.value) if ctypes.CDLL(None).proc_pidpath(pid, buf, len(buf)) > 0 else "?"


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
        known = isinstance(s.get("sessionId"), str) and re.fullmatch(r"[\w-]+", s["sessionId"])
        args = argv(pid) if known and s.get("kind", "interactive") == "interactive" else []
        if args and "claude" in os.path.basename(args[0]):
            return dict(s, pid=pid, argv=args, start=started([pid]))
    return None


# --- the command that brings it back --------------------------------------------

def kept_options(args):
    """The options claude was started with, without the session, the first prompt and the permission mode; None when one is unknown."""
    kept, i = [], 1
    while i < len(args) and args[i] != "--":
        a = args[i]
        name = a.split("=", 1)[0] if a.startswith("--") else a
        i += 1
        values = []
        if name in KEEP_LIST:
            while "=" not in a and i < len(args) and not args[i].startswith("-"):
                values.append(args[i])
                i += 1
        elif "=" not in a and (name in KEEP_VALUE or name == "--permission-mode" or name in ("--resume", "-r", "--session-id") and not "".join(args[i:i + 1]).startswith("-")):
            values = args[i:i + 1]
            i += 1
        if name in KEEP_LIST | KEEP_VALUE | KEEP_FLAGS:
            kept.append([a] + values)
        elif name == "--dangerously-skip-permissions":
            kept.append(["--allow-dangerously-skip-permissions"])
        elif a.startswith("-") and name != "--permission-mode" and name not in DROP:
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


def quoted(word):
    # Why not shlex.quote alone: fish reads \\ inside single quotes as one backslash. Outside them every shell does.
    return shlex.quote(word).replace("\\", "'\\\\'")


def resume_command(s, options, root):
    asked = next((o[1] if len(o) > 1 else o[0].split("=", 1)[1] for o in options if o[0].split("=", 1)[0] == "--model"), None)
    model = model_option(last_model(transcript(s["sessionId"])), asked)
    words = ["claude"] + [w for o in options if o[0].split("=", 1)[0] != "--model" for w in o]
    # Why not the mode it was started with, or the one --resume picks: a person may have switched to a
    # stricter one since, and a killed claude has not always written that down.
    words += ["--permission-mode", s["mode"]]
    words += (["--model", model] if model else []) + ["--resume", s["sessionId"]]
    if s.get("status") == "shell":
        words.append(WAKE)
    # exec only when claude was the terminal's own program, so that quitting it still ends the terminal.
    return "cd %s && %s%s" % (quoted(s["cwd"]), "exec " if root else "", " ".join(map(quoted, words)))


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
        elif part.endswith("m"):
            # The numbers of a color are no styles of their own.
            for code in re.sub(r"\b[34]8;(5;\d+|2;\d+;\d+;\d+)", "", part[2:-1] or "0").split(";"):
                dim = code == "2" or dim and code not in ("0", "22")
                inverse = code == "7" or inverse and code not in ("0", "27")
    return text.strip()


def field(address):
    """What a person has typed in the input field and not sent, and the permission mode shown under it; None for what is not on the screen."""
    lines = painted(address).split("\n")
    bare = [re.sub(r"\x1b\[[0-9;?]*[A-Za-z]|\r", "", line) for line in lines]
    # The lines of a draft are indented; the field's borders are not.
    rules = [i for i, line in enumerate(bare) if line.startswith("───")]
    for top, bottom in reversed(list(zip(rules, rules[1:]))):
        if bare[top + 1].strip()[:1] in ("❯", "!"):
            shown = re.search(r"^\s*\S+ (%s) on\b" % "|".join(MODES), "\n".join(bare[bottom + 1:]), re.M)
            return "\n".join(map(typed, lines[top + 1:bottom])).strip().lstrip("❯").strip(), MODES[shown[1]] if shown else None
    return None, None


def unchanged(s, here):
    return "この場所で見つかる claude は %s（%s）。動いているのは %s（%s）" % (*here, s.get("version"), program(s["pid"]))


def look(address, found, named=False):
    """What to do with a terminal: go, wait, skip, stay (no newer version in its directory), current or none (no claude in it), with the reason."""
    d = hc("get", "--json", address)
    state = (d.get("status") or {}).get("state")
    s = session_under(d.get("pid"))
    if not s:
        is_claude = (d.get("status") or {}).get("app") == "claude-code"
        return ("skip", "セッション ID が分からない", d, s) if is_claude else ("none", "", d, s)
    if not os.path.isdir(s.get("cwd") or ""):
        behind = number(s.get("version")) < number(newest(found))
        return "skip" if behind or named else "current", "作業ディレクトリが無い", d, s
    if s["cwd"] not in found:
        found[s["cwd"]] = installed(s["cwd"])
    here = found[s["cwd"]]
    if not here:
        return "skip", "作業ディレクトリのシェルで claude --version が答えない", d, s
    there, now = number(here[0]), number(s.get("version"))
    if there < now or there == now and not named:
        behind = now < number(newest(found))
        return "stay" if behind or named else "current", "止めていない。" + unchanged(s, here), d, s
    if state == "blocked" or s.get("status") == "waiting":
        return "skip", "確認待ち", d, s
    if s.get("status") == "shell":
        if not named and "kazami.patrol" not in (d.get("labels") or {}):
            return "skip", "背景の作業が動いている（名指しすれば、それを止めて起こし直す）", d, s
    elif s.get("status") != "idle" or state == "working":
        return "wait", "作業中", d, s
    if not transcript(s["sessionId"]):
        return "skip", "会話の記録が無い", d, s
    if kept_options(s["argv"]) is None:
        return "skip", "引き継ぎ方の分からない起動オプションがある", d, s
    if d["pid"] != s["pid"] and not in_shell(d["pid"]):
        return "skip", "claude を止めると端末が閉じる起動の仕方をしている", d, s
    unsent, mode = field(address)
    if unsent is None or unsent:
        return "skip", "入力欄に書きかけがある" if unsent else "入力欄が見えない", d, s
    if not mode:
        return "skip", "権限のモードが画面から読めない", d, s
    s["mode"] = mode
    s["command"] = resume_command(s, kept_options(s["argv"]), d["pid"] == s["pid"])
    # Quotes do not stop these from acting on the shell's line editor.
    if re.search(r"[\x00-\x09\x0b-\x1f\x7f-\x9f]", s["command"]):
        return "skip", "起動オプションかディレクトリ名に制御文字がある", d, s
    return "go", "", d, s


def is_shell(args):
    return bool(args) and os.path.basename(args[0]).lstrip("-") in SHELLS


def in_shell(root):
    """Whether the terminal goes back to a shell when what runs under root is killed."""
    args = argv(root)
    if not is_shell(args):
        return False
    # hc's own command for bringing a program back ends in a shell.
    return any(re.search(r" __resume [^;]*; exec [^;]*$", a) for a in args) or all(re.match(r"-[^-c]+$|--(?!command)", a) for a in args[1:])


def label(d):
    return "%s（%s）" % (d["name"], d["address"]) if d.get("name") else "%s（%s）" % (d["address"], d.get("cwd"))


def targets(names):
    """Addresses in the order to go through, the window agent last."""
    # An address with a slash is on another machine, whose processes cannot be seen from here.
    terminals = [t for t in hc("ls", "--json").get("terminals", []) if "/" not in t["address"]]
    missing = [n for n in names if not any(n in (t["address"], t.get("name")) for t in terminals)]
    if missing:
        sys.exit("kazami-restart: このマシンで動いている端末に無い: %s" % " ".join(missing))
    window = window_agent(terminals)
    chosen = [t["address"] for t in terminals if not names or t["address"] in names or t.get("name") in names]
    return sorted(chosen, key=lambda a: a == window), window


def window_agent(terminals):
    # Why not the kazami.home label: it holds the path as the app was given it, which can go through a link.
    name = load(os.path.join(HOME, "kazami.json")).get("terminalName") or "kazami-agent"
    return next((t["address"] for t in terminals if t.get("name") == name and os.path.realpath(t.get("cwd") or "/") == HOME), None)


# --- restart --------------------------------------------------------------------

def until(seconds, check, every=0.5):
    deadline = time.time() + seconds
    while time.time() < deadline:
        found = check()
        if found:
            return found
        time.sleep(every)
    return None


class Busy(Exception):
    """The agent started to work, or a person to type, after it was looked at."""


def started(pids):
    """When each of the processes started, so that a pid in use again is not taken for the old one."""
    out = subprocess.run(["ps", "-o", "pid=,lstart=", "-p", ",".join(map(str, pids))], capture_output=True, text=True).stdout if pids else ""
    return dict(line.split(None, 1) for line in out.splitlines())


def restart(d, s):
    """Replaces claude inside its terminal. Returns the session it came back with, or raises."""
    address = d["address"]
    if not d.get("keep"):
        hc("keep", "--json", address)
    try:
        return replace(d, s)
    finally:
        if not d.get("keep"):
            try:
                hc("keep", "--json", address, "--off")
            except RuntimeError:
                pass


def replace(d, s):
    address, pid = d["address"], s["pid"]

    def get():
        # hc may not answer for a moment while it brings the terminal back.
        return hc_or_nothing("get", "--json", address)
    below = started(descendants(pid)[1:])
    if field(address) != ("", s["mode"]):
        raise Busy()
    state = (hc("get", "--json", address).get("status") or {}).get("state")
    now = load(os.path.join(CLAUDE, "sessions", "%d.json" % pid))
    same = (now.get("sessionId"), now.get("status"), started([pid])) == (s["sessionId"], s.get("status"), s["start"])
    if not same or state == "blocked" or state == "working" and s.get("status") != "shell":
        raise Busy()
    # Why SIGKILL and not SIGTERM: claude answers SIGTERM by exiting with a code, which hc
    # takes as a normal end, and the terminal is gone with its address. Killed, a kept
    # terminal comes back as a shell under the same address, so its children keep their
    # parent and Herdr its tab. The claude is idle, and its transcript is on disk.
    os.kill(pid, signal.SIGKILL)

    in_front = {}

    def shell_back():
        now = get()
        front = (now.get("foreground") or {}).get("pid")
        ready = front and not alive(pid)
        if ready and now.get("status"):
            # Why not take a shell in front as ready: it may still be starting, and loses what is sent then.
            # hc clears the status once it is at its prompt, but not for a shell inside the terminal's own.
            in_front.setdefault(front, time.time())
            ready = is_shell(argv(front)) and time.time() - in_front[front] > 5
        return now if now.get("state") == "finished" or ready and now["pid"] != pid else None
    back = until(20, shell_back)
    for p, start in started(list(below)).items():
        if below.get(p) == start:
            try:
                os.kill(int(p), signal.SIGTERM)
            except OSError:
                pass
    if not back:
        raise RuntimeError("シェルに戻らない")
    if back["state"] == "finished":
        raise RuntimeError("端末が閉じた")
    hc("send", "--json", address, s["command"], env=plain_env())

    def resumed():
        now = get()
        found = session_under(now.get("pid"))
        return (now, found) if found and found["sessionId"] == s["sessionId"] and now.get("status") else None
    up = until(60, resumed)
    if not up:
        raise RuntimeError("claude が起きてこない")
    if up[0]["status"].get("state") == "blocked":
        raise RuntimeError("起きたが、確認待ちで止まっている")
    return up[1]


def run(names):
    pending, window = targets(names)
    found = survey(pending)
    done, same, skipped, failed = [], [], [], []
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
                what, why, d, s = look(address, found, bool(names))
                if what == "wait" and time.time() < deadline:
                    waiting.append(address)
                elif what == "none" and names:
                    skipped.append("%s: claude が動いていない" % label(d))
                elif what == "stay":
                    same.append("%s: %s" % (label(d), why))
                elif what in ("wait", "skip"):
                    skipped.append("%s: %s" % (label(d), why))
                elif what == "go":
                    print("%s ..." % label(d), flush=True)
                    before, here = program(s["pid"]), found[s["cwd"]]
                    now = restart(d, s)
                    if number(now.get("version")) > number(s.get("version")):
                        done.append("%s: %s → %s" % (label(d), s.get("version"), now.get("version")))
                    elif number(now.get("version")) == number(here[0]):
                        done.append("%s: %s のまま（%s → %s）" % (label(d), here[0], before, program(now["pid"])))
                    else:
                        same.append("%s: 起こし直したが、新しくならなかった。%s" % (label(d), unchanged(now, here)))
            except Busy:
                if time.time() < deadline:
                    waiting.append(address)
                else:
                    skipped.append("%s: 作業中" % label(d))
            except Exception as e:
                if address == window and s and not alive(s["pid"]):
                    window = None
                hand = "。手で戻すなら: cd %s && claude --resume %s" % (quoted(s["cwd"]), s["sessionId"]) if s else ""
                failed.append("%s: %s%s" % (label(d), e, hand))
        if waiting == [window] and pending != [window]:
            deadline = time.time() + BUSY_WAIT
        elif waiting:
            time.sleep(3)
        pending = waiting
    parts = ["[kazami 起こし直し] Claude Code %s: 起こし直した %d、版が変わらない %d、見送り %d、失敗 %d" % (newest(found), len(done), len(same), len(skipped), len(failed))]
    for title, rows in (("起こし直した", done), ("版が変わらない", same), ("見送り", skipped), ("失敗", failed)):
        if rows:
            # An error or a path is text from elsewhere, and must not pass for lines or tags of the report.
            parts.append(title + "\n" + "\n".join("- " + re.sub(r"[\x00-\x1f\x7f\x85\u2028\u2029]+", " ", r).replace("<", "＜") for r in rows))
    text = "\n".join(parts)
    print(text, flush=True)
    os.makedirs(os.path.dirname(REPORT), exist_ok=True)
    with open(REPORT, "w") as f:
        f.write(text + "\n")
    if window:
        # Why tag it here: hc leaves out the tag for a sender that is no agent, and Kazami would show the report as the user's words.
        tries = []

        def sent():
            try:
                return hc("send", "--json", window, '<hc from="%s">%s</hc>' % (RUNNER, text), env=plain_env()) or True
            except HCError as e:
                # 9: the agent waits for an answer. After any other failure the text may have arrived all the same.
                tries.append(e.code)
                return len(tries) - tries.count(9) >= 3
        until(BUSY_WAIT, sent, every=5)
    return 1 if failed else 0


def show(names):
    addresses = targets(names)[0]
    found = survey(addresses)
    print("入っている版: %s" % newest(found))
    words = {"go": "起こし直す", "wait": "作業が終わるのを待って起こし直す", "skip": "見送り", "stay": "版が変わらない", "current": "新しい版で動いている"}
    for address in addresses:
        what, why, d, s = look(address, found, bool(names))
        if what == "none":
            continue
        print("- %s %s: %s%s" % (label(d), (s or {}).get("version", "?"), words[what], "（%s）" % why if what in ("skip", "stay") else ""))
        if what == "go":
            print("    " + s["command"])
    return 0


def main(args):
    cmd, names = (args[0], args[1:]) if args else ("", [])
    if cmd == "list":
        return show(names)
    if cmd == "run":
        return run(names)
    if cmd == "start":
        # Both end here, in front of the caller, when something is wrong.
        targets(names)
        if not installed(HOME):
            sys.exit("kazami-restart: シェルの claude --version が答えない")
        # Why a terminal with no parent: run from the window agent it would be part of what gets killed.
        hc("run", "--bg", "--json", "--rm", "--no-parent", "--no-notify", "--name", RUNNER, "--cwd", HOME, "--",
           sys.executable, os.path.realpath(__file__), "run", *names)
        print("始めた（端末 %s）。結果は窓口のエージェントと %s に届く" % (RUNNER, REPORT))
        return 0
    print(__doc__.strip(), file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except RuntimeError as e:
        sys.exit("kazami-restart: %s" % e)
"""#
}
