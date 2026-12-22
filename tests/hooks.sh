#!/usr/bin/env bash
# Lint hook tests: the legacy pack's lint hook and smell rules, on a copy of the OMS demo code
# (tests/fixtures/oms). The lint cases are the scripted agent mistakes from the OMS evaluation:
# each one must be reported, and the unmodified code must stay silent. The upload and compile of
# an edit are iris-dev's, and tested there.
#
#   tests/hooks.sh
#
# The tools are downloaded once into .test-data/ (gitignored) and kept; this test only checks
# that they are there and never downloads or installs anything:
#   CLAUDE_PLUGIN_DATA="$PWD/.test-data" plugins/iris-legacy/scripts/setup.sh     # once
set -uo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
P="$KIT/plugins/iris-legacy"
export CLAUDE_PLUGIN_DATA="${IRIS_LEGACY_TEST_DATA:-$KIT/.test-data}"
if ! "$P/scripts/setup.sh" --check >/dev/null 2>&1; then
  echo "FAIL tools missing in $CLAUDE_PLUGIN_DATA. Install them once with:"
  echo "  CLAUDE_PLUGIN_DATA=\"$CLAUDE_PLUGIN_DATA\" $P/scripts/setup.sh"
  exit 1
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/iris-legacy-hooks.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
PROJ="$WORK/proj"
cp -R "$KIT/tests/fixtures/oms" "$PROJ"
# core.autocrlf false: the fixture keeps LF on Windows too, where the runner's git would check
# files out with CRLF after a reset (the CRLF cases below make their own).
(cd "$PROJ" && git init -q && git config core.autocrlf false && git add -A \
   && git -c user.name=test -c user.email=test@example.com commit -qm fixture)
PROJ="$(cd "$PROJ" && pwd -P)"
export CLAUDE_PROJECT_DIR="$PROJ"

fails=0
payload() { jq -nc --arg f "$1" --arg s "${SID:-}" '{tool_name: "Edit", tool_input: {file_path: $f}} + (if $s == "" then {} else {session_id: $s} end)'; }
# HOME is a scratch directory: ascot keeps what it downloads in ~/.ascot, so an empty one at the
# end shows that it read the pinned declarations and fetched nothing.
mkdir -p "$WORK/home"
run() {  # run SCRIPT FILE [ARG]: sets RC, OUT, ERR
  payload "$1" >/dev/null
  payload "$2" | HOME="$WORK/home" "$P/scripts/$1" ${3:+"$3"} >"$WORK/out" 2>"$WORK/err"
  RC=$?; OUT=$(cat "$WORK/out"); ERR=$(cat "$WORK/err")
}
lint() { run lint.sh "$PROJ/$1" --hook; }
reset() { (cd "$PROJ" && git checkout -q -- . && git clean -qfd); }
expect() {  # expect NAME RC [REGEX...]: every REGEX must match stdout+stderr
  local name=$1 want=$2 ok=1; shift 2
  [[ "$RC" == "$want" ]] || ok=0
  for re in "$@"; do grep -qE -- "$re" <<<"$OUT"$'\n'"$ERR" || ok=0; done
  if ((ok)); then echo "PASS $name"; else
    echo "FAIL $name (exit $RC, wanted $want)"; printf '%s\n%s\n' "$OUT" "$ERR" | sed 's/^/    /' | head -15
    fails=$((fails + 1))
  fi
}
edit() { (cd "$PROJ" && perl -pi -e "$2" "$1"); }

echo "== lint hook"
lint src/rtn/OMORDL.mac;                 expect "unmodified code is silent" 0
edit src/rtn/OMORDL.mac 's/^PRT ;/PRTHDR ;/'
lint src/rtn/OMORDL.mac;                 expect "renamed label: caller in the same routine" 2 'OMORDL\.mac:16:.*A6851'; reset
edit src/rtn/OMORDL.mac 's/^BYDATE ;/BYDAY ;/'
lint src/rtn/OMORDL.mac;                 expect "renamed label: callers in other files" 2 'OMORDL\.mac:16:.*A6851' 'OMRPT\.mac:21:.*A6851' 'Order\.cls:34:.*A6851'; reset
edit src/rtn/OMCUST.mac 's/^ D AUD\^OMUTL\("CUST-DEL",CID\)/ D AUDD^OMUTL("CUST-DEL",CID)/'
lint src/rtn/OMCUST.mac;                 expect "misspelt label in another routine" 2 'OMCUST\.mac:.*A6851'; reset
# Unreported until ascot 0.5.0 fixed intersystems-community/ascot#136 (nothing after a stand-alone
# ELSE was checked).
edit src/rtn/OMCUST.mac 's/^ D UNIDX\(CID\)/ D UNIDXX(CID)/'
lint src/rtn/OMCUST.mac;                 expect "misspelt label after a stand-alone ELSE (ascot#136)" 2 'OMCUST\.mac:62:.*A6851'; reset
edit src/rtn/OMCUST.mac 's/^ D AUD\^OMUTL\("CUST-DEL",CID\)/ D AUD^OMUTLX("CUST-DEL",CID)/'
lint src/rtn/OMCUST.mac;                 expect "call to a missing routine" 2 "OMCUST\\.mac:.*routine 'OMUTLX'.*A4439"; reset
edit src/rtn/OMCUST.mac 's/^ D AUD\^OMUTL\("CUST-DEL",CID\)/ D AUD^%ZSITE("CUST-DEL",CID)/'
lint src/rtn/OMCUST.mac;                 expect "a % routine (site code in %SYS) is not reported" 0; reset
edit src/rtn/OMCUST.mac 's/^ K \^CUST\(CID\)$/ K ^CUST(CID/'
lint src/rtn/OMCUST.mac;                 expect "unbalanced parenthesis" 2 'A1727'; reset
edit src/rtn/OMCUST.mac 's/^ K \^CUST\(CID\)$/ K ^CUST(\$TRX(CID))/'
lint src/rtn/OMCUST.mac;                 expect "unknown function" 2 'A3850'; reset
edit src/rtn/OMPRICE.mac 's/\$\$DISC\(qty\)/\$\$DISC(qty, cid)/'
lint src/rtn/OMPRICE.mac;                expect "too many arguments" 2 'A5523'; reset
edit src/cls/OM/API/Order.cls 's/do SHIP\^OMORD/do SHIPP^OMORD/'
lint src/cls/OM/API/Order.cls;           expect "missing label called from a class" 2 'Order\.cls:.*A6851'; reset
edit src/cls/OM/API/Order.cls 's/quit \.\.Collect\(\)/quit ..Colect()/ if $. == 35'
lint src/cls/OM/API/Order.cls;           expect "misspelt class method" 2 'A3139'; reset
edit src/rtn/OMSTOCK.mac "s/^    else  quit 0\$/    if '\\\$test { trollback 1  quit 0 }/; s/qoh - qty/qoh - qtty/"
lint src/rtn/OMSTOCK.mac;                expect "undefined variable after the ELSE rewrite" 2 'qtty.*A7095'; reset
edit src/rtn/OMSTOCK.mac "s/^    else  quit 0\$/    if '\\\$test { trollback 1  quit 0 }/"
lint src/rtn/OMSTOCK.mac;                expect "removing a smell is silent" 0; reset
edit src/rtn/OMORD.mac 'print " S \$P(^(ORD),U,5)=\"\"\n L +^SORD(ORD)\n" if $. == 13'
lint src/rtn/OMORD.mac;                  expect "added smells are reported" 2 'Legacy smells added to src/rtn/OMORD\.mac' 'line 13: naked-global-reference' 'line 14: lock-without-timeout'
[[ $(grep -c '^line ' <<<"$ERR") -eq 2 ]] && echo "PASS only the two added smells" || { echo "FAIL only the two added smells"; fails=$((fails + 1)); }
reset
edit src/rtn/OMORDL.mac 's/^PRT ;/PRTHDR ;/'
run lint.sh "$PROJ/README.md" --hook;    expect "non-ObjectScript file is ignored" 0
mkdir -p "$PROJ/tools"; printf 'ROUTINE ZZOUT\nZZOUT Q\n' >"$PROJ/tools/ZZOUT.mac"
run lint.sh "$PROJ/tools/ZZOUT.mac" --hook; expect "file outside the source dirs is ignored" 0
mv "$PROJ/.claude/iris-legacy.json" "$WORK/conf.json"
lint src/rtn/OMORDL.mac;                 expect "no legacy config (iris-dev alone): the lint hook stays out of the way" 0
mv "$WORK/conf.json" "$PROJ/.claude/iris-legacy.json"
mv "$PROJ/.claude/iris-dev.json" "$WORK/rt.json"
echo '{"sourceDirs": ["src"]}' >"$PROJ/.claude/iris-legacy.json"
lint src/rtn/OMORDL.mac;                 expect "an iris-legacy 0.x project, not migrated: the lint hook stays out of the way" 0
RC=0; (cd "$PROJ" && HOME="$WORK/home" "$P/scripts/lint.sh" >"$WORK/out" 2>"$WORK/err") || RC=$?; OUT=$(cat "$WORK/out"); ERR=$(cat "$WORK/err")
expect "an iris-legacy 0.x project: on-demand lint refuses, naming the bootstrap and init" 2 'not set up for the legacy pack' '/iris-dev:bootstrap, then /iris-legacy:init'
mv "$WORK/rt.json" "$PROJ/.claude/iris-dev.json"; reset
edit src/rtn/OMORDL.mac 's/^PRT ;/PRTHDR ;/'
jq '.sourceDirs = ["elsewhere"]' "$PROJ/.claude/iris-dev.json" >"$WORK/c" && cp "$WORK/c" "$PROJ/.claude/iris-dev.json"
lint src/rtn/OMORDL.mac;                 expect "the source dirs come from iris-dev's config" 0
reset
CLAUDE_PLUGIN_DATA="$WORK/empty" lint src/rtn/OMORDL.mac; expect "tools missing: lint stays silent" 0
jq '.lint = {"ascot": false}' "$PROJ/.claude/iris-legacy.json" >"$WORK/c" && cp "$WORK/c" "$PROJ/.claude/iris-legacy.json"
lint src/rtn/OMORDL.mac;                 expect "lint.ascot false switches ascot off" 0
reset
jq '.lint.ascotIris = ["missing.d.json"]' "$PROJ/.claude/iris-legacy.json" >"$WORK/c" && cp "$WORK/c" "$PROJ/.claude/iris-legacy.json"
lint src/rtn/OMORDL.mac;                 expect "ascot failing is a note, not a block" 0 'Static check incomplete: ascot did not run: .*missing\.d\.json'
RC=0; (cd "$PROJ" && HOME="$WORK/home" "$P/scripts/lint.sh" >"$WORK/out" 2>"$WORK/err") || RC=$?; OUT=$(cat "$WORK/out"); ERR=$(cat "$WORK/err")
expect "lint.sh exits 2 when ascot did not run" 2 'ascot did not run'
reset
# IRIS's library classes (Ens*, HS*) are not in the pack's declarations: without the project's
# own, their uses are left out and counted, and a real error beside them still blocks.
mkdir -p "$PROJ/src/cls/HOSP/BO"
# (ascot checks no body of a method whose signature names a class it cannot find: the real error
# and the macros are in methods of their own.)
cat >"$PROJ/src/cls/HOSP/BO/Cust.cls" <<'EOF'
Class HOSP.BO.Cust Extends Ens.BusinessOperation
{

Method OnMessage(pReq As EnsLib.HL7.Message, Output pResp As Ens.Response) As %Status
{
    Quit ..Check(pReq.GetValueAt("PID:3.1"))
}

Method Check(mrn As %String) As %Status
{
    $$$LOGINFO("customer")
    If mrn = "" Quit $$$ERROR($$$EnsErrGeneral, "no MRN")
    Quit $$$OK
}

ClassMethod Make() As %RegisteredObject
{
    Quit ##class(Nope.Gone).%New()
}

}
EOF
lint src/cls/HOSP/BO/Cust.cls;            expect "library uses left out, a real missing class still blocks" 2 "Nope\.Gone.*A8061" 'did not check [1-9][0-9]* use\(s\) of IRIS library classes'
lacks() { if grep -qE -- "$2" <<<"$OUT"$'\n'"$ERR"; then echo "FAIL $1"; fails=$((fails + 1)); else echo "PASS $1"; fi; }
lacks "no report of EnsLib, EnsErrGeneral or LOGINFO" "EnsLib\.HL7\.Message'|'EnsErrGeneral'|'LOGINFO'"
edit src/cls/HOSP/BO/Cust.cls 's/Nope\.Gone/%Library.RegisteredObject/'
lint src/cls/HOSP/BO/Cust.cls;            expect "library uses only: a note, not a block" 0 'additionalContext.*did not check [1-9][0-9]* use'
# Once per session: the same note on every save was noise (campaign B3).
rm -f "$CLAUDE_PLUGIN_DATA/lint-note-session"
SID=s1 lint src/cls/HOSP/BO/Cust.cls;     expect "a session's first save: the note" 0 'additionalContext.*did not check [1-9][0-9]* use'
SID=s1 lint src/cls/HOSP/BO/Cust.cls;     expect "its second save: no output at all" 0
lacks "... and no note" 'did not check'
SID=s2 lint src/cls/HOSP/BO/Cust.cls;     expect "another session: the note again" 0 'additionalContext.*did not check [1-9][0-9]* use'
rm -f "$CLAUDE_PLUGIN_DATA/lint-note-session"
mkdir -p "$PROJ/src/cls/HOSP/Util"
printf 'Class HOSP.Util.Plain Extends %%RegisteredObject\n{\n\nClassMethod X() As %%Status\n{\n    Quit $$$NOPEMACRO\n}\n\n}\n' >"$PROJ/src/cls/HOSP/Util/Plain.cls"
lint src/cls/HOSP/Util/Plain.cls;         expect "an undefined macro in a file that uses no library class still blocks" 2 "Plain\.cls:.*NOPEMACRO.*A2797"
rm -f "$PROJ/src/cls/HOSP/Util/Plain.cls"
edit src/cls/HOSP/BO/Cust.cls 's/%Library\.RegisteredObject\)/Nope.Gone)/'
jq --arg d "$CLAUDE_PLUGIN_DATA/ascot/declarations.d.json.gz" '.lint.ascotIris = [$d]' "$PROJ/.claude/iris-legacy.json" >"$WORK/c" && cp "$WORK/c" "$PROJ/.claude/iris-legacy.json"
lint src/cls/HOSP/BO/Cust.cls;            expect "with the project's own declarations nothing is left out" 2 "(EnsLib\.HL7\.Message'|'LOGINFO'|'EnsErrGeneral')" "Nope\.Gone"
lacks "and no note" 'did not check'
reset

echo "== SARIF"
sarif() { RC=0; (cd "$PROJ" && HOME="$WORK/home" "$P/scripts/lint.sh" --sarif >"$WORK/out" 2>"$WORK/err") || RC=$?; OUT=$(cat "$WORK/out"); ERR=$(cat "$WORK/err"); }
sarif;                                   expect "unmodified code: SARIF with no results" 0
jq -e '.version == "2.1.0" and ([.runs[].results[]] | length) == 0' "$WORK/out" >/dev/null && echo "PASS SARIF 2.1.0, empty" || { echo "FAIL SARIF 2.1.0, empty"; fails=$((fails + 1)); }
edit src/rtn/OMORDL.mac 's/^BYDATE ;/BYDAY ;/'
sarif;                                   expect "renamed label: SARIF exits 1" 1
jq -e '[.runs[].results[] | select(.ruleId == "A6851")] | length == 3' "$WORK/out" >/dev/null && echo "PASS SARIF holds the three broken callers" || { echo "FAIL SARIF holds the three broken callers"; fails=$((fails + 1)); }
reset
[[ ! -e "$WORK/home/.ascot" ]] && echo "PASS ascot downloaded nothing (no ~/.ascot)" || { echo "FAIL ascot downloaded into ~/.ascot"; fails=$((fails + 1)); }

echo "== CRLF line ends (a Windows checkout with core.autocrlf)"
crlf() { perl -pi -e 's/\r?\n/\r\n/' "$PROJ/$1"; }
crlf src/rtn/OMORD.mac; crlf src/rtn/OMORDL.mac
lint src/rtn/OMORD.mac;                  expect "unchanged routines with CRLF are silent" 0
edit src/rtn/OMORD.mac 'print " S \$P(^(ORD),U,5)=\"\"\r\n L +^SORD(ORD)\r\n" if $. == 13'
lint src/rtn/OMORD.mac;                  expect "CRLF: added smells are reported" 2 'line 13: naked-global-reference' 'line 14: lock-without-timeout'
[[ $(grep -c '^line ' <<<"$ERR") -eq 2 ]] && echo "PASS CRLF: only the two added smells" || { echo "FAIL CRLF: only the two added smells"; fails=$((fails + 1)); }
reset
crlf src/rtn/OMORDL.mac; edit src/rtn/OMORDL.mac 's/^BYDATE ;/BYDAY ;/'
lint src/rtn/OMORDL.mac;                 expect "CRLF: renamed label, callers reported" 2 'OMORDL\.mac:16:.*A6851'; reset

echo "== Windows paths"
# Claude Code on Windows puts C:/... paths in the environment and C:\... paths in the hook input.
if [[ -n "$(source "$P/scripts/common.sh" && echo "$WINDOWS")" ]]; then
  win() { CLAUDE_PROJECT_DIR="$(cygpath -m "$PROJ")" CLAUDE_PLUGIN_DATA="$(cygpath -m "$CLAUDE_PLUGIN_DATA")" \
            run "$1" "$(cygpath -w "$PROJ/$2")" ${3:+"$3"}; }
  edit src/rtn/OMORDL.mac 's/^BYDATE ;/BYDAY ;/'
  win lint.sh src/rtn/OMORDL.mac --hook; expect "lint: callers reported" 2 'OMORDL\.mac:16:.*A6851' 'OMRPT\.mac:21:.*A6851'; reset
  edit src/rtn/OMORD.mac 'print " S \$P(^(ORD),U,5)=\"\"\n L +^SORD(ORD)\n" if $. == 13'
  win lint.sh src/rtn/OMORD.mac --hook;  expect "lint: added smells reported" 2 'Legacy smells added to src/rtn/OMORD\.mac' 'line 13: naked-global-reference'; reset
else
  echo "SKIP Windows paths: not Git Bash"
fi

echo "== smell rules"
cfg=$(source "$P/scripts/common.sh" && sg_config)
RC=0; OUT=$("$CLAUDE_PLUGIN_DATA/bin/ast-grep" test -c "$cfg" --custom-languages allow --skip-snapshot-tests 2>&1); RC=$?
expect "rule tests pass" 0

echo "TESTS: $fails failed"
exit $((fails > 0))
