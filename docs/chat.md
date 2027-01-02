# The chat

New messages move the chat to its end, except while you write in a bubble or read
further up. A button at the bottom then says there are new ones and goes there.

When Kazami opens, the chat shows the current session's last 24 hours, and goes further back until
it has 200 messages of yours and the agent's. A question waits for 24 hours, so all that still wait
are among them.

## When Claude cannot be reached

Claude Code sends a request that failed again by itself, for minutes and sometimes longer. Meanwhile the end of the
chat says that Claude can't be reached and which attempt is next, in place of what the agent works
on, and the line under its name says so too. An error that is not about the network, such as an
overloaded API, reads as a failed request. Both go away when a request gets through. When Claude Code
gives up because of the network, a line in the chat says so; then send your message again. Other errors
show in Claude Code's own words.

Nothing else tells of a retry while it lasts, so Kazami reads the agent's screen every three seconds
while it works, and looks for Claude Code's own line
(`… · retrying in 30s · attempt 5/22`, [described in its docs](https://code.claude.com/docs/en/errors)).
If a later Claude Code writes it in another way, the chat shows what the agent works on, as before.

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
- A line `【取り下げ】「問いの文」` takes back the question it quotes, which then says 「済み」 if
  it still waited. The line itself does not show in the chat and is not copied, and a reply that is
  nothing else has no bubble. A line with more on it than the question shows as it was written. So
  does one that finds no question among the messages in the chat, since the question it means may
  still wait. A line in a code block takes nothing back.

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

## Tables in messages

A Markdown table (a header, a line like `|---|:-:|`, and rows) is drawn as a table, with the
styles and links in its cells. Long cells wrap, and a table too wide for its bubble moves
sideways. Text can be selected across cells, and copies with a tab between them. A cell that a
spreadsheet would run as a formula, such as `=SUM(A1)`, then copies with a `'` in front; a
selection inside one cell copies as it is. A selection does not go from the text around a table
into it; 「テキストをコピー」 in the context menu copies the whole message with its Markdown.

A table ends at the first line without a `|`, or that starts a quote, a heading, a list item or a
code block. Tables in a code block or a quote stay as text. A message shows up to 500 cells and
20,000 characters as tables, and the rest as text.

## Code blocks in messages

The text between two lines of ``` (or `~~~`) shows as it was written, with its line breaks and
indentation, and copies so too. Long lines wrap; the breaks from that are not copied. The two lines
themselves do not show, nor does the name of a language after the first one. A block that is not
closed goes on to the end of the message. In a list the item's marker stays, on a line of its own, and in a
quote each line keeps its `>`, also when it is copied.

## Links in messages

Messages can carry text from outside, so Kazami opens only web (`http`, `https`), mail,
file and its own terminal links. Any other link opens nothing, and a line in the chat
says so. Documents, images and folders open as usual, and other text files open when
their app is an editor or a browser. The rest is selected in Finder instead of opened:
apps, shell scripts, AppleScript, installers, any file with the executable bit, and files
no such app is set to open. HTML, SVG and XML files do open, and the browser runs the
scripts in them. The GitHub mark is for github.com and the hosts `gh auth login` has
set up (`~/.config/gh/hosts.yml`, read at launch).
