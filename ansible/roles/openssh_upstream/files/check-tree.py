#!/usr/bin/python3
"""Read-only checks for a staged or installed OpenSSH tree.

Run once on the managed host, rather than launch one Ansible module for
each file. Only use runtime probes on trusted build inputs/published trees.
"""
import argparse
import json
import os
from pathlib import Path
import stat
import subprocess


EXECUTABLES = '''bin/ssh bin/ssh-keygen bin/ssh-agent bin/ssh-add bin/scp
bin/sftp bin/ssh-keyscan sbin/sshd libexec/sshd-auth libexec/sshd-session
libexec/sftp-server libexec/ssh-keysign libexec/ssh-pkcs11-helper
libexec/ssh-sk-helper'''.split()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_path(path, owner, mode, file_type):
    info = path.lstat()
    require(file_type(info.st_mode) and info.st_uid == owner and
            stat.S_IMODE(info.st_mode) == mode,
            f'Unexpected file type, owner or mode: {path}')


def run(*args):
    result = subprocess.run([str(arg) for arg in args], text=True,
                            capture_output=True, timeout=60,
                            env={**os.environ, 'LC_ALL': 'C'})
    require(result.returncode == 0,
            f'{args[0]} failed ({result.returncode}): {result.stderr}')
    return result


def check_tree(tree, owner, expected, full=False):
    # Installed prefixes must have a safe parent. Staging is deliberately
    # owned by the unprivileged builder and can be elsewhere.
    if owner == 0:
        check_path(tree.parent, 0, 0o755, stat.S_ISDIR)
    for name in ('.', 'bin', 'sbin', 'libexec'):
        check_path(tree / name, owner, 0o755, stat.S_ISDIR)
    record = tree / 'BUILD-INFO'
    check_path(record, owner, 0o644, stat.S_ISREG)
    lines = record.read_text().splitlines()
    for key, value in expected.items():
        require(f'{key}={value}' in lines,
                f'Build record does not match {key}={value}: {record}')
    for name in EXECUTABLES:
        check_path(tree / name, owner, 0o755, stat.S_ISREG)

    # These are quick local metadata checks, not fresh signatures over
    # installed binaries. Run the client once to catch an ABI/version error.
    version = run(tree / 'bin/ssh', '-V').stderr.strip()
    require(version.startswith('OpenSSH_' + expected['version'] + ','),
            f'Unexpected installed client version: {version}')
    if full:
        for name in EXECUTABLES:
            linkage = run('/usr/bin/ldd', tree / name)
            require('not found' not in linkage.stdout + linkage.stderr,
                    f'Unresolved runtime libraries: {tree / name}\n{linkage.stdout}{linkage.stderr}')
        for query, algorithm in [('kex', 'mlkem768x25519-sha256'),
                                 ('key', 'ssh-mldsa44-ed25519'),
                                 ('sig', 'ssh-mldsa44-ed25519')]:
            require(algorithm in run(tree / 'bin/ssh', '-Q', query).stdout.splitlines(),
                    f'Missing compiled algorithm: {algorithm} ({query})')
    return {'version': version, 'record': lines, 'full': full}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('tree', type=Path)
    parser.add_argument('owner', type=int)
    parser.add_argument('expected', type=json.loads)
    parser.add_argument('--full', action='store_true')
    args = parser.parse_args()
    print(json.dumps(check_tree(args.tree, args.owner, args.expected, args.full)))


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, subprocess.SubprocessError) as exc:
        raise SystemExit(f'ERROR: {exc}') from exc
