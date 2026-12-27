#!/usr/bin/env bash
set -euo pipefail

export AGENTS_IMAGE=${1:?Pass the locally built image tag}
export AGENTS_SSH_PORT=0
scratch=$(mktemp -d "${TMPDIR:-/tmp}/agents-smoke.XXXXXXXX")
export AGENTS_AUTHORIZED_KEYS="$scratch/key.pub"
suffix=${scratch##*.}
compose=(docker compose --project-name "agents-smoke-${suffix,,}")
cleanup() {
    local status=$?
    if (( status != 0 )); then
        "${compose[@]}" logs >&2 || true
    fi
    "${compose[@]}" down --volumes >/dev/null || true
    rm -rf -- "$scratch"
}
trap cleanup EXIT

ssh-keygen -q -t ed25519 -N '' -f "$scratch/key"
ssh_options=(-F /dev/null -i "$scratch/key" -o BatchMode=yes -o IdentitiesOnly=yes
    -o ConnectTimeout=2 -o StrictHostKeyChecking=accept-new -o HostKeyAlias=agents-smoke
    -o "UserKnownHostsFile=$scratch/known_hosts")

connect() {
    ssh "${ssh_options[@]}" -p "$port" agent@127.0.0.1 "$@"
}

wait_for_ssh() {
    local address
    for ((attempt = 0; attempt < 60; attempt++)); do
        address=$("${compose[@]}" port agents 2222 2>/dev/null || true)
        port=${address##*:}
        if [[ $port ]] && connect true 2>/dev/null; then
            return
        fi
        sleep 1
    done
    echo 'SSH did not start.' >&2
    if [[ $port ]]; then connect true || true; fi
    return 1
}

"${compose[@]}" up -d --no-build --pull never
wait_for_ssh
connect bash -s <<'REMOTE'
set -euo pipefail
test "$(id -u)" = 10001
test "$HOME" = /state/home
for binary in claude codex agy; do
    case "$(readlink -f "$(command -v "$binary")")" in
        "$HOME"/.agent-binaries/*) ;;
        *) exit 1 ;;
    esac
    "$binary" --version
done
sessions=$(agentctl list)
for name in claude codex antigravity; do
    grep -Fx "$name $HOME/work/$name exited=0" <<< "$sessions"
done
gcc --version
python --version
python -m pip --version
pipx --version
node --version
npm --version
dotnet --version
java -version 2>&1 | grep -F 'version "25.'
javac -version
touch "$HOME/work/codex/persisted"
REMOTE

if ssh "${ssh_options[@]}" -p "$port" root@127.0.0.1 true 2>/dev/null; then
    echo 'Root SSH login unexpectedly succeeded.' >&2
    exit 1
fi

# Restart with the same container and endpoint to check host-key continuity.
"${compose[@]}" restart
wait_for_ssh
connect 'test -f /state/home/work/codex/persisted && agentctl list'

# Recreate the container without replacing its volume.
"${compose[@]}" up -d --force-recreate --no-build --pull never
wait_for_ssh
connect 'test -f /state/home/work/codex/persisted && agentctl list'
