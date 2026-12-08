# Local provisioning with Ansible

Install the pinned upstream OpenSSH on Ubuntu 22.04 or 24.04. Run these
commands as your regular login user on the machine being provisioned.
No `init.sh`, shell profile edits or separate uv installation are needed.
Use a trusted checkout and controller environment: the SSH entry points use
one foreground sudo invocation by default, and download/build as your user.

```bash
cd ~/local/ansible
```

### Client side setup

```bash
bash provision_ssh_client.sh
hash -r
ssh -V
```

Installs or reuses the pinned version and manages the client tools in
`/usr/local/bin`. Does not change the running server. Existing SSH agents
are not restarted. If needed, start the new agent for your current shell:

```bash
eval "$(/opt/openssh/current/bin/ssh-agent -s)"
```

Keep private keys in `~/.ssh` and manage them and your host configuration
separately. No identities are deployed by this role.

### Server side setup

Keep the existing session open and have a console recovery path available.

```bash
bash provision_ssh_server.sh
```

Installs or reuses the pinned software and activates the production server
without changing the selected client. Preserves existing SSH authentication,
MFA and explicit algorithm policies. Missing hybrid algorithms are reported,
not silently enabled. No separate pilot or prepare command is required.

When prompted, test a **fresh** login from another machine (use your own
trusted host alias and normal authentication):

```bash
ssh -v -o ControlMaster=no -o ControlPath=none server.example
```

Verify the new remote version and complete any MFA. Type `confirm` in the
provisioning terminal only if login works. Otherwise the ten-minute rollback
timer restores the previous server. This confirmation is deliberately retained;
a listener health check cannot prove that your normal remote login works.

### Client and server setup

```bash
bash provision_ssh_all.sh
```

Combines the two workflows in one invocation, with the same remote-login
confirmation. Already confirmed installations do not need another confirmation
when the same verified server is still listening.

### Status and maintenance

```bash
bash ssh_status.sh
bash ssh_status.sh --require-upstream
```

The status report checks the current client, actual port-22 listener, boot
configuration and rollback state. Repeat after reboot to verify persistence.
The strict option exits nonzero unless the upstream server is confirmed and
configured to persist. To restore Ubuntu's server from a console:

```bash
sudo /usr/bin/python3 /opt/openssh/server-control.py rollback
```

If the stock daemon cannot parse your current configuration, fix that before
rolling back (for example, an algorithm supported only by upstream OpenSSH).

### Advanced usage

```bash
bash provision_ssh_all.sh --check --diff
PROVISION_SINGLE_SUDO=0 bash provision_ssh_client.sh -K
```

A dry run does not make privileged changes; a fresh machine may still cache uv,
Python and Ansible. `PROVISION_SINGLE_SUDO=0` opts out of the privileged
controller, using ordinary Ansible become instead (`-K` for password sudo).
No sudoers or PAM changes are made by either mode.

`run_provision.sh` remains the shared, general Ansible entry point. See the
[OpenSSH reference](docs/openssh-reference.md) for release pin updates, binary
reuse, diagnostics, explicit server actions, agent and identity setup, and
rollback limitations. Upstream releases are not automatically updated by apt.
An already activated server uses a versioned binary; switching to a different
server release still requires an explicit migration (see the reference).
