#!/usr/bin/env bash
# NixOS has no /bin/bash, so this resolves bash from PATH.

set -C # noclobber: prevent overwriting files with redirection
set -u # treat unset variables as an error and exit immediately
set -e # exit immediately if a command exits with a non-zero status
set -o pipefail # return the status of the last command in the pipe that failed
set -E # let functions and subshells inherit the ERR trap

stime=$(date -u +%Y%m%dT%H%M%SZ)
based=$(cd -- "$(dirname -- "$0")" && pwd)
pname=$(basename -- "$0")
repo=https://downloads.claude.ai/claude-desktop/apt/stable

print_help() {
    cat <<EOF
Name:
    $pname - update claude-desktop's sources.json from Anthropic's apt repository

Usage:
    $0

Inputs:
    - files
        - $based/archive-keyring.asc (Anthropic's repository signing key)
        - $based/sources.json
    - network
        - $repo/dists/stable/Release{,.gpg}
        - $repo/dists/stable/main/binary-{amd64,arm64}/Packages

Outputs:
    Rewrites $based/sources.json when a newer version is published, and exit status:

        0  sources.json is up to date or was rewritten
        1  the repository could not be read or verified

Description:
    Verifies the Release file against the signing key and its Valid-Until date,
    checks each Packages index against the SHA256 listed in Release, and picks
    the newest version published for both amd64 and arm64. The .deb files are
    not downloaded: their SHA256 is taken from the verified index.

Notes:
    Requires curl, gpg, gpgv, jq, awk and nix on PATH (\`nix develop\` provides them).
    The key fingerprint must be 31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE, as
    published at https://code.claude.com/docs/en/desktop-linux .
EOF
}

##############################################################################################
exec 3>&2
# The unreachable marker at the end of this script makes the ERR trap look
# unreachable as well, and these are then reported as never invoked.
# shellcheck disable=SC2329
MSG() {
    echo "$pname pid:$$ stime:$stime etime:$(date -u +%Y%m%dT%H%M%SZ) $*"	>&3
}

trap 'ERROR_HANDLER' ERR
EMSG="line:$LINENO ERROR"
# shellcheck disable=SC2329
ERROR_HANDLER()	{
    MSG "line:$LINENO ERROR status ${PIPESTATUS[*]}"
    [ "$EMSG" ] && MSG "$EMSG"
    MSG "line:$LINENO EXIT with error."
    exit 1
}

PROGRESS() {
    local lineno="$1"
    shift
    local PMSG="$*"
    # MSG "line:$lineno INFO $PMSG"
    EMSG="line:$lineno ERROR while ${PMSG}."
}

##############################################################################################
PROGRESS "$LINENO" "checking arguments"

case "${1:-}" in
-h | --help)
    print_help
    exit 0
    ;;
esac

tmpd=$(mktemp -d -t "$pname.$stime.$$.XXXXXXXX")
trap 'rm -rf "$tmpd"' EXIT

##############################################################################################
PROGRESS "$LINENO" "verifying the signing key fingerprint"

gpg --show-keys --with-colons "$based/archive-keyring.asc" |
    awk -F: '$1 == "fpr" { print $10 }' >"$tmpd/fingerprints"
EMSG="line:$LINENO ERROR archive-keyring.asc is not the key documented by Anthropic."
[ "$(cat "$tmpd/fingerprints")" = 31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE ]

##############################################################################################
PROGRESS "$LINENO" "verifying the Release file"

gpg --dearmor <"$based/archive-keyring.asc" >"$tmpd/keyring.gpg"
curl -fsSL -o "$tmpd/Release" "$repo/dists/stable/Release"
curl -fsSL -o "$tmpd/Release.gpg" "$repo/dists/stable/Release.gpg"
gpgv --keyring "$tmpd/keyring.gpg" "$tmpd/Release.gpg" "$tmpd/Release"

valid_until=$(sed -n 's/^Valid-Until: //p' "$tmpd/Release")
EMSG="line:$LINENO ERROR Release expired at $valid_until."
[ "$(date -u -d "$valid_until" +%s)" -gt "$(date -u +%s)" ]

##############################################################################################
# Each line of $tmpd/<arch> is "<version> <filename> <sha256>".
printf '%s\n' amd64 arm64 |
while read -r arch; do
    PROGRESS "$LINENO" "reading the $arch Packages index"
    curl -fsSL -o "$tmpd/Packages.$arch" "$repo/dists/stable/main/binary-$arch/Packages"
    awk -v path="main/binary-$arch/Packages" -v local="$tmpd/Packages.$arch" '
        /^[A-Za-z0-9-]+:/ { section = $1 }
        section == "SHA256:" && $3 == path { print $1 "  " local }
        ' "$tmpd/Release" >"$tmpd/Packages.$arch.sha256"
    EMSG="line:$LINENO ERROR Release lists no SHA256 for main/binary-$arch/Packages."
    [ -s "$tmpd/Packages.$arch.sha256" ]
    PROGRESS "$LINENO" "checking the $arch Packages index against Release"
    sha256sum --quiet -c "$tmpd/Packages.$arch.sha256"
    awk '
        /^Package: / { pkg = $2 }
        /^Version: / { ver = $2 }
        /^Filename: / { file = $2 }
        /^SHA256: / { sha = $2 }
        /^$/ { if (pkg == "claude-desktop") print ver, file, sha; pkg = ver = file = sha = "" }
        END { if (pkg == "claude-desktop") print ver, file, sha }
        ' "$tmpd/Packages.$arch" >"$tmpd/$arch"
done

##############################################################################################
PROGRESS "$LINENO" "choosing the newest version published for both architectures"

cut -d' ' -f1 "$tmpd/amd64" | sort -u >"$tmpd/versions.amd64"
cut -d' ' -f1 "$tmpd/arm64" | sort -u >"$tmpd/versions.arm64"
version=$(comm -12 "$tmpd/versions.amd64" "$tmpd/versions.arm64" | sort -V | tail -n 1)
EMSG="line:$LINENO ERROR no version is published for both amd64 and arm64."
[ "$version" ]

##############################################################################################
PROGRESS "$LINENO" "writing sources.json for $version"

awk -v v="$version" '$1 == v { print $2; print $3; exit }' "$tmpd/amd64" >"$tmpd/pick.amd64"
awk -v v="$version" '$1 == v { print $2; print $3; exit }' "$tmpd/arm64" >"$tmpd/pick.arm64"
amd64_hash=$(nix hash convert --hash-algo sha256 --to sri "$(sed -n 2p "$tmpd/pick.amd64")")
arm64_hash=$(nix hash convert --hash-algo sha256 --to sri "$(sed -n 2p "$tmpd/pick.arm64")")
jq -n \
    --arg repo "$repo" \
    --arg version "$version" \
    --arg amd64_file "$(sed -n 1p "$tmpd/pick.amd64")" \
    --arg amd64_hash "$amd64_hash" \
    --arg arm64_file "$(sed -n 1p "$tmpd/pick.arm64")" \
    --arg arm64_hash "$arm64_hash" '
    {
      "version": $version,
      "x86_64-linux": {"url": "\($repo)/\($amd64_file)", "hash": $amd64_hash},
      "aarch64-linux": {"url": "\($repo)/\($arm64_file)", "hash": $arm64_hash}
    }
    ' >"$tmpd/sources.json"

if cmp -s "$tmpd/sources.json" "$based/sources.json"; then
    MSG "line:$LINENO INFO claude-desktop $version is already in sources.json."
    exit 0
fi
cp "$tmpd/sources.json" "$based/sources.json.new"
mv "$based/sources.json.new" "$based/sources.json"
MSG "line:$LINENO INFO sources.json updated to claude-desktop $version."
exit 0

##############################################################################################
# Reached only if a command above that must not return does return.
# shellcheck disable=SC2317
EMSG="line:$LINENO FATAL unreachable code."
# shellcheck disable=SC2317
false
