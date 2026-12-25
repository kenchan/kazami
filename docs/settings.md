# Settings (`~/kazami/kazami.json`)

| Key | Default | Meaning |
|---|---|---|
| `name` | `"カザミ"` | Agent name |
| `userName` | – | How the agent addresses you |
| `terminalName` | `"kazami-agent"` | hc terminal name |
| `agentCommand` | `["claude"]` | Command started in the terminal, e.g. `["claude", "--model", "opus"]`. It is started with the `PATH` described in [How `claude` is found](setup.md#how-claude-is-found). A `--model` here also counts for the patrol children, unless `agents` names one. Kazami appends `--resume <id>` when resuming, or `--session-id <new id>` otherwise. |
| `agents` | see [Patrols](patrols.md#models-and-context) | Model and auto-compact window of each patrol child |
| `design` / `avatar` | `"orb"` / – | Character design, or an image path that replaces it |
| `heartbeat` | `intervalMinutes` 45, `userQuietMinutes` 10, quiet 22:00–08:00 | `enabled`, `intervalMinutes`, `userQuietMinutes`, `quietHours`, `events`, `eventCooldownMinutes`, `longTaskMinutes` (待ちの巡回), `improve.times` (効率化の巡回), `self` (自己改善: `enabled`, `schedule`, `latest`; `since` is written by the switch in Settings). Read by `bin/kazami-patrol` on every run, except `intervalMinutes`: which values work, and when a change counts, is in [Patrols](patrols.md#patrols-見回り). The default 45 runs every 15 minutes. |
| `voice` | ⌃⌥W, 90 s silence | `enabled`, `shortcut`, `silenceSeconds`, `locale`, `pause` |
| `voice.pause` | 1.0 / 4.0 / 2.0 s | When to send an utterance, judged from how the Japanese transcript ends: `closedSeconds` (a finished sentence or request), `openSeconds` (a connective such as けど・から, a comma or a filler), `unclearSeconds`; the word lists `closedEndings`, `openEndings`, `ambiguousEndings` (て・で, closed only when followed by 。), `fillers`, and the punctuation lists `closedPunctuation`, `openPunctuation`, `periods` |

Pressing the voice shortcut again (or clicking the character) sends what has been
heard so far right away and ends the session.

Restart Kazami after editing `kazami.json` by hand.
