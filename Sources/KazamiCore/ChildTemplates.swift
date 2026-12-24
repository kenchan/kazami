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
"""#

    static let childScript = childScriptSource.replacingOccurrences(of: "__LAUNCH__", with: launchPython)

    private static let childScriptSource = #"""
#!/usr/bin/python3
# Kazami writes this file and overwrites it when it changes.
"""kazami-child <name> <directory> <file with the task>: start a child agent in hc and print its terminal.

When the Herdr app runs, the child gets a tab with its name in the window agent's space.
"""
import json, os, shutil, subprocess, sys, time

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
    if len(args) != 3:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    name, directory, task = args
    c = config()
    try:
        with open(task, encoding="utf-8") as f:
            text = f.read().strip()
        if not text:
            raise ValueError("%s is empty" % task)
        # The space keeps claude from reading a task that starts with a list as an option.
        command = launch([*(c.get("agentCommand") or ["claude"]), " " + text if text.startswith("-") else text])
        where, shell_tab = space(c.get("terminalName") or "kazami-agent")
        label = ["--label", "herdr.space=" + where] if where else []
        address = run("hc", "run", "--bg", "--json", "--name", name, *label,
                      "--cwd", os.path.abspath(os.path.expanduser(directory)), "--", *command).get("address")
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
