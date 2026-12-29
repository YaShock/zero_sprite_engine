---
name: odin-format
description: Format Odin source the way the project's OLS setup (ols.json) does, with odinfmt. Use every time after creating or editing a .odin file in this repository, before type-checking, building, running or committing it.
---

# Formatting Odin files

The project's language server is configured by `ols.json` at the repo root. OLS formats
with `odinfmt`, which ships with it in the dev shell. `ols.json` sets no formatter options, and
the repo has no `odinfmt.json`, so the style is odinfmt's defaults: the same result as
"format document" in the editor.

## When

After every change to a `.odin` file (new files too): format it before `odin check`,
`odin build`, `odin run` or a commit, so that what is checked and committed is the
formatted code.

Format only the files you changed in this task. Don't reformat other files on the side: much of
the code base isn't in odinfmt's style yet, and unrelated reformatting buries the real change
in a diff.

## How

From the repo root, inside the dev shell, once per changed file:

```
nix develop -c odinfmt -w path/to/file.odin
```

Several files in one shell:

```
nix develop -c bash -c 'for f in src/engine/gfx.odin src/engine/vk_draw.odin; do odinfmt -w "$f" || echo "odinfmt failed: $f"; done'
```

- If an `odinfmt.json` is ever added at the repo root, pass it explicitly
  (`odinfmt -w -config:odinfmt.json file.odin`). odinfmt doesn't look for it in the working
  directory or next to the file, but OLS reads it from the workspace root.
- `odinfmt` without `-w` prints the formatted file to stdout. Use that to preview the changes
  (`odinfmt file.odin | diff file.odin -`).
- A file odinfmt can't parse is left as it is and reported. Fix the syntax error, then format
  again.
- Formatting is stable: running it twice changes nothing the second time.

## Afterwards

- Type-check or build as usual. Formatting never changes behavior, but it does move lines, so
  read any line numbers you quote again after formatting.
- If a file wasn't formatted before, the first formatting also rewraps lines you didn't touch.
  Say so in your summary to the user, so the size of the diff is expected.
