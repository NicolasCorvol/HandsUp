#!/bin/sh
# Opens HandsUp when a Claude Code session starts or when you send a message in one.
# Usage: scripts/launch-with-claude.sh install | uninstall
#
# This adds two hooks to the Claude Code settings. They run in the background (async), print
# nothing and always succeed, so they cannot slow down, block or approve anything. The previous
# settings file is copied next to it first.
set -eu
case "${1:-}" in
install | uninstall) ;;
*) echo "usage: $0 install | uninstall" >&2; exit 2 ;;
esac
exec /usr/bin/python3 -I "$(dirname "$0")/claude-hooks.py" "$1" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" \
    "/usr/bin/open -g -b local.handsup.HandsUp >/dev/null 2>&1 || true" \
    '{"async": true, "timeout": 5}' SessionStart UserPromptSubmit
