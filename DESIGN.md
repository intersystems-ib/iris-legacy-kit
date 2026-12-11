# Design

The kit turns an IRIS code repository with legacy routines and globals into a setup where Claude
Code checks its own work: every edit is compiled in a development namespace and statically
checked, the agent can run code and read globals through an MCP server, and skills carry the
idioms of routine-and-global code. It packages what a demo on a synthetic legacy application (OMS,
an order-management system in 1998-style ObjectScript) proved, and it keeps improving that setup
by reporting tool defects upstream and watching for new tool releases.

## 1. Shape: one repo, a Claude Code plugin plus its marketplace

```
iris-legacy-kit/
  .claude-plugin/marketplace.json        the marketplace (one plugin, versioned)
  plugins/iris-legacy/
    .claude-plugin/plugin.json           name, version, author, repository
    .mcp.json                            MCP server `iris`: iris-interop-dev, the project's profile
    hooks/hooks.json                     SessionStart: install the tools, unfiled findings
                                         PostToolUse on edits: compile, then lint
    skills/
      bootstrap/                         /iris-legacy:bootstrap, sets a repository up
      legacy-routines-globals/           the idioms: naked references, $ORDER/$DATA, LOCK, ...
      map-globals/                       global map + live sampling -> a project globals skill
      characterize/                      characterization tests before a change (Template.cls)
      lint/                              the static checks on demand
      report-upstream/                   the auto-improve loop (section 5)
      setup/                             install or check the pinned tools
    scripts/                             setup, post-edit, lint, report, bootstrap, globalmap, mcp
    lint/ast-grep/                       legacy-smell rules and their tests
    tools/globalmap/                     globalmap.py (tree-sitter), hash-locked dependencies
    templates/                           CLAUDE.md block, permissions, .gitignore lines, Docker stack
    versions.json                        the only place versions and checksums are pinned
  tools/release-watch.sh                 pinned vs latest; pin-bump branches and PRs
  tests/                                 offline test suites and their fixtures
```

**Platforms.** macOS, Linux and native Windows (x86_64), each pinned in `versions.json`. On
Windows, Claude Code runs shell-form hooks in Git Bash and passes them `C:/...` paths (`C:\...` in
the hook input). `common.sh` turns those into Git Bash paths, and back with `npath` where a
native program reads a path from a file (the ast-grep config); it runs `jq` with `-b`, since
jq.exe ends its lines with CRLF otherwise, and the tools get their `.exe`. Claude Code starts an
MCP server without a shell, and on Windows only a real program can be started that way, so the
server starts through the kit's own uv, `${CLAUDE_PLUGIN_DATA}/bin/uv run --script
scripts/mcp.py`, on every platform (Windows finds `uv.exe` for `uv`). `.gitattributes` keeps LF in
a Windows checkout: Git Bash cannot run a script with CRLF line endings. A running `.exe` cannot
be replaced on Windows, so `setup.sh` renames the old one aside first: the MCP server runs uv
and iris-interop-dev while the SessionStart hook updates them. `install.ps1` does what a Windows
machine needs before the first session (Git for Windows, Claude Code, the kit and its tools).

**What the machine must have.** Little: bash, git, curl and unzip (Windows: Git for Windows, whose
curl, and Windows' own `tar.exe`). jq and uv are pinned and installed like the other tools, so a
missing or old one on the machine cannot break a hook or the MCP server; `common.sh` puts the
kit's `bin` last on the `PATH`, after the machine's own. `setup.sh` reads versions.json with jq,
so on a machine without one it reads the jq pin with awk first (`jq_pin`), installs that jq,
then the rest. It also makes sure uv has a Python 3.10 to 3.14 (it downloads one where there is
none): `tree-sitter` 0.26.0, the global map's dependency, has no wheels for 3.15, and building it
from source needs a C compiler.

## 2. What goes where

| Piece | In the plugin | Written into the project |
| --- | --- | --- |
| Legacy idioms skill | yes | no |
| `CLAUDE.md` | template | yes, filled by the bootstrap |
| Compile hook | yes, reads the project's connection file through `CLAUDE_PROJECT_DIR` | no |
| Lint hook (ascot filter + new smells only) | yes, filter overridable in the kit config | baseline only |
| MCP server (iris-interop-dev, `routines` unless the kit config names another profile) | yes | connection file `.iris-agentic-dev.toml` |
| Binaries (iris-interop-dev, ascot and its IRIS declarations, ast-grep, grammars, jq, uv) | installed by a SessionStart hook into `${CLAUDE_PLUGIN_DATA}`, checksums from `versions.json` | no |
| Global map, smell rules | yes | no |
| Permissions (allow tests and read-only, deny production hosts, hide the tools of IRIS servers under the standard names) | template | yes, `.claude/settings.json` |
| Marketplace + plugin enablement for teammates | no | yes, `extraKnownMarketplaces` + `enabledPlugins` in `.claude/settings.json` |
| Project globals skill | the recipe (`map-globals`) | generated per project |
| Docker stack | template | when the project picks Docker |
| Test runner | yes | test package name in the kit config |

Kit config: one small file in the project, `.claude/iris-legacy.json`: source directories,
environment (docker or existing), test package, error trap label (`ERR^APPUTL` style) and log
global, the IRIS container (docker), publish steps, lint switches, codes and declarations, and
the MCP server's profile (`toolset`). The namespace lives in the connection file only.

**One IRIS server per project.** The kit's server is the project's IRIS server. The profile is a
project setting, read by `mcp.py` from the kit config and never from `IRIS_TOOLSET`, so that a
variable set for another server cannot change it. Other IRIS servers are hidden rather than
disabled. `/mcp` disables a server per machine, in `~/.claude.json`.
`disabledMcpjsonServers` covers only servers from a project `.mcp.json`. A deny rule without a
tool name (`mcp__iris-interop-dev`) hides every tool of that server, whatever scope registered
it, and it travels with the project. Measured on Claude Code 2.1.289: with the rule, none of the
36 tools of a user-scope `iris-interop-dev` were in the session's tool list.

**Licence units.** On a key that counts users, IRIS gives each user name and client address one
unit, shared by up to 25 connections; from the 26th, each connection takes a unit of its own. An
authenticated web session is a connection until it ends or times out, and IRIS keeps an
`/api/atelier` session for 3600 s. A client that never ends its sessions therefore uses up a
64-user key within an hour of edits. So every HTTP client the kit runs ends its sessions:
iris-interop-dev logs out when each command ends, so each compile hook run leaves no session, and
its MCP server keeps one, from its startup probe to its exit (0.31.0, which the kit pins). Caché
reads only `CacheLogout=end`, and keeps the session on `IRISLogout=end`; iris-interop-dev 0.31.0
and `bootstrap.sh prove` send both. Measured on Caché 2018.1.13 (iris-legacy-kit#14): 20 parallel
MCP servers held 1 unit and left no session after exit, where 0.30.0 took 52 units and left two
sessions per server start for 3600 s. `bootstrap.sh prove` and the
Docker stack's `scripts/check.sh` keep one cookie jar per run and send `IRISLogout=end` on exit,
for each web application that gave them a session (Atelier, and the portal for `check.sh`). The
Docker template also sets the `/api/atelier` session timeout to 60 s, as a safety net for any
other client. Measured on IRIS Community 2026.1: `check.sh` left 3 open sessions per run, `prove`
3, `up.sh` 6; now none. On an existing instance the kit changes no server setting, so the
instance's own timeout applies.

## 3. Bootstrap (`/iris-legacy:bootstrap`)

1. **Find the code:** `.mac/.int/.inc/.cls` with headers; offer conversion for headerless
   `.rtn`/`.m`, `%RO` and Studio XML exports. Refuse to go on without a git repo.
2. **Ask the environment:** Docker (licensed or Community, plus Web Gateway, load and reset
   scripts) or an existing development instance (host, web port, namespace; the password from an
   environment variable, never committed). Refuse a namespace that looks like production.
   On an existing instance, ask where source control lives (`client`, `none`, `server`, `ccr`):
   it decides whether the files or IRIS hold the truth. Asked, not guessed, because the class that
   would tell can only be read once connected; step 4 reads it and checks the answer.
3. **Write** the connection file, the kit config, `CLAUDE.md` from the template (with what it
   detected: error trap and log global, `U="^"` style conventions, test package),
   `.claude/settings.json` (permissions, marketplace, plugin enabled), `.gitignore` lines.
4. **Prove the loop:** install the tools, check Atelier REST, compile one document, make a
   deliberate compile error in a scratch routine and confirm the hook's message reaches Claude,
   then delete the probe and end the Atelier session. With IRIS as the truth, take the local copy from IRIS first.
   Under source control in IRIS (`server`, `ccr`) no probe is written: the namespace's hooks would
   record it.
5. **Baseline:** global map summary and lint baseline (counts of smells and filtered ascot hits).
6. **Show the diff;** commit nothing.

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

1. **Route** by tool: iris-interop-dev -> `intersystems-ib/iris-interop-dev`; ascot ->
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
install and its checksums, the scripted agent mistakes the lint hook must catch on the OMS
fixture (and silence on the unchanged tree), hook routing, the MCP server's tool list, the smell
rules, the bootstrap in both modes, the global map's golden output, the findings loop and its
sanitizer, and the release watch. Checks against a live IRIS run only when one answers. CI
(`.github/workflows/tests.yml`) runs them on Linux, macOS and Windows (Git Bash), with no uv or
jq but the kit's. On Windows it also runs `install.ps1` as a student would, with no jq on the
machine and Git for Windows installed for the user, a second time through `iex`, and then has
Claude Code itself start the kit's MCP server (`claude mcp list`).

## 7. Known limits

- With IRIS as the truth, the local copy is as fresh as the last check: each session start, and
  each document before its edit. A document read through the MCP tools or grep between those can
  be older than IRIS's; an edit never starts from it. A conflict sets the local edit aside rather
  than merging: the agent re-applies it on IRIS's version.
- The source-control mode is checked against the namespace's class once, at bootstrap. A
  namespace that gains or loses source control later needs the bootstrap's step 3 again.

- Skills run kit scripts by their installed path (`${CLAUDE_PLUGIN_ROOT}/scripts/...`), which a
  project allow list cannot name in advance, so those commands ask for permission.
- Permission policy cannot ship in a plugin; the bootstrap writes it into the project settings.
- A deny rule hides another IRIS server's tools, but the server's process still starts. Only the
  two standard names are denied up front. The bootstrap names any other IRIS server it finds, but
  only on the machine where it runs; on other machines, a server under another name is not caught.
- In `interop,routines`, the profile for a project with both legacy code and productions
  (iris-interop-dev#579), globals are read-only: `iris_global` refuses `set`, and
  `global_preview` and `global_kill` are not served.
- Plugins with a top-level `bin/` are rejected on claude.ai and Cowork, so the tools install into
  `${CLAUDE_PLUGIN_DATA}` instead.
- The release watch names platform gaps but does not fill them: a new platform is pinned by hand,
  once its binary has been run there.
- `detect` proposes every top-level folder that holds ObjectScript with headers; the skill shows
  the list and the user chooses (`--source-dir` overrides it).
- Windows needs Git for Windows (`install.ps1` installs it): without Git Bash, Claude Code runs
  the hooks in PowerShell, where they fail. CI covers `install.ps1`, the install, the hooks, the
  lint checks, the global map, the bootstrap, and Claude Code starting the MCP server on Windows;
  hooks fired by a Claude Code session there (it needs a login) and the Docker stack's scripts
  are not covered yet. x86_64 only: ascot and iris-interop-dev publish no Windows arm64 build.
- In the first session, the MCP server starts before the SessionStart hook has installed the
  tools, and fails; the hook's line says to reconnect it in `/mcp`. `install.ps1` installs the
  tools beforehand.
- uv publishes often, so the release watch proposes uv pin bumps often.
- Caché 2018.1 and IRIS 2018.1 are supported over HTTP only: the docker transport runs
  `iris session` (not Caché's `csession`), and their terminals usually ask for a user name, which
  iris-interop-dev reports as `DOCKER_LOGIN_REQUIRED` before falling back to HTTP. ascot's IRIS
  declarations come from IRIS `%SYS`; how they fit Caché's `%` classes has not been checked.
- The smell rules do not see inside a macro's arguments (grammar 2.0 keeps them as text): a naked
  reference or a `$ZU` call there is not reported. ascot, which has its own parser, still checks
  them; the global map parses them itself.
- Endpoint protection on a managed machine can stop the first install, which downloads binaries
  and runs them (seen once, cause not established; later runs completed). `setup.sh` does not
  clear quarantine flags. `/iris-legacy:setup` resumes a stopped install: it keeps each download
  whose checksum matches.
