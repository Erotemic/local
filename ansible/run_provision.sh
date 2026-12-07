#!/usr/bin/env bash
__doc__='
Run as your regular user, with or without init.sh. Requires system Python
and sudo for privileged changes. Installs user-local uv if needed.
This is the local machine setup entry point, not a fleet provisioner.
A first dry run may bootstrap uv, Python and Ansible in your user environment.

cd ~/local/ansible

# Dry run (no sudo password needed for the OpenSSH role)
bash run_provision.sh --check --diff

# Apply (prompt for the sudo password)
bash run_provision.sh -K

# Apply with interactive hardware-backed sudo (local terminal only).
# Test this first on systems where sudo needs a token or other interaction.
# Do not combine with -K. The timeout applies to each become operation.
bash run_provision.sh \
    -e ansible_become_flags=-H \
    -e ansible_local_become_success_timeout=120

# Alternatively, reuse cached sudo authentication if the policy allows it.
sudo -v
bash run_provision.sh

# Allow more time for a very slow build or connection.
bash run_provision.sh -K -e openssh_build_timeout_seconds=21600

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

# Use an existing uv, including installations that are not yet on PATH.
UV=uv
if ! command -v uv >/dev/null 2>&1; then
    UV="$HOME/.local/bin/uv"
    if [[ ! -x "$UV" && -x "$HOME/.cargo/bin/uv" ]]; then
        UV="$HOME/.cargo/bin/uv"
    fi
fi

# Fresh machines need only the official user-local uv bootstrap, not init.sh.
# Download the installer before executing it, and do not edit shell profiles.
# Like the Ansible package download below, this trusts the upstream distributor.
if ! command -v "$UV" >/dev/null 2>&1; then
    echo "uv not found; installing official uv into $HOME/.local/bin"
    (
        UV_INSTALLER=$(mktemp) || exit 1
        trap 'rm -f "$UV_INSTALLER"' EXIT

        if command -v curl >/dev/null 2>&1; then
            curl -LsSf https://astral.sh/uv/install.sh -o "$UV_INSTALLER"
        elif command -v wget >/dev/null 2>&1; then
            wget -O "$UV_INSTALLER" https://astral.sh/uv/install.sh
        else
            echo "Install curl or wget (e.g. sudo apt install curl ca-certificates)." >&2
            exit 1
        fi || exit 1

        UV_NO_MODIFY_PATH=1 UV_INSTALL_DIR="$HOME/.local/bin" sh "$UV_INSTALLER"
    ) || exit 1
    UV="$HOME/.local/bin/uv"
fi

printf 'Using uv: %s\n' "$(command -v "$UV")"
"$UV" --version || exit 1

# Run Ansible with Python 3.13 even on Jammy, whose system Python is older.
# uv supplies the controller interpreter if necessary. The playbook still
# uses /usr/bin/python3 for system tasks (e.g. apt) on the managed machine.
# Standard Ansible output, just easier to read. These settings apply only to
# this invocation. Keep task names, warnings, failures and the normal recap.
# The actual setup lives in provision.yml. Add roles there as needed.
# Pass -K only when you want Ansible to ask for your sudo password.
ANSIBLE_CALLBACK_RESULT_FORMAT=yaml \
ANSIBLE_DISPLAY_SKIPPED_HOSTS=false \
ANSIBLE_SHOW_TASK_PATH_ON_FAILURE=true \
"$UV" tool run --python 3.13 --from 'ansible-core>=2.18,<2.21' ansible-playbook \
    -i localhost, "$PROVISION_DPATH/provision.yml" "$@"
