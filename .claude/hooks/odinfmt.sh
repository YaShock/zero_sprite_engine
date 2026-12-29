#!/usr/bin/env bash
# PostToolUse hook: formats a .odin file with odinfmt after Claude edits or writes it.
# Reads the hook's JSON from stdin; uses odinfmt.json at the repo root if it exists.
set -u

file=$(python3 -c 'import json, sys; d = json.load(sys.stdin); print((d.get("tool_input") or {}).get("file_path") or (d.get("tool_response") or {}).get("filePath") or "")')
case "$file" in
*.odin) ;;
*) exit 0 ;;
esac
[ -f "$file" ] || exit 0

root="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
args=(-w)
[ -f "$root/odinfmt.json" ] && args+=("-config:$root/odinfmt.json")

if command -v odinfmt >/dev/null; then
	odinfmt "$file" "${args[@]}"
else
	cd "$root" && nix develop -c odinfmt "$file" "${args[@]}"
fi
