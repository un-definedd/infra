"""Read desired state from Git as data. Playbooks and modules never come from here."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import yaml

APP = Path('/opt/agent-audit/app')
ALLOWED = {'agent_personal_tools', 'agent_host_commands', 'agent_extra_commands',
           'agent_mise_packages', 'agent_install_claude_plugins', 'agent_manage_t3code',
           'agent_providers'}


def setup():
    """Prepare the environment and return this machine's inventory name."""
    host = (APP / 'host').read_text().strip()
    if not re.fullmatch('[A-Za-z0-9_.-]+', host):
        raise SystemExit(64)
    os.chdir(APP)
    os.environ.update(GIT_TERMINAL_PROMPT='0', ANSIBLE_NO_TARGET_SYSLOG='True', ANSIBLE_STDOUT_CALLBACK='agent_json',
                      ANSIBLE_CONFIG=str(APP / 'ansible.cfg'), PYTHONWARNINGS='ignore::UserWarning')
    return host


def clone(repo, dest, paths, optional=()):
    subprocess.run(['git', 'clone', '-q', '--depth=1', '--no-checkout', '--branch=main',
                    'https://github.com/un-definedd/' + repo + '.git', dest], check=True, timeout=120)
    if optional:
        found = subprocess.run(['git', '-C', dest, 'ls-tree', '--name-only', 'HEAD', '--', *optional],
                               check=True, capture_output=True, text=True)
        paths = [*paths, *found.stdout.splitlines()]
    subprocess.run(['git', '-C', dest, 'restore', '--source=HEAD', '--', *paths], check=True)
    if any(p.is_symlink() for path in paths for p in [dest / path, *(dest / path).rglob('*')]):
        raise ValueError('Symlink in audit inputs')
    head = subprocess.run(['git', '-C', dest, 'rev-parse', 'HEAD'], check=True, capture_output=True, text=True)
    shutil.rmtree(dest / '.git')
    return head.stdout.strip()


def fetch(host, root):
    """Write the approved inputs below root and return an identifier for them."""
    hosts_file = 'ansible/inventories/agents/hosts.yml'
    clone('infra', root / 'infra', [hosts_file])
    commit = clone('.dotfiles', root / 'dot', [
        'home/.chezmoidata', 'home/.chezmoitemplates/personal/agents.yaml'],
        optional=['home/dot_agents/skills', 'home/dot_claude/skills'])
    config = yaml.safe_load((root / 'infra' / hosts_file).read_text())['agent_hosts']['hosts'][host] or {}
    if set(config) - ALLOWED or any(x in json.dumps(config) for x in ('{{', '{%', '{#')):
        raise ValueError('Unsupported host variables in audit inventory')
    return write_inventory(root, host, config, commit)


def write_inventory(root, host, config, commit):
    text = json.dumps({'agent_hosts': {'hosts': {host: dict(
        config, ansible_connection='local', ansible_python_interpreter='/usr/bin/python3')}}}, sort_keys=True)
    (root / 'local.yml').write_text(text)
    return commit[:12] + '-' + hashlib.sha256(text.encode()).hexdigest()[:12]


def play(host, root, check, command=('/opt/agent-audit/venv/bin/ansible-playbook',), timeout=900,
         stderr=subprocess.DEVNULL):
    """Run the installed playbook and return its JSON result, or raise ValueError."""
    # An expired run must not leave an installer racing with the rollback.
    proc = subprocess.Popen([*command, '-i', root / 'local.yml', 'agents.yml',
                             '-e', json.dumps({'agent_dotfiles': str(root / 'dot/home')}),
                             *(['--check'] if check else [])],
                            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=stderr,
                            text=True, start_new_session=True)
    try:
        out, _ = proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, signal.SIGKILL)
        proc.communicate()
        raise ValueError('Playbook timed out') from None
    try:
        data = json.loads(out[out.index('{'):])
    except ValueError:
        raise ValueError('Playbook produced no result') from None
    if proc.returncode:
        failed = [t['task']['name'] for p in data['plays'] for t in p['tasks']
                  if any(r.get('failed') for r in t['hosts'].values())]
        raise ValueError('Playbook failed at: ' + (failed[-1] if failed else 'unknown task'))
    if list(data['stats']) != [host]:
        raise ValueError('Unexpected audit scope')
    return data
