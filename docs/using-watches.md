# Using watches (見張り)

A watch looks at a connection you have every few minutes and shows a bubble when something there
waits for you. There are templates for Slack, for mail and calendar, and for GitHub (questions and review
requests), and an empty one for anything else. Nothing is watched until you add one. When you
answer the first briefing with its buttons the agent offers the ones it can use, or say 「Slack を見張って」 at any time. It
looks at what is connected, tells you how to connect what is not, shows what it would look at and how
often, and starts after your OK with one run at once. Then say 「30分ごとにして」, 「これは知らせないで」 or
「止めて」 to change it. Each run uses tokens, also when it finds nothing.
Claude Code may start a run late: up to 30 minutes for a set time like 10:00, up to half the interval for a short one
([its rules](https://code.claude.com/docs/en/scheduled-tasks#jitter)).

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
no offer; the script and `WATCHES.md` are there but do nothing until a watch is added. The design is in [watches.md](watches.md).
