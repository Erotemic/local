#!/usr/bin/env bash
__doc__='
    Install OpenSSH if needed and activate the production SSH server.
    Preserve the client selection, existing security policy and MFA.
    Confirm after testing a fresh login from another machine.

    Run as your regular login user. One foreground sudo per apply.
    Other arguments are passed to Ansible. See README.md for details.

    Example:
        bash provision_ssh_server.sh
        bash provision_ssh_server.sh --check --diff
'

if [[ "${1:-}" == --help || "${1:-}" == -h ]]; then
    printf '%s\n' "$__doc__"
    exit 0
fi

PROVISION_SINGLE_SUDO="${PROVISION_SINGLE_SUDO:-1}" \
    exec bash "$(dirname "${BASH_SOURCE[0]}")/run_provision.sh" \
    -e openssh_server_action=activate \
    -e openssh_install_before_server=true \
    -e openssh_select_client=false "$@"
