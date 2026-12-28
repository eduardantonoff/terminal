#!/usr/bin/env python3
"""Register or remove only lumen's passive Codex command hooks."""
import argparse
import json
import os
import tempfile
from pathlib import Path


BINARY = "/Applications/lumen.app/Contents/MacOS/lumen"
EVENTS = ("UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop", "Interrupt")
GROUP = {"hooks": [{"type": "command", "command": BINARY + " --codex-event", "async": True, "timeout": 3}]}


def update(path, install):
    if path.is_symlink():
        raise SystemExit("Refusing to replace a symbolic link.")
    raw = path.read_bytes() if path.exists() else None
    config = json.loads(raw) if raw is not None else {}
    hooks = config.setdefault("hooks", {})
    changed = False
    for name in EVENTS:
        groups = hooks.get(name, [])
        if not isinstance(groups, list):
            raise SystemExit(f"Unexpected hook format for {name}")
        if install and GROUP not in groups:
            hooks[name] = [*groups, GROUP]
            changed = True
        if not install and GROUP in groups:
            hooks[name] = [group for group in groups if group != GROUP]
            if not hooks[name]:
                del hooks[name]
            changed = True
    if not changed:
        return
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as staging:
        new = Path(staging) / path.name
        new.write_text(json.dumps(config, indent=2, ensure_ascii=False) + "\n", encoding="utf8")
        new.chmod(0o600)
        if (path.read_bytes() if path.exists() else None) != raw:
            raise SystemExit("Hook configuration changed. Retry.")
        if raw is not None:
            backup = path.with_name("hooks.before-lumen.json")
            if not backup.exists():
                with backup.open("xb") as f:
                    os.fchmod(f.fileno(), 0o600)
                    f.write(raw)
        os.replace(new, path)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["install", "remove"])
    install = parser.parse_args().action == "install"
    if install and not os.access(BINARY, os.X_OK):
        raise SystemExit("Install lumen in /Applications first.")
    home = Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex")
    update(home / "hooks.json", install)
    if install:
        print("Review the six lumen hooks in Codex Settings → Hooks.")
