---
name: setup
description: Install or check the legacy pack's pinned tools (ascot, ast-grep, the tree-sitter-objectscript grammars, jq, uv and a Python for uv). Use when the session-start message says the legacy pack's tools are not ready, when its lint hook or a legacy script reports a missing tool, or when asked to check the legacy pack's installation. The IRIS MCP server and the edit loop are iris-dev's: /iris-dev:setup.
---

# Legacy pack tools: install and check

The legacy pack installs its tools into the plugin data directory, `${CLAUDE_PLUGIN_DATA}`, and nowhere
else. Every download is checked against the checksum pinned in `${CLAUDE_PLUGIN_ROOT}/versions.json`
(sha256, or the sha512 npm publishes for ascot's IRIS declarations, which come from its npm
package).
A session-start hook does this automatically; use this skill when it reported a problem.

1. Check what is installed (installs nothing):

   ```bash
   CLAUDE_PLUGIN_DATA="${CLAUDE_PLUGIN_DATA}" "${CLAUDE_PLUGIN_ROOT}/scripts/setup.sh" --check
   ```

2. Install what is missing (needs network to GitHub, PyPI and the npm registry):

   ```bash
   CLAUDE_PLUGIN_DATA="${CLAUDE_PLUGIN_DATA}" "${CLAUDE_PLUGIN_ROOT}/scripts/setup.sh"
   ```

3. Report each tool's line (`ok`, `installed`, `missing` or `failed`) to the user. On a failure,
   show the message and stop: a checksum mismatch means the download is not the pinned release,
   so never work around it by downloading another version or skipping the check.

4. The IRIS MCP server, iris-interop-dev and the edit hooks are iris-dev's, with their own
   tools: for those, `/iris-dev:setup`.

Requirements: `curl` and `unzip` on the machine; the kit brings its own `jq` and `uv`, and uv
downloads a Python where the machine has no 3.10 to 3.14. On Windows, Git for Windows brings
`curl`, and Windows' own `tar.exe` stands in for `unzip`; when Git for Windows is missing, the
hooks cannot run at all: the user runs iris-dev's `install.ps1` (see iris-dev's README), which
installs it.
