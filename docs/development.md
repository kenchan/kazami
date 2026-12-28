# Development

## Build and test

`make app` builds `build/Kazami.app`. `make test` runs the unit tests. With only the Command Line Tools, `make` builds with their
macOS 26 SDK even when they have a newer one, since the macOS 27 SDK needs a part of Xcode.
Set `SDKROOT` to choose another.

The source of `bin/kazami-watch` is `Sources/KazamiCore/Python/kazami-watch.py`. The build puts it into the program, and Kazami
fills in `__KINDS__`, `__LOG__` and `__UNSET__` when it writes the script to a home, so the file does not run as it is.
It fills them in wherever they stand, so do not name them in a comment. Keep `#!` on the first line.
The other scripts are still strings in Swift.

`make test` also runs `Tests/python/kazami_watch.py`, which calls the functions of `bin/kazami-watch` in one Python process.
To run only that, give it a folder that has the scripts. It works on a copy of them:

```sh
/usr/bin/python3 Tests/python/kazami_watch.py ~/kazami/bin
```

The scripts in a home are those of the installed Kazami. For the ones in your checkout, use `swift test --filter WatchFunctionTests`
with the flags of `make test`.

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

Before it merges the first one, and in a dry run, it tries all the merges in the order given,
without changing a branch or a file. If one does not fit, it merges none and says which pull
request conflicts, in which files, and after which others. It also stops when a pull request
has more than one merge base with `main`, for example when its branch took in both a later
`main` and another branch that is not in that `main`: GitHub may refuse such a merge even
when git does it cleanly. In both cases install the ones before it, merge `main` into its
branch, push, and give the new head.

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

## Logs

```sh
log stream --level info --predicate 'subsystem == "com.github.kenchan.kazami"'
```
