#!/usr/bin/python3
"""Read-only local SSH server status, independent of Ansible.

ssh_status.sh invokes this server-only report with one foreground sudo.
It reads state, units and sockets without mutating them. If run directly as
an ordinary user, it falls back to sudo for protected reads.
"""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess

SERVICE = 'local-openssh-server.service'
TIMER = 'local-openssh-server-rollback.timer'
STOCK = ('ssh.service', 'ssh.socket')
UNITS = Path('/etc/systemd/system')
STATE = '/var/lib/local-openssh-server/transaction.json'
CONF = '/etc/local-openssh-server/sshd_config'
PREFIX = re.compile(r'/opt/openssh/\d+\.\d+p\d+-ubuntu(?:22\.04|24\.04)-(?:amd64|arm64|armhf)')
PROPERTIES = 'LoadState,ActiveState,UnitFileState,MainPID,FragmentPath,DropInPaths,ExecStart,NeedDaemonReload'


def run(*args, privileged=False):
    # No askpass helper or password piping. Sudo can prompt on the real TTY.
    if privileged and os.geteuid() != 0:
        args = ('/usr/bin/sudo', *args)
    return subprocess.run(args, text=True, capture_output=True,
                          env={**os.environ, 'LC_ALL': 'C'})


def output(result):
    if result.returncode:
        raise RuntimeError(result.stderr.strip() or f'Command failed: {result.args}')
    return result.stdout


def unit(name):
    result = run('/usr/bin/systemctl', 'show', '--no-pager',
                 '--property=' + PROPERTIES, name)
    props = dict(line.split('=', 1) for line in result.stdout.splitlines() if '=' in line)
    if props.get('LoadState') != 'not-found':
        output(result)
    if not props.get('LoadState'):
        raise RuntimeError(f'Cannot read systemd state of {name}')
    return props


def transaction():
    result = run('/usr/bin/cat', STATE, privileged=True)
    if result.returncode and STATE in result.stderr and 'No such file or directory' in result.stderr:
        return None
    state = json.loads(output(result))
    if (state.get('schema') != 1 or state.get('phase') not in ('pending', 'confirmed')
            or not PREFIX.fullmatch(state.get('prefix', ''))
            or set(state.get('stock', {})) not in ({'ssh.service'}, set(STOCK))):
        raise RuntimeError('Unrecognized transaction state')
    return state


def listeners():
    text = output(run('/usr/bin/ss', '-H', '-ltnp', 'sport = :22', privileged=True))
    rows = [set(re.findall(r'\bpid=(\d+),', line)) for line in text.splitlines() if line.strip()]
    pids = sorted(set().union(*rows)) if rows else []
    paths = {}
    if pids:
        targets = [f'/proc/{pid}/exe' for pid in pids]
        values = output(run('/usr/bin/readlink', '--', *targets, privileged=True)).splitlines()
        if len(values) != len(pids):
            raise RuntimeError('Listener processes changed or their executable paths could not be read')
        paths = dict(zip(pids, values))
    return text, rows, paths


def upstream_running(state, units, rows, paths):
    if not state:
        return False
    service = units[SERVICE]
    pid = service.get('MainPID')
    expected = state['prefix'] + '/sbin/sshd'
    return (service.get('ActiveState') == 'active' and bool(rows)
            and paths.get(pid) == expected and all(row == {pid} for row in rows))


def persistent_problems(state, units):
    """Conservative prediction of boot selection, not a reboot test."""
    problems = []
    service = units[SERVICE]
    timer = units[TIMER]
    expected = state['prefix'] + '/sbin/sshd'
    if state['phase'] != 'confirmed':
        problems.append('activation is not confirmed')
    if service.get('UnitFileState') != 'enabled':
        problems.append('upstream service is not persistently enabled')
    if (service.get('FragmentPath') != str(UNITS / SERVICE)
            or service.get('DropInPaths') or service.get('NeedDaemonReload') != 'no'
            or re.findall(r'argv\[\]=(.*?)\s*;', service.get('ExecStart', ''))
            != [f'{expected} -D -e -f {CONF}']):
        problems.append('effective service unit does not match the provisioned daemon')
    boot_link = UNITS / 'multi-user.target.wants' / SERVICE
    if not boot_link.is_symlink() or boot_link.resolve() != UNITS / SERVICE:
        problems.append('persistent multi-user.target enablement link is missing or incorrect')
    for name in STOCK:
        stock = units[name]
        if name not in state['stock'] and stock.get('LoadState') == 'not-found':
            continue
        mask = UNITS / name
        if (stock.get('ActiveState') != 'inactive' or stock.get('UnitFileState') != 'masked'
                or not mask.is_symlink() or os.readlink(mask) != '/dev/null'):
            problems.append(f'{name} is not inactive and persistently masked')
    if timer.get('ActiveState') != 'inactive' or timer.get('UnitFileState') != 'disabled':
        problems.append('rollback timer is not inactive and disabled')
    return problems


def report():
    units = {name: unit(name) for name in (*STOCK, SERVICE, TIMER)}
    state = transaction()
    text, rows, paths = listeners()

    print('  Transaction:', state['phase'] if state else 'not activated')
    if state:
        print('  Selected server:', state['prefix'] + '/sbin/sshd')
    for name, props in units.items():
        print(f"  {name}: {props.get('ActiveState', '?')} / "
              f"{props.get('UnitFileState') or props.get('LoadState', '?')}")
    print('  Port 22:')
    print('\n'.join('    ' + line for line in text.splitlines()) or '    No listener')
    for pid, path in paths.items():
        print(f'    PID {pid}: {path}')

    running = upstream_running(state, units, rows, paths)
    if running:
        print('  Server now: PROVISIONED UPSTREAM (port-22 owner verified)')
    elif (rows and all(rows) and paths and set().union(*rows) == set(paths)
          and all(path == '/usr/sbin/sshd' or
                  (pid == '1' and Path(path).name == 'systemd'
                   and units['ssh.socket'].get('ActiveState') == 'active')
                  for pid, path in paths.items())
          and any(units[name].get('ActiveState') == 'active' for name in STOCK)):
        print('  Server now: DISTRIBUTION SSH (possibly socket activated)')
    elif not rows:
        print('  Server now: NO PORT-22 LISTENER')
    else:
        print('  Server now: OTHER OR UNVERIFIED; inspect the listener above')

    if state and state['phase'] == 'pending':
        print('  Rollback: PENDING; confirm only after testing a fresh remote login')
        if units[TIMER].get('ActiveState') == 'active':
            print(output(run('/usr/bin/systemctl', 'list-timers', '--all', '--no-pager', TIMER)).rstrip())
        else:
            print('  WARNING: expected rollback timer is not active')
    elif state and state['phase'] == 'confirmed':
        print('  Rollback: confirmed transaction; checking timer and boot units')
    else:
        print('  Rollback: no managed activation')

    problems = persistent_problems(state, units) if state else ['no managed activation']
    if not problems:
        print('  Next boot: PROVISIONED UPSTREAM configured persistently')
    else:
        print('  Next boot: upstream persistence NOT VERIFIED')
        for problem in problems:
            print('    - ' + problem)
    ready = running and not problems
    print('  Result:', 'CONFIRMED UPSTREAM; no automatic rollback scheduled' if ready
          else 'UPSTREAM NOT CONFIRMED AND VERIFIED')
    return ready


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--require-upstream', action='store_true',
                        help='exit nonzero unless live upstream and persistent configuration are verified')
    args = parser.parse_args()
    try:
        ready = report()
    except (OSError, RuntimeError, ValueError) as error:
        print(f'  Status could not be verified: {error}')
        return 1
    return int(args.require_upstream and not ready)


if __name__ == '__main__':
    raise SystemExit(main())
