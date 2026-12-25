extension Templates {
    static let childScriptPath = "bin/kazami-child"
    /// In the script since Kazami began to write it. A file without it is the user's own.
    static let childScriptMarker = "# Kazami writes this file"

    /// Goes into each script that starts an agent, in place of `__LAUNCH__`.
    static let launchPython = #"""
def tool(name):
    return shutil.which(name, path=launch_path()) or name


def launch_path():
    """This program's PATH, with the usual folders after it."""
    folders = [f for f in os.environ.get("PATH", "/usr/bin:/bin:/usr/sbin:/sbin").split(":") if f]
    usual = [os.path.expanduser("~/.local/bin"), "/opt/homebrew/bin", "/usr/local/bin"]
    return ":".join(folders + [f for f in usual if f not in folders])


def launch(command):
    """The command as hc is to start it. Raises RuntimeError when its program is not there."""
    # Why hand on PATH: hc looks for a program on the PATH hc itself was started with, not on its
    # caller's, and that one can lack the folder claude is in.
    if not shutil.which(command[0], path=launch_path()):
        raise RuntimeError("%s が見つからない。ターミナルで動くか確かめ、別の場所にあるなら kazami.json の agentCommand にフルパスを書く" % command[0])
    return ["/usr/bin/env", "PATH=" + launch_path(), *command]


def has(command, option):
    return any(a == option or a.startswith(option + "=") for a in command)


def without(command, option):
    kept, i = [], 0
    while i < len(command):
        if command[i] == option:
            i += 1
        elif not command[i].startswith(option + "="):
            kept.append(command[i])
        i += 1
    return kept


def is_model(value):
    return isinstance(value, str) and bool(re.fullmatch(r"[^\s-]\S*", value))


def is_size(value):
    """Whether claude takes it for --autocompact. It does not start with less than 100000."""
    return value == "auto" or bool(re.fullmatch(r"[0-9]+", str(value))) and int(value) >= 100000


def knows_autocompact(program, directory):
    try:
        out = subprocess.run([*launch([program]), "--version"], capture_output=True, text=True, cwd=directory,
                             stdin=subprocess.DEVNULL, timeout=30).stdout
    except (OSError, subprocess.SubprocessError):
        return False
    m = re.match(r"(\d+)\.(\d+)\.(\d+)", out)
    return bool(m) and tuple(map(int, m.groups())) >= (2, 1, 221)


def limited(command, directory, model=None, subagents=None, size=None):
    """The command with a model, a model for its subagents and an auto-compact window, each in place of its own.

    What cannot be passed on is left out and named on stderr: an agent without it is better than none.
    """
    if not (model or subagents or size):
        return command
    if os.path.basename(command[0]) != "claude":
        print("%s は claude ではないので、モデルと自動コンパクションの上限は付けない" % command[0], file=sys.stderr)
        return command
    options = []
    if model:
        command = without(command, "--model")
        options += ["--model", model]
    if subagents and has(command, "--settings"):
        # Why not a second --settings: claude reads only the last one.
        print("agentCommand に --settings があるので、サブエージェントのモデルは付けない", file=sys.stderr)
    elif subagents:
        # Why not a variable in front of claude: kazami-restart brings back the options, not the environment.
        options += ["--settings", json.dumps({"env": {"CLAUDE_CODE_SUBAGENT_MODEL": subagents}})]
    if size and knows_autocompact(command[0], directory):
        command = without(command, "--autocompact")
        options += ["--autocompact", str(size)]
    elif size:
        print("claude が 2.1.221 より古いか、版が分からないので、自動コンパクションの上限は付けない", file=sys.stderr)
    return [command[0], *options, *command[1:]]
"""#

    static let childScript = childScriptSource.replacingOccurrences(of: "__LAUNCH__", with: launchPython)

    private static let childScriptSource = #"""
#!/usr/bin/python3
# Kazami writes this file and overwrites it when it changes.
"""kazami-child [--model <model>] [--autocompact <tokens>] <name> <directory> <file with the task>: start a child agent in hc and print its terminal.

--autocompact is how full its context gets before it is compacted: 100000 or more, or auto.
When the Herdr app runs, the child gets a tab with its name in the window agent's space.
"""
import json, os, re, shutil, subprocess, sys, time

HOME = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))


__LAUNCH__

def run(name, *args):
    try:
        out = subprocess.run([tool(name), *args], capture_output=True, text=True)
    except OSError as e:
        raise RuntimeError("%s: %s" % (name, e))
    if out.returncode != 0:
        raise RuntimeError(out.stderr.strip() or "%s %s failed" % (name, args[0]))
    try:
        return json.loads(out.stdout)
    except ValueError:
        return {}


def config():
    try:
        with open(os.path.join(HOME, "kazami.json"), encoding="utf-8") as f:
            c = json.load(f)
        return c if isinstance(c, dict) else {}
    except (OSError, ValueError):
        return {}


def request(**fields):
    return json.dumps(fields, ensure_ascii=False)


def space(name):
    """The id of the space with that name, and the tab with a shell that a new one starts with. (None, None) without Herdr."""
    try:
        run("herdr-app", "status")
        found = next((s["id"] for s in run("herdr-app", "ls").get("spaces", []) if s.get("name") == name), None)
        if found:
            return found, None
        made = run("herdr-app", "do", "space.new", request(name=name, folder=HOME, focus=False))
        return made.get("space"), made.get("tab")
    except RuntimeError:
        return None, None


def show(address, name, shell_tab):
    """Names the child's tab once it is there, then closes the shell the new space came with."""
    # Why wait before closing it: if it goes before the child's tab appears, Herdr removes the
    # whole space and the child stays hidden.
    for _ in range(25):
        tabs = [t for s in run("herdr-app", "ls").get("spaces", []) for t in s.get("tabs", [])]
        tab = next((t["id"] for t in tabs if any(x.get("terminal") == address for x in t.get("terminals", []))), None)
        if tab:
            run("herdr-app", "do", "tab.rename", request(id=tab, name=name))
            if shell_tab:
                run("herdr-app", "do", "tab.close", request(id=shell_tab, confirmed=True))
            return
        time.sleep(0.2)


def main(args):
    given = {}
    while len(args) > 1 and args[0] in ("--model", "--autocompact"):
        given[args[0]], args = args[1], args[2:]
    if len(args) != 3 or args[0].startswith("-"):
        print(__doc__.strip(), file=sys.stderr)
        return 2
    name, directory, task = args
    directory = os.path.abspath(os.path.expanduser(directory))
    model, size = given.get("--model"), given.get("--autocompact")
    if model is not None and not is_model(model) or size is not None and not is_size(size):
        print("kazami-child: --model はモデルの名前、--autocompact は 100000 以上の整数か auto", file=sys.stderr)
        return 2
    c = config()
    try:
        with open(task, encoding="utf-8") as f:
            text = f.read().strip()
        if not text:
            raise ValueError("%s is empty" % task)
        # The space keeps claude from reading a task that starts with a list as an option.
        agent = limited(c.get("agentCommand") or ["claude"], directory, model=model, size=size)
        command = launch([*agent, " " + text if text.startswith("-") else text])
        where, shell_tab = space(c.get("terminalName") or "kazami-agent")
        label = ["--label", "herdr.space=" + where] if where else []
        address = run("hc", "run", "--bg", "--json", "--name", name, *label,
                      "--cwd", directory, "--", *command).get("address")
        if not address:
            raise RuntimeError("hc run did not say which terminal it started")
    except (OSError, ValueError, RuntimeError) as e:
        print("kazami-child: %s" % e, file=sys.stderr)
        return 1
    print(address)
    if where:
        try:
            show(address, name, shell_tab)
        except RuntimeError as e:
            print("kazami-child: Herdr: %s" % e, file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
"""#
}
