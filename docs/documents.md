# Documents and tasks

## Documents the agent writes

The agent puts documents for you in `~/kazami/shared/`, as an
[Open Knowledge Format](https://github.com/open-knowledge-format/open-knowledge-format)
v0.3 bundle. The section 「文書（shared/）」 of the home's `CLAUDE.md` has the rules.
Kazami adds the section and `shared/index.md` at launch to a home whose
`CLAUDE.md` does not mention `shared/`. If yours does, Kazami takes that as your
own rules and adds neither. Documents and an `index.md` that are already there
are not changed. Files the agent keeps for its own use go in `~/kazami/.kazami/<purpose>/`,
not in `shared/`. Kazami makes the index only when it adds the section, and also in a
folder that `shared` links to. To turn the rules off, keep the heading and write your own under it.

## The list of tasks

The agent keeps what you have to do, and what you are waiting for, in
`~/kazami/shared/tasks.md`, and answers "what is left today?" from it. The section
「用事の一覧（shared/tasks.md）」 of the home's `CLAUDE.md` has the rules. Kazami adds the
section and an empty list at launch, but not to a home that has a `shared/tasks.md`, whose
`CLAUDE.md` mentions `tasks.md`, or that has its own rules for `shared/`. The list has no
frontmatter, so apps that show Open Knowledge Format documents skip it. To turn the
rules off, keep the heading and write your own under it.
