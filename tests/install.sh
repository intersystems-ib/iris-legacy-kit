#!/usr/bin/env bash
# Install test: in a throwaway project, add a throwaway marketplace that lists this checkout's
# iris-legacy and a stand-in iris-dev, install iris-legacy alone at project scope, and check that
# Claude Code brings iris-dev with it (plugin.json "dependencies") and sees the pack's
# components; then remove both. The user's own settings are not touched.
set -uo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/iris-legacy-install.XXXXXX")
PROJ="$WORK/proj" MKT="$WORK/mkt" NAME=iris-legacy-install-test
cleanup() {
  (cd "$PROJ" 2>/dev/null && { claude plugin uninstall "iris-legacy@$NAME" --scope project
   claude plugin uninstall "iris-dev@$NAME" --scope project
   claude plugin marketplace remove "$NAME" --scope project; } >/dev/null 2>&1)
  rm -rf "$WORK"
}
trap cleanup EXIT
fails=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }

mkdir -p "$MKT/.claude-plugin" "$MKT/plugins/iris-dev/.claude-plugin" "$PROJ"
cp -R "$KIT/plugins/iris-legacy" "$MKT/plugins/"
jq -n --arg n "$NAME" '{name: $n, owner: {name: "test"}, plugins: [
    {name: "iris-dev", source: "./plugins/iris-dev", description: "stand-in runtime"},
    {name: "iris-legacy", source: "./plugins/iris-legacy", description: "this checkout"}]}' >"$MKT/.claude-plugin/marketplace.json"
echo '{"name": "iris-dev", "version": "1.0.0", "description": "stand-in for the iris-dev runtime"}' >"$MKT/plugins/iris-dev/.claude-plugin/plugin.json"

cd "$PROJ" && git init -q
user_settings() { cat "$HOME/.claude/settings.json" 2>/dev/null | cksum; }
before=$(user_settings)
check "marketplace added at project scope" 'claude plugin marketplace add "$MKT" --scope project >"$WORK/m.out" 2>&1'
check "iris-legacy installed at project scope" 'claude plugin install "iris-legacy@$NAME" --scope project >"$WORK/i.out" 2>&1'
cat "$WORK/m.out" "$WORK/i.out"
check "project settings enable iris-legacy" 'jq -e --arg p "iris-legacy@$NAME" ".enabledPlugins[\$p] == true" .claude/settings.json >/dev/null'
claude plugin list >"$WORK/l.out" 2>&1
check "iris-dev came with it, as a dependency" 'grep -q "iris-dev@$NAME" "$WORK/l.out"'
check "user settings untouched" '[[ "$(user_settings)" == "$before" ]]'
claude plugin details iris-legacy >"$WORK/d.out" 2>&1
cat "$WORK/d.out"
check "details list the skills" 'for s in legacy-routines-globals setup lint init map-globals characterize report-upstream; do grep -q "$s" "$WORK/d.out" || exit 1; done'
check "details list no bootstrap skill (iris-dev has it)" '! grep -q "bootstrap" "$WORK/d.out"'
check "details list the SessionStart and PostToolUse hooks" 'grep -qi "SessionStart" "$WORK/d.out" && grep -q "PostToolUse" "$WORK/d.out"'
check "details list no MCP server (iris-dev has it)" '! grep -qE "MCP servers \([1-9]" "$WORK/d.out"'

echo "TESTS: $fails failed"
exit $((fails > 0))
