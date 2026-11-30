#!/usr/bin/env bash
# Rewrite sources.json from Proton's Linux release manifest (version.json).
# Trust chain: HTTPS (proton.me) -> version.json -> SHA-512 of the .deb ->
# the .deb's own control file (package, version, architecture).
# Proton publishes no signatures for the Linux packages, so TLS to proton.me is
# the only anchor. To limit the damage of a bad manifest, this also refuses
# version downgrades, a pinned version whose checksum changed, and URLs
# outside Proton's download directory.
# Only Stable releases that are fully rolled out (RolloutProportion == 1)
# are considered.
# Needs: curl, jq, sha512sum, dpkg-deb, GNU sort.
set -euo pipefail
# Keep errexit inside $(...) too; entry runs in a substitution.
shopt -s inherit_errexit

# Work from the repo root whatever the caller's cwd.
cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.."

manifest_url=https://proton.me/download/mail/linux/version.json
download_prefix=https://proton.me/download/mail/linux/
package=proton-mail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

die() {
  echo "update-sources: $*" >&2
  exit 1
}

# Query the current sources.json. A missing file means a fresh start; an
# unreadable one is an error, so it can't silently skip the downgrade check.
pinned() {
  [[ -e sources.json ]] || return 0
  jq "$@" sources.json || die "cannot read sources.json"
}

curl -fsSL --proto '=https' --tlsv1.2 "$manifest_url" -o "$work/version.json" ||
  die "could not download $manifest_url"

# SC2016: the single-quoted $vars are jq variables.
# shellcheck disable=SC2016
entry() { # nix-system deb-arch
  local latest version url sha512 current newest pinned_sha512 deb control

  # Every fully rolled out Stable release with exactly one .deb, then the
  # newest by version. Proton ships only amd64 and its .deb file name carries
  # no architecture; the control file check below confirms it.
  latest=$(jq -r '
    .Releases[]
    | select(.CategoryName == "Stable" and .RolloutProportion == 1)
    | select(.Version | type == "string" and test("^[0-9]+(\\.[0-9]+)+$"))
    | [.File[] | select(.Url | type == "string" and endswith(".deb"))] as $debs
    | select($debs | length == 1)
    | "\(.Version) \($debs[0].Url) \($debs[0].Sha512CheckSum)"
  ' "$work/version.json" | sort -V | tail -1) || die "unexpected version.json layout"
  [[ -n "$latest" ]] || die "no fully rolled out Stable .deb in version.json"
  read -r version url sha512 <<<"$latest"

  [[ "$url" == "${download_prefix}${version}/ProtonMail-desktop-beta.deb" ]] ||
    die "unexpected download URL for $version: $url"
  [[ "$sha512" =~ ^[0-9a-f]{128}$ ]] || die "bad SHA-512 for $version: $sha512"

  current=$(pinned -r --arg sys "$1" '.[$sys].version // empty')
  if [[ -n "$current" ]]; then
    newest=$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -1)
    [[ "$newest" == "$version" ]] || die "refusing downgrade on $1: $current -> $version"
  fi

  # A release is never rebuilt under the same version; if the checksum moved,
  # stop and let a human look rather than follow it.
  pinned_sha512=$(pinned -r --arg sys "$1" --arg v "$version" \
    'if .[$sys].version == $v then .[$sys].sha512 // empty else empty end')
  if [[ -n "$pinned_sha512" ]]; then
    [[ "$pinned_sha512" == "$sha512" ]] ||
      die "checksum of the pinned $version changed upstream: $pinned_sha512 -> $sha512"
  else
    # New release: download it once to check the archive matches the manifest.
    deb=$work/$package.deb
    curl -fsSL --proto '=https' --tlsv1.2 "$url" -o "$deb" || die "could not download $url"
    echo "$sha512  $deb" | sha512sum --check --quiet || die "$url does not match its SHA-512"
    control=$(dpkg-deb --showformat='${Package} ${Version} ${Architecture}' --show "$deb") ||
      die "could not read the control file of $url"
    [[ "$control" == "$package $version $2" ]] ||
      die "$url declares '$control', expected '$package $version $2'"
    rm -f "$deb"
  fi

  jq -n --arg sys "$1" --arg version "$version" --arg url "$url" --arg sha512 "$sha512" \
    '{($sys): {$version, $url, $sha512}}'
}

# Build into the work dir: entry() reads the current sources.json, and a
# failure must leave it untouched.
{
  entry x86_64-linux amd64
} | jq -s --sort-keys 'add' >"$work/sources.json"

mv "$work/sources.json" sources.json
