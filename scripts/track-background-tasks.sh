#!/bin/sh
# Lets HandsUp tell an agent that is done from one that answered while tasks are still running.
# Usage: scripts/track-background-tasks.sh install | uninstall
#
# Run it after scripts/build-app.sh: the hook is a program inside build/HandsUp.app. It keeps the
# number of running tasks, prints nothing and always succeeds. The previous settings file is copied
# next to it first.
set -eu
case "${1:-}" in
install | uninstall) ;;
*) echo "usage: $0 install | uninstall" >&2; exit 2 ;;
esac
hook="$(cd "$(dirname "$0")/.." && pwd)/build/HandsUp.app/Contents/MacOS/handsup-stop-hook"
case "$hook" in *\'*) echo "The path of this folder must not contain a quote." >&2; exit 1 ;; esac
if [ "$1" = install ] && [ ! -x "$hook" ]; then
    echo "Build the app first: scripts/build-app.sh" >&2; exit 1
fi
exec /usr/bin/python3 -I "$(dirname "$0")/claude-hooks.py" "$1" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" \
    "'$hook' >/dev/null 2>&1 || true" '{"timeout": 5}' Stop UserPromptSubmit
