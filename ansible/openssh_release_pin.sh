#!/usr/bin/env bash
__doc__='
Prepare a reviewed OpenSSH release pin. No install, sudo or automatic edit.
Run as your ordinary user. Requires curl, gpg, gpgv, Python 3 and coreutils.

cd ~/local/ansible
# Review the release notes, then pass the new portable release version.
# 10.6p2 is the current example, not an automatic latest-version lookup.
bash openssh_release_pin.sh 10.6p2

# Copy the resulting openssh_release block into:
# roles/openssh_upstream/defaults/main.yml
# Compare its SHA-256 with the official release announcement.
# Then preview and install:
bash run_provision.sh --check --diff
bash run_provision.sh -K
'

# Use this checkout when run as a script, or ~/local when pasted in a shell.
PROVISION_DPATH="$HOME/local/ansible"
if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
    PROVISION_DPATH="$(dirname "${BASH_SOURCE[0]}")"
fi

# Keep the currently trusted release key. A new key requires independent
# review; the optional second argument is an explicitly approved fingerprint.
VERSION=${1:-}
DEFAULTS_FPATH="$PROVISION_DPATH/roles/openssh_upstream/defaults/main.yml"
SIGNER=${2:-$(sed -n "s/^  signer: '\([A-F0-9]\{40\}\)'$/\1/p" "$DEFAULTS_FPATH")}
FETCH_FPATH="$PROVISION_DPATH/roles/openssh_upstream/files/fetch-openssh-source.sh"

if [[ ! $VERSION =~ ^[0-9]+\.[0-9]+p[0-9]+$ || ! $SIGNER =~ ^[A-F0-9]{40}$ ]]; then
    printf 'Usage: bash openssh_release_pin.sh VERSION [INDEPENDENTLY_VERIFIED_SIGNER]\n' >&2
    exit 2
fi

# Download only into a private temporary directory; do not touch installed SSH.
WORK_DPATH=$(mktemp -d) || exit 1
FETCH_FPATH=$(realpath "$FETCH_FPATH") || exit 1
if SHA256=$(cd "$WORK_DPATH" && bash "$FETCH_FPATH" "$VERSION" "$SIGNER"); then
    printf '\nVerified candidate pin (review and copy into %s):\n\n' "$DEFAULTS_FPATH"
    printf "openssh_release:\n  version: '%s'\n  sha256: '%s'\n  signer: '%s'\n" "$VERSION" "$SHA256" "$SIGNER"
    printf '\nOfficial announcement: https://www.openssh.org/txt/release-%s\n' "$VERSION"
    printf 'Compare the digest with the announcement before committing.\n'
    printf 'SHA-256 in upstream base64 format: '
    /usr/bin/python3 -c 'import base64,sys; print(base64.b64encode(bytes.fromhex(sys.argv[1])).decode())' "$SHA256"
    rm -rf -- "$WORK_DPATH"
else
    printf 'Release verification failed. Diagnostic files retained at %s\n' "$WORK_DPATH" >&2
    exit 1
fi
