---
name: init
description: Add the legacy pack's layer to a project that iris-dev has connected to IRIS - convert routines without headers and Studio or %RO exports, record the error trap and its log, write the legacy block of CLAUDE.md, and record a baseline of the static findings (ascot, legacy smells, global references). Use after /iris-dev:bootstrap with the legacy pack, when the iris-dev bootstrap hands over to it, when asked to set up a project for legacy routines and globals, or when the lint scripts say the project has no .claude/iris-legacy.json.
---

# Init the legacy pack in a project

The legacy pack runs on iris-dev: the connection, the source dirs, source control, the edit loop
and the MCP server are iris-dev's, set up by `/iris-dev:bootstrap`. This skill adds what is
specific to routines and globals. **It commits nothing**: the user reviews the result with
`git diff`.

```bash
S="${CLAUDE_PLUGIN_ROOT}/scripts/init.sh"
```

## 1. Look

Run `"$S" detect` and read the JSON:

- `runtime` is `null`: iris-dev has not set the project up. Stop and run `/iris-dev:bootstrap`
  first, choosing the legacy pack; it hands back to this skill. If `convert` (below) is not empty,
  run step 2 first: iris-dev finds the source dirs from files with headers.
- `runtime.packs` lacks `legacy`: say so; `/iris-dev:bootstrap` again with the legacy pack gives the
  MCP server the routine and global tools and turns upload-on-save on.
- `errors.trap`, `errors.etn`: the error trap the code uses most, and whether it logs through
  `%ETN` (then the log is `^ERRORS`). Confirm both with the user; they can name others.
- `uCaret`: labels use `U` as the `$PIECE` delimiter, so they expect `U="^"`.
- `tests.classes`: existing `%UnitTest.TestCase` classes.

## 2. Convert what the edit loop cannot take

iris-dev's hooks take `.mac`, `.int`, `.inc` and `.cls` files that start with a `ROUTINE NAME`
or `Class` line. If `convert` in the detect output is not empty, run `"$S" convert` (it only
lists), show the list, and run `"$S" convert --apply` when the user agrees:

- routine files without a header (`.rtn`, `.m`, headerless `.mac`) get `ROUTINE <file name>`
  and become `.mac`. Check one or two: the routine name must match what callers use
  (`DO ^NAME`); rename the file if it does not.
- routines in Studio XML exports are extracted next to the export.
- **Classes in XML exports and `%RO` files need IRIS.** Load the file and export UDL: copy it to
  a path the server can read (into the container for the Docker stack), then with
  `iris_execute`: `do $system.OBJ.Load("/path/file.xml","-d")` and, for each document,
  `do $system.OBJ.ExportUDL("Pkg.Class.cls","/path/out/Pkg/Class.cls")`. Copy the UDL files
  into a source directory, and tell the user which files came from where.

If converted files land in a folder that is not one of iris-dev's `sourceDirs`, run
`/iris-dev:bootstrap` again with that folder (`--source-dir`).

## 3. Write

```bash
"$S" write [--error-trap 'ERR^APPUTL'] [--error-log '^ERRORS']
```

It writes `.claude/iris-legacy.json` (the error trap and log; lint and report settings already
there are kept), the `iris-legacy` block of `CLAUDE.md` (after iris-dev's block; replaced when
this runs again) and `.gitignore` lines for the findings ledger. Read its `Note:` lines to the
user.

## 4. Record the baseline

`"$S" baseline` writes `.claude/iris-legacy-baseline.json`: ascot findings by code, legacy smells
by rule, and global references by global, for the code as it is. The lint hook reports only
what an edit adds; this file says what was there before, for planning (for example: every
`goto-label-offset` is a hazard to pin with a characterization test before a refactor). If the
tools are not installed yet, `/iris-legacy:setup` first.

## 5. Hand over

Run `git status` and `git diff --stat`, and tell the user what was written, that nothing is
committed, and that project notes go outside the `iris-legacy:begin`/`end` block of `CLAUDE.md`.
Suggest the next steps: `iris-legacy:map-globals` for a project globals skill, and
`iris-legacy:characterize` before the first change to a routine's behaviour.
