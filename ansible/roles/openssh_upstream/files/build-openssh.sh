#!/usr/bin/env bash
# Only builds and stages upstream OpenSSH. No sudo, apt, service or key changes.
set -euo pipefail
export LC_ALL=C
umask 022
[[ $EUID != 0 ]] || { echo 'Do not build as root' >&2; exit 1; }
[[ $# == 5 ]] || exit 2
version=$1 sha256=$2 signer=$3 jobs=$4 full_tests=$5
[[ $version =~ ^[0-9]+\.[0-9]+p[0-9]+$ && $sha256 =~ ^[a-f0-9]{64}$ && $signer =~ ^[A-F0-9]{40}$ && $jobs =~ ^[1-9][0-9]*$ ]] || exit 2
[[ $full_tests == yes || $full_tests == no ]] || exit 2
prefix=/opt/openssh/$version
work=$PWD
base=https://cdn.openbsd.org/pub/OpenBSD/OpenSSH
tarball=openssh-$version.tar.gz
fail() { printf 'ERROR: %s\nBuild logs: %s\n' "$*" "$work" >&2; exit 1; }
runlog() {
    local log=$1; shift
    if ! "$@" > "$work/$log" 2>&1; then
        tail -n 80 "$work/$log" >&2
        fail "$log failed"
    fi
}
fetch() {
    curl --proto '=https' --tlsv1.2 --fail --show-error --location --retry 3 --output "$2" "$1"
}
fetch "$base/portable/$tarball" "$tarball"
fetch "$base/portable/$tarball.asc" "$tarball.asc"
fetch "$base/RELEASE_KEY.asc" RELEASE_KEY.asc
printf '%s  %s\n' "$sha256" "$tarball" | sha256sum --check --status || fail 'Source checksum mismatch'
mkdir -m 0700 gnupg
gpg --batch --homedir "$work/gnupg" --import RELEASE_KEY.asc
gpg --batch --homedir "$work/gnupg" --export "$signer" > release-key.gpg
[[ -s release-key.gpg ]] || fail 'Pinned release key not found'
gpgv --homedir "$work/gnupg" --keyring "$work/release-key.gpg" --status-fd 1 "$tarball.asc" "$tarball" > signature.status
awk -v f="$signer" '$1=="[GNUPG:]" && $2=="VALIDSIG" && ($3==f || $NF==f) {ok=1} END {exit !ok}' signature.status || fail 'Unexpected release signer'
tar -xzf "$tarball"
cd "openssh-$version"
runlog configure.log ./configure --prefix="$prefix" --sysconfdir="$prefix/etc" --libexecdir="$prefix/libexec" --with-privsep-path="$prefix/var/empty" --with-privsep-user=sshd --with-pam --with-pam-service=sshd --with-libedit --with-kerberos5=/usr
runlog build.log make -j"$jobs"
runlog unit.log make unit
full_status=not_run
if [[ $full_tests == yes ]]; then
    runlog regression.log make tests
    full_status=passed
fi
[[ $(./ssh -V 2>&1) == "OpenSSH_$version,"* ]] || fail 'Unexpected built version'
./ssh -Q kex | grep -Fx 'mlkem768x25519-sha256' >/dev/null || fail 'Hybrid KEX unavailable'
./ssh -Q key | grep -Fx 'ssh-mldsa44-ed25519' >/dev/null || fail 'Hybrid key unavailable'
./ssh -Q sig | grep -Fx 'ssh-mldsa44-ed25519' >/dev/null || fail 'Hybrid signature unavailable'
mkdir -p "$work/stage"
runlog install.log make install-nokeys DESTDIR="$work/stage"
tree=$work/stage$prefix
# Hostbased client authentication is deliberately not enabled by this recipe.
chmod 0755 "$tree/libexec/ssh-keysign"
# Keep stock global client configuration without changing it. User config is
# read in the usual way. Server config is independent and never activated here.
printf 'Include /etc/ssh/ssh_config\n' > "$tree/etc/ssh_config"
{
    printf 'version=%s\nsource_sha256=%s\nsource_signer=%s\n' "$version" "$sha256" "$signer"
    printf 'unit_tests=passed\nfull_regression_tests=%s\n' "$full_status"
    printf 'built_utc=%s\narchitecture=%s\n' "$(date -u +%FT%TZ)" "$(uname -m)"
} > "$tree/BUILD-INFO"
printf 'Verified upstream source and staged tested installation: %s\n' "$tree"
