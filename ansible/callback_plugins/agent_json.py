"""Minimal stdout callback emitting structured JSON for agent drift metrics."""
import json
from ansible.plugins.callback import CallbackBase


class CallbackModule(CallbackBase):
    CALLBACK_VERSION = 2.0
    CALLBACK_TYPE = "stdout"
    CALLBACK_NAME = "agent_json"

    def __init__(self):
        super().__init__()
        self.results = []

    def v2_playbook_on_play_start(self, play):
        self.results.append({"play": {"name": play.get_name()}, "tasks": []})

    def v2_playbook_on_task_start(self, task, is_conditional):
        if not self.results:
            self.results.append({"play": {"name": ""}, "tasks": []})
        self.results[-1]["tasks"].append(
            {"task": {"name": task.get_name()}, "hosts": {}}
        )

    def _record(self, result, failed=False):
        if not self.results:
            self.results.append({"play": {"name": ""}, "tasks": []})
        if not self.results[-1]["tasks"]:
            self.results[-1]["tasks"].append(
                {"task": {"name": result._task.get_name()}, "hosts": {}}
            )
        host = result._host.get_name()
        res = result._result if isinstance(result._result, dict) else {}
        kept = {}
        # Task labels can be translated or redacted by Ansible. Never retain
        # stdout from unrelated commands in a monitoring report.
        if "agent_tools_result" in (result.task.register or {}) and "stdout" in res:
            kept["tool_probe"] = res["stdout"]
        for key in ("report", "changed", "failed", "unreachable"):
            if key in res:
                kept[key] = res[key]
        if failed:
            kept["failed"] = True
        self.results[-1]["tasks"][-1]["hosts"][host] = kept

    def v2_runner_on_ok(self, result):
        self._record(result)

    def v2_runner_on_failed(self, result, ignore_errors=False):
        self._record(result, failed=not ignore_errors)

    def v2_runner_on_unreachable(self, result):
        self._record(result)

    def v2_playbook_on_stats(self, stats):
        summary = {}
        for host in sorted(stats.processed.keys()):
            s = stats.summarize(host)
            summary[host] = {
                "ok": int(s.get("ok", 0)),
                "changed": int(s.get("changed", 0)),
                "unreachable": int(s.get("unreachable", 0)),
                "failures": int(s.get("failures", 0)),
                "skipped": int(s.get("skipped", 0)),
            }
        self._display.display(
            json.dumps({"plays": self.results, "stats": summary}, sort_keys=True)
        )
