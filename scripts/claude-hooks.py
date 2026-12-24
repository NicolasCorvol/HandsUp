"""Adds one command hook to the Claude Code settings, or removes it.
Arguments: install | uninstall, settings file, command, options of the hook as JSON, events...
The previous settings file is copied next to it first."""
import json, os, shutil, sys, time

action, path, command, options = sys.argv[1], os.path.realpath(sys.argv[2]), sys.argv[3], json.loads(sys.argv[4])
events = sys.argv[5:]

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
        groups.append({"hooks": [dict({"type": "command", "command": command}, **options)]})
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
