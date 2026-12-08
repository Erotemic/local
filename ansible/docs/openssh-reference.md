# OpenSSH provisioning reference

For day-to-day commands, start with [client and server setup](../README.md).
Run the commands in this reference from `~/local/ansible` unless stated otherwise.

This directory contains reusable provisioning recipes, not an application or
runtime dependency. Use ordinary Ansible inventory and variables. The public
role must not contain personal inventories, credentials, known-host records,
private hostnames, authorization relationships, or machine-specific reports.

## Normal local setup

The short [README](../README.md) is the normal workflow. The three SSH entry
points invoke the same general `run_provision.sh` launcher:

- `provision_ssh_client.sh`: install/reuse and select the client only.
- `provision_ssh_server.sh`: install/reuse, then activate and confirm the
  server in the same play, without inspecting or changing client aliases or
  `/opt/openssh/current`.
- `provision_ssh_all.sh`: install/reuse once, select the client, and activate
  the server in the same play.

All default to single-sudo mode, with `--check --diff` remaining unprivileged.
Normal activation verifies the host-key-authenticated SSH transport and
commits or rolls back without a prompt. Optional `--guided` requests a fresh
remote login and explicit confirmation. Neither mode uses private user keys
or modifies authorization. The combined play reuses the software installation's validation rather than doing
a second installed-tree preflight. Direct server actions still require an
installed version and retain their independent validation. Pass
`PROVISION_SINGLE_SUDO=0` to use ordinary Ansible become, with `-K` if needed.
The wrappers accept Ansible arguments; use the general entry point below for
arbitrary server operations and recovery rather than overriding wrapper modes.

On a supported Ubuntu machine with system Python and sudo access, after
cloning the repository (`init.sh` is optional):

```sh
cd ~/local/ansible

# Dry run: inspect, validate and plan (no sudo password for the OpenSSH role).
bash run_provision.sh --check --diff

# Apply: request the sudo password only when explicitly requested.
bash run_provision.sh -K

# With passwordless sudo:
bash run_provision.sh
```

`run_provision.sh` is a small, editable shell recipe rather than a custom CLI.
It uses uv to run standard Ansible. If uv is not on PATH, the wrapper checks
`~/.local/bin/uv` and the older `~/.cargo/bin/uv` location before bootstrapping
uv. On a fresh machine it downloads the [official Astral installer](https://docs.astral.sh/uv/getting-started/installation/)
using curl or wget, then executes it as the regular user, installing into
`~/.local/bin` without modifying shell profiles. This bootstrap trusts the
upstream installer over HTTPS; unlike the OpenSSH release, uv is not pinned
or independently signature-verified by this role. If neither downloader is
available, install curl and ca-certificates first. To avoid automatic
bootstrap, install uv yourself before running this script.

`uv tool run` is equivalent to `uvx`. The wrapper explicitly requests Python
3.13 for the Ansible controller; uv obtains it if needed. This also works on
Jammy without replacing its system Python. The target interpreter remains
`/usr/bin/python3`. The first invocation, including `--check`, may install
user-local uv and download/cache Python and Ansible. It does not run `init.sh`
or install other dotfiles.

The `-K` flag is the ordinary Ansible password prompt; it is not forced by
the wrapper. Run as your regular user. For hardware-backed sudo or a policy
that requires frequent authentication, use the local single-sudo mode:

```bash
PROVISION_SINGLE_SUDO=1 bash run_provision.sh
```

This prepares a uv Python/Ansible environment as your user and uses a single
foreground sudo to launch that controller. It never invokes uv as root.
The local play gathers facts and executes ordinary target tasks as the login
account using Ansible's built-in `su` become plugin with Ubuntu's `runuser`
executable. The role explicitly selects root for system tasks. Build
workspaces, source downloads, compilation, tests, binary extraction, and
user artifact caches remain under the original account. A pre-task checks
the gathered user identity against sudo's original UID and name before any
role runs. Each apply is a separate authentication, including prepare,
enable, confirm and rollback. Ordinary `--check --diff` remains unprivileged.

This is an **explicit privileged controller**: trust the checkout, its
Ansible configuration/plugins, and the uv-installed Python and dependencies
as you would any script you run with sudo. It is not a privilege boundary
against someone who can modify those files. Sudo must allow launching the
controller; runuser's PAM account/session policy must permit switching back
to the login account. It does not change either policy, store a password,
or install a persistent root process. Sudo may sanitize environment variables
such as proxies. Use the ordinary mode if the root controller is not allowed.

The alternative interactive askpass mode is still available:

```bash
PROVISION_INTERACTIVE_SUDO=1 bash run_provision.sh
```

Do not combine the two modes or use `-K` with either. Askpass keeps the
controller unprivileged and directs sudo password prompts to the original
terminal via `sudo_askpass.sh`. PAM still controls any YubiKey interaction.
It can prompt repeatedly, because Ansible workers may not share the original
terminal's sudo timestamp. The local become timeout is 120 seconds (requires
ansible-core 2.19 or later). If the system permits cached sudo, `sudo -v`
followed by the ordinary wrapper without `-K` may work, but a cached
credential can expire during a long build. None of these modes changes the
sudoers or PAM configuration.

The wrapper uses the built-in default
callback in YAML result format, hides skipped task/host results and shows the
source path of failed tasks. It does not suppress warnings or errors, and it
forwards all Ansible options as written. Add `-v` for detailed raw probe results.
`--syntax-check` validates syntax and `--list-tasks` lists static tasks (dynamic
includes are expanded only during execution).

`provision.yml` is the editable desired state of the local machine. Nothing is
invoked automatically by `init.sh`. Add or remove roles there as the local
setup evolves. Roles should be idempotent, independently reusable and explicit
about their privileges, decisions and verification limits.

### How to read an Ansible role

Start at `provision.yml`, which runs the chosen roles. For OpenSSH, read these
files in `roles/openssh_upstream/` in order:

| File | Responsibility |
| --- | --- |
| `defaults/main.yml` | Public options, pinned upstream release, dependency list |
| `tasks/main.yml`, `tasks/platform.yml` | Route software and server operations; discover the userland platform |
| `tasks/server_preflight.yml`, `tasks/server.yml` | Check the installed prefix and manage production activation independently |
| `tasks/inspect.yml` | Read-only OS, package and PATH inspection |
| `tasks/inspect_installation.yml` | Same version/capability probes for stock and parallel installations |
| `tasks/install.yml` | Validate platform and paths, choose reuse, download or build |
| `tasks/dependencies.yml` | Simulate apt and reject unsafe transactions |
| `tasks/build.yml`, `tasks/export.yml` | Install dependencies, build unprivileged, save a clean reusable archive |
| `tasks/binary.yml` | Copy or download an explicitly pinned archive, check and extract unprivileged |
| `tasks/validate_tree.yml`, `tasks/check_tree.yml`, `files/check-tree.py` | Verify staging and batch installed-tree checks; full audit for new installations or on request |
| `tasks/publish.yml` | Publish validated tree as root without replacement |
| `files/build-openssh.sh`, `files/fetch-openssh-source.sh` | Internal source authentication, build and staging recipes |
| `openssh_release_pin.sh` | Prepare a new release pin for manual review |
| `tasks/verify.yml` | Read build record, check permissions, version and compiled capabilities |
| `tasks/current.yml` | Select the verified version with a stable root-owned symlink |

A few standard Ansible concepts used here:

- `register` saves the result of a task (e.g. `stdout_lines` and `rc` for a command).
- `when` is a condition controlling whether a task runs. `ansible_check_mode`
  is true during `--check`.
- `changed_when: false` marks a probe as read-only. `check_mode: false` on such
  a probe means it is deliberately executed even in a dry run, not that the
  rest of the playbook stops honoring dry-run mode.
- `become: true` with `become_user: root` marks a system task. In ordinary
  mode it uses sudo. In single-sudo mode the authenticated controller runs
  ordinary tasks as the original account and system tasks as root.
  Never compile as root; do not invoke the playbook directly with sudo.
- `include_tasks` runs a named task file when reached; `import_tasks` brings
  its tasks into the playbook statically. Neither runs an external program.

### What dry run means here

The OpenSSH role validates platform and path safety and explains whether it
would download, build or reuse the pinned release. Detailed stock/package
inventory runs for inspection-only mode or `openssh_audit=true`. If a build is needed, it runs an unprivileged `apt-get -s`
against **cached** metadata, prints proposed package installations/upgrades,
and rejects transactions proposing stock OpenSSH changes or removals. If the
prefix already exists, it runs the lightweight read-only verification instead;
`openssh_audit=true` requests full linkage and algorithm checks.
For a binary plan the role checks the manifest pin and hashes a matching local
archive if present, without downloading anything.
No apt refresh, package installation, source or binary download, build, publication or
cleanup runs in check mode. The package simulation can be incomplete if apt
configuration is not readable or metadata is stale; apply repeats preflight
with its normal privileges and metadata refresh/check. The dry run cannot
establish source authenticity, build success or live authentication for a
not-yet-installed release. On a fresh machine the wrapper may install uv and cache Python and Ansible during a dry run.

## OpenSSH: inspect first, install explicitly

The first role, `openssh_upstream`, is intended for Ubuntu 22.04 LTS and 24.04
LTS. It reports stock package versions/candidates, the PATH-selected client,
stock and pinned executable versions, and compiled hybrid/PQ algorithms. It
can also install a pinned, signed portable OpenSSH release in
`/opt/openssh/<artifact-id>`. After successful installation/verification, it
selects the release via `/opt/openssh/current` and manages `/usr/local/bin`
client aliases by default. It does not edit PATH or switch the running SSH daemon.

The playbook defaults to read-only inspection. Run it as an ordinary user;
only system-level apt, publication and stable-link tasks use become. Ansible needs Python on the
managed host (Ubuntu's system Python is suitable). No Ansible agent is needed.

From the root of this repository, using `uv` on the controller:

```sh
uvx --from 'ansible-core>=2.18,<2.21' ansible-playbook \
    -i localhost, -c local -e ansible_python_interpreter=/usr/bin/python3 \
    ansible/openssh.yml --syntax-check

uvx --from 'ansible-core>=2.18,<2.21' ansible-playbook \
    -i localhost, -c local -e ansible_python_interpreter=/usr/bin/python3 \
    ansible/openssh.yml

uvx --from 'ansible-core>=2.18,<2.21' ansible-playbook \
    -i localhost, -c local -e ansible_python_interpreter=/usr/bin/python3 \
    ansible/openssh.yml -e openssh_install=true -K
```

`-K` prompts for the privilege escalation password; omit it for passwordless
sudo. Do not use global `-b`/`--become`, since the source build is unprivileged.
The local wrapper's single-sudo mode is not a remote provisioning mode.
If Ansible is already installed, use `ansible-playbook` directly. Check mode
uses the read-only planning path described above; it does not perform the
build or refresh apt metadata.

For a remote machine, use your existing working SSH configuration and
pre-established host trust. For example, replace `server.example` with a host
alias you already administer:

```sh
uvx --from 'ansible-core>=2.18,<2.21' ansible-playbook \
    -i server.example, ansible/openssh.yml
uvx --from 'ansible-core>=2.18,<2.21' ansible-playbook \
    -i server.example, ansible/openssh.yml -e openssh_install=true -K
```

The remote login must have the relevant sudo privileges for installation. The
play runs one host at a time and stops the fleet run on a failure. Do not disable
host-key checking. For mixed privilege escalation passwords, provision hosts
individually or use an existing secure Ansible credential workflow.

### What is installed

The pinned release is portable OpenSSH 10.6p2 (2026-11-05). Its checksum and
release signing key are taken from the official release announcement and
portable release page:

- https://www.openssh.org/txt/release-10.6p2
- https://www.openssh.org/portable.html
- https://github.com/openssh/openssh-portable/tree/V_10_6_P2

For a source build, the build helper downloads the official tarball, detached signature, and
public signing key, verifies the SHA-256 and signature with the pinned
fingerprint, and only then extracts and builds. It runs `make unit`, checks
for the required hybrid algorithms, and stages with upstream's
`make install-nokeys`. It does not use sudo. Ansible handles dependency
installation and publishes the staged tree using a no-clobber rename into a
root-owned versioned prefix. No third-party package repository is added. A binary download uses an explicitly approved archive from a trusted build instead of compiling.

The installation contains both client and passive server binaries and their
helpers. Ordinary software provisioning does not create, start, stop, restart
or enable a service, generate keys, or edit `/etc/ssh`. Explicit pilot and
production server operations are described below. The new client includes `/etc/ssh/ssh_config` so that normal global
configuration is available. The new server's configuration remains isolated.
The setuid `ssh-keysign` helper is deliberately disabled (host-based client
authentication is not supported by this recipe). Ubuntu's downstream patches
are not included. The build links against system libraries, including OpenSSL;
no replacement OpenSSL is installed.

Source builds may install/update supporting libraries through apt. The dependency transaction is
simulated and rejected if it would modify stock OpenSSH packages or remove
packages. Ansible's apt `policy_rc_d: 101` and `NEEDRESTART_MODE=l` reduce the
risk of automatic service restarts, but do not make arbitrary package
maintainer scripts or concurrent package updates risk-free. Keep an existing
SSH session or console available, especially on remote machines.

An existing prefix is never overwritten. On repeat runs its root-owned build
record, file types, ownership, modes and client version are checked together.
Full runtime linkage and algorithm checks are performed for new installations
and when `openssh_audit=true` is requested. A recorded checksum is provenance
metadata, not a fresh cryptographic verification of installed binaries. Unknown prefixes, including ones created with a different build
record format, are rejected. Successful build directories are removed unless
requested; failures retain the build directory (printed by Ansible) and logs.
Ansible does not stream subprocess output while a command runs. The source
build uses standard async polling every ten seconds with a configurable
7200-second overall limit; a poll indicates the job has not yet returned,
not that it is making progress. Override with, for example,
`-e openssh_build_timeout_seconds=21600` for six hours. The build helper writes
`progress.log` and phase logs to that directory; use `tail -F` from another
terminal on the managed machine to follow them. Source downloads allow 60
seconds for connection setup and abort if transfer speed stays below one
byte per second for 180 seconds; they retry transient failures twice. There
is no fixed per-download total duration. A slow but progressing download
can continue within the overall Ansible build timeout. Each URL is logged. Ansible interruption may leave the asynchronous unprivileged
build running until it finishes or times out. Inspect running processes and
logs before starting another build; do not remove its working directory while
it is active. Apt and root-owned publication are not asynchronous.

### Prefer binaries, retain the source fallback

The normal entry point is unchanged:

```sh
cd ~/local/ansible
bash run_provision.sh --check --diff
bash run_provision.sh -K
```

`auto` selects, in order:

1. A verified existing installation of the requested version/platform.
2. An approved archive already in the managed user's local artifact cache.
3. A download from the approved HTTPS URL, if configured.
4. A source build from the signed upstream release if no matching approved
   binary is available (no pin, or digest-only pin with no cached file).

A corrupt cache, failed download, wrong digest, malformed pin or failed binary
validation stops the run. It does not silently switch to source. To bypass
an unavailable or broken binary deliberately, select `source`. Binary-only
mode fails instead of compiling. Source mode reuses a verified existing
installation unless explicitly asked to make a new archive.

```sh
# Never compile; use an approved cached/downloadable archive (or reuse).
bash run_provision.sh -K -e openssh_install_method=binary

# Skip binary lookup; build if the requested install is absent.
bash run_provision.sh -K -e openssh_install_method=source

# Make a fresh artifact, even if the requested install already exists.
bash run_provision.sh -K -e openssh_export_binary=true
```

The role still provisions a pinned parallel installation, not an automatic
upgrade of the distribution package. Prefer supported native packages once
those meet the requirements. No third-party package repository is added.

#### Build once, reuse manually

A build and its archive are tied to the exact OpenSSH release, Ubuntu release,
and `dpkg --print-architecture` (not the kernel architecture). The four
primary targets are Jammy/Noble, amd64/arm64. The recipe also accepts armhf
but there is no tested armhf binary. Every source build automatically leaves
an archive in the managed user's `~/.cache/local/openssh-artifacts/` (not the
public checkout). The filename contains the release/platform ID and SHA-256;
Ansible prints its full path and a ready-to-copy YAML manifest entry. Build
logs are retained on failure, or with `openssh_keep_build=true`.

After a successful source build on a compatible machine:

1. Review the build and test results. If needed, run full upstream regressions
   with `-e openssh_run_full_tests=true -e openssh_export_binary=true`. The
   already installed prefix must satisfy the requested test policy; for a
   first full-regression artifact, use a clean compatible builder. Full
   regressions may need extra tools or environment setup.
2. Copy the printed manifest entry into `openssh_binary_artifacts` in
   `roles/openssh_upstream/defaults/main.yml`, preserving any other platform
   entries. Commit the reviewed digest, **not** the archive or host reports.
3. Either manually copy the archive (keep its exact filename) into the same
   relative cache directory on other compatible hosts, or manually upload
   it to a trusted HTTPS location and add its exact URL to the manifest.
4. Pull the reviewed Git changes on the other machines and run the normal
   provisioning command. Check mode explains the choice before applying.

For example, to transfer the archives manually to a host you administer,
use its existing trusted SSH configuration. Replace `server.example` with
that host's alias; only transfer the matching reviewed archive(s).

```sh
# List archives from previous source builds.
ls -lh ~/.cache/local/openssh-artifacts/
# Create the cache on the receiving machine.
ssh server.example 'mkdir -p ~/.cache/local/openssh-artifacts && chmod 700 ~/.cache/local/openssh-artifacts'
# Copy the exact approved archive printed by the build (select the file).
# scp ~/.cache/local/openssh-artifacts/openssh-VERSION-PLATFORM-SHA256.tar.gz server.example:.cache/local/openssh-artifacts/
```

Manifest example (not a real approved binary):

```yaml
openssh_binary_artifacts:
  10.6p2-ubuntu24.04-amd64:
    sha256: REPLACE_WITH_REVIEWED_SHA256
    # Optional for download; omit for manually copied local archives.
    url: https://example.org/releases/openssh-10.6p2-ubuntu24.04-amd64.tar.gz
```

A local archive is not trusted just because it exists or has a plausible
filename. Its digest must match the manifest. The approved archive is hashed
again in a private staging directory before extraction. A binary archive is
not upstream-signed: the pinned digest authenticates the exact reviewed bytes
relative to your trusted Git configuration. The `BUILD-INFO` inside is a build
record, not independent proof of source provenance. Trust the builder and
publication process. Never export a live `/opt` tree: it may have acquired
keys or sensitive local configuration. Explicit export rebuilds from source
and leaves any verified installed prefix unchanged. No CI, automatic uploads,
package server or release service is required.

The binary path installs no compiler or dependencies. Runtime libraries must
resolve on the recipient; if they do not, the role stops before publication.
Deliberately install the necessary native runtime libraries or use a source
build. Exact distro/ABI matching is necessary, not sufficient for all ABI or
CPU compatibility. Validate on representative hosts.

#### Raspberry Pi and OS upgrades

Use `dpkg --print-architecture`. A native arm64 Raspberry Pi running Jammy
uses `/opt/openssh/10.6p2-ubuntu22.04-arm64`. After upgrading to Noble the
same command selects `/opt/openssh/10.6p2-ubuntu24.04-arm64`. Helpers and
configuration paths are compiled into each versioned prefix; never relocate
its contents. Older version-only and platform-specific trees are left alone.
An old installation may not run after an OS upgrade, so the stock SSH remains
an independent recovery path. The role does not upgrade Ubuntu. ARM64 and
ARMHF recipes still need real-machine validation.

#### Updating the pinned release

Read the official portable release notes at https://www.openssh.org/releasenotes.html.
The release version, source SHA-256 and signing fingerprint live together in
`roles/openssh_upstream/defaults/main.yml`. To prepare a new pin, use the same
source verifier the build uses:

```sh
cd ~/local/ansible
# Replace the example with the new portable release you have reviewed.
bash openssh_release_pin.sh 10.6p2
```

This downloads official source and its detached signature into a private
workspace, verifies against the currently pinned signing identity, computes
SHA-256, and prints a ready-to-copy YAML block plus the base64 representation
used in upstream announcements. Compare the published digest and review
release notes before replacing the `openssh_release` block and committing.
The script neither edits the checkout nor installs anything. If upstream
rotates its key, independently authenticate the new fingerprint before
passing it as the optional second argument; never trust a new key solely
because it appeared in the download.

```sh
# After updating the release block and reviewing the change:
git diff -- roles/openssh_upstream/defaults/main.yml
bash run_provision.sh --check --diff
bash run_provision.sh -K
```

Older binary pins never match a new version. The first source build for each
platform generates a new reusable archive; review and approve it as above.
A new release gets a new prefix, so the previous installation remains
available. Check the required hybrid algorithms on each release update.
Neither the binary nor source installations receive automatic apt security
updates: review upstream security releases and repeat this manual process.
No automated update or service cutover is performed.

### Verify and use the new client

```sh
P="/opt/openssh/10.6p2-ubuntu$(. /etc/os-release; printf '%s' "$VERSION_ID")-$(dpkg --print-architecture)"
"$P/bin/ssh" -V
"$P/bin/ssh" -Q kex | grep -E 'mlkem|sntrup'
"$P/bin/ssh" -Q key | grep mldsa
"$P/bin/ssh" -Q sig | grep mldsa
/usr/bin/ssh -V
```

These are capability checks, not proof of negotiated algorithms or enforced
policy. For a server you already trust, inspect an actual fresh connection
using the new client (replace the example host with a configured SSH alias):

```sh
"$P/bin/ssh" -vvv \
    -o ControlMaster=no -o ControlPath=none \
    -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=5 \
    server.example true
```

Look for `kex: algorithm:`, `kex: host key algorithm:`, `signing using`, and
`Authenticated to`. Inspect failures rather than assuming silence means lack of
PQC support. The desired hybrid algorithms are `mlkem768x25519-sha256` and
`ssh-mldsa44-ed25519`. A hybrid key exchange does not prove hybrid host or user
authentication. A successful hybrid login does not prove that classical
fallback is disabled. A separately trusted pilot listener and positive/negative login tests are
useful for a new platform or release, but optional during normal activation.
Production activation verifies the transport; a full external login test is
optional in guided mode. Neither mode deploys user identities.

### Role settings

| Variable | Default | Meaning |
| --- | --- | --- |
| `openssh_install` | `false` | Explicitly permit building/installing |
| `openssh_select_client` | `true` | Manage the stable client selection after verification; false leaves it entirely unchanged |
| `openssh_install_before_server` | `false` | Combine install/reuse and `activate` (or `activate-guided`) in one play; used by the server/all wrappers |
| `openssh_audit` | `false` | Detailed software inventory and full installed-tree linkage/algorithm audit |
| `openssh_install_method` | `auto` | Reuse, approved cached archive, approved download, or signed source. |
| `openssh_binary_artifacts` | `{}` | Exact artifact IDs mapped to reviewed SHA-256 digests and optional HTTPS URLs |
| `openssh_binary_cache_dir` | `~/.cache/local/openssh-artifacts` on target | Location of digest-addressed archives |
| `openssh_export_binary` | `false` | Force fresh source artifact generation even if a verified prefix exists; ordinary source builds always save an archive |
| `openssh_build_jobs` | Auto, at most 4 | Limit jobs to CPU count and roughly one per 768 MiB of RAM; at least 1 |
| `openssh_build_timeout_seconds` | `7200` | Overall source download/build/test/staging timeout; increase for slow systems |
| `openssh_run_full_tests` | `false` | Also run upstream `make tests` before installing; an existing prefix without recorded full test results is rejected when true |
| `openssh_keep_build` | `false` | Keep source, staging and logs after success |
| `openssh_release` | Pinned dictionary | Update version, checksum, signer as a reviewed unit |

The build recipe supports the pinned hybrid algorithm names. Recheck them on
future version changes rather than relying on version comparison alone. For
a future release update, follow the manual release-pin recipe above.
The official upstream release notes are the source of truth. A pinned source
build does **not** receive apt security updates; periodically review upstream
security releases and repeat this process, or return to the supported native
package once it provides the needed capabilities. This is a pilot, not a
replacement package repository. Source builds are reproducible in procedure,
not claimed to be bit-for-bit reproducible across distribution versions.

### Stable client path

Every successful client-selection run, including reuse of an existing verified
prefix, manages `/opt/openssh/current` as a root-owned symbolic link.
Server-only setup leaves that path and all client aliases unchanged. No link
is changed until the requested installed tree has passed verification.
Inspection-only runs never change it; `--check --diff` reports the intended
selection without sudo. An unexpected file, directory, or unmanaged link at
that path is rejected rather than overwritten. Older versioned installations
are retained. There is no automatic downgrade prevention: the reviewed
release pin is the desired version, not a minimum version.

By default, the same provisioning run manages root-owned symlinks in
`/usr/local/bin` for `ssh`, `scp`, `sftp`, `ssh-keygen`, `ssh-keyscan`,
`ssh-add` and `ssh-agent`. Each points to the corresponding executable in
`/opt/openssh/current/bin`. The ordinary Ubuntu PATH prefers these aliases;
no per-user shell configuration is necessary. In an existing Bash session,
run `hash -r` once if it had cached `/usr/bin/ssh`.

The role checks all seven paths before starting a build or changing the
selection. It refuses unmanaged files, directories and different symlinks,
including dangling links. The alias directory and its ancestors must be
root-owned directories without group/world write access. Exact root-owned
links to the stable targets are treated as managed, even if created manually.
The checks are batched; repeated provisioning requires no privileged alias
operation when the links already match. A failed partial creation is safe to
retry; the role never overwrites another file to create an alias.

Set `openssh_manage_client_links=false` to remove only these exact links and
keep the stable installation available. Inspection-only runs and production
server actions do not manage aliases. Dry runs report the planned changes
without sudo. The opt-out does not remove any manually configured PATH entry.

The stock client remains at `/usr/bin/ssh`. Already-running SSH agents,
existing sessions, programs with a different PATH or an absolute binary path,
and the port-22 service are not changed by selecting a client version. To
roll back to an older supported release, restore its reviewed release pin and
run provisioning again; the old installed tree must still pass verification.
Remove a versioned prefix only after confirming no process or configuration
uses it; there is no automatic deletion or daemon switch during ordinary
software provisioning. See Production server activation below.

### Install or generate a hybrid user identity

Use your existing private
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

### Running SSH agents

Client selection changes the executable found on PATH, not a running agent.
A desktop agent or older OpenSSH agent may list a hybrid key yet refuse to
sign. Diagnose the socket/process and actual signature support with:

```sh
echo "$SSH_AUTH_SOCK"
pgrep -a -u "$(id -u)" ssh-agent
ssh-add -T ~/.ssh/id_mldsa44_ed25519.pub
```

Use your real public key path. A temporary fresh agent in this shell is
independent of the previous one:

```sh
eval "$(/opt/openssh/current/bin/ssh-agent -s)"
ssh-add ~/.ssh/id_mldsa44_ed25519
ssh-add -T ~/.ssh/id_mldsa44_ed25519.pub
readlink -f "/proc/$SSH_AGENT_PID/exe"
```

This does not kill the previous agent or change how the desktop starts one.
For a direct-key diagnostic, `ssh -o IdentityAgent=none` bypasses the agent.

## Private repository integration

Keep the inventory and identity steps in a separate private repository. The
public playbook can be invoked directly from the private repository's own
scripts with its inventory file. For example, from a private repo that has
`inventory.yml`, and with the public checkout at `$HOME/local`:

```sh
uvx --from 'ansible-core>=2.18,<2.21' ansible-playbook \
    -i inventory.yml "$HOME/local/ansible/openssh.yml"
uvx --from 'ansible-core>=2.18,<2.21' ansible-playbook \
    -i inventory.yml "$HOME/local/ansible/openssh.yml" \
    -e openssh_install=true -K
```

If the private repo already has its own playbook, it may instead reference the
public role via its role search path, then run private tasks after the role
has verified the new binaries. Pass only nonsecret installation options to
the public playbook. Do not store private keys, passphrases, private inventory
files, or machine inspection logs here. Neither this role nor its build
helper needs to know which key you use, where you are authorized, or how your
identity synchronization works.

## Validation status

The role has mocked transaction and tree-check tests. Run them with
`python3 -m unittest discover -s roles/openssh_upstream/tests -v`. Validate
new changes on one disposable or locally accessible Jammy/Noble machine
before broad rollout; mocked tests do not exercise actual systemd or PAM. The actual signed source is fetched and verified
at installation time.

## Temporary server integration test (opt-in)

Software provisioning and client selection alone do not upgrade the running
SSH server. Ordinary software provisioning intentionally leaves `ssh.service`, `ssh.socket`,
`/etc/ssh` and all real authorization files alone. A separate optional pilot
exercises the newly installed daemon before taking over port 22 explicitly (see below).

After the base OS is healthy, run these commands on the target as its regular
user. The same recipe works on Ubuntu 22.04 or 24.04 and selects the correct
userland architecture automatically.

```sh
cd ~/local/ansible
bash run_provision.sh --check --diff -e openssh_server_pilot=true
bash run_provision.sh -K -e openssh_server_pilot=true
```

The dry run explains the experiment; it does not generate keys, request sudo
unless `-K` was passed, start a daemon, or run authentication tests. The apply
run first provisions/verifies the pinned version, then starts a native
transient systemd service with an independent host key and authorization file
under `/run/local-openssh-pilot`. It binds **only** to `127.0.0.1:2222`. Both
client and daemon use the exact verified versioned prefix. Ubuntu's PAM stack
is used; password, keyboard-interactive and other alternative login mechanisms
are disabled in this isolated config. The tests use two disposable keys, not
your identity. They check real command execution, SFTP, hybrid negotiation and
rejection of each classical-only asymmetric layer. Both disposable user keys
are authorized during the negative user test, so the result is meaningful.

The service is stopped and its state removed after the test (also on test
failure). Systemd enforces a two-hour maximum lifetime even if the controller
is lost; the unit is not enabled at boot. Inspect its journal after a test:

```sh
sudo journalctl -u local-openssh-pilot.service --no-pager -n 80
```

### Optional cross-machine test with an existing hybrid identity

Copy a **single public key only** to a file on the managed host through an
existing trusted connection. Supply the path on that host:

```sh
cd ~/local/ansible
bash run_provision.sh -K -e openssh_server_pilot=true \
    -e "openssh_pilot_public_key=$HOME/pilot-user.pub"
```

After the automated tests pass, the temporary daemon remains running for the
rest of its two-hour lifetime, authorizing only the supplied public key. The
disposable client private keys and their authorizations have been removed.
Fetch the pilot public host key (`/run/local-openssh-pilot/host_key.pub`) via
an existing authenticated SSH connection, not an unauthenticated scan. Use a
local SSH forwarding tunnel to reach the loopback listener. Pin that public
host key under the forwarded endpoint in a separate known-hosts file and use
the actual hybrid private key on the client only. See ordinary OpenSSH
`-L`, `UserKnownHostsFile`, `StrictHostKeyChecking`, `IdentitiesOnly`,
`IdentityAgent`, and `ControlPath` options. Do not copy a personal private key
onto the test server. Stop the pilot when done:

```sh
sudo systemctl stop local-openssh-pilot.service
```

A running previous pilot, occupied port, or leftover state is an error, not
an invitation to kill or overwrite another service. Inspect it manually. If
the unit is stopped and the directory is a leftover from an interrupted pilot,
review `/run/local-openssh-pilot` before removing it. A reboot clears `/run`.

### Scope of the evidence

Read `tasks/pilot.yml`, `tasks/pilot_run.yml`, and
`templates/pilot_sshd_config.j2` in `roles/openssh_upstream/`. This is a
strict **test configuration**, not a replacement for the production SSH
configuration. It does not establish compatibility with custom Match blocks,
CA rules, PAM MFA policies, forwarding rules, existing host keys, or Ubuntu's
socket activation. Actual cross-machine authentication and production policy
must be verified separately. Do not make port 22 point to this test service.
The production transition below is separate from the pilot and does not reuse
its credentials or configuration.

## Production server activation (explicit opt-in)

For the normal workflow use `bash provision_ssh_server.sh` (or
`bash provision_ssh_all.sh` to select the client too). These combine software
installation/reuse and `openssh_server_action=activate` in one play. For
advanced administration of an installed version, use `run_provision.sh`
with `openssh_server_action=activate`. The helper performs enable, a
credential-free transport probe, and confirmation in one locked transaction.
It pins locally configured host public keys in a temporary root-owned trust
file, connects directly to the actual port-22 listeners, verifies the SSH
handshake, and checks that the server returns authentication methods. It
expects the unauthenticated request to be rejected. No user private keys,
agent, passwords, or MFA challenges are used. Authentication rejection may
appear in the server logs. A probe failure restores the stock listener; the
independent ten-minute rollback timer covers interrupted transactions.

For an optional independent remote-login confirmation, run
`bash provision_ssh_server.sh --guided` (or `bash provision_ssh_all.sh --guided`).
The equivalent advanced action is `openssh_server_action=activate-guided`.
It enables the server and uses Ansible's `pause` action to request the exact
word `confirm` after a fresh remote login. The server helper exits before
that pause and the timer remains armed. Declining or losing the terminal
leaves rollback armed. Both modes use one foreground sudo by default;
`prepare` and the isolated pilot are optional.

Production activation preserves the existing security policy. The helper
compares global effective authentication settings and explicitly configured
algorithm lists (including order) from both daemons. It uses the daemons'
existing configuration-test invocations and their debug traces to identify
explicit directives, including those in Include files. Algorithm defaults
that are not explicitly configured may evolve with OpenSSH. If an explicit
list resolves differently under the new version, activation stops for review.
The PAM service name must also remain the same when PAM is enabled.

Missing ML-KEM or hybrid signature algorithms are warnings by default, not
installation or activation failures. The optional
`openssh_server_require_hybrid=true` requires the three target algorithms to
be permitted and public-key authentication enabled, without changing policy.
The prior `openssh_server_add_hybrid_kex` override is retired. If a previous
activation used that override, roll back before reactivating; live managed
configuration is not rewritten on reuse.

On a machine requiring public-key and keyboard-interactive authentication,
test both stages using the ordinary client settings. A local listener check
cannot attest to successful MFA, and provisioning does not read private user
keys or insert temporary production authorization. Automatic confirmation
attests to local transport health and boot enablement, not external login,
firewall reachability or MFA. Use guided mode when end-to-end login assurance
is required. Keep the existing SSH connection open and a console recovery
path available. Do not enable on many
machines at once until one activation and rollback have been tested.

### 1. Prepare without changing the listener

On the target (Ubuntu Jammy or Noble, as the ordinary login account):

```sh
cd ~/local/ansible
bash run_provision.sh --check --diff -e openssh_server_action=prepare
bash run_provision.sh -K -e openssh_server_action=prepare
```

For hardware-backed sudo use `PROVISION_SINGLE_SUDO=1 bash run_provision.sh`
without `-K`, as for other provisioning tasks. Check mode is a plan only; real
production configuration validation needs root to read the host private keys.
Install the pinned version separately with ordinary provisioning before
prepare. Prepare never installs software or changes the client selection.
It checks the installed prefix, creates a persistent hybrid host key `/etc/ssh/ssh_host_mldsa44_ed25519_key` if needed, then validates the
actual SSH configuration with both daemons. It creates an independent wrapper
configuration at `/etc/local-openssh-server/sshd_config` which includes the
stock `/etc/ssh/sshd_config` and its includes, and explicitly supplies all
existing stock host keys and the hybrid key. It prints the fingerprint and
an effective configuration diff. It does not switch services, edit the stock
configuration, add real authorized keys, change firewall policy, or weaken MFA.
The public host key can be read without sudo. Do not regenerate it on each run.

Review the diff and any compatibility errors before proceeding. This version
supports standard port 22 and distribution service/socket units. It refuses
custom ExecStart, nonempty SSHD_OPTS, custom systemd service/socket overrides
(other than recognized Ubuntu-generated socket settings and the old stock
socket dependency), unusual boot states, global security-sensitive policy
mismatches and changed effective values of explicitly configured algorithm lists.
Policies excluding hybrid algorithms are reported, not overridden.
A real login still needs to establish Match-specific settings, PAM behavior,
access-control rules, forwarding and any custom subsystems. Existing SFTP
subsystem paths remain as configured. Host-key paths are captured during
prepare; if rotating/removing old host keys, review and re-prepare the wrapper.

### 2. (Optional) Authorize a hybrid key and pin the hybrid host identity before cutover

The existing authorization policy remains valid. For a hybrid login, if
authorized to add an identity, make sure the desired hybrid public key is in
the **real** authorization file (the pilot used a disposable separate file). With standard
`~/.ssh/authorized_keys`, use `ssh-copy-id -i /path/to/your-hybrid-key.pub host`
over the existing trusted SSH connection. Otherwise follow your existing
private identity management or configured AuthorizedKeysCommand. Do not copy
a private user key onto the server.

Fetch the new public host key over that same trusted, already authenticated
stock SSH connection. For example, with SSH alias `server.example`:

```sh
ssh -o StrictHostKeyChecking=yes -o ControlPath=none server.example \
    cat /etc/ssh/ssh_host_mldsa44_ed25519_key.pub
```

Save the public key under the alias in a dedicated known-hosts file on the
client (see strict test below). Compare its fingerprint against the output
of prepare. Do not use unauthenticated `ssh-keyscan` output as a trust anchor
and do not remove previously trusted classical host keys. If only an old
client is available, the existing host keys still work for that client.

### 3. Enable with a rollback deadline

On the target, in the existing session:

```sh
bash run_provision.sh -K -e openssh_server_action=enable
```

This checks the already installed prefix and repeats live production validation,
then records the initial active and enabled
states of Ubuntu's `ssh.service` and (if present) `ssh.socket`. It persists and
arms `local-openssh-server-rollback.timer` before changing stock activation.
It masks the stock units **without deleting their original enablement links**,
stops the stock socket and listener, then enables and starts
`local-openssh-server.service`. The new listener uses an absolute versioned
upstream binary and its matching helpers; it never follows `/opt/openssh/current`.
The unit uses `KillMode=process`, like stock Ubuntu SSH, to preserve existing
sessions when stopping the listener. Do not rely on the old session surviving;
the independent systemd rollback timer is the recovery mechanism.

The transaction helper checks that the actual versioned listener owns port 22.
If startup fails it attempts immediate restoration. If the operator does not
confirm within 10 minutes, the independent timer restores the stock listener.
The timer is enabled at boot while pending (the 10-minute interval restarts on
reboot), so interrupted pending cutovers remain recoverable. The recovery unit
retries failed rollback operations. Repeating `enable` does not extend the
confirmation window. Do not concurrently modify SSH units/configuration or
upgrade the OS while a transaction is pending.

### 4. Verify from a separate client and confirm (manual/guided path)

Use a new connection, not a reused ControlMaster. First verify ordinary SSH
with the existing host identity and any required MFA. If the server policy
permits the target hybrid algorithms, optionally test hybrid KEX, host and
user authentication, using the prepared host key pinned in a separate
known-hosts file. The strict hybrid example below assumes a public-key-only
login; omit BatchMode for interactive MFA and do not force algorithms
excluded by the existing policy.

```sh
/opt/openssh/current/bin/ssh -o ControlMaster=no -o ControlPath=none server.example 'hostname; id'

# KEY and TRUST refer to your private client files.
# Set KEY to your private identity and TRUST to the file pinned in step 2.
# TRUST contains a single line, `server.example <type> <public-key>`.
/opt/openssh/current/bin/ssh -vvv -p 22 \
    -o ControlPath=none -o BatchMode=yes -o IdentitiesOnly=yes -o IdentityAgent=none \
    -o HostKeyAlias=server.example -o "UserKnownHostsFile=$TRUST" -o GlobalKnownHostsFile=/dev/null \
    -o StrictHostKeyChecking=yes -o UpdateHostKeys=no \
    -o KexAlgorithms=mlkem768x25519-sha256 \
    -o HostKeyAlgorithms=ssh-mldsa44-ed25519 \
    -o PubkeyAcceptedAlgorithms=ssh-mldsa44-ed25519 \
    -i "$KEY" server.example 'hostname; id'
```

Inspect `kex: algorithm`, `kex: host key algorithm`, `signing using` and
`Authenticated to` in the debug log. Test any additional required access
paths (e.g. SFTP, forwarding, MFA or other users) before confirming.
On the server after successful fresh login:

```sh
cd ~/local/ansible
bash run_provision.sh -K -e openssh_server_action=confirm
```

This commits the transaction and disarms rollback. Confirmation checks the
listener and boot enablement; it cannot independently attest to your external
login, so do not run it until you have verified access. Where the existing policy allows them, hybrid algorithms are available, not
exclusive, during migration. New clients may still prefer
known classical host keys or their existing user identities. Set strict
per-host algorithm options and trust the persistent hybrid host key in your
private client config when ready; do not globally break older hosts.

### Independent status and persistence checks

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

### Inspect, reload, or restore

```sh
bash run_provision.sh -K -e openssh_server_action=status
systemctl status local-openssh-server.service local-openssh-server-rollback.timer --no-pager
sudo journalctl -u local-openssh-server.service -n 80 --no-pager
sudo systemctl reload local-openssh-server.service

# Return to Ubuntu SSH, even after confirmation (no rebuild):
bash run_provision.sh -K -e openssh_server_action=rollback

# Recovery from console if Ansible/uv/the checkout is unavailable:
sudo /usr/bin/python3 /opt/openssh/server-control.py rollback
```

The original stock enablement links are never disabled and are unmasked on
rollback. Rollback restores the original active socket/service combination
and leaves the generated hybrid host key and upstream installation intact.
The root-owned transaction helper is internal to this role; no new user
CLI/package is needed. Stock packages remain installed. While the upstream
server is selected, stock service/socket are masked; use the new service name
for status/reload/restart. Stock package updates may report masked-unit notices;
they do not update the pinned running daemon. Review OS upgrades separately.
Ordinary provisioning changes the client selection only. To switch the server
to a different version with this first implementation, restore stock, run the
new release's pilot, and repeat prepare/enable/confirm. Do not remove a prefix
that is still serving connections or needed by rollback. A failed or interrupted
rollback can be retried via the helper; inspect its journal:

```sh
sudo journalctl -u local-openssh-server-rollback.service -n 100 --no-pager
```

Unit and transaction logic has mocked tests in
`roles/openssh_upstream/tests/test_server_control.py`. Run with ordinary
Python: `python3 -m unittest discover -s roles/openssh_upstream/tests -v`.
These are not real systemd/Ubuntu SSH integration tests. Verify on a single
locally recoverable machine first.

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

Direct production prepare, enable and activation operations perform the cheap installed-tree
check. Combined server setup reuses the successful installation check.
Both retain live SSH policy/configuration and rollback validation.
Confirmation, status and rollback do not depend on the software installer.
The transaction deliberately syncs disk state at cutover/confirmation to
preserve reboot recovery; storage I/O can still delay those steps.

For slow initial builds, inspect the build directory printed by the playbook
and follow `progress.log` and the current phase log. The default build timeout
is two hours; override with `-e openssh_build_timeout_seconds=21600` if needed.
