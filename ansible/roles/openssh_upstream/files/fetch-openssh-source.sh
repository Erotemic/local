#!/usr/bin/env bash
# Internal shared helper for builds and release-pin preparation.
# Run in a fresh private working directory. No sudo, extraction or build.
# A build MUST supply the reviewed SHA-256; pin preparation may omit it and
# derive the candidate digest from the independently authenticated source.
set -Eeuo pipefail
export LC_ALL=C
umask 077
[[ $# == 2 || $# == 3 ]] || { echo 'Expected: VERSION SIGNER [EXPECTED_SHA256]' >&2; exit 2; }
version=$1 signer=$2 expected=${3:-}
[[ $version =~ ^[0-9]+\.[0-9]+p[0-9]+$ && $signer =~ ^[A-F0-9]{40}$ ]] || { echo 'Invalid release or signer' >&2; exit 2; }
[[ -z $expected || $expected =~ ^[a-f0-9]{64}$ ]] || { echo 'Invalid SHA-256' >&2; exit 2; }
base=https://cdn.openbsd.org/pub/OpenBSD/OpenSSH
tarball=openssh-$version.tar.gz
work=$PWD
fetch() {
    # Bound connection setup and detect stalled transfers, but do not impose
    # a deadline on a slow transfer that is still making progress. The
    # Ansible build has its own configurable overall time budget.
    printf 'Downloading %s (60s connect timeout; 180s stall timeout)\n' "$1" >&2
    curl --connect-timeout 60 --speed-limit 1 --speed-time 180 --proto '=https' --proto-redir '=https' --tlsv1.2 --fail --show-error --silent --location --retry 2 --output "$2" "$1"
}
printf 'Fetching %s and its detached signature from OpenBSD\n' "$tarball" >&2
fetch "$base/portable/$tarball" "$tarball"
fetch "$base/portable/$tarball.asc" "$tarball.asc"
fetch "$base/RELEASE_KEY.asc" RELEASE_KEY.asc
printf 'Downloads complete; checking checksum and detached signature\n' >&2
actual=$(sha256sum "$tarball")
actual=${actual%% *}
if [[ -n $expected && $actual != "$expected" ]]; then
    echo 'Source SHA-256 mismatch' >&2
    exit 1
fi
# Use a private GnuPG home. Do not consult the operator's personal trust store.
mkdir -m 0700 gnupg
gpg --batch --homedir "$work/gnupg" --import RELEASE_KEY.asc >&2
gpg --batch --homedir "$work/gnupg" --export "$signer" > release-key.gpg
[[ -s release-key.gpg ]] || { echo 'Pinned release key not found' >&2; exit 1; }
gpgv --homedir "$work/gnupg" --keyring "$work/release-key.gpg" --status-fd 1 "$tarball.asc" "$tarball" > signature.status
# VALIDSIG reports the signing fingerprint and, for a subkey, the primary
# fingerprint as its last field. Require the previously trusted identity.
awk -v f="$signer" '$1=="[GNUPG:]" && $2=="VALIDSIG" && ($3==f || $NF==f) {ok=1} END {exit !ok}' signature.status || { echo 'Unexpected release signer' >&2; exit 1; }
# Only the digest is emitted to stdout, after all checks pass.
printf '%s\n' "$actual"
