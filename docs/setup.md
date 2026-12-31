# First run and how Kazami starts the agent

## First run

1. Kazami creates the agent's home at `~/kazami` (or `$KAZAMI_HOME`) with `kazami.json`,
   `soul.md`, `CLAUDE.md`, `PATROL-*.md`, `WATCHES.md`, `memory/`, `journal/`, `routines/`,
   `shared/`, `bin/`, `.claude/settings.json` and `.claude/skills/herdr-core/SKILL.md` (a pointer to
   `hc --skill` and `herdr-app --skill`, so the agent can drive hc and Herdr even
   without the skill installed globally), then starts `claude` there in a detached hc terminal
   named `kazami-agent`. When `claude` is not found, the chat says what to do.
2. Trust the folder. Claude Code asks whether to trust a new folder, so the
   agent shows as waiting ("trust this folder") until you answer. Click
   "Answer in terminal" (「端末で答える」) in Kazami (or run `hc attach kazami-agent`), move from "No, exit" to
   "Yes, I trust this folder" and press Enter. Kazami does not answer this for you.
   In Terminal, leave with Ctrl+\ or close the window. In Herdr, leave the tab open: it is the
   agent itself, and closing it ends the agent, which Kazami then starts again.
   Hooks in `~/kazami/.claude/settings.json` only run once the folder is trusted.
   After "No, exit" the agent has ended: "Start again" (「起こし直す」) in Settings starts it again.
3. Say something in the chat. Set what the agent calls you in Settings ("What to call you", 「あなたの呼び名」).
4. The patrols start by themselves as two more agents. The first briefing comes from one of
   them as a bubble, within about 25 minutes, and only outside the quiet hours (22:00–08:00).
   Claude Code asks before it runs a command or a tool that its permission settings do not
   allow, for these agents too. Kazami adds no permissions. If the briefing does not come, see
   what waits with `hc ls --table`, and answer it with `hc attach <name>`.
5. Allow notifications. macOS asks at the first launch, before the steps above (what the patrols find is posted there).
6. The first time you press the voice shortcut (⌃⌥W by default), macOS asks for
   microphone access, and possibly speech recognition access.

## How `claude` is found

hc looks for a program on the `PATH` hc itself was started with, which can lack the folder
`claude` is in. So Kazami asks your login shell for its `PATH`, with `.zshrc` and the like
read, and starts `claude` with that. If the shell does not answer in 10 seconds, Kazami
goes on with its own `PATH`. In both cases it also looks in `~/.local/bin`, `/opt/homebrew/bin` and
`/usr/local/bin`. For a `claude` anywhere else, write its full path in `agentCommand`.
The agents that kazami-agent starts get its `PATH`. Nothing else is taken from the shell: a
`claude` that is signed in through a variable set in `.zshrc`, such as an API key, is not signed in here.

`bin/kazami-child <name> <directory> <file with the task>` is how kazami-agent starts an agent for a
task. `--model <model>` and `--autocompact <tokens>` in front of the name set the model and the auto-compact window
of that one agent, whose subagents run on the same model; without them it starts with `agentCommand` as it is. They are left out, with a note, when
`agentCommand` is not `claude` or, for the window, when it is older than 2.1.221. If your home keeps a list of children to
start again, write both there and have kazami-agent pass them on. Kazami keeps the script up to date, except one that was in the home before Kazami had its own.
That one stays as it is, and does not hand on `PATH` unless it does so itself. To get Kazami's, move it away and
start Kazami again.

## How Kazami follows the conversation

`~/kazami/.claude/settings.json` gets a `SessionStart` hook that writes the hook
input (`session_id`, `transcript_path`, `source`) to
`~/kazami/.kazami/sessions/<hc terminal id>.json` on startup, resume, `/clear` and
compaction, and Kazami reads only the file of its own agent's terminal, so a child
agent started in the home does not take over. Outside hc the hook writes
nothing. Existing settings are merged, not overwritten; if the file cannot
be read, is not valid JSON or has `hooks` of another shape, Kazami leaves it alone,
reports the problem and does not start the agent.

The other files you can edit are not replaced either when Kazami cannot read them.
With a `CLAUDE.md` that is not UTF-8 the agent still starts, without the rules a new
version adds. With a `kazami.json` that cannot be read it runs on the default settings,
and changes to the settings are not saved until you fix the file and start Kazami
again. The chat names the file in both cases. (`bin/kazami-patrol` reads the file
itself and uses what it can.) A routine that cannot be read stays as it is and is not turned on.

For an agent started before the hook was installed, Kazami falls back to
`~/.claude/sessions/<pid>.json` and the process tree until the agent restarts
or `/clear`s. If the transcript cannot be found or read, Kazami says so in a red
banner above the conversation.
