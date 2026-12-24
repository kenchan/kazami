# Self-improvement (自己改善)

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
