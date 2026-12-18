# wing

A macOS app for talking to a resident Claude Code agent that lives in its own
home directory and runs inside an hc (herdr-core) terminal.
Wing shows the conversation as chat bubbles, puts a small character on the
desktop and in the menu bar, checks in on its own (heartbeat), and takes voice
input when you start a voice session.

## Requirements

- macOS 14 or later (voice input needs macOS 26 or later)
- hc (herdr-core) on `PATH`, `~/.local/bin` or `/opt/homebrew/bin`
- Optional: the Herdr app (`herdr-app`). With it, **端末で開く** shows the agent's own
  terminal in Herdr, and links to other agents' terminals open there; without it,
  Wing opens an `hc attach` viewer in Terminal.app
- Claude Code (`claude`), signed in
- Swift toolchain (Xcode or the Command Line Tools) to build

## Build and run

```sh
make test   # unit tests
make app    # build/Wing.app
open build/Wing.app
```

## First run

1. Wing creates the agent's home at `~/wing` (or `$WING_HOME`) with `wing.json`,
   `soul.md`, `CLAUDE.md`, `HEARTBEAT.md`, `memory/`, `journal/` and
   `.claude/settings.json`, then starts `claude` there in a detached hc terminal
   named `wing-agent`.
2. **Trust the folder.** Claude Code asks whether to trust a new folder, so the
   agent shows as waiting ("trust this folder") until you answer. Click
   **端末で開く** in Wing (or run `hc attach wing-agent`), choose
   "Yes, proceed", and close the viewer. Wing does not answer this for you.
   Hooks in `~/wing/.claude/settings.json` only run once the folder is trusted.
3. Allow notifications when asked (heartbeat findings are posted there).
4. The first time you press the voice shortcut (⌃⌥W by default), macOS asks for
   microphone access, and possibly speech recognition access.

## How Wing follows the conversation

`~/wing/.claude/settings.json` gets a `SessionStart` hook that writes the hook
input (`session_id`, `transcript_path`, `source`) to
`~/wing/.wing/sessions/<hc terminal id>.json` on startup, resume, `/clear` and
compaction, and Wing reads only the file of its own agent's terminal, so a child
agent started in the home does not take over. Outside hc the hook writes
nothing. Existing settings are merged, not overwritten; if the file is not valid
JSON, Wing leaves it alone and reports the problem.

For an agent started before the hook was installed, Wing falls back to
`~/.claude/sessions/<pid>.json` and the process tree until the agent restarts
or `/clear`s. If the transcript cannot be found or read, Wing says so in a red
banner above the conversation.

## Heartbeat (見回り)

Patrols run in their own short-lived agents, not in wing-agent, and come in two
kinds:

- 待ちの巡回 (`wing-patrol-actions`, follows `PATROL-ACTIONS.md`): every
  `intervalMinutes` and on events from other agents; looks for things waiting on
  you (replies, approvals, blocked or stalled agents).
- 効率化の巡回 (`wing-patrol-improve`, follows `PATROL-IMPROVE.md`): on the
  triggers in `heartbeat.improve`; looks through past Claude Code, Codex and Antigravity CLI
  sessions for repeated manual work that a skill, an MCP server or a scheduled
  run could take over.

Wing starts the patrol in `~/wing` with `agentCommand`, reads that terminal's own
session record when its turn ends, and then removes the terminal. A suggestion
is saved to `~/wing/.wing/patrol/<time>-<kind>.json`, logged to
`~/wing/patrol-log/<kind>.md`, and shown as a bubble labelled with its kind;
`HEARTBEAT_OK` shows nothing. Only 「やって」 sends the suggestion to wing-agent;
「今はいい」 is only logged, so that kind does not suggest it again.

`heartbeat.improve.triggers` picks any of:

| Trigger | Fires when |
|---|---|
| `times` | at each of `times`; an entry may name how far back to read, e.g. `"11:30 yesterday"`, `"18:30 today"` (or `week`) |
| `idle` | you have not typed into Wing, Claude Code, Codex or Antigravity CLI for `idleMinutes` (once per break) |
| `endOfDay` | after `endOfDay`, once you have stopped for 15 minutes |
| `sessionCount` | `sessionCount` new sessions have piled up since the last run |
| `catalogChange` | a skill or MCP server was added |
| `weekly` | at `weekly` (e.g. `fri 16:00`); this run looks back over the whole week |

The default is `times` alone, twice a day: `"11:30 yesterday"` (yesterday's
sessions) and `"18:30 today"` (today's), at most `maxPerDay` (2) runs a day and
`minGapHours` (3) apart.

## Routines and the first briefing

The first time Wing runs for a home (no `briefedAt` in `wing.json`), it starts
`wing-patrol-briefing`: the agent introduces itself, looks over the skills, MCP
servers and recent sessions, and recommends 3–5 routines from Wing's catalog
(morning briefing, evening wrap-up, meeting prep, weekly review, waiting-on-you
reminders). Pick them in the bubble; you can switch them later in Settings.

An enabled routine is a file in `~/wing/routines/<id>.md` (front matter with
`schedule` and `enabled`, then the steps), which you can edit. At its time Wing
runs it in its own agent (`wing-patrol-r-<id>`) and shows the result as a bubble.
Routines only read and suggest; they never send anything. Schedules are
`daily HH:MM`, `weekdays HH:MM`, `<mon…sun> HH:MM` or `every <N>m HH:MM-HH:MM`.

## Settings (`~/wing/wing.json`)

| Key | Default | Meaning |
|---|---|---|
| `name` | `"wing"` | Agent name |
| `userName` | – | How the agent addresses you |
| `terminalName` | `"wing-agent"` | hc terminal name |
| `agentCommand` | `["claude"]` | Command started in the terminal, e.g. `["claude", "--model", "opus"]`. Wing appends `--resume <id>` when resuming, or `--session-id <new id>` otherwise. |
| `design` / `avatar` | `"orb"` / – | Character design, or an image path that replaces it |
| `heartbeat` | every 45 min, quiet 22:00–08:00 | `enabled`, `intervalMinutes`, `userQuietMinutes`, `quietHours`, `events`, `eventCooldownMinutes`, `longTaskMinutes` (待ちの巡回), `improve` (効率化の巡回: `triggers`, `times`, `idleMinutes`, `endOfDay`, `sessionCount`, `weekly`, `maxPerDay`, `minGapHours`) |
| `voice` | ⌃⌥W, 90 s silence | `enabled`, `shortcut`, `silenceSeconds`, `locale`, `pause` |
| `voice.pause` | 1.0 / 4.0 / 2.0 s | When to send an utterance, judged from how the Japanese transcript ends: `closedSeconds` (a finished sentence or request), `openSeconds` (a connective such as けど・から, a comma or a filler), `unclearSeconds`; the word lists `closedEndings`, `openEndings`, `ambiguousEndings` (て・で, closed only when followed by 。), `fillers`, and the punctuation lists `closedPunctuation`, `openPunctuation`, `periods` |

Pressing the voice shortcut again (or clicking the character) sends what has been
heard so far right away and ends the session.

Restart Wing after editing `wing.json` by hand.

## Logs

```sh
log stream --level info --predicate 'subsystem == "com.github.kenchan.wing"'
```

## Third-party

The GitHub mark drawn before GitHub links is the `mark-github` icon from
[Octicons](https://github.com/primer/octicons), © GitHub, Inc., MIT License.
