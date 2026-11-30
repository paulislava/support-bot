#!/usr/bin/env bash
set -euo pipefail

read -r command sha route extra <<< "${SSH_ORIGINAL_COMMAND:-}"
[[ $command == release && $sha =~ ^[0-9a-f]{40}$ && -z $extra ]]
[[ $route == auto || $route == prod || $route == pc ]]
cd /opt/support-bot
exec 9>release.lock
flock -w 30 9
repository=https://github.com/paulislava/support-bot.git
assert_main() {
    [[ $(git ls-remote "$repository" refs/heads/main | cut -f1) == "$sha" ]]
}
assert_main
image="docker.io/paulislava/support-bot:$sha"
readiness() {
    local container=$1
    docker exec "$container" node --input-type=module -e '
        const headers={authorization:"Bearer "+JSON.parse(process.env.SERVICE_KEYS_JSON).PaulIsLavaTV};
        const base="https://paulislava.space/support-api";
        const query="/v1/messages?service=PaulIsLavaTV&userId=production-health-probe";
        const local=await fetch("http://127.0.0.1:8893"+query,{headers,signal:AbortSignal.timeout(3000)});
        const external=await fetch(base+query,{headers,signal:AbortSignal.timeout(3000)});
        if (!local.ok || !external.ok) process.exitCode=1;
    '
}
if [[ $(docker inspect -f '{{.Config.Image}}' support-bot) == "$image" ]] && readiness support-bot; then
    printf 'Already running %s\n' "$sha"
    exit 0
fi
builder=prod
if [[ $route != prod && -f pc-ssh.conf ]]; then
    archive=$(mktemp /opt/support-bot/image.XXXXXX)
    trap 'rm -f "$archive"' EXIT
    if printf '%s\n' "$sha" | timeout 360 ssh -F pc-ssh.conf support-builder >"$archive" \
        && gzip -t "$archive" && docker load <"$archive"; then
        builder=pc
    elif [[ $route == pc ]]; then
        exit 1
    fi
elif [[ $route == pc ]]; then
    exit 1
fi
if [[ $builder == prod ]]; then
    ./build-image.sh "$sha" docker
fi
[[ $(docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$image") == "$sha" ]]
assert_main
stamp=$(date -u +%Y%m%d%H%M%S)
umask 077
backup_file="backup/before-actions-$stamp.dump"
runuser -u postgres -- pg_dump -Fc support_bot >"$backup_file"
pg_restore -l "$backup_file" >/dev/null
previous="support-bot-before-$stamp"
docker stop support-bot >/dev/null
docker rename support-bot "$previous"
docker update --restart no "$previous" >/dev/null
rollback() {
    docker rm -f support-bot >/dev/null 2>&1 || true
    docker rename "$previous" support-bot
    docker update --restart unless-stopped support-bot >/dev/null
    docker start support-bot >/dev/null
}
if docker run -d --name support-bot --restart unless-stopped --network host --read-only \
    --cap-drop ALL --security-opt no-new-privileges --env-file /opt/support-bot/runtime.env "$image" >/dev/null; then
    for attempt in $(seq 1 15); do
        if readiness support-bot; then
            printf 'Deployed %s, builder=%s\n' "$sha" "$builder"
            exit 0
        fi
        sleep 1
    done
fi
docker logs --tail 20 support-bot >&2 || true
rollback
exit 1
