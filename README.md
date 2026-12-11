# iris-legacy-kit

A Claude Code plugin, and its marketplace, for legacy InterSystems IRIS code: routines, globals
and the class layers built on them. It packages what a demo on a synthetic 1998-style
order-management system (OMS) proved: pinned tools, legacy-routine skills, a compile-and-lint edit
loop, and a way to report tool defects upstream.

What it gives a Claude Code session in an IRIS code repository:

- **An edit loop.** Every edit of a `.mac`, `.int`, `.inc` or `.cls` file in the source dirs is
  uploaded and compiled in a development namespace, and compile errors come straight back to
  Claude. A second hook runs [ascot](https://github.com/intersystems-community/ascot) over the
  source dirs (callers broken anywhere by the edit, missing labels and routines, wrong argument
  counts) and reports the legacy smells the edit added (naked global references, `LOCK` without
  a timeout, `GOTO LABEL+n`, `QUIT` inside an open transaction, `$ZU`).
- **An MCP server**, [iris-interop-dev](https://github.com/intersystems-ib/iris-interop-dev) with
  its `routines` profile unless the project picks another: run ObjectScript, read documents and
  globals, run unit tests. One IRIS server per project: see [below](#one-iris-server-per-project).
- **Skills** for routine and global idioms, a bootstrap that sets a repository up, a global map
  (which labels read, set, kill or lock each global), characterization tests before a change,
  on-demand lint, and reporting tool defects upstream.
- **Pinned tools**, installed into the plugin's data directory on the first session and checked
  against the checksums in `versions.json`, with a weekly release watch that proposes pin bumps.

See [DESIGN.md](DESIGN.md) for how it is put together.

## Install

```bash
claude plugin marketplace add intersystems-ib/iris-legacy-kit --scope project
claude plugin install iris-legacy@iris-legacy-kit --scope project
```

`--scope project` records both in the project's `.claude/settings.json`, so teammates who open
the repo get the same plugin. At the first session start, a hook installs the pinned tools into
the plugin's data directory (`~/.claude/plugins/data/<plugin id>/`), each checked against the
sha256 in `plugins/iris-legacy/versions.json`. `/iris-legacy:setup` checks or repeats that.
If endpoint protection stops the first install, run `/iris-legacy:setup`: it keeps each download
whose checksum matches and installs the rest. In that first session the kit's MCP server started
before its tools were there: the session-start line says so, and reconnecting `iris` in `/mcp` (or
a new session) starts it. Each [release](https://github.com/intersystems-ib/iris-legacy-kit/releases) lists its changes
and the tool versions it pins.

On native Windows, one command does all of it, in PowerShell, in the project's folder, with no
admin rights:

```powershell
powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/intersystems-ib/iris-legacy-kit/main/install.ps1 | iex"
```

[`install.ps1`](install.ps1) installs Git for Windows for the current user when there is none
(its installer checked against the sha256 GitHub publishes) and points `CLAUDE_CODE_GIT_BASH_PATH`
at its Git Bash; installs Claude Code when the `claude` command is missing; in a git repository,
adds the marketplace and the plugin at project scope as above and installs the kit's tools right
away, so that the first session starts ready. It keeps what is done: after a failure, run it
again. Then open a new terminal, which reads the `PATH` and that variable again.

Platforms: macOS (arm64, x86_64), Linux (x86_64, arm64) and Windows (x86_64), the five that
`versions.json` pins. On Windows, [Git for Windows](https://git-scm.com/downloads/win) is
required (`install.ps1` installs it): Claude Code runs the kit's hooks in its Git Bash, and
without it in PowerShell, where they fail. If Claude Code does not find Git Bash, set
`CLAUDE_CODE_GIT_BASH_PATH` (`install.ps1` does). Claude Code in WSL is Linux to the kit.

Requirements: `bash`, `git`, `curl`, `unzip` (on Windows, Git for Windows brings the first three
and Windows' own `tar.exe` stands in for `unzip`); Docker for a project whose IRIS runs in Docker;
[`gh`](https://cli.github.com/), logged in, to file findings upstream. The kit brings its own
`jq` and [`uv`](https://docs.astral.sh/uv/), pinned like its other tools; for its scripts, a `jq`
or `uv` already on the `PATH` comes first. uv starts the MCP server and runs the global map, on a
Python 3.10 to 3.14 from the machine, or one it downloads once where there is none (the global
map's `tree-sitter` has no wheels for 3.15 yet). Network access to GitHub, PyPI and the npm
registry for the first install. The bootstrap refuses a folder that is not a git repository.

Then, in the project, ask Claude to bootstrap it (`/iris-legacy:bootstrap`): it finds the code,
converts headerless or exported routines, asks whether IRIS runs in Docker (it generates the
stack) or on an existing development instance, writes the files below plus `CLAUDE.md` and the
project settings, proves the compile-on-edit loop and records a baseline. It commits nothing.

IRIS licence units: the kit's tools and scripts end every web session they open (`IRISLogout=end`,
and `CacheLogout=end`, which is what Caché reads), so on a key that counts users, edits do not use up
units. Each MCP server holds one session, so up to 25 servers or subagents of one user share one
unit; measured on Caché 2018.1.13. The generated Docker stack also ends idle `/api/atelier`
sessions after 60 s instead of IRIS's 3600 s. See [DESIGN.md](DESIGN.md#2-what-goes-where).

Caché 2018.1 and IRIS 2018.1 work over HTTP, as a development instance: iris-interop-dev's
functional suite passes 70 of 72 cases on both (the other two are a version refusal and a
source-control menu). Configure them without `container`: the docker transport runs
`iris session`, and their terminals usually ask for a user name.

## Project files

The hooks and the MCP server act only in a project that has both of these (the bootstrap writes
them):

`.iris-agentic-dev.toml`, the IRIS the MCP server and the compile hook use:

```toml
host = "localhost"
web_port = 46080          # the Web Gateway's port: Atelier REST, not the superserver
namespace = "APP"         # a development namespace, never production
username = "_SYSTEM"
password = "SYS"          # Docker dev stack only. For an existing instance the bootstrap writes no
                          # credentials: each developer sets IRIS_USERNAME and IRIS_PASSWORD in
                          # .claude/settings.local.json (gitignored)
container = "app-iris"    # Docker dev stack only: the IRIS container, for the tools that run
                          # through docker exec
```

`.claude/iris-legacy.json`, the kit config:

```json
{
  "sourceDirs": ["src"],
  "environment": "docker",
  "tests": { "package": "App.Test" },
  "errors": { "trap": "ERR^APPUTL", "log": "^ERRORS" },
  "container": "app-iris",
  "publish": [{ "dir": "ui", "command": "scripts/ui.sh" }],
  "lint": { "ascot": true, "smells": true },
  "toolset": "routines",
  "sourceControl": "client"
}
```

- `sourceDirs`: ObjectScript under these is uploaded, compiled and linted after each edit.
  Anything elsewhere is never sent to IRIS.
- `environment`, `tests`, `errors`, `container`: what the bootstrap found or was told: where IRIS
  runs (`docker` or `existing`), the `%UnitTest` package, the error trap the code uses and its log
  global, and the Docker stack's IRIS container. The bootstrap writes `CLAUDE.md` from the same
  answers; no hook or script reads these keys back.
- `publish` (optional): a command run from the project root after an edit under `dir`.
- `lint` (optional): switch either check off, replace the ascot code list with `ascotCodes`, or
  list declarations files for ascot to ask before the kit's with `ascotIris` (for classes IRIS
  Community's `%SYS` lacks, such as `Ens.*` and `HS.*`; make one with `ascot declare`).
- `report` (optional): `denyTerms` the sanitizer always refuses (the customer's name), `maxPerDay`
  (default 3). Findings go to this repo's issues, sanitized and checked for duplicates first,
  unless `IRIS_LEGACY_REPORT_TO=upstream` is set (the kit owner's environment only, where
  `IRIS_LEGACY_FINDINGS` points at the owner's findings ledger).
- `sourceControl` (optional, default `client`): where source control lives, which decides what
  the files are. The bootstrap asks for it on an existing instance and checks the answer against
  the namespace's source-control class; a Docker instance is always `client`. See
  [Source control](#source-control).
- `sync` (optional; `none`, `server`, `ccr`): `match` and `exclude` patterns over IRIS document
  names, for a local copy of part of the namespace.
- `toolset` (optional, default `routines`): the MCP server's profile, any one the pinned
  iris-interop-dev has (`routines`, `interop`, ...), or `interop,routines` for a project that also
  has productions (below). An `IRIS_TOOLSET` in the environment does
  not change it. A name the binary does not have stops the server, which then lists the ones it
  has (in `/mcp`, the server shows as failed). Restart Claude Code after changing it.

## One IRIS server per project

The kit starts the project's IRIS MCP server. A second IRIS server in the same session shows
Claude the same tools twice (`iris_doc`, `iris_compile`, `iris_execute`, ...) under two names,
usually connected to the same namespace, and the permission rules cover only one of them. A server
registered at user scope (`claude mcp add --scope user`) starts in every project on the machine,
this one included.

- The bootstrap writes `mcp__iris-interop-dev` and `mcp__iris-agentic-dev` into
  `permissions.deny` in `.claude/settings.json`. These are the server names the iris-interop-dev
  and iris-agentic-dev READMEs use. A deny rule without a tool name hides all of that server's
  tools in this project. It reaches everyone who opens the project, which disabling the server in
  `/mcp` does not: that only covers one machine. The server process itself still starts.
- If it finds an IRIS server under another name (in `.mcp.json`, or at user or local scope), the
  bootstrap names it and the deny rule to add.
- Better still, keep IRIS servers out of user scope altogether and register them per project:
  `claude mcp remove iris-interop-dev -s user`.

### Projects that also have productions

The [iris-interop-skills](https://github.com/intersystems-ib/iris-interop-skills) plugin is not
tied to one server: its skills, agents and hooks name tools, never a server. In a project with both
legacy code and productions, it can therefore run on the kit's server, provided that server also
serves the interop tools: `"toolset": "interop,routines"` in `.claude/iris-legacy.json`
([iris-interop-dev#579](https://github.com/intersystems-ib/iris-interop-dev/issues/579), since
0.28.0). That profile serves both tool sets, each tool once. Globals are read-only in it:
`iris_global` answers `get`, `list` and `walk` and refuses `set`, and `global_preview` and
`global_kill` are not served.

Install iris-interop-skills with `--scope project` too. Its session rules and hooks are written
for productions, and at user scope they run in every project, routine-only ones included. In a
project with both, its rules and the kit's disagree in three places (checked with
iris-interop-skills 1.131.0). Say in the project's `CLAUDE.md`, outside the kit's block, which one
applies:

- **Uploading.** iris-interop-skills says to write a class under `src/` and then `iris_doc` put
  it. The kit says not to use `iris_doc` put, because its edit hook already uploads and compiles
  every edit in the source dirs. Following both uploads the same class twice.
- **IRIS from the shell.** iris-interop-skills says to reach IRIS only through the MCP tools,
  never `iris session`. The kit's Docker scripts (`scripts/load.sh`, and `scripts/test.sh`, which
  the kit's `CLAUDE.md` block gives for tests) run `iris session` through `docker exec`.
  `iris_test` works for both.
- **Tests.** iris-interop-skills wants a `%UnitTest.TestProduction` test for each production
  component; the kit's characterization tests are `%UnitTest.TestCase`. Each is right for its
  code. Its TDD hook looks only at classes in `BS`, `BP`, `BO`, `DT` or `RUL` packages, and only
  reminds.

Its Write and Edit hooks act only on `.cls` files, so routine edits pass through them unchanged.
Its prompt hook still suggests interop skills by keyword on every prompt, routine work included.

## Source control

Where source control lives decides which side holds the truth, and the hooks work from that.

| `sourceControl` | The truth | The local files | Before an edit | After an edit |
| --- | --- | --- | --- | --- |
| `client` | the files (git on each developer's machine) | the code | — | upload and compile. On a shared instance the upload is checked: a document someone changed in IRIS since this copy last uploaded it is not overwritten; the edit stays in the file, IRIS's version goes to `.claude/iris-legacy-conflicts/`, and saving again is the decision to overwrite it |
| `none` | IRIS, no source control at all (code edited in Studio or over `isfs://`) | a copy, committed to git as the history of the code | the copy is refreshed from IRIS if IRIS has a newer version (the edit is redone on it) | save checked against the version the copy came from, compile |
| `server` | IRIS, with source-control hooks (a `%Studio.SourceControl` class) | a copy, out of git | as `none` | as `none`; a save the hooks refuse (not checked out) comes back with their reason |
| `ccr` | IRIS, under CCR (`%Studio.SourceControl.ISC`) | a copy, out of git | as `none` | as `server`; CLAUDE.md carries the CCR rules (never check in or change a CCR's state), and `IRIS_INTEROP_SCM=ccr` makes the MCP server's `iris_doc` put checked too |

With IRIS as the truth (`none`, `server`, `ccr`):

- Each session starts by refreshing the copy from IRIS (`scripts/sync.sh`, only the documents
  whose IRIS version moved). The first copy is taken by the bootstrap.
- When IRIS changed under local edits, before an edit or at a save, IRIS wins: the file gets
  IRIS's version and the local text goes to `.claude/iris-legacy-conflicts/yours/`, to be
  re-applied. Nobody's change is lost, and nothing unmerged can be saved over a colleague's.
- When IRIS stores a different text than was saved (a source-control hook added a line), the file
  gets IRIS's version.
- Nothing is deleted on either side by a sync: a document deleted in IRIS is reported.

The record of what IRIS version each copy came from is `.claude/iris-legacy-sync.json`, per
developer and gitignored, like `.claude/iris-legacy-conflicts/`. The commands behind it are
iris-interop-dev's `sync`, `hook pre-edit` and `hook post-edit --sync-store`.

## What it contains

| Path | What |
| --- | --- |
| `.claude-plugin/marketplace.json` | The marketplace: one plugin, `iris-legacy` |
| `plugins/iris-legacy/.claude-plugin/plugin.json` | Plugin manifest |
| `plugins/iris-legacy/versions.json` | The only place versions and checksums are pinned: iris-interop-dev, ascot (with the IRIS declarations from its npm package), ast-grep, tree-sitter-objectscript, jq, uv |
| `plugins/iris-legacy/hooks/hooks.json` | SessionStart: install the tools, refresh the local copy from IRIS (when IRIS holds the truth), then name the findings not filed yet. PreToolUse on edits: start from IRIS's version (when IRIS holds the truth). PostToolUse on edits: compile hook, then lint hook |
| `plugins/iris-legacy/.mcp.json` | MCP server `iris`: the pinned iris-interop-dev, started in the project root with the project's profile (`toolset`, default `routines`) |
| `plugins/iris-legacy/scripts/setup.sh` | Installs and checks the pinned tools (`--check`, `--hook`) |
| `plugins/iris-legacy/scripts/post-edit.sh` | Compile hook: upload (checked, per `sourceControl`) and compile edits in the source dirs; compile errors and conflicts back to Claude |
| `plugins/iris-legacy/scripts/pre-edit.sh`, `sync.sh` | With IRIS as the truth: start each edit from IRIS's version; refresh the local copy from IRIS |
| `plugins/iris-legacy/scripts/lint.sh` | Lint hook and on-demand checks: filtered ascot, plus legacy smells an edit adds; `--sarif` for CI |
| `plugins/iris-legacy/scripts/report.sh` | The auto-improve loop: findings ledger, dedupe, sanitizer, filing with gh |
| `plugins/iris-legacy/scripts/bootstrap.sh` | The bootstrap's steps: `detect`, `convert`, `write`, `scm-class`, `sync`, `prove`, `baseline` |
| `plugins/iris-legacy/scripts/globalmap.sh`, `plugins/iris-legacy/tools/globalmap/` | The global map (tree-sitter), with the pinned grammar and a hash-locked `tree-sitter` |
| `plugins/iris-legacy/scripts/mcp.py`, `common.sh` | MCP entry point, started by the kit's `uv`; shared project and config lookup, Windows paths |
| `install.ps1` | Windows: Git for Windows, Claude Code, the kit in the project and its tools, in one step |
| `plugins/iris-legacy/templates/` | What the bootstrap writes: the `CLAUDE.md` block, permissions, `.gitignore` lines, the Docker stack and its scripts |
| `plugins/iris-legacy/lint/ast-grep/` | The legacy-smell rules and their tests |
| `plugins/iris-legacy/skills/` | `bootstrap`, `legacy-routines-globals` (idioms), `map-globals`, `characterize` (with `Template.cls`), `report-upstream`, `lint`, `setup` |
| `tools/release-watch.sh`, `.github/workflows/release-watch.yml` | The release watch (below) |
| `tests/`, `.github/workflows/tests.yml` | The test suites below, which CI runs on Linux, macOS and Windows, and `install.ps1` on Windows up to Claude Code starting the MCP server; the OMS fixture `hooks.sh` edits; captured GitHub, PyPI and npm answers |

## Tests

The tests never download anything. Fetch the pinned tools once into `.test-data/` (gitignored)
and keep them:

```bash
CLAUDE_PLUGIN_DATA="$PWD/.test-data" plugins/iris-legacy/scripts/setup.sh    # once, needs network
```

```bash
tests/smoke.sh     # manifests validate; a fresh install from the kept downloads, also with no jq
                   # on the machine; a re-run changes nothing; a wrong checksum is refused. A curl
                   # stand-in blocks any network fetch
tests/install.sh   # marketplace add and install at project scope in a throwaway project; user settings untouched
tests/hooks.sh     # 50 checks: the scripted agent mistakes from the OMS evaluation, SARIF output,
                   # ascot never downloading, hook routing, CRLF sources, the MCP server's tool
                   # list (started as .mcp.json starts it) and the profile it takes from the kit
                   # config, the smell rules; the 2
                   # live compile checks run only when the OMS stack answers; 4 more on Windows,
                   # with the C:\ paths Claude Code passes there
tests/bootstrap.sh # 72 checks: detect, convert, write in both modes, other IRIS servers named,
                   # refusals, idempotence, baseline, the Docker stack's check.sh ending its IRIS
                   # sessions; prove against the OMS stack when it answers
tests/skills.sh    # the global map against golden output, globals in macro arguments; the
                   # characterize template in IRIS
tests/report.sh    # 57 checks, offline: this month's real findings replay as duplicates; new ones
                   # file once, to the right repo per mode; customer names are blocked
tests/release-watch.sh  # offline: the release watch against captured GitHub, PyPI and npm
                        # answers; no download, kit pins untouched
```

The live checks need a development IRIS with the OMS fixture loaded in namespace `OMS`, its Web
Gateway on `localhost:46080`; they create throwaway `ZZ*` probes and delete them, end the
Atelier sessions they open, and are skipped when nothing answers there.

`hooks.sh` checks that ascot reads only the pinned declarations: it runs with an empty `HOME` and
fails if ascot created `~/.ascot`.

## Release watch

`tools/release-watch.sh` compares each pin with the tool's latest release (GitHub releases API;
PyPI for the grammar) and never downloads a tool: new checksums are the sha256 digests the
release publishes, and for ascot's declarations the sha512 integrity of its npm package of the
same version, which moves with the ascot pin. `--updates` lists them, `--write [TOOL...]` rewrites the pins (all or nothing;
never a guessed or empty checksum), and `--pr [TOOL...]` makes `pin/<tool>-<version>` or
`pin/<date>` with one commit and prints the PR title and body; only `--push` pushes and opens it.
The weekly workflow `.github/workflows/release-watch.yml` does that per tool, with the new pin
installed and tested on the runner. It needs Actions enabled on the repo and, under Settings >
Actions > General > Workflow permissions, "Allow GitHub Actions to create and approve pull
requests".

## Licence

MIT, see [LICENSE](LICENSE). The tools the kit installs keep their own licences.
