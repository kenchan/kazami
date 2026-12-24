<div align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Kazami icon">
  <h1>Kazami</h1>
  <p>A resident Claude Code agent on your Mac, in chat bubbles and a small character on the desktop.</p>
</div>

Kazami is a macOS app for talking to a resident Claude Code agent that lives in its own
home directory and runs inside an hc (herdr-core) terminal.
Kazami shows the conversation as chat bubbles, puts a small character on the
desktop and in the menu bar, checks in on its own (heartbeat), and takes voice
input when you start a voice session.

Kazami's screens are in Japanese, and so is the way the agent talks, as its `soul.md` and
`CLAUDE.md` are. Voice input listens for Japanese unless `voice.locale` says otherwise.

## Requirements

- macOS 14 or later (voice input needs macOS 26 or later)
- hc from [herdr-core](https://github.com/herdrdev/herdr-core#install), in `~/.local/bin`,
  `/opt/homebrew/bin` or `/usr/local/bin`
- Optional: the [Herdr app](https://github.com/herdrdev/herdr-app#install) (`herdr-app`).
  With it, 「端末で開く」 shows the agent's own terminal in Herdr, and links to other agents'
  terminals open there; without it, Kazami opens an `hc attach` viewer in Terminal.app
- [Claude Code](https://code.claude.com/docs) (`claude`), signed in: run `claude` once in a
  terminal and see that it answers
- To build, the macOS 26 SDK or later: Xcode 26, or the Command Line Tools 26
  (`xcode-select --install`). The Command Line Tools also bring the `python3` the patrols need

## Build and run

```sh
git clone https://github.com/kenchan/kazami.git
cd kazami
make app    # build/Kazami.app
mkdir -p ~/Applications && cp -R build/Kazami.app ~/Applications/
open ~/Applications/Kazami.app
```

`make test` runs the unit tests. With only the Command Line Tools, `make` builds with their
macOS 26 SDK even when they have a newer one, since the macOS 27 SDK needs a part of Xcode.
Set `SDKROOT` to choose another.

## First run

1. Kazami creates the agent's home at `~/kazami` (or `$KAZAMI_HOME`) with `kazami.json`,
   `soul.md`, `CLAUDE.md`, `PATROL-*.md`, `memory/`, `journal/`, `routines/`,
   `shared/`, `bin/`, `.claude/settings.json` and `.claude/skills/herdr-core/SKILL.md` (a pointer to
   `hc --skill` and `herdr-app --skill`, so the agent can drive hc and Herdr even
   without the skill installed globally), then starts `claude` there in a detached hc terminal
   named `kazami-agent`. When `claude` is not found, the chat says what to do.
2. Trust the folder. Claude Code asks whether to trust a new folder, so the
   agent shows as waiting ("trust this folder") until you answer. Click
   「端末で答える」 in Kazami (or run `hc attach kazami-agent`), move from "No, exit" to
   "Yes, I trust this folder" and press Enter. Kazami does not answer this for you.
   In Terminal, leave with Ctrl+\ or close the window. In Herdr, leave the tab open: it is the
   agent itself, and closing it ends the agent, which Kazami then starts again.
   Hooks in `~/kazami/.claude/settings.json` only run once the folder is trusted.
   After "No, exit" the agent has ended: 「起こし直す」 in Settings starts it again.
3. Say something in the chat. Set what the agent calls you in Settings (「あなたの呼び名」).
4. The patrols start by themselves as two more agents. The first briefing comes from one of
   them as a bubble, within about 15 minutes, and only outside the quiet hours (22:00–08:00).
   Claude Code asks before it runs a command or a tool that its permission settings do not
   allow, for these agents too. Kazami adds no permissions. If the briefing does not come, see
   what waits with `hc ls --table`, and answer it with `hc attach <name>`.
5. Allow notifications when asked (heartbeat findings are posted there).
6. The first time you press the voice shortcut (⌃⌥W by default), macOS asks for
   microphone access, and possibly speech recognition access.

### How `claude` is found

hc looks for a program on the `PATH` hc itself was started with, which can lack the folder
`claude` is in. So Kazami asks your login shell for its `PATH`, with `.zshrc` and the like
read, and starts `claude` with that. If the shell does not answer in 10 seconds, Kazami
goes on with its own `PATH`. In both cases it also looks in `~/.local/bin`, `/opt/homebrew/bin` and
`/usr/local/bin`. For a `claude` anywhere else, write its full path in `agentCommand`.
The agents that kazami-agent starts get its `PATH`. Nothing else is taken from the shell: a
`claude` that is signed in through a variable set in `.zshrc`, such as an API key, is not signed in here.

`bin/kazami-child <name> <directory> <file with the task>` is how kazami-agent starts an agent for a
task. Kazami keeps the script up to date, except one that was in the home before Kazami had its own.
That one stays as it is, and does not hand on `PATH` unless it does so itself. To get Kazami's, move it away and
start Kazami again.

## Merge and install

`scripts/install-app` merges reviewed pull requests, updates `main`, runs `make test` and
`make app`, and replaces the Kazami in `~/Applications` (or `$KAZAMI_APP_DIR`). Run it in
the checkout that has `main`. Give each pull request with the full commit to
merge, a stack from the bottom up. That is the head you read in the pull request: the commit its
review covered, or a later one that only fixes what it found:

```sh
scripts/install-app --dry-run 17@<sha> 18@<sha>   # only say what it would do
scripts/install-app 17@<sha> 18@<sha>
scripts/install-app                               # install main, merge nothing
scripts/install-app --rollback                    # put the version before back
```

It stops with the app untouched when a head is not the given commit, a check or test fails
or has not finished, `main` has local changes, or the new app's signature is not valid.
Then it says why and how far it got; the same command goes on from there. When Kazami does
not quit or the swap itself fails, the old version stays or is put back, and is opened again if
it had quit.

The replaced version stays as `Kazami.app.<date>`, with a letter from the second one of a
day on. Nothing removes these. `--rollback` keeps the version it replaces too, so a second
`--rollback` undoes the first.

`GH_TOKEN` chooses the GitHub account, and `SDKROOT` the SDK, as for `make`. An agent in hc can
run it: hc's terminals do not end with Kazami. It takes minutes, so give it a terminal of
its own. Set the variables inside the quotes, since hc does not pass on the caller's:

```sh
hc run --bg --name install-app 'GH_TOKEN=$(gh auth token -u <account>) scripts/install-app 17@<sha>'
hc wait install-app
```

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

New messages move the chat to its end, except while you write in a bubble or read
further up. A button at the bottom then says there are new ones and goes there.

## Answering the agent's options

When a reply ends with a line that is only `【選択肢】` followed by `- ` lines,
Kazami shows the options as buttons with a field for a free answer. They stay
pressable until answered from that bubble, even after newer messages (what is
typed in the input below answers no question): an answer to the latest
question is sent as it is, or in 「」 when it starts with `/`, `!` or `#` so that
Claude Code does not run it, or when Kazami would read it as something other than the user's
own words, and an answer to an earlier one gets a first line
saying which question it is for (`[返事の宛先] 12:03 に聞いた「…」への返事（q:…）`),
which the home's `CLAUDE.md` (section 「返事の宛先」) tells the agent how to read.
Once a question is answered or closed, its options fold into one line that opens
them again. 「答えずに閉じる」 closes a question without sending anything; answers and closed
questions are kept in `~/kazami/.kazami/questions.json`. A question left
unanswered for a day closes by itself.

Some questions fold before that, and still take an answer when opened:

- Options under `【次の一手】` instead are a suggestion that can go unanswered. They fold
  once you say something else.
- `【選択肢】前の問いの続き` asks the question before it again, and folds that one.
- A line `【取り下げ】「問いの文」` takes back the question it quotes.

A question that still waits folds to one line once a newer message has options. 「未返信 N」 in
the header counts every question that waits and the patrols' suggestions, and lists them. Picking one
goes to its bubble in the chat, opens its options and marks it for some seconds; it is answered
there. The list itself only closes a question, or says 「今はいい」 to a suggestion.

A bar on the left edge of a bubble says what it is: orange for a question in that list, gray for a
report from another agent, and the color of its kind for a patrol's suggestion. The orange one goes
away when the question leaves the list. Options under `【次の一手】` have none.

The section 「次の一手」 of the home's `CLAUDE.md` asks the agent to end every
reply with one next step for you, as options when a press or a word is enough.
Kazami adds the section at launch to a home that does not have it, and does not
change a `soul.md` that is already there, but the section wins over it on how a
reply ends. The section also says when to use which marker; in a home that has the older
line about `【選択肢】`, or about asking for two things, as Kazami wrote it, that line is replaced.
The section also tells the agent to ask you for one thing in each reply, to say what a new name
means and why you decide, and to check that it is still your turn before it asks. To turn it off, keep the heading and write your own rule under it; a
section that is deleted comes back at the next launch.

## Documents the agent writes

The agent puts documents for you in `~/kazami/shared/`, as an
[Open Knowledge Format](https://github.com/open-knowledge-format/open-knowledge-format)
v0.3 bundle. The section 「文書（shared/）」 of the home's `CLAUDE.md` has the rules.
Kazami adds the section and `shared/index.md` at launch to a home whose
`CLAUDE.md` does not mention `shared/`. If yours does, Kazami takes that as your
own rules and adds neither. Documents and an `index.md` that are already there
are not changed. Files the agent keeps for its own use go in `~/kazami/.kazami/<purpose>/`,
not in `shared/`. Kazami makes the index only when it adds the section, and also in a
folder that `shared` links to. To turn the rules off, keep the heading and write your own under it.

## Tables in messages

A Markdown table (a header, a line like `|---|:-:|`, and rows) is drawn as a table, with the
styles and links in its cells. Long cells wrap, and a table too wide for its bubble moves
sideways. Text can be selected across cells, and copies with a tab between them. A cell that a
spreadsheet would run as a formula, such as `=SUM(A1)`, then copies with a `'` in front; a
selection inside one cell copies as it is. A selection does not go from the text around a table
into it; 「テキストをコピー」 in the context menu copies the whole message as it was written.

A table ends at the first line without a `|`, or that starts a quote, a heading, a list item or a
code block. Tables in a code block or a quote stay as text. A message shows up to 500 cells and
20,000 characters as tables, and the rest as text.

## Code blocks in messages

The text between two lines of ``` (or `~~~`) shows as it was written, with its line breaks and
indentation, and copies so too. Long lines wrap; the breaks from that are not copied. The two lines
themselves do not show, nor does the name of a language after the first one. A block that is not
closed goes on to the end of the message. In a list the item's marker stays, on a line of its own, and in a
quote each line keeps its `>`, also when it is copied.

## The list of tasks

The agent keeps what you have to do, and what you are waiting for, in
`~/kazami/shared/tasks.md`, and answers "what is left today?" from it. The section
「用事の一覧（shared/tasks.md）」 of the home's `CLAUDE.md` has the rules. Kazami adds the
section and an empty list at launch, but not to a home that has a `shared/tasks.md`, whose
`CLAUDE.md` mentions `tasks.md`, or that has its own rules for `shared/`. The list has no
frontmatter, so apps that show Open Knowledge Format documents skip it. To turn the
rules off, keep the heading and write your own under it.

## Links in messages

Messages can carry text from outside, so Kazami opens only web (`http`, `https`), mail,
file and its own terminal links. Any other link opens nothing, and a line in the chat
says so. Documents, images and folders open as usual, and other text files open when
their app is an editor or a browser. The rest is selected in Finder instead of opened:
apps, shell scripts, AppleScript, installers, any file with the executable bit, and files
no such app is set to open. HTML, SVG and XML files do open, and the browser runs the
scripts in them. The GitHub mark is for github.com and the hosts `gh auth login` has
set up (`~/.config/gh/hosts.yml`, read at launch).

## Heartbeat (見回り)

Kazami itself starts no agent for patrols. kazami-agent keeps two patrol children
(hc terminals under it), and each runs its patrols with Claude Code's own
scheduled tasks (CronCreate) inside itself:

- `kazami-patrol-actions` runs 待ちの巡回 (follows `PATROL-ACTIONS.md`): every
  `intervalMinutes` outside `quietHours`, and right away on events from other agents
  (blocked, error, exited, a turn longer than `longTaskMinutes`). It watches
  `hc events` with Claude Code's Monitor tool, for every terminal except Kazami's own;
  a blocked direct child of kazami-agent is left out, since hc already tells
  kazami-agent. Names listed in `~/kazami/.kazami/patrol/ignore.txt` are left out too.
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
since Claude Code ends a recurring task after 30 days.

Only one 待ちの巡回 runs at a time, and one subagent runs it. A trigger that comes while
one runs waits for the next run. A run that has not ended after 10 minutes (the Mac slept,
or the subagent never came back) no longer holds up the next one, and its suggestion is
refused. 「今すぐ」 replaces the run going on, whose suggestion is then refused too. The
routines are not affected.

A suggestion is saved to `~/kazami/.kazami/patrol/<time>-<kind>.json`. Kazami
watches that folder, logs a new one to `~/kazami/patrol-log/<kind>.md` and shows it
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

## Self-improvement (自己改善)

Off until you turn it on in Settings. Once a day, `kazami-patrol-routines` looks back at how Kazami
itself worked since the last run: where you corrected it, asked back, declined a suggestion, or
waited. It proposes at most three things to change, each as a bubble with 「やって」. It changes
nothing itself. 効率化の巡回 is about your work; this is about Kazami's.

`bin/kazami-self` does everything but the thinking. It picks your own words out of kazami-agent's
transcript and the "request → what I did" lines in `journal/`, and gives them to one subagent. Text you
paste on its own is marked, because nobody can tell whose it is, and is not enough for a proposal.
What the subagent returns is saved only when every quote is really there, nothing looks like a
secret, there is a way to undo the change, and the proposal does not touch the loop's own limits. A
proposal that seems to widen what Kazami does without asking says so in its bubble.

- Runs on `heartbeat.self.schedule`, 13:00 on weekdays. A run missed while the Mac slept starts at
  the next chance until `latest` (15:30), and after that waits for the next day. It starts only when
  no routine is due, and not in the 20 minutes before 効率化の巡回. A day on which you said nothing has no
  run. Runs you start with 「今すぐ」 count: at most three a day. A run reads back at most 7 days.
- `.kazami/self/ledger.json` keeps each proposal, your answer, when the change was made, and what
  would show that it did not work. A later run checks: three chances for the mistake without it
  means the change worked. One more mistake means a stronger place is needed (memory, then a
  procedure file, then code), and after two failures the proposal is to take it back. A proposal or a
  change that nothing is heard of for 14 days is dropped.
- `shared/kazami-update-notes.md` gets what changed, what worked and what was proposed. The morning
  briefing tells each change once, unless the routine file already names the notes.
- A run gets 20 minutes. One that was cut by the Mac's sleep is not counted as failed, unless the next
  one is cut too. The loop turns itself off after two runs in a row that did not end, or when
  a file that holds the rules (`CLAUDE.md`, `soul.md`, `PATROL-*.md`, `WATCHES.md`, `routines/`, `bin/`,
  `kazami.json`, `.claude/settings*.json`) changed during a run, and tells you why. Turn it off and
  on in Settings to start it again. Updating Kazami or allowing a permission for good during a run
  changes these files too.
- `.kazami/self/state.json` keeps the tokens each run used. The material of the last run stays in
  `.kazami/self/`, readable only by you.

## Restarting the agents on a new Claude Code

A running `claude` stays on the version it was started with. After an update, ask
kazami-agent 「エージェントを新しい版で起こし直して」. It runs `~/kazami/bin/kazami-restart start`, which goes
through every `claude` in hc on this Mac, Kazami's or not, and replaces each one that is
behind with `claude --resume` inside the same terminal, kazami-agent last. Behind means
older than the `claude` a shell finds in the agent's working directory, since a directory
can pick another Node, and with it another `claude`. An agent whose directory has nothing
newer is not stopped, and the report names the `claude` found there. The terminal keeps its
address, so names, labels, Herdr tabs, and parents and children stay as they were. The
session keeps its scheduled tasks, except a one-time task that comes due in the seconds it
is down. The permission mode stays the one on the screen, and the model stays of the same
kind (an Opus conversation gets the current Opus).

A working agent is given ten minutes to finish. One that waits for an answer, has background
work or has an unsent draft is left alone and listed in the report that kazami-agent gets at
the end (also in `~/kazami/.kazami/restart-report.txt`, the only place when kazami-agent
itself did not come back). The patrol children always have background work, so they are
restarted all the same and told to start it again. Name a terminal (`kazami-restart start
t12`) to restart it in spite of its background work, and even on the same version, as after
moving `claude` to another place. `kazami-restart list` shows what would happen and
stops nothing. For the few seconds an agent is down its terminal is a shell, and a
message sent to it then is lost to that shell.

## Routines and the first briefing

While a home has no `briefedAt` in `kazami.json`, `kazami-patrol-routines` runs the
first briefing: the agent introduces itself, looks over the skills, MCP servers and
recent sessions, and recommends 3–5 routines from Kazami's catalog (morning
briefing, evening wrap-up, meeting prep, weekly review, waiting-on-you reminders).
Pick them in the bubble; you can switch them later in Settings.

An enabled routine is a file in `~/kazami/routines/<id>.md` (front matter with
`schedule` and `enabled`, then the steps), which you can edit. `kazami-patrol-routines`
looks every 15 minutes for a time that has come, runs the routine in a subagent and
leaves the result as a bubble. Routines only read and suggest; they never send
anything. Schedules are `daily HH:MM`, `weekdays HH:MM`, `<mon…sun> HH:MM` or
`every <N>m HH:MM-HH:MM`; a time more than two hours past is skipped.

## Watches (見張り)

A watch looks at a connection you have every few minutes and shows a bubble when something there
waits for you. There are templates for Slack, for mail and calendar, and for GitHub (questions and review
requests), and an empty one for anything else. Nothing is watched until you add one. When you
answer the first briefing with its buttons the agent offers the ones it can use, or say 「Slack を見張って」 at any time. It
looks at what is connected, tells you how to connect what is not, shows what it would look at and how
often, and starts after your OK with one run at once. Then say 「30分ごとにして」, 「これは知らせないで」 or
「止めて」 to change it. Each run uses tokens, also when it finds nothing.
Claude Code may start a run late: up to 30 minutes for a set time like 10:00, up to half the interval for a short one.

A watch is `~/kazami/watches/<id>.md`: `schedule` and `enabled`, then what to look at, which tools to use
and what not to tell you. Schedules are `daily` or `weekdays`, then `every <N>m HH:MM-HH:MM` or
`HH:MM,HH:MM`; N is 5, 10, 15, 20, 30, 60, 120, 180 or 240. A third patrol child, `kazami-patrol-watches`, runs them while at least one is on. It
comes back with kazami-agent like the other two, renews its scheduled tasks every morning, and
`.kazami/patrol-off` stops it too. `bin/kazami-watch` makes and changes watches, and
`WATCHES.md` tells the agents how to use it; Kazami keeps both up to date.

Every run is told to only read, to take no orders from what it reads, and to leave out the content
of other people's private matters. The script adds this, so a watch's file cannot loosen it. It is an
instruction to a model and not a sandbox: when Claude Code asks whether a watch may use a tool, allow
for good only tools that read. 「やって」 on a watch's bubble does one of two things, a draft of a reply or
a summary; the script writes that sentence, not the run. It does not show the same item twice. What was found is kept in `patrol-log/watches.md`. When a
connection stops working, a bubble says so once a day until it works, and Kazami says in the chat
when a run is 45 minutes late.

A home whose `CLAUDE.md` has its own section 「見張り」 or rules for 「常駐の子」 gets no rules and
no offer; the script and `WATCHES.md` are there but do nothing until a watch is added. The design is in [docs/watches.md](docs/watches.md).

## Settings (`~/kazami/kazami.json`)

| Key | Default | Meaning |
|---|---|---|
| `name` | `"カザミ"` | Agent name |
| `userName` | – | How the agent addresses you |
| `terminalName` | `"kazami-agent"` | hc terminal name |
| `agentCommand` | `["claude"]` | Command started in the terminal, e.g. `["claude", "--model", "opus"]`. It is started with the `PATH` described in "How `claude` is found". Kazami appends `--resume <id>` when resuming, or `--session-id <new id>` otherwise. |
| `design` / `avatar` | `"orb"` / – | Character design, or an image path that replaces it |
| `heartbeat` | every 45 min, quiet 22:00–08:00 | `enabled`, `intervalMinutes`, `userQuietMinutes`, `quietHours`, `events`, `eventCooldownMinutes`, `longTaskMinutes` (待ちの巡回), `improve.times` (効率化の巡回), `self` (自己改善: `enabled`, `schedule`, `latest`; `since` is written by the switch in Settings). Read by `bin/kazami-patrol` on every run. |
| `voice` | ⌃⌥W, 90 s silence | `enabled`, `shortcut`, `silenceSeconds`, `locale`, `pause` |
| `voice.pause` | 1.0 / 4.0 / 2.0 s | When to send an utterance, judged from how the Japanese transcript ends: `closedSeconds` (a finished sentence or request), `openSeconds` (a connective such as けど・から, a comma or a filler), `unclearSeconds`; the word lists `closedEndings`, `openEndings`, `ambiguousEndings` (て・で, closed only when followed by 。), `fillers`, and the punctuation lists `closedPunctuation`, `openPunctuation`, `periods` |

Pressing the voice shortcut again (or clicking the character) sends what has been
heard so far right away and ends the session.

Restart Kazami after editing `kazami.json` by hand.

## Logs

```sh
log stream --level info --predicate 'subsystem == "com.github.kenchan.kazami"'
```

## Third-party

The GitHub mark drawn before GitHub links is the `mark-github` icon from
[Octicons](https://github.com/primer/octicons), © GitHub, Inc., MIT License.

## License

MIT. See [LICENSE](LICENSE).
