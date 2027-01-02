# Self-improvement (自己改善)

Off until you turn it on in Settings. Once a day, `kazami-patrol-routines` looks back at how Kazami
itself worked since the last run: where you corrected it, asked back, declined a suggestion, or
waited. It proposes at most three things to change, each as a bubble with 「やって」. It changes
nothing itself. 効率化の巡回 is about your work; this is about Kazami's.

`bin/kazami-self` does everything but the thinking. It picks your own words out of kazami-agent's
transcript and the "request → what I did" lines in `journal/`, and gives them to one subagent. Text you
paste on its own is marked, because nobody can tell whose it is, and is not enough for a proposal. Quotes (`>`)
and code blocks in your message, also in a list, are left out and leave a mark; a message that is only a quote counts as a paste.
What the subagent returns is saved only when every quote is really there, nothing looks like a
secret, there is a way to undo the change, and the proposal does not touch the loop's own limits. A
proposal that seems to widen what Kazami does without asking says so in its bubble.

## Keeping the rules short

Every conversation reads the home's `CLAUDE.md` and what it imports with `@` (`soul.md`,
`.kazami/user.md`, `memory/MEMORY.md`). The script counts their characters. The material of each run
starts with the count and how much it grew in the last week.

A proposal for a memory or a procedure file carries its exact edits: which text of which file goes, and
what comes in its place. The script tries them on a copy, so the size in the bubble (「この提案で −300字」)
is counted and not what the subagent says. A proposal for Kazami's code has no such edits, and its
bubble says that the change in size is not counted.

- The subagent is told to mend, merge or replace a rule before it adds one, and to make room in the same
  proposal. One that still makes the rules longer needs a reason, which the bubble shows.
- A proposal may only take away. Instead of a mistake it needs the rule's own words and one of these:
  another rule that stays and says the same, your words or the journal showing that it is out of date, or
  the earlier proposal that put the rule in, when it was found to work at least 28 days ago. Nobody counts
  the mistake after that, so the bubble gives the date. The script checks that the rule goes, that the
  other stays, and that the text gets shorter. It cannot check that two rules mean the same; the bubble
  shows both.
- A sentence about asking first, sending, deleting, secrets or whose words are orders cannot be taken out
  or changed, or put into a quote, code, a comment or tags, where it would no longer be a rule, unless an
  earlier proposal put it into that file and is taken back, and then only as often as it was put in. A
  `<` already in the file that may be no tag counts as none, until the proposal closes it, repeats it or
  changes its line; one that the proposal adds is taken for a tag.
  Taking out another limit (「だけ」, 「しない」) puts the note about asking less in the bubble. The script knows them by their words, so an unusual wording can slip through. The bubble
  shows the start of what goes.
- The bubble shows every line the edits put in, change or move, with its file and heading, and says so when one is
  about asking first, sending, deleting or permissions. More than 1500 characters of this are sent back,
  except those that put earlier text back; of a long one the bubble shows the start. Text that becomes a rule
  because the code block or comment around it goes is shown too.
- A file that is a link, or is in a linked folder, is not edited, since the change would land somewhere else.
- The headings and imports that Kazami looks for in `CLAUDE.md` stay, or it would write those sections again.
- The edits are kept in the ledger. The window agent reads them with `bin/kazami-self edits <number>`
  after 「やって」. The script checks them again on the files as they are then, and gives no edits when they no
  longer fit or are only partly in; the window agent asks you. The next run sees whether the files say what was proposed. If the mistake comes back
  after a rule was taken away, the next proposal is to put the same text back.

## Models and context of the patrol children

The material has one line for each patrol child: its model, its subagents' model and its auto-compact
window, the tokens it and its subagents used, how often it woke up and started a subagent, and how many
suggestions it made and you declined. The script counts them from the transcripts, over the last 7 days or
since the last change to that child, and says from when. It reads at most the newest 256 MB of the child's and
of its subagents' transcripts, and says when some was left out. It knows a child's transcript once it has seen the child run. The settings are those
in `kazami.json` and the defaults, which a child started before a change does not have yet; the models in brackets are the ones that ran.

A proposal may change these settings, up or down ([Patrols](patrols.md#models-and-context)). Nothing
changes by itself: after 「やって」 kazami-agent edits `agents` in `kazami.json` and starts the child again,
with the values from `bin/kazami-self edits <number>`. The script writes the old and the new values and
what it counted into the bubble. A proposal that makes a child cheaper, or that the script cannot compare, says that missed things
hardly show in the numbers. The change is then checked like any other, and when it did not work the next
proposal is to put the old values back. A child has one such change at a time. The model of the routines child's
subagents cannot be proposed, since this run is one of them.

## Runs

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
