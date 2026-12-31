<div align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Kazami icon">
  <h1>Kazami</h1>
  <p>A resident Claude Code agent on your Mac, in chat bubbles and a small character on the desktop.</p>
</div>

Kazami is a macOS app for talking to one Claude Code agent that stays. The agent lives in its own
home directory, `~/kazami`, with its character, memory and journal in files you can edit, and runs inside an
hc (herdr-core) terminal. You talk to it in a chat. It hands work to other agents, looks around for you
between your messages, and says so when something waits for you.

<p align="center">
  <img src="docs/images/chat.png" width="49%" alt="The chat window. The agent handed the search for a venue to a child agent, whose report is a gray bubble. Under it the agent compares three venues in a table and asks which one to use, with a button for each answer and a field for another one.">
  <img src="docs/images/patrol.png" width="49%" alt="The chat window with a morning briefing, a talk about what is left to do today, and a suggestion from a patrol: a pull request has waited for half a day. A line says what the button would do, to review and merge it, with a warning that this cannot be undone.">
</p>

Left: a child agent looked for venues, and the agent asks which one to use. Right: the morning
briefing, what is left to do today, and a suggestion with the one thing 「やって」 ("Do it") would do.

Kazami's screens are in Japanese or English, as macOS is, or as set for Kazami in System Settings >
General > Language & Region. The agent still talks Japanese, as its `soul.md` and `CLAUDE.md` are, and so
do its suggestions. The docs name some buttons in Japanese. Voice input listens for Japanese unless
`voice.locale` says otherwise.

## What it does

- Chat bubbles with buttons. When the agent needs an answer it offers options to press, and a field for
  any other answer. What still waits is counted and listed at the top. [The chat](docs/chat.md)
- Child agents. The agent starts other Claude Code agents for longer work, each in its own terminal, and
  tells you what came out. You can open any of them and take over.
- Patrols (見回り) and routines. Two resident children look for what waits for you and for ways to make
  your work lighter, and run routines such as a morning briefing. They only suggest.
  [Patrols and routines](docs/patrols.md)
- Watches (見張り). Say 「Slack を見張って」, and a bubble tells you when a message there needs you. Mail,
  calendar and GitHub work too. None runs until you add it. [Using watches](docs/using-watches.md)
- A list of your tasks, and documents. The agent keeps what you have to do and what you wait for, and
  answers "what is left today?" from it. [Documents and tasks](docs/documents.md)
- Self-improvement (自己改善), off at first. Once a day on weekdays it looks back at where Kazami itself
  worked badly and proposes what to change. [Self-improvement](docs/self-improvement.md)
- Voice. Press ⌃⌥W and talk; each utterance is sent when you pause. [Settings](docs/settings.md)
- A small character on the desktop and in the menu bar, which shows whether the agent works, rests or waits for you.

## Requirements

- macOS 14 or later (voice input needs macOS 26 or later)
- hc from [herdr-core](https://github.com/herdrdev/herdr-core#install), in `~/.local/bin`,
  `/opt/homebrew/bin` or `/usr/local/bin`
- Optional: the [Herdr app](https://github.com/herdrdev/herdr-app#install) (`herdr-app`).
  With it, "Terminal" (「端末で開く」) shows the agent's own terminal in Herdr, and links to other agents'
  terminals open there; without it, Kazami opens an `hc attach` viewer in Terminal.app
- [Claude Code](https://code.claude.com/docs) (`claude`), signed in: run `claude` once in a
  terminal and see that it answers
- To build, the macOS 26 SDK or later: Xcode 26, or the Command Line Tools 26
  (`xcode-select --install`). The Command Line Tools also bring the `python3` the patrols need

## Install

```sh
git clone https://github.com/kenchan/kazami.git
cd kazami
make app    # build/Kazami.app
mkdir -p ~/Applications && cp -R build/Kazami.app ~/Applications/
open ~/Applications/Kazami.app
```

## First steps

1. macOS asks whether Kazami may send notifications. Allow them: suggestions are posted there too.
2. Kazami makes `~/kazami` and starts the agent there. Claude Code asks whether to trust the new folder:
   click "Answer in terminal" (「端末で答える」), move to "Yes, I trust this folder" and press Enter. Then close the Terminal window;
   in Herdr leave the tab open, since closing it ends the agent.
3. Say something in the chat. Set what the agent calls you in Settings ("What to call you", 「あなたの呼び名」).
4. Wait for the first briefing, a bubble that recommends routines to turn on. It comes within about 25
   minutes, outside the quiet hours (22:00–08:00). If it does not, an agent may be waiting for a
   permission: see `hc ls --table`, and answer with `hc attach <name>`.
5. Then say what to watch, such as 「GitHub を見張って」.

[First run](docs/setup.md) has each step in full, and what to do when `claude` is not found.

## More

- [First run and how Kazami starts the agent](docs/setup.md)
- [The chat](docs/chat.md): options and answers, tables, code blocks, links
- [Documents and tasks](docs/documents.md)
- [Patrols and routines](docs/patrols.md)
- [Using watches](docs/using-watches.md), and [how they are designed](docs/watches.md)
- [Self-improvement](docs/self-improvement.md)
- [Settings](docs/settings.md)
- [Restarting the agents on a new Claude Code](docs/restart.md)
- [Development](docs/development.md): tests, `scripts/install-app`, logs

## Third-party

The GitHub mark drawn before GitHub links is the `mark-github` icon from
[Octicons](https://github.com/primer/octicons), © GitHub, Inc., MIT License.

## License

MIT. See [LICENSE](LICENSE).
