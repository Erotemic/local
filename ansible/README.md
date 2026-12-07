# Local provisioning with Ansible

This directory contains reusable provisioning recipes, not an application or
runtime dependency. Use ordinary Ansible inventory and variables. The public
role must not contain personal inventories, credentials, known-host records,
private hostnames, authorization relationships, or machine-specific reports.

## Normal local setup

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

The `-K` flag is the ordinary Ansible
option for prompting for the sudo password; it is **not** forced by the script.
Run as your regular user, not with sudo. For interactive PAM (e.g. YubiKey),
try `sudo -v` in the same terminal, then run `bash run_provision.sh` without
`-K`. This only works if the existing sudo policy permits Ansible to reuse
that authentication. The role probes become before doing privileged work.
A cached credential can expire during a long build; the probe does not
bypass MFA or guarantee later privileged tasks will succeed.

If cached authentication does not work, use the optional interactive sudo
mode from your local terminal:

```sh
PROVISION_INTERACTIVE_SUDO=1 bash run_provision.sh
```

No `-K` in this mode. The wrapper exports the terminal path and selects the
small `sudo_askpass.sh` helper. Standard Ansible passes `-H -A` to sudo, which
uses the helper for password prompts instead of asking Ansible to provide a
password. The helper reads the response without echoing from the original
terminal and returns it directly to sudo; it stores no password, changes no
sudoers or PAM settings, and runs as the regular user. PAM still decides
whether additional authentication (e.g. YubiKey touch) is required.

Ansible has a 120-second timeout per become operation in this mode (the
local become timeout requires ansible-core 2.19 or later). The terminal and
askpass environment is limited to this invocation. You may be prompted
multiple times as the playbook executes privileged tasks. A PAM status message
printed to stdout may cause Ansible to warn about junk after JSON; check the
actual task result, and do not ignore failures. This mechanism is only for
local interactive provisioning, not for remote or unattended runs. Normal
`--check --diff` needs no special sudo mode. No change to the system sudo
policy is necessary.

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
| `tasks/main.yml` | Explain mode, inspect, then optionally plan/install |
| `tasks/inspect.yml` | Read-only OS, package and PATH inspection |
| `tasks/inspect_installation.yml` | Same version/capability probes for stock and parallel installations |
| `tasks/install.yml` | Validate platform and paths, choose reuse, download or build |
| `tasks/dependencies.yml` | Simulate apt and reject unsafe transactions |
| `tasks/build.yml`, `tasks/export.yml` | Install dependencies, build unprivileged, save a clean reusable archive |
| `tasks/binary.yml` | Copy or download an explicitly pinned archive, check and extract unprivileged |
| `tasks/validate_tree.yml`, `tasks/check_tree.yml` | Verify staging types, permissions, provenance, linkage and algorithms |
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
- `become: true` uses sudo for a particular task. Do not escalate the whole
  playbook; OpenSSH must be built as an ordinary user.
- `include_tasks` runs a named task file when reached; `import_tasks` brings
  its tasks into the playbook statically. Neither runs an external program.

### What dry run means here

The OpenSSH role inspects the stock and requested installation, validates
platform and path safety, and explains whether it would download, build or reuse the
pinned release. If a build is needed, it runs an unprivileged `apt-get -s`
against **cached** metadata, prints proposed package installations/upgrades,
and rejects transactions proposing stock OpenSSH changes or removals. If the
prefix already exists, it runs the normal read-only verification instead.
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
selects the release via `/opt/openssh/current`. It does not edit PATH or
switch the running SSH daemon.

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
helpers. No service is created, started, stopped, restarted or enabled by the
role itself; no host or user keys are generated. No files under `/etc/ssh`
are edited. The new client includes `/etc/ssh/ssh_config` so that normal global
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
record, binary files and capabilities are checked; a recorded checksum is
provenance metadata, not a fresh cryptographic verification of installed
binaries. Unknown prefixes, including ones created with a different build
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
"$P/bin/ssh" -vv \
    -o ControlMaster=no -o ControlPath=none \
    -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=5 \
    server.example true
```

Look for `kex: algorithm:`, `kex: host key algorithm:`, `signing using`, and
`Authenticated to`. Inspect failures rather than assuming silence means lack of
PQC support. The desired hybrid algorithms are `mlkem768x25519-sha256` and
`ssh-mldsa44-ed25519`. A hybrid key exchange does not prove hybrid host or user
authentication. A successful hybrid login does not prove that classical
fallback is disabled. A separately trusted pilot listener, positive/negative
login tests, agent compatibility and normal SSH workflow tests are required
before any primary daemon cutover. This first overlay intentionally does not
implement that cutover or change user identities.

### Role settings

| Variable | Default | Meaning |
| --- | --- | --- |
| `openssh_install` | `false` | Explicitly permit building/installing |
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

Every successful installation run, including reuse of an existing verified
prefix, manages `/opt/openssh/current` as a root-owned symbolic link. No link
is changed until the requested installed tree has passed verification.
Inspection-only runs never change it; `--check --diff` reports the intended
selection without sudo. An unexpected file, directory, or unmanaged link at
that path is rejected rather than overwritten. Older versioned installations
are retained. There is no automatic downgrade prevention: the reviewed
release pin is the desired version, not a minimum version.

To use the provisioned client on any machine, put this in your own shell
initialization (the provisioning role does not edit it):

```bash
if [[ -x /opt/openssh/current/bin/ssh ]]; then
    export PATH="/opt/openssh/current/bin:$PATH"
fi
```

Use `/opt/openssh/current/bin/ssh-keygen` for version-independent explicit
invocations. The stock client remains at `/usr/bin/ssh`. Already-running SSH
agents, existing sessions, GUI programs with a different PATH and the port-22
service are not changed by selecting a client version. To roll back to an
older supported release, restore its reviewed release pin and run provisioning
again; the old installed tree must still pass verification. For immediate
access to the distribution client, invoke `/usr/bin/ssh` directly or remove
the PATH preference. Remove a versioned prefix only after confirming no
process or configuration uses it; there is no automatic deletion or daemon
switch.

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

The overlay's YAML and shell syntax were checked during authoring; the
controller's Ansible package and an Ubuntu execution environment were not
available for a real playbook run. Run the syntax-check and read-only commands
first, then validate on one disposable or locally accessible Jammy/Noble
machine before broad rollout. The actual signed source is fetched and verified
at installation time.

## Temporary server integration test (opt-in)

Software provisioning and client selection alone do not upgrade the running
SSH server. The public role intentionally leaves `ssh.service`, `ssh.socket`,
`/etc/ssh` and all real authorization files alone. A separate optional pilot
exercises the newly installed daemon before we consider taking over port 22.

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
The subsequent production transition should preserve ordinary `ssh host`
usage, validate the actual host policy, and use a recoverable cutover.
