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

## Formatting goes with the change

Format every `.odin` file the change touches (the `odin-format` skill) and commit the formatting
together with the change, in one commit, even when a file wasn't formatted before and the first
formatting rewraps lines the change didn't touch. Don't split reformatting into a commit of its
own. When the formatting makes the diff much larger than the change, say so in the commit body
and in the changelog entry (which file was formatted for the first time), so the size is
expected.
