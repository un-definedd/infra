#!/usr/bin/env python3
"""Run agent drift audit and emit (or push) sanitized Prometheus metrics."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time

HOST_RE = re.compile(r"^[a-zA-Z0-9_.-]+$")
ANSIBLE_DIR = Path(__file__).resolve().parent.parent


def parse_json_payload(raw: str) -> dict:
    start = raw.find("{")
    if start == -1:
        raise ValueError("No JSON object found in Ansible audit output")
    return json.loads(raw[start:])


def extract_host_metrics(data: dict) -> dict[str, dict[str, int]]:
    stats = data.get("stats")
    if not isinstance(stats, dict) or not stats:
        raise ValueError("Ansible JSON output contained no host stats")

    hosts: dict[str, dict[str, int]] = {}
    for host, st in sorted(stats.items()):
        if not HOST_RE.match(host):
            raise ValueError(f"Unsupported inventory hostname: {host!r}")
        unreachable = int(st.get("unreachable", 0))
        failures = int(st.get("failures", 0))
        changed = int(st.get("changed", 0))
        hosts[host] = {
            "reachable": 0 if unreachable > 0 else 1,
            "failed": 1 if failures > 0 else 0,
            "changed_tasks": changed,
            "missing_commands": 0,
            "local_overrides": 0,
        }

    for play in data.get("plays", []):
        for task in play.get("tasks", []):
            task_name = task.get("task", {}).get("name", "")
            for host, res in task.get("hosts", {}).items():
                if host not in hosts or not isinstance(res, dict):
                    continue
                if "Check provider CLIs and any extra commands" in task_name:
                    stdout = res.get("stdout")
                    if isinstance(stdout, str) and stdout.strip():
                        try:
                            missing = json.loads(stdout)
                            if isinstance(missing, list):
                                hosts[host]["missing_commands"] = len(missing)
                        except json.JSONDecodeError:
                            pass
                report = res.get("report")
                if isinstance(report, dict) and isinstance(report.get("local"), list):
                    hosts[host]["local_overrides"] += len(report["local"])

    for m in hosts.values():
        m["drift"] = (
            1
            if m["reachable"] == 1
            and m["failed"] == 0
            and (m["changed_tasks"] > 0 or m["missing_commands"] > 0)
            else 0
        )
    return hosts


def render_prometheus(hosts: dict[str, dict[str, int]], timestamp: int) -> str:
    lines = [
        "# HELP agent_audit_timestamp_seconds Unix timestamp of the last completed agent drift audit.",
        "# TYPE agent_audit_timestamp_seconds gauge",
        f"agent_audit_timestamp_seconds {timestamp}",
        "# HELP agent_audit_hosts_total Number of agent hosts included in the last drift audit.",
        "# TYPE agent_audit_hosts_total gauge",
        f"agent_audit_hosts_total {len(hosts)}",
    ]

    metrics = [
        ("agent_audit_reachable", "Whether the agent host was reachable over SSH during the audit (1 = up, 0 = unreachable).", "reachable"),
        ("agent_audit_failed", "Whether the agent audit failed on this host (1 = failed, 0 = ok).", "failed"),
        ("agent_audit_drift", "Whether the agent host has pending configuration, skill, or tool drift (1 = drift, 0 = clean).", "drift"),
        ("agent_audit_changed_tasks", "Number of Ansible tasks predicting changes during check-mode audit.", "changed_tasks"),
        ("agent_audit_missing_commands", "Number of expected provider or extra commands missing from PATH.", "missing_commands"),
        ("agent_audit_local_overrides", "Number of advisory local configuration or skill overrides.", "local_overrides"),
    ]
    for metric_name, help_text, key in metrics:
        lines.append(f"# HELP {metric_name} {help_text}")
        lines.append(f"# TYPE {metric_name} gauge")
        for host, values in hosts.items():
            lines.append(f'{metric_name}{{host="{host}"}} {values[key]}')

    return "\n".join(lines) + "\n"


def run_audit(limit: str | None, dotfiles: Path | None, lock_only: bool) -> str:
    cmd = [str(ANSIBLE_DIR / "run"), "agents", "audit"]
    if limit:
        cmd.extend(["--limit", limit])
    if dotfiles is not None:
        cmd.extend(["-e", f"agent_dotfiles={dotfiles}"])
    if lock_only:
        cmd.extend(["-e", "agent_skill_verify_sources=false"])
    env = os.environ.copy()
    env["ANSIBLE_CALLBACK_PLUGINS"] = str(ANSIBLE_DIR / "callback_plugins")
    env["ANSIBLE_STDOUT_CALLBACK"] = "agent_json"
    env["ANSIBLE_LOAD_CALLBACK_PLUGINS"] = "1"
    proc = subprocess.run(cmd, capture_output=True, text=True, env=env)
    if not proc.stdout.strip():
        msg = proc.stderr.strip() or f"audit exited with code {proc.returncode}"
        raise RuntimeError(f"Agent audit produced no output: {msg}")
    return proc.stdout


def push_metrics(target: str, payload: str) -> None:
    if not HOST_RE.match(target):
        raise ValueError(f"Invalid SSH target alias: {target!r}")
    proc = subprocess.run(
        [
            "ssh",
            "-o",
            "BatchMode=yes",
            "-o",
            "ForwardAgent=no",
            "-o",
            "ConnectTimeout=15",
            target,
            "sudo",
            "/usr/local/sbin/write-agent-metrics",
        ],
        input=payload,
        text=True,
        capture_output=True,
    )
    if proc.returncode != 0:
        err = proc.stderr.strip() or f"ssh exited with code {proc.returncode}"
        raise RuntimeError(f"Failed to push metrics to {target}: {err}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--limit", help="Audit a single inventory host")
    parser.add_argument(
        "--dotfiles",
        type=Path,
        help="Override agent_dotfiles path (e.g. a read-only git checkout on the Pi)",
    )
    parser.add_argument(
        "--lock-only",
        action="store_true",
        help="Audit external skills against skills.lock.json without local ~/.agents/skills copies",
    )
    parser.add_argument(
        "--push",
        nargs="?",
        const="pi",
        default=None,
        metavar="SSH_ALIAS",
        help="Push metrics to the Pi textfile writer over SSH (default: pi)",
    )
    parser.add_argument(
        "--from-json",
        type=Path,
        help="Parse an existing Ansible JSON audit output file instead of running Ansible",
    )
    parser.add_argument(
        "--timestamp",
        type=int,
        default=None,
        help="Override Unix timestamp (for deterministic tests)",
    )
    args = parser.parse_args()

    try:
        raw = (
            args.from_json.read_text(encoding="utf-8")
            if args.from_json
            else run_audit(args.limit, args.dotfiles, args.lock_only)
        )
        data = parse_json_payload(raw)
        hosts = extract_host_metrics(data)
        ts = args.timestamp if args.timestamp is not None else int(time.time())
        payload = render_prometheus(hosts, ts)
        if args.push:
            push_metrics(args.push, payload)
        sys.stdout.write(payload)
    except Exception as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
