#!/usr/bin/env bash
# Internal build helper, invoked by Ansible's build.yml. Not an init recipe:
# inputs are a reviewed version, checksum, signing fingerprint, build job
# count and yes/no full-test flag. Run in a private temporary directory.
# Only builds and stages upstream OpenSSH. No sudo, apt, service or key changes.
# Strict error handling here prevents publication of partially built software.
set -Eeuo pipefail
export LC_ALL=C
umask 022
# Reject bad arguments before touching the build directory.
[[ $EUID != 0 ]] || { echo 'Do not build as root' >&2; exit 1; }
[[ $# == 6 ]] || { echo 'Expected: VERSION PLATFORM SHA256 SIGNER JOBS yes|no' >&2; exit 2; }
version=$1 platform=$2 sha256=$3 signer=$4 jobs=$5 full_tests=$6
[[ $version =~ ^[0-9]+\.[0-9]+p[0-9]+$ && $sha256 =~ ^[a-f0-9]{64}$ && $signer =~ ^[A-F0-9]{40}$ && $jobs =~ ^[1-9][0-9]*$ ]] || exit 2
[[ $full_tests == yes || $full_tests == no ]] || exit 2
[[ $platform =~ ^ubuntu(22\.04|24\.04)-(amd64|arm64|armhf)$ ]] || { echo 'Unexpected platform' >&2; exit 2; }
# Validate the ABI locally too, rather than trusting caller or kernel architecture.
[[ $platform == "ubuntu$(. /etc/os-release; printf '%s' "$VERSION_ID")-$(dpkg --print-architecture)" ]] || { echo 'Platform mismatch' >&2; exit 2; }
prefix=/opt/openssh/$version-$platform
work=$PWD
tarball=openssh-$version.tar.gz
# Ansible collects the command output after completion. Progress and individual
# phase logs are also written on the managed host for live inspection.
trap 'printf "ERROR: build command failed at line %s; logs: %s\n" "$LINENO" "$work" >&2' ERR
fail() {
    printf 'ERROR: %s\nBuild logs: %s\n' "$*" "$work" >&2
    exit 1
}
progress() {
    printf '%s %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "$work/progress.log"
}
runlog() {
    local log=$1
    shift
    progress "Running: $log ($*)"
    if ! "$@" > "$work/$log" 2>&1; then
        tail -n 80 "$work/$log" >&2
        fail "$log failed"
    fi
}
# 1. Fetch and authenticate the official source using the same helper used
# by the manual release-pin recipe. A reviewed SHA-256 is mandatory here.
progress "Fetching and verifying upstream source, detached signature and release key"
runlog source.log bash "$work/fetch-openssh-source.sh" "$version" "$signer" "$sha256"
# 2. Only extract and compile after authentication succeeds. Link against
# the distribution libraries; use its PAM service but isolate the paths for
# the parallel binaries, configuration, helpers and privilege separation.
progress "Source checksum and signature verified; configuring OpenSSH"
tar -xzf "$tarball"
cd "openssh-$version"
runlog configure.log ./configure \
    --prefix="$prefix" \
    --sysconfdir="$prefix/etc" \
    --libexecdir="$prefix/libexec" \
    --with-privsep-path="$prefix/var/empty" \
    --with-privsep-user=sshd \
    --with-pam \
    --with-pam-service=sshd \
    --with-libedit \
    --with-kerberos5=/usr

# 3. Build and test as the ordinary login user. Full regressions are optional;
# unit tests are mandatory for every newly built installation.
runlog build.log make -j"$jobs"
runlog unit.log make unit
full_status=not_run
if [[ $full_tests == yes ]]; then
    runlog regression.log make tests
    full_status=passed
fi
# 4. Check exact identifiers rather than assuming capabilities from version.
progress "Checking built version and required hybrid algorithms"
[[ $(./ssh -V 2>&1) == "OpenSSH_$version,"* ]] || fail 'Unexpected built version'
./ssh -Q kex | grep -Fx 'mlkem768x25519-sha256' >/dev/null || fail 'Hybrid KEX unavailable'
./ssh -Q key | grep -Fx 'ssh-mldsa44-ed25519' >/dev/null || fail 'Hybrid key unavailable'
./ssh -Q sig | grep -Fx 'ssh-mldsa44-ed25519' >/dev/null || fail 'Hybrid signature unavailable'
# 5. Stage rather than install into the real prefix. install-nokeys avoids
# host-key generation, and DESTDIR keeps the entire tree in this workspace.
progress "Staging installation without generating host keys"
mkdir -p "$work/stage"
runlog install.log make install-nokeys DESTDIR="$work/stage"
tree=$work/stage$prefix
# Hostbased client authentication is deliberately not enabled by this recipe.
chmod 0755 "$tree/libexec/ssh-keysign"
# Keep stock global client configuration without changing it. User config is
# read in the usual way. Server config is independent and never activated here.
printf 'Include /etc/ssh/ssh_config\n' > "$tree/etc/ssh_config"
# Provenance/test record used by the role to validate future reruns. This is
# not a signature or a hash inventory of the installed files.
{
    printf 'version=%s\nsource_sha256=%s\nsource_signer=%s\n' "$version" "$sha256" "$signer"
    printf 'unit_tests=passed\nfull_regression_tests=%s\n' "$full_status"
    printf 'platform=%s\nprefix=%s\n' "$platform" "$prefix"
    printf 'built_utc=%s\narchitecture=%s\n' "$(date -u +%FT%TZ)" "$(uname -m)"
} > "$tree/BUILD-INFO"
progress "Verified source and staged tested installation: $tree"
