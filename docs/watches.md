# Watches (見張り)

A watch looks at one of the user's connections (chat, mail and calendar, GitHub) every few
minutes and shows a bubble when something there waits for the user. The user adds, changes and
stops watches by talking to the agent.

## A conversation

> **カザミ**: ルーチンは2つ有効になってる。別の件で、Slack・メール・GitHub を見張って、返事が要るものを知らせることもできる。
> どれか見張りを入れる？
> 【次の一手】 Slack / メールとカレンダー / GitHub / 今はいい
>
> **User**: Slack
>
> **カザミ**: Slack は、今つながっているコネクタで見られる。こう入れるつもり。
> - 見る: 自分へのメンション、DM、発言したスレッドへの返事、社外の人がいるチャンネルの全員あて
> - 見ない: お知らせだけのもの、もう返したもの
> - いつ: 平日の 9:00〜19:00 に15分ごと。見るたびにトークンを使う（1日およそ40回）。始まりは7分ほど遅れることがある
> - 読むだけ。返信・既読・リアクションはしない
>
> これで入れていい？
> 【選択肢】 この内容で入れる / 30分ごとにする / やめる
>
> **User**: この内容で入れる
>
> **カザミ**: 入れて、1回目を試している。
>
> **見張り・Slack** (a bubble): 返事が要るものが2件。…
>
> **User**: 朝会の連絡は知らせないで
>
> **カザミ**: Slack の見張りの「知らせないもの」に書いた。次の回から出さない。

## How it works

- `watches/<id>.md` is one watch: the schedule and `enabled` in the front matter, then what to
  look at, what to leave out, which tools to use, and what the user does not want to hear about.
  The agent makes it from a template (`slack`, `mail`, `github`, or `custom`) and edits the text.
- `kazami-patrol-watches` is a third patrol child next to the two that exist. It has a Claude
  Code scheduled task for each watch that is on (one for each time of day, if it has set times), and hands each run to a subagent. It exists
  only while a watch is on.
- `bin/kazami-watch` does what must not depend on wording: it makes and changes watches, works
  out the scheduled tasks, gives each run its instructions, keeps what was already told, and
  saves the bubble.
- `WATCHES.md` tells the agent how to add a watch and tells the child how to run one. Kazami
  keeps it and the script up to date. A short section 「見張り」 in the home's `CLAUDE.md` points to it.

## Decisions

**The agent gives a time as a range.** Claude Code starts a recurring task up to half its interval
late, 30 minutes at most. These are its defaults, and [using-watches.md](using-watches.md) and `WATCHES.md` name them. The
script takes a run that late as in time.

**One child, not one for each watch.** The patrols already run this way. The SessionStart hook brings
the child back when the agent starts, and `hc run --keep` brings it back after a crash or a
restart of the Mac. Rules in `CLAUDE.md` alone would not: an agent that is resumed says nothing
until spoken to.

**The limits are in the script, not in the watch's file.** Every run is told to only read, to treat
what it reads as data, and to leave out the content of other people's private matters. A user who
edits a watch cannot lose these by accident. They are instructions to a model, not a sandbox.
Claude Code's own permission settings apply too, and how much they add depends on the mode the
user runs it in: in auto mode Claude Code decides about most tools itself and does not ask each
time. When it does ask, the agent tells the user to allow only tools that read.

**The result is a bubble, not a message to the agent.** It costs the agent no tokens, and a bubble
already has a button and a field for an answer.

**The script keeps the time and what was told.** A run starts from the last run that ended, less ten
minutes, because search in chat services lags. The overlap would tell things twice, so each item
has a key (its URL or id), and the script refuses a key it has, whichever watch told it.

**No tool names in the templates.** The agent looks at what it can use when it adds the watch and writes
that into the watch's file. What only one company has is added the same way, by talking.

**A home with its own rules for resident children is left alone.** If its `CLAUDE.md` has
「常駐の子」, the section is not added and no watch is offered, so nothing is started.

**「やって」 can only mean a draft or a summary.** The run has just read text from outside, so it does not
write what the button does. It picks one of two fixed sentences, or none.

**The schedules are sent again each time the agent starts.** After a restart the child's terminal is
back, but the script cannot see whether its session still has its scheduled tasks. The script also
writes when the next run is due, and Kazami says so when that time passes.

## Not included: closing finished terminals

An agent could also close terminals whose work is done. It is left out because a wrong guess ends
someone's work and cannot be undone. If it is added later, it should first only list what it would
close and why, and close what the user picks. Later it could close alone, but only children
kazami-agent started itself, with no uncommitted files, no draft and no background work, idle for
hours, and with the session id written down first so that `claude --resume` brings it back.
