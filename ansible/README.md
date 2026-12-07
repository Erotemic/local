# Local provisioning with Ansible

This directory contains reusable provisioning recipes, not an application or
runtime dependency. Use ordinary Ansible inventory and variables. The public
role must not contain personal inventories, credentials, known-host records,
private hostnames, authorization relationships, or machine-specific reports.

## OpenSSH: inspect first, install explicitly

The first role, `openssh_upstream`, is intended for Ubuntu 22.04 LTS and 24.04
LTS. It reports stock package versions/candidates, the PATH-selected client,
stock and pinned executable versions, and compiled hybrid/PQ algorithms. It
can also install a pinned, signed portable OpenSSH release in
`/opt/openssh/<version>`. It never switches the default client or daemon.

The playbook defaults to read-only inspection. Run it as an ordinary user;
only the apt and publication tasks use become. Ansible needs Python on the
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
is inspection only; it does not simulate the full build or apt transaction.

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

The build helper downloads the official tarball, detached signature, and
public signing key, verifies the SHA-256 and signature with the pinned
fingerprint, and only then extracts and builds. It runs `make unit`, checks
for the required hybrid algorithms, and stages with upstream's
`make install-nokeys`. It does not use sudo. Ansible handles dependency
installation and publishes the staged tree using a no-clobber rename into a
root-owned versioned prefix. No third-party package repository is added.

The installation contains both client and passive server binaries and their
helpers. No service is created, started, stopped, restarted or enabled by the
role itself; no host or user keys are generated. No files under `/etc/ssh`
are edited. The new client includes `/etc/ssh/ssh_config` so that normal global
configuration is available. The new server's configuration remains isolated.
The setuid `ssh-keysign` helper is deliberately disabled (host-based client
authentication is not supported by this recipe). Ubuntu's downstream patches
are not included. The build links against system libraries, including OpenSSL;
no replacement OpenSSL is installed.

Apt may install/update supporting libraries. The dependency transaction is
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

### Verify and use the new client

```sh
P=/opt/openssh/10.6p2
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
/opt/openssh/10.6p2/bin/ssh -vv \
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
| `openssh_build_jobs` | `4` | Parallel make jobs |
| `openssh_run_full_tests` | `false` | Also run upstream `make tests` before installing; an existing prefix without recorded full test results is rejected when true |
| `openssh_keep_build` | `false` | Keep source, staging and logs after success |
| `openssh_release` | Pinned dictionary | Update version, checksum, signer as a reviewed unit |

The build recipe supports the pinned hybrid algorithm names. Recheck them on
future version changes rather than relying on version comparison alone. For
a future release update, independently confirm the new checksum/signing key,
update `defaults/main.yml`, then install the new version into its own prefix.
The official upstream release notes are the source of truth. A pinned source
build does **not** receive apt security updates; periodically review upstream
security releases and repeat this process, or return to the supported native
package once it provides the needed capabilities. This is a pilot, not a
replacement package repository. Source builds are reproducible in procedure,
not claimed to be bit-for-bit reproducible across distribution versions.

For rollback at this stage, stop using the explicit versioned executable;
stock `/usr/bin/ssh` and the existing port-22 service remain available. Remove
a versioned prefix only after confirming no process or configuration uses it;
there is deliberately no automatic removal or daemon switch.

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
