# Shared by the legacy pack's hooks and scripts (sourced, not run): where the project, its
# configuration and the pinned tools are.
#
#   ROOT     the project root: $CLAUDE_PROJECT_DIR, else the current directory (symlinks resolved)
#   RUNTIME  iris-dev's runtime config, .claude/iris-dev.json: the source dirs come from it
#   CONF     the legacy pack's config, .claude/iris-legacy.json, written by /iris-legacy:init; a
#            project without both files is not a legacy-pack project, and the hooks leave it alone
#   KIT      the plugin root (this script's parent directory)
#   BIN      the tools installed by setup.sh, under $CLAUDE_PLUGIN_DATA; also last on the PATH, for
#            the pinned jq and uv on a machine that has none
#   EXE      the tools' file suffix: .exe on Windows, else empty
#
# Legacy pack config (all keys optional):
#   {
#     "errors": {"trap": "ERR^APPUTL", "log": "^ERRORS"},     the error trap the code uses, its log
#     "lint": {"ascot": true, "smells": true, "ascotCodes": ["A6851", ...],
#              "ascotIris": ["decl/app.d.json"]},             declarations ascot asks first
#     "report": {"denyTerms": ["..."], "maxPerDay": 3}        the findings loop (report.sh)
#   }
# The upload, compile and source-control handling of an edit belong to iris-dev's hooks.

# Windows: the hooks run in Git Bash (Git for Windows), where Claude Code's paths (C:/Users/...)
# become /c/Users/..., the form bash compares and globs. npath turns one back for a file that a
# native program reads. The tools are .exe files, and jq.exe ends its lines with CRLF unless -b.
WINDOWS="" EXE=""
case "${OSTYPE:-}" in
  msys* | cygwin*)
    WINDOWS=1 EXE=.exe
    jq() { command jq -b "$@"; }
    for _v in CLAUDE_PLUGIN_DATA CLAUDE_PROJECT_DIR; do
      [[ -n "${!_v:-}" ]] && printf -v "$_v" '%s' "$(cygpath -u "${!_v}")"
    done ;;
esac
# upath PATH: a path from Claude Code or a native program, as bash handles it
upath() { if [[ -n "$WINDOWS" ]]; then cygpath -u "$1"; else printf '%s\n' "$1"; fi; }
# npath PATH: a path as a native program reads it from a file (C:/Users/... on Windows)
npath() { if [[ -n "$WINDOWS" ]]; then cygpath -m "$1"; else printf '%s\n' "$1"; fi; }
# The Python uv runs the global map on: its one dependency, tree-sitter 0.26.0, has wheels for 3.10
# to 3.14 only, and building it from source needs a C compiler. setup.sh makes sure there is one.
PY_REQ='>=3.10,<3.15'
# The grammar wheel's library, which ast-grep loads: a .pyd (a DLL) in the Windows wheel.
GRAMMAR_LIB=_binding.abi3.so
[[ -n "$WINDOWS" ]] && GRAMMAR_LIB=_binding.pyd

ROOT="$(cd "${CLAUDE_PROJECT_DIR:-$PWD}" 2>/dev/null && pwd -P)"
RUNTIME="$ROOT/.claude/iris-dev.json"
CONF="$ROOT/.claude/iris-legacy.json"
KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
BIN="${CLAUDE_PLUGIN_DATA:-/nonexistent}/bin"
PATH="$PATH:$BIN"

# conf JQ_FILTER: read the legacy pack config; empty output when the key or the file is missing
conf() { [[ -f "$CONF" ]] && jq -r "$1 // empty" "$CONF" 2>/dev/null; }

# pack_on: 0 when this is a legacy-pack project (both configs present)
pack_on() { [[ -f "$CONF" && -f "$RUNTIME" ]]; }

# source_dirs: the project's source directories (iris-dev's sourceDirs), one per line, relative to ROOT
source_dirs() { [[ -f "$RUNTIME" ]] && jq -r '.sourceDirs[]? // empty' "$RUNTIME" 2>/dev/null; }

# in_dirs DIR LIST: 0 when DIR (absolute, resolved) is inside one of LIST (relative to ROOT)
in_dirs() {
  local d
  while IFS= read -r d; do
    [[ -n "$d" ]] || continue
    case "$1/" in "$ROOT/${d%/}/"*) return 0 ;; esac
  done <<<"$2"
  return 1
}

# jq_pin PLATFORM: "URL SHA256" of the platform's pinned jq, read from versions.json without jq,
# for setup.sh to install jq where there is none. versions.json is written by jq: two-space indent,
# one key per line (LF or CRLF).
jq_pin() {
  awk -v p="$1" '
    function val(s) { sub(/^[^:]*: *"/, "", s); sub(/",? *$/, "", s); return s }
    { sub(/\r$/, "") }
    /^  "/ { split($0, a, "\""); tool = a[2]; plat = ""; next }
    tool != "jq" { next }
    /^    "version":/ { v = val($0) }
    /^    "url":/ { u = val($0) }
    /^      "/ { split($0, a, "\""); plat = a[2] }
    plat == p && /^        "name":/ { n = val($0) }
    plat == p && /^        "sha256":/ { s = val($0) }
    END { if (n != "" && s != "") { gsub(/\{version\}/, v, u); gsub(/\{asset\}/, n, u); print u " " s } }' "$KIT/versions.json"
}

# grammar_dir: where setup.sh unpacked the pinned tree-sitter-objectscript wheel
grammar_dir() {
  echo "${CLAUDE_PLUGIN_DATA:-/nonexistent}/grammars/tree-sitter-objectscript-$(jq -r '."tree-sitter-objectscript".version' "$KIT/versions.json")"
}

# sg_config: write the ast-grep project config for the kit's rules and grammars, print its path.
# Written on every call because the plugin root moves when the plugin updates.
sg_config() {
  local g k cfg dir
  g=$(npath "$(grammar_dir)"); k=$(npath "$KIT")
  dir="${CLAUDE_PLUGIN_DATA:?}/ast-grep"
  mkdir -p "$dir"
  cfg="$dir/sgconfig.yml"
  cat >"$cfg.$$" <<EOF
ruleDirs:
  - $k/lint/ast-grep/rules
testConfigs:
  - testDir: $k/lint/ast-grep/rule-tests
customLanguages:
  cosroutine:
    libraryPath: $g/tree_sitter_objectscript_routine/$GRAMMAR_LIB
    languageSymbol: tree_sitter_objectscript_routine
    extensions: [mac, int, inc, rtn]
    expandoChar: "%"
  cosudl:
    libraryPath: $g/tree_sitter_objectscript_udl/$GRAMMAR_LIB
    languageSymbol: tree_sitter_objectscript_udl
    extensions: [cls]
    expandoChar: "%"
EOF
  mv "$cfg.$$" "$cfg"
  echo "$cfg"
}
