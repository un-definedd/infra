#!/usr/bin/python
"""Collect reviewed skill trees locally, then compare or deploy to one user."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import tempfile

from ansible.module_utils.basic import AnsibleModule
from ansible.module_utils.agent_files import checked, user_home


def tree(root):
    if root.is_symlink() or not (root / "SKILL.md").is_file():
        raise ValueError(f"Missing or linked skill: {root.name}")
    files = {}
    for path in sorted(root.rglob("*")):
        if path.is_symlink() or not (path.is_dir() or path.is_file()):
            raise ValueError(f"Unexpected link or special file in {root.name}")
        if path.is_file():
            files[str(path.relative_to(root))] = [
                bool(path.stat().st_mode & 0o111), base64.b64encode(path.read_bytes()).decode()
            ]
    return files


def digest(files):
    return hashlib.sha256(json.dumps(files, sort_keys=True).encode()).hexdigest()


def collect(params, check):
    verify_sources = params.get("verify_sources", True)
    if not verify_sources and (not check or params["operation"] != "collect"):
        raise ValueError("verify_sources=false is only allowed for check-mode collect")
    root = Path(params["dotfiles"])
    manifest = params["manifest"]
    sources = {}
    external = set()
    for entry in manifest["skills"]:
        if entry.get("context", "personal") == "personal":
            for name in entry["skills"]:
                sources[name] = Path(params["source"]) / name
                external.add(name)
    local = root / "dot_agents/skills"
    for path in local.glob("*/SKILL.md"):
        sources[path.parent.name] = path.parent
        external.discard(path.parent.name)
    pins = params["pins"]
    skills = {}
    for name, path in sorted(sources.items()):
        if not re.fullmatch("[a-z0-9][a-z0-9_-]*", name):
            raise ValueError("Unexpected skill name")
        links = []
        for dest in params["destinations"]:
            if path.parent == local:
                # Local skills declare their provider links in the chezmoi source.
                if (root / ("dot_" + dest.lstrip(".")) / ("symlink_" + name)).is_file():
                    links.append(dest)
            elif dest in manifest["skillLinks"]["personal"]:
                links.append(dest)
        if not verify_sources and name in external:
            pin = pins.get(name)
            if not isinstance(pin, str) or not re.fullmatch("[0-9a-f]{64}", pin):
                raise ValueError("Missing or invalid lock digest for external skill: " + name)
            skills[name] = {"digest": pin, "links": links}
            continue
        files = tree(path)
        skills[name] = {"digest": digest(files), "links": links}
        if not check and params["operation"] == "collect":
            skills[name]["files"] = files
    current = {name: s["digest"] for name, s in skills.items()}
    if not current:
        raise ValueError("No declared skills found. Check the controller paths.")
    if params["operation"] == "lock":
        return {"pins": current}
    mismatch = [n for n in sorted(set(current) | set(pins)) if current.get(n) != pins.get(n)]
    if mismatch:
        raise ValueError("Review changed skill sources before refreshing the lock: " + ", ".join(mismatch))
    return {"skills": skills}


def install(root, skill):
    files = skill["files"]
    if digest(files) != skill["digest"] or "SKILL.md" not in files:
        raise ValueError("Invalid skill payload")
    root.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root.parent) as stage:
        for name, (executable, encoded) in files.items():
            path = checked(Path(stage), name)
            path.parent.mkdir(parents=True, exist_ok=True)
            with path.open("xb") as f:
                f.write(base64.b64decode(encoded, validate=True))
            if executable:
                path.chmod(0o700)
        os.rename(stage, root)


def deploy(home, skills, check):
    report = {"install": [], "update": [], "local": [], "links": 0}
    links = []
    store = checked(home, ".local/share/agent-profile/skills")
    for name, skill in skills.items():
        if not re.fullmatch("[a-z0-9][a-z0-9_-]*", name) or not re.fullmatch("[0-9a-f]{64}", skill["digest"]):
            raise ValueError("Invalid skill or digest")
        shared = checked(home, ".agents/skills") / name
        versions = checked(store, name)
        desired = checked(versions, skill["digest"])
        if shared.is_symlink():
            active = Path(os.path.normpath(shared.parent / os.readlink(shared)))
            if (active.parent != versions or active.is_symlink() or
                    not active.is_dir() or digest(tree(active)) != active.name):
                report["local"].append(name)
                continue
            if active != desired:
                report["update"].append(name)
        elif shared.exists():
            if not (shared / "SKILL.md").is_file() or digest(tree(shared)) != skill["digest"]:
                report["local"].append(name)
                continue
        else:
            report["install"].append(name)
        if name in report["install"] or name in report["update"]:
            if desired.exists() and digest(tree(desired)) != skill["digest"]:
                raise ValueError(f"Modified managed skill: {name}")
            if not check and not desired.exists():
                install(desired, skill)
            links.append((shared, desired))
        for dest in skill["links"]:
            link = checked(home, dest) / name
            if link.is_symlink() and Path(os.path.normpath(link.parent / os.readlink(link))) == shared:
                continue
            if link.is_symlink() or link.exists():
                report["local"].append(str(link.relative_to(home)))
            else:
                report["links"] += 1
                links.append((link, shared))
    if not check:
        for link, target in links:
            link.parent.mkdir(parents=True, exist_ok=True)
            relative = os.path.relpath(target, link.parent)
            if link.parent == home / ".agents/skills" and link.name in report["update"]:
                with tempfile.TemporaryDirectory(dir=link.parent) as folder:
                    tmp = Path(folder) / "new"
                    tmp.symlink_to(relative)
                    os.replace(tmp, link)
            else:
                link.symlink_to(relative)
    return {"changed": bool(links), "report": report}


def main():
    module = AnsibleModule(argument_spec={
        "operation": {"type": "str", "choices": ["collect", "deploy", "lock"], "required": True},
        "dotfiles": {"type": "path"},
        "source": {"type": "path"},
        "manifest": {"type": "dict"},
        "pins": {"type": "dict", "default": {}},
        "verify_sources": {"type": "bool", "default": True},
        "destinations": {"type": "list", "elements": "str", "default": []},
        "skills": {"type": "dict"},
    }, supports_check_mode=True)
    p = module.params
    try:
        if p["operation"] == "deploy":
            result = deploy(user_home(), p["skills"], module.check_mode)
        else:
            result = collect(p, module.check_mode)
    except (OSError, ValueError) as exc:
        module.fail_json(msg=str(exc))
    module.exit_json(**result)


if __name__ == "__main__":
    main()
