#!/usr/bin/python
"""Reconcile external skills via bun x skills and local skills from dotfiles."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from ansible.module_utils.basic import AnsibleModule
from ansible.module_utils.agent_files import checked, user_home

SKILL_NAME_RE = re.compile(r"^[a-z0-9][a-z0-9_-]*$")
DIGEST_RE = re.compile(r"^[0-9a-f]{64}$")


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
    root = Path(params["dotfiles"])
    manifest = params["manifest"]
    destinations = params["destinations"]
    personal_links = [d for d in destinations if d in manifest.get("skillLinks", {}).get("personal", [])]

    local_dir = root / "dot_agents/skills"
    local_skills = {}
    for path in sorted(local_dir.glob("*/SKILL.md")):
        name = path.parent.name
        if not SKILL_NAME_RE.fullmatch(name):
            raise ValueError(f"Unexpected skill name: {name}")
        files = tree(path.parent)
        links = [
            dest for dest in destinations
            if (root / ("dot_" + dest.lstrip(".")) / ("symlink_" + name)).is_file()
        ]
        entry = {"digest": digest(files), "links": links}
        if not check:
            entry["files"] = files
        local_skills[name] = entry

    external = []
    seen = set(local_skills)
    for item in manifest.get("skills", []):
        if item.get("context", "personal") != "personal":
            continue
        repo = item.get("repo", "")
        if not isinstance(repo, str) or not repo or repo.startswith("-"):
            raise ValueError(f"Invalid skill repository: {repo!r}")
        names = []
        for name in item.get("skills", []):
            if not SKILL_NAME_RE.fullmatch(name):
                raise ValueError(f"Unexpected skill name: {name}")
            if name in seen:
                continue
            seen.add(name)
            names.append(name)
        if names:
            external.append({"repo": repo, "skills": names, "links": personal_links})

    return {"external": external, "local_skills": local_skills}


def install_local(root, skill):
    files = skill["files"]
    if digest(files) != skill["digest"] or "SKILL.md" not in files:
        raise ValueError("Invalid skill payload")
    root.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root.parent) as stage:
        for name, (executable, encoded) in files.items():
            path = checked(Path(stage), name)
            path.parent.mkdir(parents=True, exist_ok=True)
            with path.open("xb") as fh:
                fh.write(base64.b64decode(encoded, validate=True))
            if executable:
                path.chmod(0o700)
        os.rename(stage, root)


def reconcile_links(home, name, shared, destinations, links_out, report):
    for dest in destinations:
        link = checked(home, dest) / name
        if link.is_symlink() and Path(os.path.normpath(link.parent / os.readlink(link))) == shared:
            continue
        if link.is_symlink() or link.exists():
            report["local"].append(str(link.relative_to(home)))
        else:
            report["links"] += 1
            links_out.append((link, shared))


def deploy(home, external, local_skills, check):
    report = {"install": [], "update": [], "local": [], "links": 0}
    links = []
    shared_root = checked(home, ".agents/skills")
    store = checked(home, ".local/share/agent-profile/skills")

    for entry in external:
        repo = entry["repo"]
        if not isinstance(repo, str) or not repo or repo.startswith("-"):
            raise ValueError(f"Invalid skill repository: {repo!r}")
        missing = []
        ready = set()
        for name in entry["skills"]:
            if not SKILL_NAME_RE.fullmatch(name):
                raise ValueError(f"Invalid skill name: {name}")
            shared = shared_root / name
            if (shared / "SKILL.md").is_file():
                ready.add(name)
            elif shared.is_symlink() or shared.exists():
                report["local"].append(name)
            else:
                missing.append(name)
        if missing:
            report["install"].extend(missing)
            if not check:
                bun = shutil.which("bun")
                if not bun:
                    raise ValueError("bun is required on PATH to install external skills")
                proc = subprocess.run(
                    [bun, "x", "skills@latest", "add", repo, "--global", "--yes", "--copy", "--agent", "pi", "--skill", *missing],
                    capture_output=True, text=True,
                )
                if proc.returncode != 0:
                    err = (proc.stderr or proc.stdout).strip()
                    raise ValueError(f"Failed to install skills from {repo}: {err}")
                for name in missing:
                    if not (shared_root / name / "SKILL.md").is_file():
                        raise ValueError(f"Skill missing after install: {name} ({repo})")
                    ready.add(name)
            else:
                ready.update(missing)
        for name in entry["skills"]:
            if name in ready:
                reconcile_links(home, name, shared_root / name, entry["links"], links, report)

    for name, skill in sorted(local_skills.items()):
        if not SKILL_NAME_RE.fullmatch(name) or not DIGEST_RE.fullmatch(skill["digest"]):
            raise ValueError("Invalid skill or digest")
        shared = shared_root / name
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
                install_local(desired, skill)
            links.append((shared, desired))
        reconcile_links(home, name, shared, skill["links"], links, report)

    if not check:
        for link, target in links:
            link.parent.mkdir(parents=True, exist_ok=True)
            relative = os.path.relpath(target, link.parent)
            if link.parent == shared_root and link.name in report["update"]:
                with tempfile.TemporaryDirectory(dir=link.parent) as folder:
                    tmp = Path(folder) / "new"
                    tmp.symlink_to(relative)
                    os.replace(tmp, link)
            else:
                link.symlink_to(relative)

    changed = bool(report["install"] or report["update"] or report["links"])
    return {"changed": changed, "report": report}


def main():
    module = AnsibleModule(argument_spec={
        "operation": {"type": "str", "choices": ["collect", "deploy"], "required": True},
        "dotfiles": {"type": "path"},
        "manifest": {"type": "dict"},
        "destinations": {"type": "list", "elements": "str", "default": []},
        "external": {"type": "list", "elements": "dict", "default": []},
        "local_skills": {"type": "dict", "default": {}},
    }, supports_check_mode=True)
    p = module.params
    try:
        if p["operation"] == "deploy":
            result = deploy(user_home(), p["external"], p["local_skills"], module.check_mode)
        else:
            result = collect(p, module.check_mode)
    except (OSError, ValueError) as exc:
        module.fail_json(msg=str(exc))
    module.exit_json(**result)


if __name__ == "__main__":
    main()
