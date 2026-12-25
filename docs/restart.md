# Restarting the agents on a new Claude Code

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
kind (an Opus conversation gets the current Opus). Options such as `--autocompact` and `--settings` stay too.

A working agent is given ten minutes to finish. One that waits for an answer, has background
work or has an unsent draft is left alone and listed in the report that kazami-agent gets at
the end (also in `~/kazami/.kazami/restart-report.txt`, the only place when kazami-agent
itself did not come back). The patrol children always have background work, so they are
restarted all the same and told to start it again. Name a terminal (`kazami-restart start
t12`) to restart it in spite of its background work, and even on the same version, as after
moving `claude` to another place. `kazami-restart list` shows what would happen and
stops nothing. For the few seconds an agent is down its terminal is a shell, and a
message sent to it then is lost to that shell.
