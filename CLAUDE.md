# Kazami

A macOS app in Swift. See README.md for what it does and how to build it.

## Writing

- Write commits, PRs, code comments and docs in English.
- Use plain words and short sentences. Say what happened, not how good it is.
- Avoid stock phrases ("comprehensive", "robust", "seamless", "leverage"), emoji, bold for emphasis, and headings or lists where a sentence will do.
- Write Kazami, not kazami, when prose names the app.
- UI text and the agent's templates stay in Japanese.

## Code

- Keep comments few. Do not write what reading the code already tells you.
- What goes in tests and `///` API docs, and why goes in the commit message. A `//` comment is only for why not the obvious alternative ("Why not ...: ...").
- Put tests in Tests/KazamiCoreTests. Keep logic in KazamiCore so it can be tested.

## Commits

- Subject: one imperative sentence in plain English that says what the change does, like "Keep earlier options answerable, and say which question an answer is for". No prefix, no period.
- Body: only when the subject is not enough. Say why, in a few short lines.

## Pull requests

- Do not push to main. Work on a branch and open a draft PR.
- When other agents work in this repository at the same time, use your own `git worktree`.
- Title: like a commit subject.
- Body: short. What changed, why, and how you checked it. Say what you did not check.
- Put long explanations and designs in docs/, not in the PR.
- Before a PR leaves draft or is merged, it needs two reviews, however small the change: one for correctness, design and missing tests, and one for security. Run each in its own agent, not the one that wrote the change. The maintainer's personal `fable-daybreak-review` skill does both; it is not in this repository.
- Run both once, at the same time, at the end: when the work is done and the tests and the build pass.
- Check each finding yourself. Fix the high and medium ones that are right, and check the fixes with tests. In the PR, list the ones you did not fix, low ones included, with the reason.
- Do not run the reviews again when you only fixed findings. If a fix changed the design, or the PR changed for another reason, run both again or ask the user.
- Say in the PR which commit the reviews covered, and what you fixed after it.
- If either review cannot run, do not take the PR out of draft or merge it. Ask the user.

## Checking

- `make test` must pass.
- For a change that touches the UI, run `make app` and say in the PR whether you tried it on screen.
