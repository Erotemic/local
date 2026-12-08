# Local provisioning with Ansible

The public role installs a pinned portable OpenSSH on Ubuntu 22.04 or 24.04,
without replacing the distribution package. Client selection and production
server activation are independent. Keep personal keys, host aliases and
identity configuration in the private repository.

## Before starting

Run as your ordinary user on the machine being provisioned. `init.sh` is not
required. `run_provision.sh` bootstraps user-local uv, Python and Ansible if
needed, and uses the system Python for target tasks.

```bash
cd ~/local/ansible
```

Examples below use `-K` for ordinary password-based sudo. Omit `-K` for
passwordless sudo. For interactive hardware-backed sudo (e.g. YubiKey),
replace `bash run_provision.sh -K` with:

```bash
PROVISION_SINGLE_SUDO=1 bash run_provision.sh
```

Keep any remaining arguments (e.g. `-e openssh_server_action=enable`). This
uses one normal foreground sudo authentication per apply invocation. The
controller runs as root, but target tasks that download, compile, test, or
write user artifacts run as your original login account. Only use this mode
with a trusted checkout and uv controller environment. It requires sudo
permission to launch the controller; it never changes sudoers or PAM.
Do not combine it with `-K`. The older `PROVISION_INTERACTIVE_SUDO=1` askpass
mode remains available, but may require authentication for every root task.
A dry run needs neither mode. For details see [the reference](docs/openssh-reference.md).

## OpenSSH setup

### Client side setup

**1. Install the pinned release.** On every machine that needs the new client
or server binaries, run:

```bash
bash run_provision.sh --check --diff
bash run_provision.sh -K
```

This reuses the requested installed version, uses an approved compatible
binary archive, or builds from authenticated upstream source. It selects
`/opt/openssh/current`. It does **not** change the running SSH server.

**2. Verify the default client.** Provisioning manages these root-owned links:

```text
/usr/local/bin/ssh -> /opt/openssh/current/bin/ssh
/usr/local/bin/scp -> /opt/openssh/current/bin/scp
/usr/local/bin/sftp -> /opt/openssh/current/bin/sftp
/usr/local/bin/ssh-keygen -> /opt/openssh/current/bin/ssh-keygen
/usr/local/bin/ssh-keyscan -> /opt/openssh/current/bin/ssh-keyscan
/usr/local/bin/ssh-add -> /opt/openssh/current/bin/ssh-add
/usr/local/bin/ssh-agent -> /opt/openssh/current/bin/ssh-agent
```

On a normal Ubuntu PATH, this selects the new client for every user without
editing shell initialization. Remove any earlier manual PATH addition if
desired; provisioning never edits your dotfiles. Clear the current shell's
cached command locations once, then verify:

```bash
hash -r
command -v ssh
ssh -V
```

Expected: `/usr/local/bin/ssh` (or an explicit earlier PATH entry selecting
the same binary). Future provisioning selects a verified release by updating
`/opt/openssh/current`; the aliases do not need to be changed. The stock client
remains at `/usr/bin/ssh`. Existing SSH agents are not replaced. Programs using
an absolute `/usr/bin/ssh` path still use the distribution client.

An existing file, directory or unrelated link at any of these alias paths
causes provisioning to fail before a build or selection change, rather than
overwrite it. To keep the stock PATH selection instead, opt out:

```bash
bash run_provision.sh -K -e openssh_manage_client_links=false
```

This removes only root-owned links with the exact managed targets above;
manual PATH overrides and unrelated files are left alone. It still maintains
`/opt/openssh/current`. Persist this setting in your own inventory if desired.
Server actions never change the client aliases.

**3. Install or generate a hybrid user identity.** Use your existing private
identity provisioning if you already have one. Keep the working private key
in `~/.ssh`, mode 0600, and the public key mode 0644. Do not generate a new
identity over an existing one. For a *new* identity, for example:

```bash
mkdir -p ~/.ssh
chmod 700 ~/.ssh
/opt/openssh/current/bin/ssh-keygen -t mldsa44-ed25519 \
    -f ~/.ssh/id_mldsa44_ed25519
```

Add the identity to the relevant existing host configuration in `~/.ssh/config`:

```sshconfig
Host server.example
    IdentityFile ~/.ssh/id_mldsa44_ed25519
```

Replace the example alias and filename with your own. Retain the classical
identities required by older servers. Ordinary `ssh server.example` should
continue working. Use `ssh -vvv -o ControlPath=none server.example true` to
inspect actual negotiated algorithms; `ssh -Q` only reports capabilities.

### Server side setup

Install the software first (step 1 of client side setup). Production server actions
never download, compile, update the client selection or change the pinned
release. Keep a console recovery path and the existing SSH session open.

**1. (Optional) Pilot or prepare before activation.** These are useful when
checking a new build, a new platform or a complicated server configuration,
but are not prerequisites. The activation command itself prepares and validates
production configuration. To run either separately:

```bash
bash run_provision.sh -K -e openssh_server_pilot=true
bash run_provision.sh -K -e openssh_server_action=prepare
```

**2. (Optional) Authorize a hybrid public key.** Existing authorized keys and
MFA remain in place. If you are authorized to add a new identity and the server
uses standard `authorized_keys`, copy only the public key from a trusted client:

```bash
ssh-copy-id -i ~/.ssh/id_mldsa44_ed25519.pub server.example
```

Use your actual key and host alias. Keep the old keys trusted. Keep an existing
session open and a console recovery path available.

**3. Activate and confirm in one invocation.** On the server:

```bash
bash run_provision.sh -K -e openssh_server_action=activate
```

For hardware-backed sudo, the whole guided activation takes one foreground
sudo invocation (not one authentication per task):

```bash
PROVISION_SINGLE_SUDO=1 bash run_provision.sh -e openssh_server_action=activate
```

The command prepares, validates, switches port 22, arms a ten-minute rollback
timer, and pauses for operator confirmation. The timer keeps running while the
controller waits; no transaction lock is held. From another machine, test a
fresh connection (not a multiplexed session):

```bash
ssh -v -o ControlMaster=no -o ControlPath=none server.example 'hostname; id'
```

Use the normal authorized identity and complete any required MFA. Check the
remote software version, then test any other access paths you need (SFTP,
forwarding, etc.). Do not force ML-KEM on a server whose policy excludes it,
or use `BatchMode=yes` when interactive authentication is required.

Type `confirm` in the waiting server terminal only after your fresh login
succeeds. Any other response or interrupted run leaves the timer armed, and
if the timer has already restored stock SSH the confirmation fails. A separate
`enable`/`confirm` remains available for split workflows. `enable` itself does
not prompt for confirmation; it leaves the rollback timer armed.

**Existing cryptographic and MFA policy:** The generated wrapper includes the
stock configuration and does not override KEX, ciphers, MACs, signature
allowlists or authentication rules. Explicit global algorithm lists must
have the same effective values, including order, under both daemons. The
PAM service is checked when PAM is enabled. Unspecified algorithm defaults
may evolve with OpenSSH. Missing target hybrid algorithms produce a warning
rather than blocking activation. This is software migration, not automatic
cryptographic policy migration.

If you require hybrid readiness before switching, add
`-e openssh_server_require_hybrid=true`. This is a validation condition only;
it neither modifies the allowlists nor requires every subsequent login to use
hybrid algorithms. See the reference for testing fully hybrid connections
when the existing policy permits them.

The old `openssh_server_add_hybrid_kex=true` override is retired. If it was
used during an earlier cutover, let a pending transaction roll back (or
explicitly roll back a confirmed one) before reactivating. The role will not
rewrite a running server's configuration to remove that override.

**Status and recovery:**

From the ordinary login shell, inspect both client and server independently
of Ansible:

```bash
bash ssh_status.sh
bash ssh_status.sh --require-upstream
```

The report shows the PATH-selected client, the provisioned client, the actual
port-22 listener executable(s), the server transaction phase, the persistent
systemd boot links and masks, and whether rollback is still armed. The client report runs unprivileged. The server report uses one ordinary
foreground sudo invocation (including interactive PAM/YubiKey if required)
for all protected reads. Only run the report from a trusted checkout.
This is read-only, uses no uv/Ansible, and needs no full installed-tree audit.

`CONFIRMED UPSTREAM; no automatic rollback scheduled` means the selected
versioned daemon owns every port-22 listener, the activation is confirmed,
the dedicated service is enabled persistently, stock service/socket masks
are persistent, and the rollback timer is inactive and disabled. The
`--require-upstream` option exits nonzero if any of those checks fail.
On a client-only machine, the ordinary report can show distribution SSH
or no server without requiring the upstream server to be enabled.

Check the report after confirmation, and repeat it after an actual reboot
or after the original rollback interval has passed. The boot time in the
report helps distinguish those observations. A pre-reboot status is a
prediction from current systemd and transaction state, not proof of future
boot success. Verify a fresh remote SSH login separately. The PATH report
reflects executable lookup, not aliases, shell functions or an SSH agent.

Additional diagnostics and recovery:

```bash
bash run_provision.sh -K -e openssh_server_action=status
sudo ss -ltnp 'sport = :22'
sudo systemctl status local-openssh-server.service --no-pager
sudo journalctl -u local-openssh-server.service -n 80 --no-pager

# Restore the original distribution listener:
bash run_provision.sh -K -e openssh_server_action=rollback

# Emergency recovery from a console, without Ansible or uv:
sudo /usr/bin/python3 /opt/openssh/server-control.py rollback
```

`prepare` does not activate; `enable` activates with rollback pending;
`activate` combines enable and operator-confirmed commit; `confirm` commits; `rollback` restores the original service/socket. A status
of `not activated` means there is no managed activation to confirm. See
[production transition details](docs/openssh-reference.md#production-server-activation-explicit-opt-in)
for constraints, reloads and upgrades.

## Performance and validation

A new source installation downloads and authenticates source, builds, runs
unit tests, validates staging, publishes and validates the installed tree.
That work is necessary once per release/platform. Prefer a reviewed binary
archive if another compatible machine has already built it.

Reusing a published installation checks its build record, file types,
ownership, modes and client version in a single read-only host-side operation.
It does not re-hash each executable or rerun all linkage/algorithm queries.
Detailed package/algorithm inventory is opt-in. To run it without installation:

```bash
bash run_provision.sh -e openssh_install=false
```

To request the full installed-tree audit (e.g. after a system library update):

```bash
bash run_provision.sh --check --diff -e openssh_audit=true
```

The production prepare and enable operations perform the cheap installed-tree
check and retain the live SSH policy/configuration and rollback validation.
Confirmation, status and rollback do not depend on the software installer.
The transaction deliberately syncs disk state at cutover/confirmation to
preserve reboot recovery; storage I/O can still delay those steps.

For slow initial builds, inspect the build directory printed by the playbook
and follow `progress.log` and the current phase log. The default build timeout
is two hours; override with `-e openssh_build_timeout_seconds=21600` if needed.

## Reference

See [OpenSSH provisioning reference](docs/openssh-reference.md) for the role
layout, bootstrap and sudo details, approved binary reuse, release pin updates,
advanced Ansible use, pilot details and the production transaction internals.
