# Patrols and routines

## Patrols (見回り)

The settings and some files call the patrols the heartbeat. Kazami itself starts no agent for patrols. kazami-agent keeps two patrol children
(hc terminals under it), and each runs its patrols with Claude Code's own
scheduled tasks (CronCreate) inside itself:

- `kazami-patrol-actions` runs 待ちの巡回 (follows `PATROL-ACTIONS.md`): every
  `intervalMinutes` outside `quietHours`, and right away on events from other agents
  (blocked, error, exited, a turn longer than `longTaskMinutes`). It watches
  `hc events` with Claude Code's Monitor tool, for every terminal except Kazami's own;
  a blocked direct child of kazami-agent is left out, since hc already tells
  kazami-agent. Names listed in `~/kazami/.kazami/patrol/ignore.txt` are left out too.
  `intervalMinutes` has to be a whole number under 60 that divides 60, such as 5, 10, 20 or 30. With any
  other value, the default 45 and 60 or more included, the patrol runs every 15 minutes.
- `kazami-patrol-routines` runs the routines, 効率化の巡回 (follows
  `PATROL-IMPROVE.md`, at each of `heartbeat.improve.times`; an entry may name how
  far back to read, e.g. `"11:30 yesterday"`, `"18:30 today"` or `week`) and the
  first briefing.

How the children work is in `~/kazami/PATROL-RUN.md` and `~/kazami/bin/kazami-patrol`,
which Kazami keeps up to date (edit `PATROL-ACTIONS.md`, `PATROL-IMPROVE.md` and the
routines instead). The script needs `python3` (macOS ships `/usr/bin/python3` with the
Command Line Tools); without it the hook fails silently and no patrol runs. A SessionStart hook runs `bin/kazami-patrol ensure` when
kazami-agent starts; kazami-agent also starts a missing child itself, and
`~/kazami/.kazami/patrol-off` keeps them stopped. Each child hands every run to a
subagent and keeps one line per run, and recreates its scheduled tasks every morning,
since Claude Code ends a recurring task after 30 days. A changed `intervalMinutes` counts
from the next morning (08:07), or when the child is started again.

### Models and context

A child reads its whole conversation again each time it wakes up, so it runs on a cheaper model and is
compacted early. The subagents, which do the thinking, stay on Opus. `agents` in `kazami.json` changes this
for each child, by its terminal name. These are the defaults:

```json
"agents": {
  "kazami-patrol-actions": { "model": "sonnet", "subagentModel": "opus", "autocompact": 200000 },
  "kazami-patrol-routines": { "model": "sonnet", "subagentModel": "opus", "autocompact": 200000 },
  "kazami-patrol-watches": { "model": "sonnet", "subagentModel": "opus", "autocompact": 200000 }
}
```

- `model` and `subagentModel` take what `claude --model` takes. A child with a `model` has its subagents on
  `opus` unless `subagentModel` says otherwise.
- `autocompact` is how many tokens the conversation may fill before Claude Code compacts it: 100000 or more, or `"auto"`.
- `null` passes nothing on, so that Claude Code's own setting counts. A value that cannot be used counts as not written.
- An option that `agentCommand` already has wins over the default, but not over `agents`. With `--settings`
  in `agentCommand`, the default `model` is not used and `subagentModel` never is, since claude reads only one `--settings`.
- When `agentCommand` starts anything but `claude`, nothing is added.
- `autocompact` needs Claude Code 2.1.221. An older one is started without it.

A change counts when the child is started again, as does the first Kazami with these defaults:
`hc kill kazami-patrol-actions` and then `bin/kazami-patrol ensure` from kazami-agent, or `bin/kazami-watch restart`
for the watches. `bin/kazami-restart` keeps the options a child was started with. `ensure` run by hand also says why a value
was left out; the hook that runs it at the start shows nothing.

Only one 待ちの巡回 runs at a time, and one subagent runs it. A trigger that comes while
one runs waits for the next run. A run that has not ended after 10 minutes (the Mac slept,
or the subagent never came back) no longer holds up the next one, and its suggestion is
refused. 「今すぐ」 replaces the run going on, whose suggestion is then refused too. The
routines are not affected. No 待ちの巡回 starts by itself within `userQuietMinutes` (10; 0 turns this off)
of the last thing that you or kazami-agent did in your talk, and a trigger that comes then is not kept.

A suggestion is saved to `~/kazami/.kazami/patrol/<time>-<kind>.json`. Kazami
watches that folder, logs a new one in `~/kazami/patrol-log/` and shows it
as a bubble labelled with its kind; `HEARTBEAT_OK` leaves nothing. The last line of a
suggestion, `やること: …`, says in one sentence what 「やって」 does. The script does not save
a suggestion without that line. The bubble shows the sentence right above the buttons, the list
of unanswered ones shows it too, and kazami-agent gets it with the order to do only that. A sentence that ends in
`（取り消せない）` or `（外に出る）` has that note in a warning color. The patrol decides on
the note; the script only asks for it when it sees words like マージする or 送る without one.
`やること: なし` makes a notice, which has no buttons and is not in the list. Only 「やって」
sends the suggestion to kazami-agent; 「今はいい」 is only logged, so that kind does
not suggest it again. 「今すぐ」 in Settings asks the child to run once. If a child
has not run for a while outside the quiet hours, Kazami says so in the chat.

## Routines and the first briefing

While a home has no `briefedAt` in `kazami.json`, `kazami-patrol-routines` runs the
first briefing: the agent introduces itself, looks over the skills, MCP servers and
recent sessions, and recommends 3–5 routines from Kazami's catalog (morning
briefing, evening wrap-up, meeting prep, weekly review, waiting-on-you reminders).
Pick them in the bubble; you can switch them later in Settings.

<img src="images/briefing.png" width="420" alt="The first briefing: the agent says who it is, what it noticed and which routines it recommends, with a checkbox for each routine and a button to turn on the ones picked">

An enabled routine is a file in `~/kazami/routines/<id>.md` (front matter with
`schedule` and `enabled`, then the steps), which you can edit. `kazami-patrol-routines`
looks every 15 minutes for a time that has come, runs the routine in a subagent and
leaves the result as a bubble. Routines only read and suggest; they never send
anything. Schedules are `daily HH:MM`, `weekdays HH:MM`, `<mon…sun> HH:MM` or
`every <N>m HH:MM-HH:MM`; a time more than two hours past is skipped.
