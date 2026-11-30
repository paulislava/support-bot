#!/usr/bin/env bash
set -euo pipefail

sha=${1:?commit required}
engine=${2:-docker}
[[ $sha =~ ^[0-9a-f]{40}$ ]]
[[ $engine == docker || $engine == podman ]]
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git -C "$work" init -q
git -C "$work" fetch -q --depth=1 https://github.com/paulislava/support-bot.git refs/heads/main
[[ $(git -C "$work" rev-parse FETCH_HEAD) == "$sha" ]]
git -C "$work" checkout -q --detach FETCH_HEAD
build_options=()
if [[ $engine == docker ]]; then
    build_options=(--network host)
else
    build_options=(--isolation chroot)
fi
"$engine" build "${build_options[@]}" --label "org.opencontainers.image.revision=$sha" \
    -t "docker.io/paulislava/support-bot:$sha" "$work"
