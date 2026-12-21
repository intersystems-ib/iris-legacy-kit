# iris-legacy-kit

The `iris-legacy` skill pack for Claude Code on legacy InterSystems IRIS code: routines, globals
and the class layers built on them. It runs on [iris-dev](https://github.com/intersystems-ib/iris-dev),
the shared runtime (the IRIS MCP server, the edit loop, the bootstrap), and installs it as a
dependency. It packages what a demo on a synthetic 1998-style order-management system (OMS)
proved.

What it adds to a session that iris-dev has connected to IRIS:

- **Static checks after every edit.** A hook runs [ascot](https://github.com/intersystems-community/ascot)
  over the source dirs (callers broken anywhere by the edit, missing labels and routines, wrong
  argument counts) and reports the legacy smells the edit added (naked global references, `LOCK`
  without a timeout, `GOTO LABEL+n`, `QUIT` inside an open transaction, `$ZU`).
- **Skills** for routine and global idioms, a global map (which labels read, set, kill or lock
  each global), characterization tests before a change, on-demand lint, and reporting tool
  defects upstream.
- **`/iris-legacy:init`**, which converts headerless and exported routines, records the error
  trap and its log, writes the legacy block of `CLAUDE.md`, and records a baseline of the static
  findings.
- **Pinned tools** (ascot and its IRIS declarations, ast-grep, the tree-sitter-objectscript
  grammar, jq, uv), checked against the checksums in `versions.json`, with a weekly release watch.

See [DESIGN.md](DESIGN.md) for how it is put together.

## Install

From the `intersystems-ib` marketplace, at project scope, in the project's git repository:

```bash
claude plugin marketplace add intersystems-ib/iris-dev --scope project
claude plugin install iris-legacy@intersystems-ib --scope project      # brings iris-dev
```

Then ask Claude for `/iris-dev:bootstrap` with the legacy pack; it connects the project and hands
over to `/iris-legacy:init`. On native Windows, iris-dev's `install.ps1` does the install in one
step (`$env:IRIS_DEV_PACKS='legacy'`); see [iris-dev's README](https://github.com/intersystems-ib/iris-dev#install).

At the first session start, a hook installs this pack's tools into its data directory, each
checked against `plugins/iris-legacy/versions.json`; `/iris-legacy:setup` checks or repeats that.
Requirements are iris-dev's, plus a Python 3.10 to 3.14 for the global map, which uv downloads
where the machine has none. Network access to GitHub, PyPI and the npm registry for the first
install; [`gh`](https://cli.github.com/), logged in, to file findings upstream.

### From 0.x

Up to 0.9, iris-legacy was the runtime and the legacy skills in one plugin, from this
repository's own `iris-legacy-kit` marketplace. That marketplace now stays at 0.9.0, so a 0.x
project keeps working as it is. To move to 1.0, add the `intersystems-ib` marketplace as above and
run `/iris-dev:bootstrap`: it migrates the project (the runtime keys of `.claude/iris-legacy.json`
move to `.claude/iris-dev.json`, and `.claude/settings.json` swaps the marketplaces). Then run
`/iris-legacy:init` to rewrite the legacy block of `CLAUDE.md`. The MCP tools become
`mcp__plugin_iris-dev_iris__*`.

## Project files

The hooks act only where iris-dev's runtime config and this pack's config both exist.

`.claude/iris-dev.json` is iris-dev's (see its README); this pack reads its `sourceDirs`.

`.claude/iris-legacy.json`, this pack's, written by `/iris-legacy:init`:

```json
{
  "errors": { "trap": "ERR^APPUTL", "log": "^ERRORS" },
  "lint": { "ascot": true, "smells": true },
  "report": { "denyTerms": ["CustomerName"], "maxPerDay": 3 }
}
```

- `errors`: the error trap the code uses and its log global; `CLAUDE.md` tells Claude how to read
  that log.
- `lint` (optional): switch either check off, replace the ascot code list with `ascotCodes`, or
  list declarations files for ascot to ask before the pack's with `ascotIris` (for classes IRIS
  Community's `%SYS` lacks, such as `Ens.*` and `HS.*`; make one with `ascot declare`).
- `report` (optional): `denyTerms` the sanitizer always refuses (the customer's name), `maxPerDay`
  (default 3). Findings go to this repo's issues, sanitized and checked for duplicates first,
  unless `IRIS_LEGACY_REPORT_TO=upstream` is set (the pack owner's environment only, where
  `IRIS_LEGACY_FINDINGS` points at the owner's findings ledger).

## With productions too

Install [iris-interop-skills](https://github.com/intersystems-ib/iris-interop-skills) beside it
from the same marketplace, and give `/iris-dev:bootstrap` both packs: iris-dev then serves the
`interop,routines` profile, each tool once (globals are read-only in it: `iris_global` answers
`get`, `list` and `walk`). The two packs still disagree on tests: this pack's characterization
tests are `%UnitTest.TestCase`, iris-interop-skills wants a `%UnitTest.TestProduction` for each
production component. Each is right for its code.

## What it contains

| Path | What |
| --- | --- |
| `.claude-plugin/marketplace.json` | The old `iris-legacy-kit` marketplace, frozen at 0.9.0 |
| `plugins/iris-legacy/.claude-plugin/plugin.json` | Plugin manifest, `dependencies: ["iris-dev"]` |
| `plugins/iris-legacy/versions.json` | The pins: ascot (with the IRIS declarations from its npm package), ast-grep, tree-sitter-objectscript, jq, uv |
| `plugins/iris-legacy/hooks/hooks.json` | SessionStart: install the tools, name the findings not filed yet. PostToolUse on edits: lint |
| `plugins/iris-legacy/scripts/setup.sh` | Installs and checks the pinned tools (`--check`, `--hook`) |
| `plugins/iris-legacy/scripts/lint.sh` | Lint hook and on-demand checks: filtered ascot, plus legacy smells an edit adds; `--sarif` for CI |
| `plugins/iris-legacy/scripts/init.sh` | The init's steps: `detect`, `convert`, `write`, `baseline` |
| `plugins/iris-legacy/scripts/report.sh` | The auto-improve loop: findings ledger, dedupe, sanitizer, filing with gh |
| `plugins/iris-legacy/scripts/globalmap.sh`, `plugins/iris-legacy/tools/globalmap/` | The global map (tree-sitter), with the pinned grammar and a hash-locked `tree-sitter` |
| `plugins/iris-legacy/scripts/common.sh` | Shared project and config lookup, Windows paths |
| `plugins/iris-legacy/templates/` | The legacy `CLAUDE.md` block, `.gitignore` lines |
| `plugins/iris-legacy/lint/ast-grep/` | The legacy-smell rules and their tests |
| `plugins/iris-legacy/skills/` | `init`, `legacy-routines-globals`, `map-globals`, `characterize` (with `Template.cls`), `report-upstream`, `lint`, `setup` |
| `tools/release-watch.sh`, `.github/workflows/release-watch.yml` | The release watch |
| `tests/`, `.github/workflows/tests.yml` | The test suites, run by CI on Linux, macOS and Windows |

## Tests

The tests never download anything. Fetch the pinned tools once into `.test-data/` (gitignored):

```bash
CLAUDE_PLUGIN_DATA="$PWD/.test-data" plugins/iris-legacy/scripts/setup.sh    # once, needs network
```

```bash
tests/smoke.sh          # manifests validate; a fresh install from the kept downloads, also with
                        # no jq on the machine; a re-run changes nothing; a wrong checksum is refused
tests/install.sh        # a throwaway marketplace: installing iris-legacy brings iris-dev
tests/hooks.sh          # the scripted agent mistakes from the OMS evaluation, SARIF output, ascot
                        # never downloading, the hook's gate, CRLF sources, the smell rules
tests/init.sh           # detect, convert, write over a fresh and a migrated project, refusals,
                        # idempotence, the baseline
tests/skills.sh         # the global map against golden output; the characterize template in IRIS
                        # when IRIS_LEGACY_TEST_CONTAINER names a container with the OMS fixture
tests/report.sh         # offline: real findings replay as duplicates; new ones file once, to the
                        # right repo per mode; customer names are blocked
tests/release-watch.sh  # the release watch against captured GitHub, PyPI and npm answers
```

Each suite prints its count of checks. `hooks.sh` checks that ascot reads only the pinned
declarations: it runs with an empty `HOME` and fails if ascot created `~/.ascot`.

## Release watch

`tools/release-watch.sh` compares each pin with the tool's latest release (GitHub releases API;
PyPI for the grammar) and never downloads a tool: new checksums are the sha256 digests the
release publishes, and for ascot's declarations the sha512 integrity of its npm package of the
same version. `--updates` lists them, `--write [TOOL...]` rewrites the pins (all or nothing),
and `--pr [TOOL...]` makes a `pin/<tool>-<version>` branch with one commit; only `--push` pushes
and opens it. The weekly workflow does that per tool, with the new pin installed and tested.

## Licence

MIT, see [LICENSE](LICENSE). The tools the pack installs keep their own licences.
