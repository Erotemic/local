#!/usr/bin/env bash
# Internal helper for run_provision.sh, not a command to run by hand.
# sudo invokes us as the ordinary user and gives us its prompt in $1.
# Ansible workers may lack a controlling terminal, so use the terminal
# recorded by the foreground wrapper. Never write the response anywhere
# except stdout, which sudo reads. Prompt text goes directly to the terminal.

if [[ -z "${PROVISION_TTY:-}" || ! -c "$PROVISION_TTY" ]]; then
    echo "No valid provisioning terminal was supplied." >&2
    exit 1
fi

exec 3<>"$PROVISION_TTY" || exit 1
if [[ ! -t 3 ]]; then
    echo "Provisioning terminal is not a TTY." >&2
    exit 1
fi

printf '%s ' "${1:-sudo password:}" >&3
if ! IFS= read -r -s response <&3; then
    printf '\n' >&3
    exit 1
fi
printf '\n' >&3
printf '%s\n' "$response"
