#!/usr/bin/python3
"""Internal, root-owned transaction helper for the Ansible OpenSSH role.

Do not execute this from a user-writable checkout as root. Ansible installs
it after verifying the versioned tree. All state is on the managed machine.
"""
import argparse
import difflib
import fcntl
import json
import os
import pwd
from pathlib import Path
import re
import shlex
import stat
import subprocess
import tempfile
import time

STATE_DIR = Path('/var/lib/local-openssh-server')
STATE = STATE_DIR / 'transaction.json'
CONF_DIR = Path('/etc/local-openssh-server')
CONF = CONF_DIR / 'sshd_config'
STOCK_CONF = Path('/etc/ssh/sshd_config')
HOST_KEY = Path('/etc/ssh/ssh_host_mldsa44_ed25519_key')
HOST_PUB = Path(str(HOST_KEY) + '.pub')
UNITS = Path('/etc/systemd/system')
SERVICE = 'local-openssh-server.service'
TIMER = 'local-openssh-server-rollback.timer'
RECOVERY = 'local-openssh-server-rollback.service'
HELPER = '/opt/openssh/server-control.py'
MARK = '# Managed by local/ansible openssh_upstream\n'
HYBRID = 'ssh-mldsa44-ed25519'
KEX = 'mlkem768x25519-sha256'
# Explicit restrictions must survive the change of implementation. Unset
# directives keep their normal upstream defaults, which can evolve.
ALGORITHM_POLICY = {
    'kexalgorithms', 'ciphers', 'macs', 'hostkeyalgorithms',
    'pubkeyacceptedalgorithms', 'hostbasedacceptedalgorithms',
    'casignaturealgorithms',
}
ALGORITHM_ALIASES = {
    'pubkeyacceptedkeytypes': 'pubkeyacceptedalgorithms',
    'hostbasedacceptedkeytypes': 'hostbasedacceptedalgorithms',
}
PREFIX_RE = re.compile(r'/opt/openssh/\d+\.\d+p\d+-ubuntu(?:22\.04|24\.04)-(?:amd64|arm64|armhf)')


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def run(*args, check=True, timeout=60):
    p = subprocess.run([str(a) for a in args], text=True,
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                       timeout=timeout, env={**os.environ, 'LC_ALL': 'C'})
    if check and p.returncode:
        raise RuntimeError(f'{shlex.join(map(str, args))}: rc={p.returncode}\n{p.stdout}{p.stderr}')
    return p


def ctl(*args, **kwargs):
    return run('/usr/bin/systemctl', *args, **kwargs)


def prop(unit, name):
    return ctl('show', '--property=' + name, '--value', unit).stdout.strip()


def active(unit):
    return ctl('is-active', '--quiet', unit, check=False).returncode == 0


def secure_dir(path, mode):
    try:
        path.mkdir(mode=mode)
        path.chmod(mode)
    except FileExistsError:
        pass
    st = path.lstat()
    require(stat.S_ISDIR(st.st_mode) and st.st_uid == 0 and
            st.st_mode & 0o777 == mode, f'Unsafe directory: {path}')


def atomic_write(path, content, mode):
    fd, name = tempfile.mkstemp(prefix='.' + path.name + '.', dir=path.parent)
    try:
        with os.fdopen(fd, 'w') as file:
            os.fchmod(file.fileno(), mode)
            file.write(content)
            file.flush()
            os.fsync(file.fileno())
        os.replace(name, path)
        # Keep the transaction durable across unexpected reboot.
        dfd = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(dfd)
        finally:
            os.close(dfd)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def managed_write(path, content, mode=0o644):
    if os.path.lexists(path):
        st = path.lstat()
        require(stat.S_ISREG(st.st_mode) and st.st_uid == 0 and
                not st.st_mode & 0o022 and path.read_text().startswith(MARK),
                f'Refusing to replace an unmanaged file: {path}')
        if path.read_text() == MARK + content and stat.S_IMODE(st.st_mode) == mode:
            return False
    atomic_write(path, MARK + content, mode)
    return True


def save(state):
    atomic_write(STATE, json.dumps(state, indent=2) + '\n', 0o600)


def load():
    if not STATE.exists():
        return None
    state = json.loads(STATE.read_text())
    require(state['schema'] == 1 and state['phase'] in ('pending', 'confirmed') and
            PREFIX_RE.fullmatch(state['prefix']) and
            set(state['stock']) in ({'ssh.service'}, {'ssh.service', 'ssh.socket'}),
            'Unrecognized transaction state; inspect manually.')
    return state


def effective(binary, config):
    # -t verifies actual private host keys as well as the syntax. -T exposes
    # the global effective policy; Match-specific behavior still needs testing.
    trace = run(binary, '-ddd', '-t', '-f', config)
    # -d overrides the daemon's reported LogLevel. Keep the effective-policy
    # dump separate and free of debug flags so comparison uses real settings.
    p = run(binary, '-T', '-f', config)
    require(not re.search(r'unsupported option|bad configuration option', p.stderr, re.I),
            f'Unsupported configuration: {p.stderr}')
    # The daemon reports the active directives it reads, including Include
    # files. Reuse this existing configuration probe rather than trying to
    # implement a second sshd_config parser. Do not print its debug output.
    return parse_effective_config(p.stdout), p.stdout, configured_algorithms(trace.stderr)


def configured_algorithms(debug_output):
    names = re.findall(r'^debug3: .*?:\d+ setting (\S+)', debug_output, re.M)
    names = {ALGORITHM_ALIASES.get(name.lower(), name.lower()) for name in names}
    return names & ALGORITHM_POLICY


def report_hybrid_policy(config, require_hybrid=False):
    missing = []
    for name, alg in [('kexalgorithms', KEX), ('hostkeyalgorithms', HYBRID),
                      ('pubkeyacceptedalgorithms', HYBRID)]:
        allowed = ','.join(config.get(name, [])).split(',')
        if alg not in allowed:
            missing.append(f'{name}: {alg} is not permitted by effective configuration')
            print(f'WARNING: {missing[-1]}. Allowed: {",".join(allowed)}')
    if config.get('pubkeyauthentication') != ['yes']:
        missing.append('public-key authentication is not enabled')
        print(f'WARNING: {missing[-1]}')
    if missing:
        print('Hybrid readiness: limited by existing policy; no explicit policy overrides added.')
    else:
        print('Hybrid readiness: target KEX, host-key and user-key algorithms permitted (not a login test).')
    require(not require_hybrid or not missing,
            'Required hybrid readiness is not satisfied: ' + '; '.join(missing))


def refuse_legacy_kex_override():
    # The earlier optional KEX extension must not silently survive a new
    # policy-preserving activation. Do not rewrite an already-live config.
    if CONF.exists():
        require(not re.search(r'^\s*KexAlgorithms\s+', CONF.read_text(), re.I | re.M),
                'The existing managed wrapper overrides KexAlgorithms. '
                'Roll back to stock SSH before activating with preserved policy.')


def parse_effective_config(text):
    """Normalize differences in how OpenSSH versions print their config."""
    result = {}
    for line in text.splitlines():
        fields = line.split(None, 1)
        if len(fields) != 2:
            continue
        name, value = fields
        name = name.lower()
        # OpenSSH 8.9/9.6 print the old spelling for PERMIT_NO_PASSWD;
        # OpenSSH 10.6 prints the preferred spelling for the same policy.
        if name == 'permitrootlogin' and value == 'without-password':
            value = 'prohibit-password'
        # Older versions print the unset scalar RevokedKeys as 'none'.
        # Newer versions use an array and omit it when empty. Keep all
        # actual file paths, including any multiple-file configuration.
        if name == 'revokedkeys' and value == 'none':
            continue
        # Older versions append a separator even for a subsystem with no
        # arguments. Normalize only that simple, argument-free form; do
        # not change commands or quoted/escaped arguments.
        if name == 'subsystem' and re.fullmatch(r'''[^\s]+ [^\s\\'"]+ ''', value):
            value = value[:-1]
        result.setdefault(name, []).append(value)
    return result


def stock_snapshot():
    stock = {}
    for unit in ('ssh.service', 'ssh.socket'):
        load_state = ctl('show', '--property=LoadState', '--value', unit, check=False).stdout.strip()
        if load_state == 'not-found' and unit == 'ssh.socket':
            continue
        require(load_state == 'loaded', f'{unit} is not a loaded stock unit: {load_state}')
        fragment = prop(unit, 'FragmentPath')
        require(fragment in (f'/lib/systemd/system/{unit}', f'/usr/lib/systemd/system/{unit}'),
                f'Custom unit {fragment}; refusing to discard its behavior.')
        for parent in (UNITS, Path('/run/systemd/system')):
            require(not os.path.lexists(parent / unit), f'Existing local unit/mask: {parent / unit}')
        for dropin in shlex.split(prop(unit, 'DropInPaths')):
            if re.match(r'^/run/systemd/generator(?:\.early|\.late)?/', dropin):
                continue
            # Old Ubuntu upgrades may leave only this socket dependency.
            if unit == 'ssh.service' and Path(dropin).name == '00-socket.conf':
                lines = {x.strip() for x in Path(dropin).read_text().splitlines()
                         if x.strip() and not x.strip().startswith(('#', ';'))}
                if lines <= {'[Unit]', 'Requires=ssh.socket', 'After=ssh.socket'}:
                    continue
            raise RuntimeError(f'Custom systemd drop-in {dropin}; review it before migration.')
        stock[unit] = {'active': active(unit),
                       'enabled': ctl('is-enabled', unit, check=False).stdout.strip()}
        require(stock[unit]['enabled'] in ('enabled', 'disabled', 'static', 'indirect'),
                f'Unsupported boot state for {unit}: {stock[unit]["enabled"]}')
    require(any(s['active'] for s in stock.values()), 'No active stock SSH listener to migrate.')
    require(any(s['enabled'] == 'enabled' for s in stock.values()), 'No stock SSH boot unit enabled; review boot policy.')
    require(prop('ssh.service', 'KillMode') == 'process', 'Stock ssh.service does not preserve child sessions on stop.')
    start = prop('ssh.service', 'ExecStart')
    require(re.search(r'argv\[\]=/usr/sbin/sshd -D(?: \$SSHD_OPTS| \$\{SSHD_OPTS\})?\s*;', start),
            f'Custom ssh.service ExecStart: {start}')
    defaults = Path('/etc/default/ssh')
    if defaults.exists():
        for line in defaults.read_text().splitlines():
            if re.match(r'^\s*(?:export\s+)?SSHD_OPTS\s*=', line):
                words = shlex.split(line, comments=True)
                require(words in (['SSHD_OPTS='], ['export', 'SSHD_OPTS=']),
                        'Nonempty /etc/default/ssh SSHD_OPTS; merge its policy before migration.')
    if stock.get('ssh.socket', {}).get('active'):
        listeners = prop('ssh.socket', 'Listen')
        # Reject port overrides rather than silently move a live listener.
        require(listeners and all(x.endswith(':22') or x == '22' for x in
                re.findall(r'(\S+)\s+\(Stream\)', listeners)) and '(Stream)' in listeners,
                f'Nonstandard stock socket listener: {listeners}')
    return stock


def host_key(prefix):
    keygen = Path(prefix) / 'bin/ssh-keygen'
    changed = False
    if not os.path.lexists(HOST_KEY):
        require(not os.path.lexists(HOST_PUB), 'Hybrid public key exists but private key is missing; inspect manually.')
        with tempfile.TemporaryDirectory(prefix='.local-openssh-host-', dir=HOST_KEY.parent) as d:
            path = Path(d) / 'key'
            run(keygen, '-q', '-t', 'mldsa44-ed25519', '-N', '', '-f', path)
            # Exclusive creation: never overwrite an existing host identity.
            os.chmod(path, 0o600)
            os.link(path, HOST_KEY)
        changed = True
    st = HOST_KEY.lstat()
    require(stat.S_ISREG(st.st_mode) and st.st_uid == 0 and
            stat.S_IMODE(st.st_mode) == 0o600, f'Unsafe host private key: {HOST_KEY}')
    public = run(keygen, '-y', '-f', HOST_KEY).stdout.strip().split()
    require(len(public) >= 2 and public[0] == HYBRID, 'Unexpected hybrid host key type.')
    if os.path.lexists(HOST_PUB):
        st = HOST_PUB.lstat()
        require(stat.S_ISREG(st.st_mode) and st.st_uid == 0 and
                not st.st_mode & 0o022 and HOST_PUB.read_text().split()[:2] == public[:2],
                'Existing hybrid public key does not match its private key.')
    else:
        atomic_write(HOST_PUB, ' '.join(public[:2]) + '\n', 0o644)
        changed = True
    print(run(keygen, '-lf', HOST_PUB).stdout.strip())
    print(f'Hybrid host public key: {HOST_PUB}')
    return changed


# Compare security-sensitive and listener policy, not version-dependent
# algorithm defaults. Preserve the full config including Match and Includes.
POLICY = '''port listenaddress addressfamily usepam passwordauthentication
kbdinteractiveauthentication pubkeyauthentication authenticationmethods
permitrootlogin permitemptypasswords hostbasedauthentication gssapiauthentication
kerberosauthentication strictmodes authorizedkeysfile authorizedkeyscommand
authorizedkeyscommanduser trustedusercakeys revokedkeys authorizedprincipalsfile
authorizedprincipalscommand authorizedprincipalscommanduser allowusers denyusers
allowgroups denygroups forcecommand chrootdirectory permittty allowtcpforwarding
allowstreamlocalforwarding allowagentforwarding x11forwarding x11uselocalhost
permitopen permitlisten disableforwarding gatewayports permituserenvironment
permituserrc maxauthtries maxsessions clientaliveinterval clientalivecountmax
loglevel usedns subsystem acceptenv'''.split()


def stage(prefix, require_hybrid=False):
    require(PREFIX_RE.fullmatch(prefix), f'Not a versioned provisioned prefix: {prefix}')
    require(not active(SERVICE) and not active(TIMER), 'Unexpected active managed unit; inspect manually.')
    secure_dir(CONF_DIR, 0o755)
    stock = stock_snapshot()
    # On a socket-only machine Ubuntu may not yet have created /run/sshd.
    secure_dir(Path('/run/sshd'), 0o755)
    old, old_text, old_configured = effective('/usr/sbin/sshd', STOCK_CONF)
    require(old.get('port') == ['22'], 'This transition supports the standard port 22 only.')
    keys = [Path(x) for x in old.get('hostkey', []) if Path(x).is_file()]
    require(keys and all(p.is_absolute() and not re.search(r'\s', str(p)) for p in keys),
            'Cannot preserve the stock host key paths.')
    changed = host_key(prefix)
    # HostKey is additive. Supplying the distro paths explicitly preserves
    # defaults that would otherwise resolve under the upstream build prefix.
    keys = list(dict.fromkeys(keys + [HOST_KEY]))
    config = ('PidFile /run/local-openssh-server/sshd.pid\n' +
              ''.join(f'HostKey {p}\n' for p in keys) +
              f'Include {STOCK_CONF}\n')
    changed |= managed_write(CONF, config)
    binary = f'{prefix}/sbin/sshd'
    new, new_text, new_configured = effective(binary, CONF)
    # If an explicit stock restriction disappeared, an Include may have been
    # resolved differently by the upstream daemon. Refuse rather than guess.
    require(old_configured <= new_configured,
            'Explicit algorithm directives missing from upstream configuration: ' +
            ', '.join(sorted(old_configured - new_configured)))
    differences = [
        f'{name}: stock={old.get(name)}, upstream={new.get(name)}'
        for name in POLICY
        if sorted(old.get(name, [])) != sorted(new.get(name, []))
    ]
    # Unlike sets, algorithm lists have preference order. Keep explicitly
    # configured effective lists exactly, even if they are classical-only.
    differences += [
        f'{name}: stock={old.get(name)}, upstream={new.get(name)}'
        for name in sorted(old_configured | new_configured)
        if not old.get(name) or old.get(name) != new.get(name)
    ]
    if old.get('usepam') == ['yes'] and new.get('pamservicename') != old.get('pamservicename', ['sshd']):
        differences.append(f'pamservicename: stock={old.get("pamservicename", ["sshd"])}, '
                           f'upstream={new.get("pamservicename")}')
    require(not differences, 'Production policy differs for:\n  ' +
            '\n  '.join(differences) + '\nReview configuration.')
    require(all(str(k) in new.get('hostkey', []) for k in keys), 'New daemon does not retain all host keys.')
    report_hybrid_policy(new, require_hybrid=require_hybrid)
    print('Global effective configuration diff (review before enabling):')
    print(''.join(difflib.unified_diff(old_text.splitlines(True), new_text.splitlines(True),
                                    fromfile='Ubuntu', tofile='upstream')))
    unit = f'''[Unit]
Description=Local verified upstream OpenSSH server
After=network.target

[Service]
Type=exec
RuntimeDirectory=local-openssh-server
RuntimeDirectoryMode=0755
ExecStartPre={binary} -t -f {CONF}
ExecStart={binary} -D -e -f {CONF}
ExecReload={binary} -t -f {CONF}
ExecReload=/bin/kill -HUP $MAINPID
KillMode=process
Restart=on-failure
RestartSec=2s

[Install]
WantedBy=multi-user.target
'''
    changed |= managed_write(UNITS / SERVICE, unit)
    changed |= managed_write(UNITS / RECOVERY, f'''[Unit]
Description=Restore distribution SSH if cutover was not confirmed
StartLimitIntervalSec=0

[Service]
Type=oneshot
ExecStart=/usr/bin/python3 {HELPER} rollback-if-pending
TimeoutStartSec=10min
Restart=on-failure
RestartSec=30s
''')
    changed |= managed_write(UNITS / TIMER, f'''[Unit]
Description=Rollback unconfirmed upstream OpenSSH activation

[Timer]
OnActiveSec=10min
AccuracySec=1s
Unit={RECOVERY}

[Install]
WantedBy=timers.target
''')
    if changed:
        print('CHANGED: prepared configuration, persistent host key and service units.')
    return stock


def listening(prefix):
    for _ in range(20):
        if active(SERVICE):
            pid = prop(SERVICE, 'MainPID')
            try:
                executable = Path(f'/proc/{pid}/exe').resolve(strict=True)
            except OSError:
                executable = None
            if executable == Path(prefix) / 'sbin/sshd':
                sockets = run('/usr/bin/ss', '-H', '-ltnp', 'sport = :22').stdout
                if re.search(rf'\bpid={re.escape(pid)},', sockets):
                    return True
        time.sleep(0.5)
    return False


def arm_timer():
    ctl('daemon-reload')
    ctl('enable', '--now', TIMER)
    require(active(TIMER) and ctl('is-enabled', '--quiet', TIMER, check=False).returncode == 0,
            'Rollback timer is not active and enabled; cannot switch SSH.')
    # Flush persistent state and boot-time recovery setup before masking stock SSH.
    os.sync()


def status(state):
    print('Transaction:', state['phase'] if state else 'not activated')
    if state:
        print('Version:', state['prefix'])
        print('Original stock state:', json.dumps(state['stock']))
    for unit in ('ssh.service', 'ssh.socket', SERVICE, TIMER):
        print(f'{unit}: {ctl("is-active", unit, check=False).stdout.strip()} / '
              f'{ctl("is-enabled", unit, check=False).stdout.strip()}')
    if state and state['phase'] == 'pending':
        print(ctl('list-timers', '--all', '--no-pager', TIMER, check=False).stdout.strip())


def restore(state):
    # Preserve the original enablement links: masks do not remove them.
    # Only remove masks whose locations were verified absent before switching.
    ctl('disable', '--now', SERVICE)
    for unit in state['stock']:
        path = UNITS / unit
        if os.path.lexists(path):
            require(path.is_symlink() and os.readlink(path) == '/dev/null',
                    f'Cannot restore unexpected replacement at {path}')
            path.unlink()
    ctl('daemon-reload')
    # Socket first, then service if it was running before the transition.
    for unit in ('ssh.socket', 'ssh.service'):
        if state['stock'].get(unit, {}).get('active'):
            ctl('start', unit)
            require(active(unit), f'Failed to restore {unit}')
    # Do not disarm until the distribution listener is restored.
    require(run('/usr/bin/ss', '-H', '-ltnp', 'sport = :22').stdout.strip(),
            'No port-22 listener after rollback; retry/review from console.')
    # Removing the transaction marks the restoration complete. If the timer
    # cannot be disabled it will see no pending transaction and do nothing.
    STATE.unlink()
    ctl('disable', '--now', TIMER)
    print('CHANGED: restored the original Ubuntu SSH service/socket.')


def enable(prefix, state, require_hybrid=False, guided=True):
    if state:
        refuse_legacy_kex_override()
        require(state['prefix'] == prefix, 'A different server release is selected; rollback first.')
        require(listening(prefix), 'Selected upstream server is not listening; rollback or investigate.')
        if require_hybrid:
            config, _, _ = effective(f'{prefix}/sbin/sshd', CONF)
            report_hybrid_policy(config, require_hybrid=True)
        print('Already selected; not resetting the confirmation timer.')
        return status(state)
    stock = stage(prefix, require_hybrid=require_hybrid)
    require(not active(SERVICE) and not active(TIMER), 'Unexpected active managed unit; inspect manually.')
    state = {'schema': 1, 'phase': 'pending', 'prefix': prefix, 'stock': stock}
    save(state)
    try:
        arm_timer()
        # Mask, but never disable, the stock units. Their original boot links
        # and all configuration files remain available for rollback.
        for unit in stock:
            os.symlink('/dev/null', UNITS / unit)
        ctl('daemon-reload')
        # Close the socket before stopping the daemon to prevent reactivation.
        if 'ssh.socket' in stock:
            ctl('stop', 'ssh.socket')
        ctl('stop', 'ssh.service')
        ctl('enable', '--now', SERVICE)
        require(listening(prefix), 'Verified daemon did not acquire port 22.')
    except BaseException:
        # The independent timer also covers lost controller/SSH connection.
        try:
            restore(state)
        except Exception as exc:
            print(f'Immediate rollback failed: {exc}; inspect the rollback timer and journal.', flush=True)
        raise
    print('CHANGED: upstream SSH owns port 22. Rollback is armed for 10 minutes.')
    if guided:
        print('Keep this session open. Test a new remote login, then explicitly confirm.')
    status(state)


def confirm(state):
    require(state is not None, 'No production activation to confirm.')
    refuse_legacy_kex_override()
    require(listening(state['prefix']), 'Upstream daemon not listening; do not confirm.')
    if state['phase'] == 'pending':
        require(ctl('is-enabled', '--quiet', SERVICE, check=False).returncode == 0,
                'Upstream service is not enabled at boot; do not confirm.')
        # Flush service enablement and masks before committing.
        os.sync()
        # Commit before disarming. A timer already queued will see
        # confirmed state under the same lock and do nothing.
        state['phase'] = 'confirmed'
        save(state)
        ctl('disable', '--now', TIMER)
        print('CHANGED: production activation confirmed.')
    else:
        ctl('disable', '--now', TIMER)
    status(state)


def probe_addresses():
    """Return a connectable address for each port-22 listener of our daemon.

    Check both families explicitly: ss may print an IPv6 wildcard as '*'.
    Do not accept another process listening on a different address.
    """
    pid = prop(SERVICE, 'MainPID')
    require(pid.isdigit() and int(pid) > 0, 'No upstream listener PID.')
    addresses = []
    for family, wildcard, loopback in [('-4', '0.0.0.0', '127.0.0.1'),
                                       ('-6', '::', '::1')]:
        output = run('/usr/bin/ss', '-H', family, '-ltnp', 'sport = :22').stdout
        for line in output.splitlines():
            fields = line.split()
            require(len(fields) >= 6 and fields[0] == 'LISTEN' and
                    set(re.findall(r'\bpid=(\d+),', line)) == {pid},
                    f'Unexpected port-22 listener: {line}')
            address, port = fields[3].rsplit(':', 1)
            require(port == '22', f'Unexpected listener port: {line}')
            address = address.strip('[]')
            addresses.append((family, loopback if address in ('*', wildcard) else address))
    require(addresses, 'No upstream port-22 addresses to probe.')
    return list(dict.fromkeys(addresses))


def probe_transport(prefix, user):
    """Authenticate the server, not the user. No user secrets or PAM prompts.

    The expected outcome is an authenticated transport followed by an
    authentication-method response rejecting the client's unauthenticated
    'none' request. A TCP connection or an exit status alone is insufficient.
    """
    config = parse_effective_config(run(f'{prefix}/sbin/sshd', '-T', '-f', CONF).stdout)
    # Derive trust from the configured local host keys, never from ssh-keyscan
    # or from the listener being tested. Use a private, short-lived trust file.
    with tempfile.TemporaryDirectory(prefix='transport-', dir=STATE_DIR) as directory:
        trust = Path(directory) / 'known_hosts'
        keys = []
        for name in config.get('hostkey', []):
            if not Path(name).is_file():
                continue
            public = run(f'{prefix}/bin/ssh-keygen', '-y', '-P', '', '-f', name).stdout.split()
            require(len(public) >= 2, f'Cannot derive host public key: {name}')
            keys.append('local-openssh-activation ' + ' '.join(public[:2]))
        require(keys, 'No configured host keys available to pin for the transport probe.')
        trust.write_text('\n'.join(keys) + '\n')
        for family, address in probe_addresses():
            p = run(f'{prefix}/bin/ssh', family, '-v', '-F', '/dev/null', '-n', '-N', '-T',
                    '-p', '22', '-l', user,
                    '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=5',
                    '-o', 'ConnectionAttempts=1', '-o', 'ControlPath=none',
                    '-o', 'IdentityAgent=none', '-o', 'IdentityFile=none',
                    '-o', 'CertificateFile=none', '-o', 'PreferredAuthentications=none',
                    '-o', 'PubkeyAuthentication=no', '-o', 'PasswordAuthentication=no',
                    '-o', 'KbdInteractiveAuthentication=no', '-o', 'GSSAPIAuthentication=no',
                    '-o', 'HostbasedAuthentication=no', '-o', 'ClearAllForwardings=yes',
                    '-o', 'HostKeyAlias=local-openssh-activation',
                    '-o', f'UserKnownHostsFile={trust}', '-o', 'GlobalKnownHostsFile=/dev/null',
                    '-o', 'StrictHostKeyChecking=yes', '-o', 'UpdateHostKeys=no',
                    '--', address, timeout=15, check=False)
            require(p.returncode == 255 and
                    'debug1: SSH2_MSG_SERVICE_ACCEPT received' in p.stderr and
                    re.search(r'^debug1: Authentications that can continue: \S+', p.stderr, re.M),
                    f'Host-verified SSH transport probe failed at {address}:\n{p.stderr}')
            print(f'Host-verified SSH transport and authentication-method response: {address}:22')
    print('Transport verified; user authentication, MFA and external reachability were not tested.')


def activate(prefix, state, user, require_hybrid=False):
    """Unattended cutover, with the same durable rollback transaction."""
    require(user and pwd.getpwnam(user).pw_uid != 0,
            'Automatic activation requires the ordinary login account for its transport probe.')
    enable(prefix, state, require_hybrid=require_hybrid, guided=False)
    state = load()
    require(state is not None, 'No activation transaction after enable.')
    if state['phase'] == 'confirmed':
        return  # enable already checked the selected live executable
    try:
        require(active(TIMER) and ctl('is-enabled', '--quiet', TIMER, check=False).returncode == 0,
                'Pending activation has no active, boot-enabled rollback timer.')
        probe_transport(prefix, user)
        confirm(state)
    except BaseException:
        # If the commit has already been written, do not undo a committed
        # transaction merely because reporting/disarming the timer failed.
        pending = load()
        if pending is not None and pending['phase'] == 'pending':
            try:
                restore(pending)
            except Exception as exc:
                print(f'Immediate rollback failed: {exc}; inspect rollback timer and journal.', flush=True)
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['prepare', 'enable', 'activate', 'confirm', 'rollback', 'rollback-if-pending', 'status'])
    parser.add_argument('prefix', nargs='?')
    parser.add_argument('--probe-user', help='Ordinary login account for the credential-free transport probe')
    parser.add_argument('--require-hybrid', action='store_true',
                        help='Require target hybrid readiness without changing policy')
    args = parser.parse_args()
    require(os.geteuid() == 0, 'Run via the Ansible role or sudo the installed helper.')
    require(bool(args.prefix) == (args.action in ('prepare', 'enable', 'activate')), 'Only prepare/enable/activate take a versioned prefix.')
    require(not args.require_hybrid or args.action in ('prepare', 'enable', 'activate'),
            'Hybrid readiness validation is only valid for prepare/enable/activate.')
    require(bool(args.probe_user) == (args.action == 'activate'),
            'Only unattended activation requires --probe-user.')
    secure_dir(STATE_DIR, 0o700)
    with (STATE_DIR / 'lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        state = load()
        if args.action == 'prepare':
            if state:
                refuse_legacy_kex_override()
                require(state['prefix'] == args.prefix, 'A different server release is selected; rollback first.')
                if args.require_hybrid:
                    config, _, _ = effective(f'{args.prefix}/sbin/sshd', CONF)
                    report_hybrid_policy(config, require_hybrid=True)
                status(state)
            else:
                stage(args.prefix, require_hybrid=args.require_hybrid)
                print('Prepared only: the stock SSH listener remains unchanged.')
        elif args.action == 'enable':
            enable(args.prefix, state, require_hybrid=args.require_hybrid)
        elif args.action == 'activate':
            activate(args.prefix, state, args.probe_user, require_hybrid=args.require_hybrid)
        elif args.action == 'confirm':
            confirm(state)
        elif args.action in ('rollback', 'rollback-if-pending'):
            if state is None or (args.action == 'rollback-if-pending' and state['phase'] != 'pending'):
                print('No pending rollback needed.' if args.action == 'rollback-if-pending' else 'No managed cutover to roll back.')
            else:
                if state['phase'] == 'confirmed':
                    arm_timer()
                    state['phase'] = 'pending'
                    save(state)
                restore(state)
        else:
            status(state)


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        raise SystemExit(f'ERROR: {error}') from error
