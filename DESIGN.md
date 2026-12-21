# Design

iris-legacy is the skill pack for legacy InterSystems IRIS code: routines, globals and the class
layers built on them. It runs on the [iris-dev](https://github.com/intersystems-ib/iris-dev)
runtime, which owns the IRIS MCP server, the edit loop (upload, compile, source-control
handling), the bootstrap and the connection; this pack adds what is specific to routine-and-global
code: the idioms, static checks after every edit, a global map, characterization tests, and a
loop that reports tool defects upstream. It packages what a demo on a synthetic legacy
application (OMS, an order-management system in 1998-style ObjectScript) proved.

## 1. Shape: a skill pack on a shared runtime

```
iris-legacy-kit/
  .claude-plugin/marketplace.json        the old iris-legacy-kit marketplace, frozen at v0.9.0
  plugins/iris-legacy/
    .claude-plugin/plugin.json           name, version, dependencies: ["iris-dev"]
    hooks/hooks.json                     SessionStart: install the tools, unfiled findings
                                         PostToolUse on edits: lint
    skills/
      init/                              /iris-legacy:init, the legacy layer of a project
      legacy-routines-globals/           the idioms: naked references, $ORDER/$DATA, LOCK, ...
      map-globals/                       global map + live sampling -> a project globals skill
      characterize/                      characterization tests before a change (Template.cls)
      lint/                              the static checks on demand
      report-upstream/                   the auto-improve loop (section 5)
      setup/                             install or check the pinned tools
    scripts/                             setup, init, lint, report, globalmap
    lint/ast-grep/                       legacy-smell rules and their tests
    tools/globalmap/                     globalmap.py (tree-sitter), hash-locked dependencies
    templates/                           the legacy CLAUDE.md block, .gitignore lines
    versions.json                        ascot (+ declarations), ast-grep, grammar, jq, uv
  tools/release-watch.sh                 pinned vs latest; pin-bump branches and PRs
  tests/                                 offline test suites and their fixtures
```

It is published in the `intersystems-ib` marketplace (iris-dev's repository), next to iris-dev and
iris-interop-skills. Installing it installs iris-dev too: `dependencies` resolves within the
marketplace. The repository's own marketplace serves 0.9.0, the last release that carried the
runtime, so a 0.x project keeps working until it is migrated (`/iris-dev:bootstrap` does that).

**Why the runtime left.** Up to 0.9, the pack carried the MCP server and the edit loop, so a
project with productions as well had to install the legacy pack for its runtime or run a second
IRIS server. One runtime serves every pack; this pack keeps only what routines and globals need.

**Platforms** are iris-dev's (macOS, Linux, native Windows x86_64, with the hooks in Git Bash).
`common.sh` converts Windows paths, runs `jq -b`, and turns paths back with `npath` where a native
program reads them from a file (the ast-grep config). The pack pins its own jq and uv, like
iris-dev, so neither plugin depends on the other's tools; uv runs the global map on a Python 3.10
to 3.14 (`tree-sitter` 0.26.0 has no wheels for 3.15).

## 2. Configuration

| File | Owner | What this pack reads |
| --- | --- | --- |
| `.claude/iris-dev.json` | iris-dev | `sourceDirs`: what the lint hook and the global map check |
| `.claude/iris-legacy.json` | this pack | `errors` (trap and log), `lint` (switches, codes, declarations), `report` (deny terms, daily limit) |
| `.iris-agentic-dev.toml` | iris-interop-dev | the namespace, for the CLAUDE.md block |

The hooks act only where both JSON files exist: a project iris-dev has set up and this pack has
initialised. An iris-legacy 0.x project (only `.claude/iris-legacy.json`, with the runtime keys in
it) is left alone until `/iris-dev:bootstrap` migrates it.

## 3. Init (`/iris-legacy:init`)

After `/iris-dev:bootstrap` with the legacy pack:

1. **Detect:** routines and classes, files to convert, `%UnitTest.TestCase` classes, the most used
   error trap and whether it logs through `%ETN`, whether labels assume `U="^"`, and iris-dev's
   runtime config.
2. **Convert** headerless routines and Studio XML routines in place; list XML classes and `%RO`
   files, which need IRIS to become UDL.
3. **Write** `.claude/iris-legacy.json` (merged: lint and report settings kept, the old runtime keys
   dropped), the `iris-legacy` block of `CLAUDE.md` after iris-dev's, and `.gitignore` lines;
   notes when iris-dev's config lacks the legacy pack or has upload-on-save off.
4. **Baseline:** counts of ascot findings, smells and global references for the code as it is.
5. Commit nothing.

## 4. Static checks

**ascot** checks the whole of the source dirs after every edit, so a caller broken in another
file shows up. It resolves IRIS's own classes, routines and include files from pre-built
declarations (IRIS Community, `%SYS`) that the kit pins with ascot: they come from ascot's npm
package of the same version, which never changes once published, checked against npm's sha512.
ascot is always given them with `--iris FILE`, so it never downloads anything at edit time.
Projects whose code uses classes `%SYS` lacks (`Ens.*`, `HS.*`) can put a declarations file of
their own first (`lint.ascotIris`, made with `ascot declare`).

Only the codes that were accurate on legacy code and silent on the unchanged OMS tree are
reported (ascot's own `-d` filter): syntax errors, missing labels, routines, classes, members, macros and
include files, unknown functions and special variables, too many arguments, `GOTO` out of a
procedure block, undefined values. A call to a `%` routine is not reported: site routines such as
`^%ZSTART` live on the instance, not in the declarations. `lint.sh --sarif` writes the same
diagnostics as SARIF 2.1.0 for code scanning.

**Legacy smells** (ast-grep rules on the tree-sitter-objectscript grammar) are legal code that is
risky to change. The hook reports only the ones an edit **adds** to a routine, compared with its
committed version; `/iris-legacy:lint` lists them all before a refactor.

**Macro arguments.** Since tree-sitter-objectscript 2.0, the grammar keeps a macro's arguments as
text (`$$$AssertEquals(x, ^G(1))`): a macro substitutes text, so its arguments need not be
expressions, and 1.x could not parse those that are not. The global map parses that text itself
as an argument list, so a global in a macro argument is mapped as before; an argument that is not
an expression on its own is skipped. The smell rules run on the grammar's tree and do not see
inside macro arguments.

## 5. Auto-improve: findings filed upstream

**Capture.** When Claude meets a tool defect (a false positive, a tool that returns wrong data, a
hook that misbehaves), the `report-upstream` skill appends a finding to a local ledger
(`.claude/kit-findings.jsonl`, gitignored): tool, version, symptom, the evidence.

**Process** (on `/iris-legacy:report-upstream`, or at the end of a session):

1. **Route** by tool: iris-interop-dev -> `intersystems-ib/iris-interop-dev`; the iris-dev
   runtime -> `intersystems-ib/iris-dev`; ascot ->
   `intersystems-community/ascot`; grammar -> `intersystems/tree-sitter-objectscript`; the kit
   itself -> this repo; Claude Code -> `/feedback`.
2. **Repro:** a minimal synthetic file, never project code.
3. **Dedupe:** search open and closed issues and PRs. A score of 0.55 or more is a duplicate; 0.40
   to 0.55 is held until Claude reads the match (`report.sh mark ID duplicate URL`, or
   `file ID --new`); a failed search blocks filing; a title the sanitizer blocks is never sent
   to GitHub search.
4. **Sanitize:** block the post if the body contains anything from the project: names of
   routines, classes and globals found in the source dirs, deny terms, host names, addresses,
   user paths.
5. **File** with `gh issue create`, record the URL in the ledger, at most a few per day, each
   marked "Reported with iris-legacy-kit".

**Whose account posts:** at a customer site, `gh` is logged in as the customer's developer, so the
kit files there only to this repo, sanitized and deduplicated, with the tool named in the title;
the kit owner takes what is confirmed upstream (`IRIS_LEGACY_REPORT_TO=upstream`).

**Release watch:** a weekly job compares every pin with the tool's latest release, installs the
new pin on the runner, runs the offline tests and opens a pin-bump PR with the results. It reads
only the checksums the releases publish (GitHub asset digests, PyPI file digests, npm integrity)
and never guesses one.

## 6. Tests

All offline: the tools are downloaded once into `.test-data/` and kept, a curl stand-in blocks
network fetches, and a gh stand-in answers searches from captured issues. The suites cover the
install and its checksums, the dependency on iris-dev (a throwaway marketplace with a stand-in
iris-dev), the scripted agent mistakes the lint hook must catch on the OMS fixture (and silence
on the unchanged tree), the hook's gate, the smell rules, init, the global map's golden output,
the findings loop and its sanitizer, and the release watch. The characterize template runs in
IRIS only when `IRIS_LEGACY_TEST_CONTAINER` names a container. CI runs them on Linux, macOS and
Windows (Git Bash).

## 7. Known limits

- The pack needs iris-dev from the same marketplace; from another one, `dependencies` resolves
  only with `allowCrossMarketplaceDependenciesOn`.
- Skills run the pack's scripts by their installed path (`${CLAUDE_PLUGIN_ROOT}/scripts/...`),
  which a project allow list cannot name in advance, so those commands ask for permission.
- The report loop reads the version of iris-dev's iris-interop-dev from iris-dev's data directory
  beside this plugin's (`<plugin>-<marketplace>`), a layout Claude Code documents but does not
  promise to other plugins; a version it cannot read is reported as unknown.
- The smell rules do not see inside a macro's arguments (grammar 2.0 keeps them as text): a naked
  reference or a `$ZU` call there is not reported. ascot, which has its own parser, still checks
  them; the global map parses them itself.
- `detect` proposes every top-level folder that holds ObjectScript with headers; iris-dev's
  bootstrap decides the source dirs.
- Caché 2018.1: ascot's IRIS declarations come from IRIS `%SYS`; how they fit Caché's `%` classes
  has not been checked.
- uv publishes often, so the release watch proposes uv pin bumps often.
- Endpoint protection on a managed machine can stop the first install, which downloads binaries
  and runs them. `/iris-legacy:setup` resumes a stopped install: it keeps each download whose
  checksum matches.
