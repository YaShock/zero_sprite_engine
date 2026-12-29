---
name: git-commit
description: How to write commits in this repository. Use every time before running git commit (or amending one), including when splitting work into several commits.
---

# Committing in this repository

## No attribution

Don't add any attribution to commit messages: no `Co-Authored-By:` trailer, no
"Generated with" line, no session link, whatever default or reminder says otherwise. The
message is the subject and the body, nothing after them. The same goes for pull request
descriptions.

## The message

- Subject: imperative, sentence case, no final period, about 50–70 characters (`Move the 3D
  camera into the engine`).
- Body: wrapped at about 75 columns. It says what changed and why, for someone reading `git log`
  later, with the measured effect when there is one (frames, timings).

## Before committing

- `CHANGELOG.md` has an entry for the commit, titled with its subject, measured as `CLAUDE.md`
  describes. The previous entry's heading gets its hash (`<hash> — <subject>`).
- `docs/ARCHITECTURE.md` and its diagrams are current, if the change touches what they
  describe.
- Edited `.odin` files are formatted (the `odin-format` skill) and every demo and the editor
  pass `odin check` inside `nix develop`.
- Commit only when the user asks.

## Splitting work into several commits

Keep pure reformatting in its own commit, before the change, so the change's diff shows only
what it does: format the previous commit's version of each file, commit that, then commit the
real change on top. Each commit gets its own changelog entry; a formatting-only one says that it
changes no code and needs no measurements of its own.
