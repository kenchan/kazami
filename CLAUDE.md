# Kazami

A macOS app in Swift. See README.md for what it does and how to install it, and docs/ for the details.

## Writing

- Write commits, PRs, code comments and docs in English.
- Use plain words and short sentences. Say what happened, not how good it is.
- Avoid stock phrases ("comprehensive", "robust", "seamless", "leverage"), emoji, bold for emphasis, and headings or lists where a sentence will do.
- Write Kazami, not kazami, when prose names the app.
- UI text is English in the code, with its Japanese in `Support/ja.lproj`. The agent's templates, and all else the agents read, stay in Japanese.
- Keep README.md short, about 100 lines. Describe a new feature in the docs/ file for its topic, and give it at most a line in the README.

## Code

- Keep comments few. Do not write what reading the code already tells you.
- What goes in tests and `///` API docs, and why goes in the commit message. A `//` comment is only for why not the obvious alternative ("Why not ...: ...").
- Put tests in Tests/KazamiCoreTests. Keep logic in KazamiCore so it can be tested.
- Test the small decisions of `bin/kazami-watch` as functions, in Tests/python/kazami_watch.py. Start the command in a Swift test only for what needs it: arguments, exit status, files, and what it tells hc.

## Commits

- Subject: one imperative sentence in plain English that says what the change does, like "Keep earlier options answerable, and say which question an answer is for". No prefix, no period.
- Body: only when the subject is not enough. Say why, in a few short lines.

## Pull requests

- Do not push to main. Work on a branch and open a draft PR.
- When other agents work in this repository at the same time, use your own `git worktree`.
- Title: like a commit subject.
- Body: short. What changed, why, and how you checked it. Say what you did not check.
- Put long explanations and designs in docs/, not in the PR.
- Before a PR leaves draft or is merged, it needs one review for correctness, design and missing tests, however small the change. Run it in its own agent, not the one that wrote the change.
- Run it once, when the work is done and the tests and the build pass. Change nothing until it is back.
- Check each finding yourself, and keep the rating the review gave it. Fix the high and medium ones that are right. Add a test for each fix that can have one, and say in the PR how you checked the others. List the findings you did not fix, low ones included, with the reason.
- Do not run the review again after you only fixed findings, or took in main without conflicts. If a fix changed the design, run it again or ask the user. After any other change, run it again.
- Say in the PR which commit the review covered, and list each commit after it with what it fixed.
- If the review cannot run, do not take the PR out of draft or merge it. Ask the user.

## Security review

- Security is reviewed after the merge: once a day, one review of all that came into main since the last one.
- Fix what it finds in a new PR, not in the one that was merged.
- This repository is public. Do not write the details of a hole that is not fixed yet in a PR, an issue or a commit. Tell the user directly.
- Never write out a secret a review found, only its kind and place.

## Checking

- `make test` must pass.
- For a change that touches the UI, run `make app` and say in the PR whether you tried it on screen.
