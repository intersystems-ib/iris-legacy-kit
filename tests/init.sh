#!/usr/bin/env bash
# init tests: detect, convert, write (the legacy layer over an iris-dev runtime config), refusals,
# idempotence and the baseline, on clean copies of the OMS fixture's src/, in throwaway git
# repos. Prints PASS/FAIL per check.
#
# Needs the tools kept in .test-data (see tests/hooks.sh); never downloads anything.
set -uo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
PLUGIN="$KIT/plugins/iris-legacy"
B="$PLUGIN/scripts/init.sh"
export CLAUDE_PLUGIN_DATA="${IRIS_LEGACY_TEST_DATA:-$KIT/.test-data}"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/iris-legacy-init.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
fails=0 skips=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
skip() { echo "SKIP $1"; skips=$((skips + 1)); }

"$PLUGIN/scripts/setup.sh" --check >/dev/null 2>&1 || {
  echo "FAIL tools missing in $CLAUDE_PLUGIN_DATA. Install them once with:"
  echo "  CLAUDE_PLUGIN_DATA=\"$CLAUDE_PLUGIN_DATA\" $PLUGIN/scripts/setup.sh"; exit 1; }

# fresh NAME: a git repo with a clean copy of the fixture's src/, as CLAUDE_PROJECT_DIR
fresh() {
  P="$WORK/$1"; mkdir -p "$P" && cp -R "$KIT/tests/fixtures/oms/src" "$P/" && git -C "$P" init -q
  export CLAUDE_PROJECT_DIR="$P"
}
# runtime [PACKS_JSON [UPLOAD]]: what /iris-dev:bootstrap would have written
runtime() {
  mkdir -p "$P/.claude"
  printf 'host = "localhost"\nweb_port = 1\nnamespace = "OMS"\n' >"$P/.iris-agentic-dev.toml"
  jq -n --argjson p "${1:-[\"legacy\"]}" --argjson u "${2:-true}" \
    '{sourceDirs: ["src"], environment: "existing", sourceControl: "client", packs: $p, uploadOnSave: $u, tests: {package: "OM.Test"}}' >"$P/.claude/iris-dev.json"
}
left_tokens() { grep -rlE '__[A-Z_]+__' "$P" --exclude-dir=.git --exclude-dir=src 2>/dev/null; }

echo "== detect"
fresh detect
"$B" detect >"$WORK/d.json" 2>"$WORK/d.err"
check "detect prints JSON" 'jq -e . "$WORK/d.json" >/dev/null'
check "source dir: src" '[[ $(jq -c .sourceDirs "$WORK/d.json") == "[\"src\"]" ]]'
check "15 routines, 7 classes" '[[ $(jq -c "[.files.routines, .files.classes]" "$WORK/d.json") == "[15,7]" ]]'
check "test package OM.Test" '[[ $(jq -r .tests.package "$WORK/d.json") == OM.Test ]]'
check "error trap ERR^OMUTL, %ETN log" '[[ $(jq -c "[.errors.trap, .errors.etn]" "$WORK/d.json") == "[\"ERR^OMUTL\",true]" ]]'
check "U=\"^\" convention found" '[[ $(jq -r .uCaret "$WORK/d.json") == true ]]'
check "nothing to convert, nothing existing" '[[ $(jq -c "[.convert[] | length] + [.existing | length]" "$WORK/d.json") == "[0,0,0,0]" ]]'
check "no iris-dev runtime yet: runtime is null" '[[ $(jq -c .runtime "$WORK/d.json") == null ]]'
runtime
check "with iris-dev's config: its source dirs, packs, upload and test package" '[[ $("$B" detect | jq -c .runtime) == "{\"sourceDirs\":[\"src\"],\"packs\":[\"legacy\"],\"uploadOnSave\":true,\"testPackage\":\"OM.Test\"}" ]]'
rm -rf "$P/.claude" "$P/.iris-agentic-dev.toml"
check "detect wrote nothing" '[[ -z "$(git -C "$P" status --porcelain | grep -v "^?? src/")" ]]'

echo "== convert"
fresh convert
mkdir -p "$P/legacy"
printf ' ; old routine, no header\nOLDRTN ;\n s U="^" w $P(^G(1),U,1),!\n q\n' >"$P/legacy/OLDRTN.rtn"
cat >"$P/legacy/export.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<Export generator="IRIS" version="26">
<Routine name="XMLRTN" type="MAC" languagemode="0"><![CDATA[
XMLRTN ; from an XML export
 write "hi",!
 quit
]]></Routine>
<Routine name="XMLINC" type="INC"><![CDATA[
#define ONE 1
]]></Routine>
<Class name="Demo.FromXml">
<Super>%RegisteredObject</Super>
</Class>
</Export>
EOF
"$B" convert >"$WORK/c1" 2>&1
check "dry run lists the header and the XML routines" 'grep -q "would add a ROUTINE OLDRTN header" "$WORK/c1" && grep -q "(2 routines)" "$WORK/c1"'
check "dry run changes nothing" '[[ -f "$P/legacy/OLDRTN.rtn" && ! -e "$P/legacy/OLDRTN.mac" && ! -d "$P/legacy/export" ]]'
check "XML classes reported as needing IRIS" 'grep -q "needs IRIS: legacy/export.xml has 1 classes" "$WORK/c1"'
"$B" convert --apply >"$WORK/c2" 2>&1
check "headerless .rtn becomes .mac with a header" '[[ ! -e "$P/legacy/OLDRTN.rtn" && "$(head -1 "$P/legacy/OLDRTN.mac")" == "ROUTINE OLDRTN" ]] && sed -n 2p "$P/legacy/OLDRTN.mac" | grep -q "old routine"'
check "XML routine extracted, header then code" '[[ "$(sed -n "1p;2p" "$P/legacy/export/XMLRTN.mac" | tr "\n" "|")" == "ROUTINE XMLRTN|XMLRTN ; from an XML export|" ]]'
check "XML include extracted with its type" '[[ "$(head -1 "$P/legacy/export/XMLINC.inc")" == "ROUTINE XMLINC [Type=INC]" ]]'
check "detect now finds legacy/ as a source dir" '[[ $("$B" detect | jq -c ".sourceDirs") == "[\"legacy\",\"src\"]" ]]'

echo "== write"
fresh write
"$B" write >"$WORK/w0" 2>&1; rc=$?
check "no iris-dev runtime: refused, naming /iris-dev:bootstrap" '[[ $rc != 0 ]] && grep -q "/iris-dev:bootstrap" "$WORK/w0" && [[ ! -e "$P/.claude/iris-legacy.json" && ! -e "$P/CLAUDE.md" ]]'
runtime
printf '# OMS\n\n<!-- iris-dev:begin. x -->\nruntime block\n<!-- iris-dev:end -->\n' >"$P/CLAUDE.md"
"$B" write >"$WORK/w1" 2>&1; rc=$?
check "write succeeds" '[[ $rc == 0 ]]'
check "iris-legacy.json: the detected trap and the %ETN log" '[[ $(jq -c . "$P/.claude/iris-legacy.json") == "{\"errors\":{\"trap\":\"ERR^OMUTL\",\"log\":\"^ERRORS\"}}" ]]'
check "legacy block appended after iris-dev's, which is untouched" '[[ $(grep -n "iris-dev:end\|iris-legacy:begin" "$P/CLAUDE.md" | cut -d: -f1 | tr "\n" " ") =~ ^([0-9]+)\ ([0-9]+)\ $ ]] && (( BASH_REMATCH[1] < BASH_REMATCH[2] )) && grep -qx "runtime block" "$P/CLAUDE.md"'
blk() { sed -n "/^<!-- iris-legacy:begin/,/^<!-- iris-legacy:end -->/p" "$P/CLAUDE.md"; }
check "block: no tokens or tags left" '[[ -z "$(left_tokens)" ]] && ! blk | grep -qE "^<!--/?[a-z]+-->$"'
check "block: the error log section names the trap, the global and the namespace" 'blk | grep -q "traps errors with \`ERR^OMUTL\`" && blk | grep -q "global \`^ERRORS\` in \`OMS\`" && blk | grep -q "set d=\$order(^ERRORS(\"\"),-1)"'
check "block: the U=\"^\" note" 'blk | grep -q "expect \`U=\"^\"\`"'
check "block: the test package from iris-dev's config" 'blk | grep -q "subclasses in\$" && blk | grep -q "^  \`OM.Test\`;"'
check "block: the source dirs" 'blk | grep -q "ObjectScript in \`src/\`"'
check ".gitignore: the findings ledger" 'grep -qx ".claude/kit-findings.jsonl" "$P/.gitignore" && grep -qx ".claude/kit-findings/" "$P/.gitignore"'
check "no notes: legacy is a pack, upload is on" '! grep -q "^Note:" "$WORK/w1"'

echo "== write again: nothing changes"
cp -R "$P" "$WORK/before"
"$B" write >/dev/null 2>&1
check "second write: same files" 'diff -r -x .git "$WORK/before" "$P" >/dev/null'

echo "== write over a migrated iris-legacy 0.x project"
fresh migrated
runtime
mkdir -p "$P/.claude"
echo '{"errors": {"trap": "ERR^X", "log": "^XLOG"}, "lint": {"smells": false}, "report": {"maxPerDay": 1}, "sourceDirs": ["src"], "toolset": "routines"}' >"$P/.claude/iris-legacy.json"
printf '<!-- iris-legacy:begin. Written by /iris-legacy:bootstrap -->\nOLD RUNTIME TEXT about iris-legacy-conflicts\n<!-- iris-legacy:end -->\n\nProject notes.\n' >"$P/CLAUDE.md"
"$B" write >"$WORK/m1" 2>&1
check "kept trap, log, lint and report; dropped the runtime keys" '[[ $(jq -c . "$P/.claude/iris-legacy.json") == "{\"errors\":{\"trap\":\"ERR^X\",\"log\":\"^XLOG\"},\"lint\":{\"smells\":false},\"report\":{\"maxPerDay\":1}}" ]]'
check "old 0.x block replaced, notes kept" '! grep -q "OLD RUNTIME TEXT" "$P/CLAUDE.md" && grep -q "Written by /iris-legacy:init" "$P/CLAUDE.md" && grep -qx "Project notes." "$P/CLAUDE.md"'
check "block uses the kept log global" 'blk | grep -q "global \`^XLOG\` in \`OMS\`"'
"$B" write --error-trap 'TRAP^Y' --error-log '^YLOG' >/dev/null 2>&1
check "--error-trap and --error-log override" '[[ $(jq -c .errors "$P/.claude/iris-legacy.json") == "{\"trap\":\"TRAP^Y\",\"log\":\"^YLOG\"}" ]]'

echo "== write: no trap found, interop-only runtime"
fresh notrap
perl -0pi -e 's/\$Z?T(RAP)?="[^"]+"//gi; s/(BACK|LOG)\^%ETN//gi' "$P"/src/rtn/*.mac
runtime '["interop"]' false
"$B" write >"$WORK/n1" 2>&1
check "no errors key when nothing was found" '[[ $(jq -c . "$P/.claude/iris-legacy.json") == "{}" ]]'
check "block: no error log section" '! blk | grep -q "application error log" && blk | grep -q "LABEL+n^RTN"'
check "notes: the legacy pack is missing from iris-dev's packs, and upload is off" 'grep -q "^Note: .*does not list the legacy pack" "$WORK/n1" && grep -q "^Note: upload-on-save is off" "$WORK/n1"'

echo "== write: a trap without %ETN"
fresh noetn
perl -0pi -e 's/(BACK|LOG)\^%ETN/QUIT/gi' "$P"/src/rtn/*.mac
runtime
"$B" write >/dev/null 2>&1
check "the trap recorded, no log" '[[ $(jq -c .errors "$P/.claude/iris-legacy.json") == "{\"trap\":\"ERR^OMUTL\"}" ]]'
check "block: no error log section without a log global" '! blk | grep -q "application error log"'

echo "== refusals"
fresh refuse
runtime
"$B" write --error-log 'ERRORS' >"$WORK/r1" 2>&1; rc=$?
check "an error log that is not a global" '[[ $rc != 0 ]] && grep -q "a global such as" "$WORK/r1" && [[ ! -e "$P/.claude/iris-legacy.json" ]]'
"$B" write --error-trap 'x"; rm -rf /' >"$WORK/r2" 2>&1; rc=$?
check "an error trap with odd characters" '[[ $rc != 0 ]] && grep -q "a label reference" "$WORK/r2"'
echo '{ not json' >"$P/.claude/iris-dev.json"
"$B" write >"$WORK/r3" 2>&1; rc=$?
check "an unreadable iris-dev.json" '[[ $rc != 0 ]] && grep -q "not valid JSON" "$WORK/r3"'
rm -rf "$WORK/nogit"; mkdir -p "$WORK/nogit"; P="$WORK/nogit"; export CLAUDE_PROJECT_DIR="$P"
"$B" write >"$WORK/r4" 2>&1; rc=$?
check "not a git repository" '[[ $rc != 0 ]] && grep -q "not a git repository" "$WORK/r4"'

echo "== baseline"
fresh base
runtime
"$B" write >/dev/null 2>&1
if command -v uv >/dev/null; then
  "$B" baseline >"$WORK/b1" 2>&1; rc=$?
  check "baseline written" '[[ $rc == 0 ]] && jq -e . "$P/.claude/iris-legacy-baseline.json" >/dev/null'
  check "no ascot finding on the unchanged code" '[[ $(jq -c .ascot "$P/.claude/iris-legacy-baseline.json") == "{}" ]]'
  check "smells counted by rule (11)" '[[ $(jq "[.smells[]] | add" "$P/.claude/iris-legacy-baseline.json") == 11 ]]'
  check "global references counted (212 in 22 files)" '[[ $(jq -c "[.globalMap.files, .globalMap.references]" "$P/.claude/iris-legacy-baseline.json") == "[22,212]" ]]'
else
  skip "baseline (no uv)"
fi

echo "TESTS: $fails failed, $skips skipped"
exit $((fails > 0))
