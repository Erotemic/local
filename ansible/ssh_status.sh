#!/usr/bin/env bash
__doc__='
    Report the SSH client selected by PATH and the actual port-22 server.
    Check whether the Ansible-installed server is confirmed for future boots.
    No installation, service changes, or full software audit is performed.
    Run as your ordinary user; the server report uses one foreground sudo.

    Example:
        cd ~/local/ansible
        bash ssh_status.sh
        bash ssh_status.sh --require-upstream
'

if [[ $1 == --help || $1 == -h ]]; then
    printf '%s\n' "$__doc__"
    exit 0
fi

_dpath=$(dirname -- "$(realpath -- "${BASH_SOURCE[0]}")") || exit 1
printf 'Host: %s\n' "$(hostname)"
printf 'Boot: %s\n' "$(uptime -s)"
printf '\nClient side\n'
_client=$(type -P ssh)
if [[ -n $_client ]]; then
    printf '  PATH selects: %s\n' "$_client"
    printf '  Executable:   %s\n' "$(readlink -f -- "$_client")"
    "$_client" -V 2>&1 | sed 's/^/  /'
else
    printf '  No SSH client on PATH\n'
fi
if [[ -x /opt/openssh/current/bin/ssh ]]; then
    printf '  Provisioned:  %s\n' "$(readlink -f /opt/openssh/current/bin/ssh)"
else
    printf '  Provisioned:  not selected\n'
fi

printf '\nServer side\n'
if [[ "$EUID" == 0 ]]; then
    exec /usr/bin/python3 -I -B "$_dpath/ssh_status.py" "$@"
else
    exec /usr/bin/sudo -H -- /usr/bin/python3 -I -B "$_dpath/ssh_status.py" "$@"
fi
