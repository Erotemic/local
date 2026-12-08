#!/usr/bin/env bash
__doc__='
Run as your regular user, with or without init.sh. Requires system Python
and sudo for privileged changes. Installs user-local uv if needed.
This is the local machine setup entry point, not a fleet provisioner.
A first dry run may bootstrap uv, Python and Ansible in your user environment.

cd ~/local/ansible

# Dry run (no sudo password needed for the OpenSSH role)
bash run_provision.sh --check --diff

# Apply (prompt for the sudo password); also select the system-wide client
bash run_provision.sh -K

# Keep the stock PATH selection (remove only managed client aliases)
bash run_provision.sh -K -e openssh_manage_client_links=false

# Apply with one foreground sudo authentication (e.g. YubiKey).
# Only use a trusted checkout and uv environment. Builds still run as your user.
# Do not combine with -K. No changes to sudoers or PAM.
PROVISION_SINGLE_SUDO=1 bash run_provision.sh

# Alternative: interactive askpass for each privileged task.
PROVISION_INTERACTIVE_SUDO=1 bash run_provision.sh

# Alternatively, reuse cached sudo authentication if the policy allows it.
sudo -v
bash run_provision.sh

# Allow more time for a very slow build or connection.
bash run_provision.sh -K -e openssh_build_timeout_seconds=21600

# Apply if sudo is passwordless
bash run_provision.sh

# More diagnostics: full installed-tree audit and package inventory
bash run_provision.sh --check --diff -e openssh_audit=true

# Read-only inventory without installation
bash run_provision.sh -e openssh_install=false

# Require a reviewed compatible binary; never compile
bash run_provision.sh -K -e openssh_install_method=binary

# Build/export a fresh binary even if the installation already exists
bash run_provision.sh -K -e openssh_export_binary=true

# Test the installed SSH server on loopback, then automatically stop it
bash run_provision.sh -K -e openssh_server_pilot=true

# Install the pinned version first with the ordinary apply command above.
# Server actions never install software or change client selection.
# Prepare the normal port-22 daemon; preserve the running stock service.
bash run_provision.sh -K -e openssh_server_action=prepare

# Guided activation: test a fresh remote login, then type confirm at the prompt.
# One sudo authentication with PROVISION_SINGLE_SUDO=1; no separate prepare needed.
PROVISION_SINGLE_SUDO=1 bash run_provision.sh -e openssh_server_action=activate

# Only if authorized to add ML-KEM to an existing legacy KEX allowlist:
PROVISION_SINGLE_SUDO=1 bash run_provision.sh \
    -e openssh_server_action=activate -e openssh_server_add_hybrid_kex=true

# Cut over with automatic rollback in 10 minutes. Keep the old session open.
bash run_provision.sh -K -e openssh_server_action=enable

# ONLY after a fresh remote login to port 22 succeeds:
bash run_provision.sh -K -e openssh_server_action=confirm

# Inspect or restore the distribution daemon (no software build needed).
bash run_provision.sh -K -e openssh_server_action=status
bash run_provision.sh -K -e openssh_server_action=rollback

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

# Single authentication for local provisioning. Bootstrap the controller as
# the login user; sudo launches the already available Python environment.
# The playbook switches ordinary tasks back to the login user with runuser.
# This is an explicit root invocation of trusted checkout and controller code.
if [[ "${PROVISION_SINGLE_SUDO:-0}" == 1 ]]; then
    if [[ "${PROVISION_INTERACTIVE_SUDO:-0}" == 1 ]]; then
        echo "Choose either single sudo or interactive askpass, not both." >&2
        exit 1
    fi
    _read_only=0
    for _arg in "$@"; do
        case "$_arg" in
            --check|-C|--syntax-check|--list-tasks|--list-hosts|--list-tags|--help|-h|--version)
                _read_only=1 ;;
            --ask-become-pass|--ask-become-pass=*|-K)
                echo "Single sudo mode cannot be combined with -K." >&2
                exit 1 ;;
        esac
        if [[ "$_arg" =~ ^-[vCDK]*K[vCDK]*$ ]]; then
            echo "Single sudo mode cannot be combined with -K." >&2
            exit 1
        fi
        if [[ "$_arg" =~ ^-[vCD]*C[vCD]*$ ]]; then
            _read_only=1
        fi
    done
fi

# A dry run (or syntax/list/help request) uses the ordinary unprivileged path.
if [[ "${PROVISION_SINGLE_SUDO:-0}" == 1 && "$_read_only" == 0 ]]; then
    if [[ "$EUID" == 0 || ! -t 0 || ! -t 2 ]]; then
        echo "Run single sudo mode as your regular user in a terminal." >&2
        exit 1
    fi

    echo "Authenticating once for this local playbook; builds run as your login user."
    "$UV" run --no-project --python 3.13 --with 'ansible-core>=2.18,<2.21' -- python -I -B -c '
import os
import sys
import sysconfig
from pathlib import Path

playbook = Path(sys.argv[1]).resolve(strict=True)
cli = Path(sysconfig.get_path("scripts")) / "ansible-playbook"
if not cli.is_file():
    raise SystemExit("Ansible controller executable not found in the uv environment")

# Do not run uv as root or preserve arbitrary caller environment variables.
# Keep the virtualenv Python path (resolving symlinks would lose the venv).
os.execv("/usr/bin/sudo", [
    "sudo", "-H", "--", "/usr/bin/env",
    "ANSIBLE_CALLBACK_RESULT_FORMAT=yaml",
    "ANSIBLE_DISPLAY_SKIPPED_HOSTS=false",
    "ANSIBLE_SHOW_TASK_PATH_ON_FAILURE=true",
    sys.executable, "-I", "-B", str(cli),
    "-i", "localhost,", str(playbook), *sys.argv[2:],
    "-e", "{\"provision_single_sudo\":true,\"ansible_su_exe\":\"/usr/sbin/runuser\",\"ansible_su_flags\":\"-s /bin/sh\"}",
])
' "$PROVISION_DPATH/provision.yml" "$@"
    exit $?
fi

# Optional interactive sudo for machines that require hardware-backed PAM.
# Ansible workers do not necessarily retain the controlling terminal.
# Sudo askpass can read from our original terminal instead. Keep these
# environment variables scoped to this invocation, including when pasted.
(
    BECOME_ARGS=()
    if [[ "${PROVISION_INTERACTIVE_SUDO:-0}" == 1 ]]; then
        for arg in "$@"; do
            if [[ "$arg" == --ask-become-pass || "$arg" == --ask-become-pass=* || "$arg" =~ ^-[^-]*K ]]; then
                echo "Interactive sudo mode cannot be combined with -K / --ask-become-pass." >&2
                exit 1
            fi
        done

        PROVISION_TTY="$(tty)" || {
            echo "Interactive sudo needs a terminal. Run this from an interactive shell." >&2
            exit 1
        }
        SUDO_ASKPASS="$(realpath "$PROVISION_DPATH/sudo_askpass.sh")" || exit 1
        if [[ ! -x "$SUDO_ASKPASS" ]]; then
            echo "Missing executable askpass helper: $SUDO_ASKPASS" >&2
            exit 1
        fi
        export PROVISION_TTY SUDO_ASKPASS
        BECOME_ARGS=(-e '{"ansible_become_flags":"-H -A","ansible_local_become_success_timeout":120}')
        echo "Using interactive sudo via $PROVISION_TTY (password or hardware token as requested by PAM)."
    fi

    # Run Ansible with Python 3.13 even on Jammy, whose system Python is older.
    # uv supplies the controller interpreter if necessary. The playbook still
    # uses /usr/bin/python3 for system tasks (e.g. apt) on the managed machine.
    # Standard Ansible output, just easier to read. These settings apply only
    # to this invocation. Keep warnings, failures and the normal recap.
    # The actual setup lives in provision.yml. Add roles there as needed.
    # Pass -K only for ordinary password sudo, not interactive askpass mode.
    ANSIBLE_CALLBACK_RESULT_FORMAT=yaml \
    ANSIBLE_DISPLAY_SKIPPED_HOSTS=false \
    ANSIBLE_SHOW_TASK_PATH_ON_FAILURE=true \
    "$UV" tool run --python 3.13 --from 'ansible-core>=2.18,<2.21' ansible-playbook \
        -i localhost, "$PROVISION_DPATH/provision.yml" "${BECOME_ARGS[@]}" "$@"
)
