#!/usr/bin/env bash
__doc__='
Run after init.sh, as your regular user. Requires uv and sudo for changes.
This is the local machine setup entry point, not a fleet provisioner.

cd ~/local/ansible

# Dry run (no sudo password needed for the OpenSSH role)
bash run_provision.sh --check --diff

# Apply (prompt for the sudo password)
bash run_provision.sh -K

# Apply if sudo is passwordless
bash run_provision.sh

# More diagnostics
bash run_provision.sh --check -v

# Require a reviewed compatible binary; never compile
bash run_provision.sh -K -e openssh_install_method=binary

# Build/export a fresh binary even if the installation already exists
bash run_provision.sh -K -e openssh_export_binary=true

# Test the installed SSH server on loopback, then automatically stop it
bash run_provision.sh -K -e openssh_server_pilot=true

# Prepare a new release pin (change the example version as appropriate)
bash openssh_release_pin.sh 10.6p2
'

# Use this checkout when run as a script, or ~/local when pasted in a shell.
PROVISION_DPATH="$HOME/local/ansible"
if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
    PROVISION_DPATH="$(dirname "${BASH_SOURCE[0]}")"
fi

# Standard Ansible output, just easier to read. These settings apply only to
# this invocation. Keep task names, warnings, failures and the normal recap.
# The actual setup lives in provision.yml. Add roles there as needed.
# Pass -K only when you want Ansible to ask for your sudo password.
ANSIBLE_CALLBACK_RESULT_FORMAT=yaml \
ANSIBLE_DISPLAY_SKIPPED_HOSTS=false \
ANSIBLE_SHOW_TASK_PATH_ON_FAILURE=true \
uvx --from 'ansible-core>=2.18,<2.21' ansible-playbook \
    -i localhost, "$PROVISION_DPATH/provision.yml" "$@"
