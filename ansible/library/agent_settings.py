#!/usr/bin/python
"""Manage only added preferences. Remember their last values to protect local edits."""
import hashlib
import json
import tempfile
import tomllib
from pathlib import Path

from ansible.module_utils.basic import AnsibleModule
from ansible.module_utils.agent_files import checked, user_home, write_private

PATHS = {
    "t3code": ".t3/userdata/settings.json",
    "claude": ".claude/settings.json",
    "codex": ".codex/config.toml",
    "antigravity": ".gemini/antigravity-cli/settings.json",
}
STATE = ".local/state/agent-profile"
BEGIN = "# BEGIN managed agent preferences "
END = "# END managed agent preferences\n"


def unique(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError("Duplicate JSON keys")
    return obj


def parse_json(raw):
    obj = json.loads(raw or b"{}", object_pairs_hook=unique)
    if not isinstance(obj, dict):
        raise ValueError("Expected a JSON object")
    return obj


def encode(obj):
    return (json.dumps(obj, indent=2, allow_nan=False) + "\n").encode()


def merge(obj, desired, last, label, report):
    """Existing keys stay local. Update keys we wrote only while they still match."""
    for key, value in desired.items():
        name = label + "." + key
        if isinstance(value, dict) and key != "statusLine":
            if key in obj and not isinstance(obj[key], dict):
                report["local"].append(name)
                continue
            merge(obj.setdefault(key, {}), value, last.setdefault(key, {}), name, report)
        elif key in obj and obj[key] == value and type(obj[key]) is type(value):
            continue
        elif key in obj and (key not in last or obj[key] != last[key] or type(obj[key]) is not type(last[key])):
            report["local"].append(name)
        else:
            obj[key] = last[key] = value
            report["changes"].append(name)


def toml_settings(raw, desired, report):
    """A top-level dotted-key block keeps all native tables and comments intact."""
    text = raw.decode()
    current = tomllib.loads(text)
    outside = text
    owned = {}
    if text.startswith(BEGIN):
        expected, _, rest = text[len(BEGIN):].partition("\n")
        block, end, outside = rest.partition(END)
        if not end or hashlib.sha256(block.encode()).hexdigest() != expected:
            report["local"].append("codex (edited managed block)")
            return raw
        owned = tomllib.loads(block)
        if set(owned) - set(desired) or set(owned.get("history", {})) - {"persistence"}:
            raise ValueError("Unexpected key inside managed TOML block")
    # TOML forbids a dotted key before an explicit [history] table.
    history = current.get("history")
    if "history" in tomllib.loads(outside) and not (isinstance(history, dict) and "persistence" in history):
        report["local"].append("codex.history (existing table)")
        desired = {k: v for k, v in desired.items() if k != "history"}
    before = len(report["changes"])
    merge(current, desired, owned, "codex", report)
    if len(report["changes"]) == before:
        return raw
    lines = []
    for k, v in owned.items():
        if k == "history":
            if "persistence" in v:
                lines.append("history.persistence = " + json.dumps(v["persistence"]))
        else:
            lines.append(k + " = " + json.dumps(v))
    block = "\n".join(lines) + "\n"
    new = BEGIN + hashlib.sha256(block.encode()).hexdigest() + "\n" + block + END + outside
    if tomllib.loads(new) != current:
        raise ValueError("Refusing a TOML rewrite that changes other keys")
    return new.encode()


def reconcile(home, settings, check):
    report = {"changes": [], "local": []}
    planned = []
    for provider, desired in settings.items():
        path = checked(home, PATHS[provider])
        raw = path.read_bytes() if path.exists() else None
        if provider == "codex":
            new = toml_settings(raw or b"", desired, report)
        else:
            obj = parse_json(raw)
            state = checked(home, f"{STATE}/{provider}.json")
            old = state.read_bytes() if state.exists() else None
            owned = parse_json(old)
            before = len(report["changes"])
            merge(obj, desired, owned, provider, report)
            if len(report["changes"]) == before:
                continue
            new = encode(obj)
        if new != raw:
            planned.append((path, raw, new))
            if provider != "codex":
                planned.append((state, old, encode(owned)))
    if planned and not check:
        base = checked(home, STATE)
        base.mkdir(parents=True, exist_ok=True)
        backup = Path(tempfile.mkdtemp(prefix="backup-", dir=base))
        for path, raw, new in planned:
            if raw is not None:
                write_private(backup / path.relative_to(home), raw)
        for path, raw, new in planned:
            write_private(path, new, raw)
        report["backup"] = str(backup)
    return report


def main():
    module = AnsibleModule(
        argument_spec={"settings": {"type": "dict", "required": True, "no_log": True}},
        supports_check_mode=True,
    )
    try:
        report = reconcile(user_home(), module.params["settings"], module.check_mode)
    except (json.JSONDecodeError, tomllib.TOMLDecodeError):
        module.fail_json(msg="Invalid settings or conflicting TOML table. Check the provider configuration.")
    except (OSError, ValueError, TypeError) as exc:
        module.fail_json(msg=str(exc))
    module.exit_json(changed=bool(report["changes"]), report=report)


if __name__ == "__main__":
    main()
