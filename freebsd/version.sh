#!/usr/bin/env bash
# Decides what to build, as key=value lines for $GITHUB_OUTPUT. Needs GH_TOKEN.
# usage: version.sh [<Telegram version>]   (default: the newest stable release)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
upstream=telegramdesktop/tdesktop

# shellcheck disable=SC2016 # $v is jq's
# Stable releases that already have their full source attached, newest first.
stable=$(gh api "repos/$upstream/releases?per_page=100" --jq '.[]
    | select((.draft or .prerelease) | not)
    | select(.tag_name | test("^v[0-9]+\\.[0-9]+(\\.[0-9]+)?$"))
    | .tag_name[1:] as $v
    | .assets[] | select(.name == "tdesktop-\($v)-full.tar.gz")
    | "\($v) \(.browser_download_url) \(.digest)"' | sort -rV)
[ -n "$stable" ] || { echo "found no stable release of Telegram Desktop" >&2; exit 1; }
newest=$(head -n 1 <<<"$stable"); newest=${newest%% *}

version=${1:-$newest}; version=${version#v}
line=$(awk -v v="$version" '$1 == v' <<<"$stable")
[ -n "$line" ] || { echo "'$version' is not one of Telegram Desktop's recent stable releases" >&2; exit 1; }
read -r _ url digest <<<"$line"
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "GitHub gives no checksum for $url" >&2; exit 1; }

revision=$(awk -v v="$version" '$1 == v {print $2}' "$here/revisions")
[[ $revision =~ ^[0-9]*$ ]] || { echo "bad revision for $version: '$revision'" >&2; exit 1; }
pkgversion=$version${revision:+_$revision}

echo "version=$version"
echo "url=$url"
echo "sha256=${digest#sha256:}"
echo "pkgversion=$pkgversion"
echo "tag=freebsd-$pkgversion"
echo "newest=$([ "$version" = "$newest" ] && echo true || echo false)"
