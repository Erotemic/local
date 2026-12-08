#!/usr/bin/python3
"""Plan or manage the seven system-wide OpenSSH client aliases.

Only root-owned symlinks with exactly our stable target are considered ours.
Never overwrite an existing file, directory, or unrelated symlink.
"""
import argparse
import json
import os
from pathlib import Path
import stat


TOOLS = 'ssh scp sftp ssh-keygen ssh-keyscan ssh-add ssh-agent'.split()
LOCAL_BIN = Path('/usr/local/bin')
CURRENT_BIN = Path('/opt/openssh/current/bin')
OWNER_UID = 0


def check_directory(path):
    info = path.lstat()
    if (not stat.S_ISDIR(info.st_mode) or info.st_uid != OWNER_UID
            or info.st_mode & 0o022):
        raise ValueError(f'Unsafe directory: {path} (expected root-owned, not group/world writable)')


def plan(directory, enabled):
    # Do not follow or modify aliases under a user-controlled directory.
    for parent in reversed(directory.parents):
        check_directory(parent)
    try:
        check_directory(directory)
    except FileNotFoundError:
        if not enabled:
            return {'create': [], 'remove': [], 'conflicts': []}
    result = {'create': [], 'remove': [], 'conflicts': []}
    for name in TOOLS:
        path = directory / name
        target = CURRENT_BIN / name
        try:
            info = path.lstat()
        except FileNotFoundError:
            if enabled:
                result['create'].append(name)
            continue
        ours = (stat.S_ISLNK(info.st_mode) and info.st_uid == OWNER_UID
                and os.readlink(path) == str(target))
        if enabled and not ours:
            result['conflicts'].append(str(path))
        elif not enabled and ours:
            result['remove'].append(name)
    if result['conflicts']:
        paths = ', '.join(result['conflicts'])
        raise ValueError(f'Unmanaged client paths: {paths}. Nothing overwritten. '
                         'Inspect them or set openssh_manage_client_links=false.')
    return result


def manage(directory, enabled, apply=False):
    result = plan(directory, enabled)
    if apply:
        if os.geteuid() != OWNER_UID:
            raise ValueError('Applying client links requires root')
        if result['create']:
            # The role has already verified and selected the installed tree.
            # Check targets before creating any links, including on re-run.
            for name in TOOLS:
                if not os.access(CURRENT_BIN / name, os.X_OK):
                    raise ValueError(f'Missing executable: {CURRENT_BIN / name}')
            if not directory.exists():
                directory.mkdir(mode=0o755)
                directory.chmod(0o755)
            check_directory(directory)
        for name in result['create']:
            (directory / name).symlink_to(CURRENT_BIN / name)
        for name in result['remove']:
            (directory / name).unlink()
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=['enable', 'disable'])
    parser.add_argument('--apply', action='store_true')
    args = parser.parse_args()
    print(json.dumps(manage(LOCAL_BIN, args.mode == 'enable', args.apply)))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError) as exc:
        raise SystemExit(f'ERROR: {exc}') from exc
