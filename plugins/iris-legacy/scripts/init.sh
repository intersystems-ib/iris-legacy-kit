#!/usr/bin/env bash
# Add the legacy pack's layer to a project iris-dev has set up: the steps of /iris-legacy:init.
# The runtime (connection, source dirs, source control, the edit loop, the MCP server) is
# iris-dev's: run /iris-dev:bootstrap first. Every step works on the project root
# ($CLAUDE_PROJECT_DIR, else the current directory) and never commits anything.
#
#   init.sh detect
#       What is there: ObjectScript files and where, files to convert, %UnitTest.TestCase classes,
#       the error trap, whether U="^" is assumed, iris-dev's runtime config. JSON; changes nothing.
#   init.sh convert [--apply]
#       Routine files without a ROUTINE header (.rtn, .m, headerless .mac/.int) get one and become
#       .mac; routines in Studio XML exports are extracted. Without --apply, only lists what it
#       would do. Classes in XML exports and %RO files need IRIS; it lists them.
#   init.sh write [--error-trap LABEL] [--error-log GLOBAL]
#       Write .claude/iris-legacy.json (the error trap and its log; lint and report settings
#       already there are kept), the legacy block of CLAUDE.md, and the .gitignore lines for the
#       findings ledger. The trap and log default to what detect found.
#   init.sh baseline
#       Counts of the static findings in the code as it is (ascot by code, smells by rule, global
#       references), into .claude/iris-legacy-baseline.json, so later reports can be read against them.
set -uo pipefail
. "$(dirname "$0")/common.sh"
TPL="$KIT/templates"
CMD="${1:-}"; shift || true

die() { echo "init: $*" >&2; exit 1; }
say() { echo "init: $*"; }

# ---------------------------------------------------------------------------------------------
# File discovery. Paths are relative to ROOT; tool, VCS, dependency and stack folders are skipped.
list_files() {
  (cd "$ROOT" && find . \( -name .git -o -name node_modules -o -name .claude -o -name docker \
     -o -name .venv -o -name .tools -o -name .test-data \) -prune -o -type f -print 2>/dev/null) | sed 's#^\./##'
}

first_code_line() { awk 'NF { print; exit }' "$ROOT/$1" 2>/dev/null; }

has_header() {  # routine file starts with "ROUTINE NAME"
  first_code_line "$1" | grep -qiE '^ROUTINE[[:space:]]+[%A-Za-z0-9.]+'
}

is_studio_xml() { head -c 2000 "$ROOT/$1" 2>/dev/null | grep -q '<Export generator='; }

# ---------------------------------------------------------------------------------------------
detect() {
  local all f ext top
  local mac="" cls="" headerless="" xml="" ro="" rootfiles=""
  all=$(list_files)
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    ext=$(tr '[:upper:]' '[:lower:]' <<<"${f##*.}")
    case "$ext" in
      mac|int|inc) if has_header "$f"; then mac+="$f"$'\n'; else headerless+="$f"$'\n'; fi ;;
      rtn|m) headerless+="$f"$'\n' ;;
      cls) cls+="$f"$'\n' ;;
      ro|rsa|rou) ro+="$f"$'\n' ;;
      xml) is_studio_xml "$f" && xml+="$f"$'\n' ;;
      *) continue ;;
    esac
    [[ "$f" == */* ]] || rootfiles+="$f"$'\n'
  done <<<"$all"

  # Source directories: the top-level folders that hold ObjectScript in a form the hooks take.
  local dirs
  dirs=$(printf '%s%s' "$mac" "$cls" | awk -F/ 'NF > 1 { print $1 }' | sort -u)

  # Test classes and their common package.
  local tests="" pkg=""
  if [[ -n "$cls" ]]; then
    tests=$(while IFS= read -r f; do
      [[ -n "$f" ]] || continue
      grep -qiE '^Class[[:space:]]+[%A-Za-z0-9.]+[[:space:]]+Extends[[:space:](]+[^{]*%UnitTest\.TestCase' "$ROOT/$f" &&
        sed -nE 's/^Class[[:space:]]+([%A-Za-z0-9.]+).*/\1/p' "$ROOT/$f" | head -1
    done <<<"$cls")
    pkg=$(awk 'NF { n = split($0, p, "."); if (!seen++) { m = n - 1; for (i = 1; i <= m; i++) c[i] = p[i] }
                    else { k = 0; for (i = 1; i <= m && i < n; i++) { if (c[i] != p[i]) break; k = i } m = k } }
               END { s = ""; for (i = 1; i <= m; i++) s = s (i > 1 ? "." : "") c[i]; print s }' <<<"$tests")
  fi

  # Error trap and log: the most used $ZTRAP/$ETRAP target; %ETN means ^ERRORS.
  local code trap etn ucaret
  code=$(printf '%s%s' "$mac" "$headerless" | while IFS= read -r f; do [[ -n "$f" ]] && cat "$ROOT/$f"; done)
  trap=$(grep -oiE '\$Z?T(RAP)?="[^"]+"' <<<"$code" | sed -E 's/^[^"]*"//; s/"$//' | sort | uniq -c | sort -rn | awk 'NR==1 {print $2}')
  etn=false; grep -qiE '(BACK|LOG)\^%ETN' <<<"$code" && etn=true
  # U="^": labels that use U as the $PIECE delimiter expect it set at sign-on.
  ucaret=false; grep -qiE '\$P(IECE)?\([^,()]+,U[,)]' <<<"$code" && ucaret=true

  # Existing setup.
  local ex=()
  for f in CLAUDE.md .iris-agentic-dev.toml .claude/iris-dev.json .claude/iris-legacy.json; do
    [[ -e "$ROOT/$f" ]] && ex+=("$f")
  done

  jq -n \
    --arg root "$ROOT" \
    --argjson git "$(git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 && echo true || echo false)" \
    --arg dirs "$dirs" --arg mac "$mac" --arg cls "$cls" --arg headerless "$headerless" \
    --arg xml "$xml" --arg ro "$ro" --arg rootfiles "$rootfiles" --arg tests "$tests" --arg pkg "$pkg" \
    --arg trap "$trap" --argjson etn "$etn" --argjson ucaret "$ucaret" \
    --arg existing "$(printf '%s\n' ${ex[@]+"${ex[@]}"})" \
    --argjson runtime "$( [[ -f "$RUNTIME" ]] && jq -c '{sourceDirs: (.sourceDirs // []), packs: (.packs // []), uploadOnSave: (.uploadOnSave == true), testPackage: (.tests.package // "")}' "$RUNTIME" 2>/dev/null || echo null)" '
    def lines: split("\n") | map(select(length > 0));
    {
      root: $root, git: $git,
      sourceDirs: ($dirs | lines),
      files: { routines: ($mac | lines | length), classes: ($cls | lines | length) },
      convert: { headerless: ($headerless | lines), studioXml: ($xml | lines), roExports: ($ro | lines) },
      atRepoRoot: ($rootfiles | lines),
      tests: { classes: ($tests | lines), package: $pkg },
      errors: { trap: $trap, etn: $etn },
      uCaret: $ucaret,
      existing: ($existing | lines),
      runtime: $runtime
    }'
}

convert() {
  local apply=false f name dest
  [[ "${1:-}" == --apply ]] && apply=true
  local d; d=$(detect) || exit 1
  local n=0
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    name=$(basename "$f"); name=${name%.*}
    dest="${f%.*}.mac"
    if $apply; then
      [[ -e "$ROOT/$dest" && "$dest" != "$f" ]] && { echo "skip  $f: $dest exists"; continue; }
      { printf 'ROUTINE %s\n' "$name"; cat "$ROOT/$f"; } >"$ROOT/$dest.tmp" && mv "$ROOT/$dest.tmp" "$ROOT/$dest"
      [[ "$dest" != "$f" ]] && { git -C "$ROOT" rm -q --cached "$f" 2>/dev/null; rm -f "$ROOT/$f"; }
      echo "added header  $f -> $dest (ROUTINE $name)"
    else
      echo "would add a ROUTINE $name header: $f -> $dest"
    fi
    n=$((n + 1))
  done < <(jq -r '.convert.headerless[]' <<<"$d")

  # Studio XML: <Routine name="X" type="MAC|INC|INT"><![CDATA[...]]></Routine> can be extracted
  # as is; <Class> elements are not UDL and need IRIS to convert.
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    local outdir; outdir="$(dirname "$f")/$(basename "${f%.*}")"
    if $apply; then
      mkdir -p "$ROOT/$outdir"
      awk -v out="$ROOT/$outdir" '
        match($0, /<Routine name="[^"]+" type="[A-Za-z]+"/) {
          s = substr($0, RSTART, RLENGTH); split(s, q, "\""); name = q[2]; type = tolower(q[4])
          file = out "/" name "." type; print "ROUTINE " name (type == "mac" ? "" : " [Type=" toupper(type) "]") > file
          sub(/.*<!\[CDATA\[/, ""); inr = 1
          if ($0 == "") next
        }
        inr {
          line = $0; endr = sub(/\]\]><\/Routine>.*/, "", line)
          if (line != "" || !endr) print line > file
          if (endr) { inr = 0; close(file); print "extracted " file }
        }' "$ROOT/$f" | sed "s#$ROOT/##"
    else
      echo "would extract the routines of $f into $outdir/ ($(grep -c '<Routine name=' "$ROOT/$f") routines)"
    fi
    local nc; nc=$(grep -c '<Class name=' "$ROOT/$f")
    [[ $nc -gt 0 ]] && echo "needs IRIS: $f has $nc classes in XML form (load it into IRIS, then export UDL; see the init skill)"
    n=$((n + 1))
  done < <(jq -r '.convert.studioXml[]' <<<"$d")

  while IFS= read -r f; do
    [[ -n "$f" ]] && echo "needs IRIS: $f is a %RO export (load it into IRIS, then export UDL; see the init skill)"
  done < <(jq -r '.convert.roExports[]' <<<"$d")
  [[ $n -gt 0 ]] || echo "nothing to convert"
}

toml() { sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\"?([^\"#]*[^\"#[:space:]])\"?.*/\1/p" "$ROOT/.iris-agentic-dev.toml" 2>/dev/null | head -1; }

# render SRC TAGS: the template on stdout, keeping only the sections whose tag is in TAGS (nested
# <!--tag-->...<!--/tag--> pairs), with the tokens substituted.
render() {
  awk -v tags=" $2 " '
    /^<!--[a-z]+-->$/ { t = substr($0, 5, length($0) - 7); n++; k[n] = index(tags, " " t " ") > 0; if (!k[n]) off++; next }
    /^<!--\/[a-z]+-->$/ { if (n > 0) { if (!k[n]) off--; n-- } next }
    off == 0' "$1" |
  sed -e "s|__NS__|$NS|g" -e "s|__TEST_PACKAGE__|$TEST_PKG|g" -e "s|__ERROR_TRAP__|$ERR_TRAP|g" \
      -e "s|__ERROR_LOG__|$ERR_LOG|g" -e "s|__SRC_DIRS__|$SRC_LIST|g"
}

write() {
  local trap_arg="" log_arg="" wrote=() notes=()
  while (($#)); do
    case "$1" in
      --error-trap) trap_arg=$2 ;;
      --error-log) log_arg=$2 ;;
      *) die "unknown option $1" ;;
    esac
    shift 2 || die "$1 needs a value"
  done
  git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 ||
    die "$ROOT is not a git repository. Put the code under git first, so every change can be reviewed and undone."
  [[ -f "$RUNTIME" && -f "$ROOT/.iris-agentic-dev.toml" ]] ||
    die "no iris-dev runtime config here (.claude/iris-dev.json and .iris-agentic-dev.toml). The legacy pack runs on iris-dev: run /iris-dev:bootstrap first, with the legacy pack."
  jq -e . "$RUNTIME" >/dev/null 2>&1 || die ".claude/iris-dev.json is not valid JSON"

  local d; d=$(detect)
  NS=$(toml namespace)
  TEST_PKG=$(jq -r '.tests.package // empty' "$RUNTIME"); [[ -n "$TEST_PKG" ]] || TEST_PKG="the project's test package"
  local dirs=() x
  while IFS= read -r x; do [[ -n "$x" ]] && dirs+=("$x"); done < <(source_dirs)
  if ((${#dirs[@]})); then SRC_LIST=$(printf '`%s/`, ' "${dirs[@]}"); SRC_LIST=${SRC_LIST%, }; else SRC_LIST="the source directories"; fi

  # The error trap: given, else kept from the config, else detected; its log: ^ERRORS with %ETN.
  ERR_TRAP=${trap_arg:-$(conf .errors.trap)}; [[ -n "$ERR_TRAP" ]] || ERR_TRAP=$(jq -r '.errors.trap' <<<"$d")
  local etn; etn=$(jq -r '.errors.etn' <<<"$d")
  ERR_LOG=${log_arg:-$(conf .errors.log)}; [[ -n "$ERR_LOG" ]] || { [[ $etn == true ]] && ERR_LOG='^ERRORS'; }
  local trap_re='^[%A-Za-z0-9^ .+]+$' log_re='^\^[%A-Za-z][A-Za-z0-9.]*$'
  [[ -z "$ERR_TRAP" || "$ERR_TRAP" =~ $trap_re ]] || die "error trap '$ERR_TRAP': a label reference such as ERR^APPUTL"
  [[ -z "$ERR_LOG" || "$ERR_LOG" =~ $log_re ]] || die "error log '$ERR_LOG': a global such as ^ERRORS"
  [[ "$NS" =~ ^[A-Za-z%][A-Za-z0-9_-]{0,63}$ ]] || die "no namespace in .iris-agentic-dev.toml"

  # .claude/iris-legacy.json: the errors, merged into what is there (lint, report kept).
  local cur='{}'
  if [[ -f "$CONF" ]]; then cur=$(jq -c . "$CONF" 2>/dev/null) || die ".claude/iris-legacy.json is not valid JSON"; fi
  mkdir -p "$ROOT/.claude"
  jq --arg t "$ERR_TRAP" --arg l "$ERR_LOG" '
      del(.sourceDirs, .environment, .container, .publish, .toolset, .sourceControl, .sync, .tests)
      | if $t != "" or $l != "" then .errors = ((.errors // {}) + ({trap: $t, log: $l} | with_entries(select(.value != "")))) else . end' \
    <<<"$cur" >"$CONF.tmp" && mv "$CONF.tmp" "$CONF"
  wrote+=(.claude/iris-legacy.json)

  # CLAUDE.md: replace the legacy block, or append it after iris-dev's.
  local tags="" block="$ROOT/.claude/iris-legacy-block.tmp"
  [[ -n "$ERR_LOG" ]] && tags+=" errlog"
  [[ -n "$ERR_TRAP" ]] && tags+=" trap"
  [[ "$(jq -r .uCaret <<<"$d")" == true ]] && tags+=" ucaret"
  [[ -z "$ERR_TRAP" ]] && ERR_TRAP="the trap label"
  render "$TPL/CLAUDE-block.md" "$tags" >"$block"
  if [[ -f "$ROOT/CLAUDE.md" ]] && grep -q '^<!-- iris-legacy:begin' "$ROOT/CLAUDE.md"; then
    awk -v b="$block" '/^<!-- iris-legacy:begin/ { while ((getline l < b) > 0) print l; skip = 1; next }
                       /^<!-- iris-legacy:end -->/ { skip = 0; next } !skip' "$ROOT/CLAUDE.md" >"$ROOT/CLAUDE.md.tmp" &&
      mv "$ROOT/CLAUDE.md.tmp" "$ROOT/CLAUDE.md"
    wrote+=("CLAUDE.md (legacy block replaced)")
  elif [[ -f "$ROOT/CLAUDE.md" ]]; then
    { echo; cat "$block"; } >>"$ROOT/CLAUDE.md"; wrote+=("CLAUDE.md (legacy block appended)")
  else
    cat "$block" >"$ROOT/CLAUDE.md"; wrote+=(CLAUDE.md)
  fi
  rm -f "$block"

  # .gitignore lines
  local g="$ROOT/.gitignore" line added=0
  while IFS= read -r line; do
    [[ -n "$line" && "$line" != \#* ]] || continue
    [[ -f "$g" ]] && grep -qxF -- "$line" "$g" && continue
    [[ $added == 1 ]] || { [[ -s "$g" ]] && echo >>"$g"; echo "# iris-legacy" >>"$g"; }
    echo "$line" >>"$g"; added=1
  done <"$TPL/gitignore"
  [[ $added == 1 ]] && wrote+=(".gitignore (lines added)")

  # What iris-dev's config should say for the legacy pack.
  jq -e '(.packs // []) | index("legacy")' "$RUNTIME" >/dev/null ||
    notes+=("iris-dev's runtime config does not list the legacy pack: run /iris-dev:bootstrap again with it (--pack legacy), so the MCP server serves the routine and global tools.")
  jq -e '.uploadOnSave == true' "$RUNTIME" >/dev/null ||
    notes+=("upload-on-save is off in .claude/iris-dev.json: the legacy workflow edits files and lets iris-dev's hook compile them. Turn it on unless the code is changed only through the MCP (the inside layout).")
  ((${#dirs[@]})) || notes+=("no source directories in .claude/iris-dev.json: the lint hook has nothing to check.")
  local n; n=$(jq '.convert.headerless + .convert.studioXml + .convert.roExports | length' <<<"$d")
  [[ $n -gt 0 ]] && notes+=("$n file(s) to convert first: init.sh convert")

  printf 'wrote %s\n' "${wrote[@]}"
  ((${#notes[@]})) && printf 'Note: %s\n' "${notes[@]}"
  return 0
}

baseline() {
  pack_on || die "run 'init.sh write' first"
  local dirs=() d ascot smells gm out="$ROOT/.claude/iris-legacy-baseline.json"
  while IFS= read -r d; do [[ -n "$d" ]] && dirs+=("$d"); done < <(source_dirs)
  ascot=$("$KIT/scripts/lint.sh" 2>/dev/null | grep -oE '^(error|warning|information|hint): .*\[A[0-9]+\]' | grep -oE 'A[0-9]+' | sort | uniq -c |
          awk '{ printf "%s\"%s\":%s", (NR > 1 ? "," : ""), $2, $1 }')
  if [[ -x "$BIN/ast-grep" ]]; then
    smells=$(cd "$ROOT" && "$BIN/ast-grep" scan -c "$(sg_config)" --custom-languages allow --json=compact "${dirs[@]}" 2>/dev/null |
             jq -c 'group_by(.ruleId) | map({key: .[0].ruleId, value: length}) | from_entries')
  fi
  gm=$("$KIT/scripts/globalmap.sh" --json 2>/dev/null | jq -c '{files: (.files | length), references: (.references | length),
        globals: (.references | map(select(.glob != "")) | group_by(.glob) | map({key: .[0].glob, value: length}) | from_entries)}')
  jq -n --argjson a "{${ascot}}" --argjson s "${smells:-null}" --argjson g "${gm:-null}" \
    --arg date "$(date +%Y-%m-%d)" --slurpfile v "$KIT/versions.json" '{
      date: $date,
      tools: ($v[0] | with_entries(.value = .value.version)),
      ascot: $a, smells: $s, globalMap: $g
    }' >"$out"
  say "baseline written to ${out#"$ROOT"/}"
  jq . "$out"
}

# ---------------------------------------------------------------------------------------------
case "$CMD" in
  detect) detect ;;
  convert) convert "$@" ;;
  write) write "$@" ;;
  baseline) baseline ;;
  *) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
