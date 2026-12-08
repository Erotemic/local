#!/usr/bin/env bash
__doc__='
    Install/update OpenSSH and select the system-wide SSH client.
    Do not change the running server.

    Run as your regular login user. One foreground sudo per apply.
    Other arguments are passed to Ansible. See README.md for details.

    Example:
        bash provision_ssh_client.sh
        bash provision_ssh_client.sh --check --diff
'

if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
    printf '%s\n' "$__doc__"
    exit 0
fi

PROVISION_SINGLE_SUDO="${PROVISION_SINGLE_SUDO:-1}" \
    exec bash "$(dirname "${BASH_SOURCE[0]}")/run_provision.sh" \
    -e openssh_server_action=none \
    -e openssh_select_client=true "$@"
