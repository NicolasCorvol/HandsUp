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
exec /usr/bin/python3 -I - "$1" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" <<'PYTHON'
import json, os, shutil, sys, time

action, path = sys.argv[1], os.path.realpath(sys.argv[2])
command = "/usr/bin/open -g -b local.handsup.HandsUp >/dev/null 2>&1 || true"
events = ("SessionStart", "UserPromptSubmit")

exists = os.path.exists(path)
with open(path if exists else os.devnull) as file:
    text = file.read()
settings = json.loads(text) if text.strip() else {}  # an unreadable file stops here, untouched
before = json.dumps(settings)
hooks = settings.get("hooks", {})

for event in events:
    groups = []
    for group in hooks.get(event, []):
        kept = [h for h in group.get("hooks", []) if h.get("command") != command]
        if kept or not group.get("hooks"):
            groups.append(dict(group, hooks=kept))
    if action == "install":
        groups.append({"hooks": [{"type": "command", "command": command, "async": True, "timeout": 5}]})
    if groups:
        hooks[event] = groups
    else:
        hooks.pop(event, None)
if hooks:
    settings["hooks"] = hooks
else:
    settings.pop("hooks", None)

if json.dumps(settings) == before:
    print("Nothing to change.")
    sys.exit()
os.makedirs(os.path.dirname(path), exist_ok=True)
if exists:
    backup = path + time.strftime(".handsup-backup-%Y%m%d-%H%M%S")
    shutil.copy2(path, backup)
    print("Previous settings saved to " + backup)
temporary = path + ".handsup-new"
with open(temporary, "w") as file:
    json.dump(settings, file, indent=2, ensure_ascii=False)
    file.write("\n")
if exists:
    shutil.copymode(path, temporary)
os.replace(temporary, path)
print(("Installed in " if action == "install" else "Removed from ") + path)
PYTHON
