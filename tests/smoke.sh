#!/usr/bin/env bash
set -euo pipefail

export AGENTS_IMAGE=${1:?Pass the locally built image tag}
export AGENTS_SSH_PORT=0
export AGENTS_SETUP_PORT=0
export AGENTS_SETUP_PASSWORD=smoke-test
export AGENTS_NAME=agents-smoke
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

setup_url() {
    local address
    address=$("${compose[@]}" port agents 8080)
    echo "http://127.0.0.1:${address##*:}$1"
}

setup_status() {
    local path=$1
    shift
    curl --silent --output /dev/null --write-out '%{http_code}' "$@" "$(setup_url "$path")"
}

agents_json() {
    curl --fail --silent --user agent:smoke-test "$(setup_url /api/agents)"
}

# The state of all agents and connections before any sign-in.
waiting='[.agents[].state] == ["signed-out", "signed-out", "signed-out", "not-connected", "not-connected"]'

# Pass a jq condition. The first start downloads the vendor CLIs, so allow some time.
wait_for_agents() {
    for ((attempt = 0; attempt < 180; attempt++)); do
        if agents_json | jq --exit-status "$1" > /dev/null; then
            return
        fi
        sleep 1
    done
    echo "The setup page did not report: $1" >&2
    agents_json >&2 || true
    return 1
}

# The published image must not contain the agents, because of their licenses.
if docker run --rm --entrypoint find "$AGENTS_IMAGE" / -xdev \
    \( -name claude -o -name codex -o -name agy -o -name claude-code \) -not -path '/etc/*' | grep .; then
    echo 'The image contains an agent.' >&2
    exit 1
fi

"${compose[@]}" up -d --no-build --pull never
wait_for_ssh
wait_for_agents "$waiting"
connect bash -s <<'REMOTE'
set -euo pipefail
test "$(id -u)" = 10001
test "$HOME" = /state/home
for binary in claude codex agy; do
    test "$(command -v "$binary")" = "$HOME/.local/bin/$binary"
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
test "$(hostname)" = agents-smoke
sudo -n true
dotnetlab version
# This command starts the MCP server and checks its response.
claude mcp list | grep -E '^dotnetlab: .*Connected'
codex mcp list | grep '^dotnetlab '
agy mcp list | grep '^dotnetlab '
for skills in .claude .codex .gemini/config; do test -f "$HOME/$skills/skills/dotnetlab/SKILL.md"; done
if tmux -L agents show-environment -g | grep AGENTS_SETUP_PASSWORD; then exit 1; fi
REMOTE

# The setup page needs the password, and changes need the custom header.
test "$(setup_status /)" = 401
test "$(setup_status / --user agent:wrong)" = 401
test "$(setup_status / --user agent:smoke-test)" = 200
send=(--user agent:smoke-test --data '{"agent":"antigravity","key":"Enter"}')
test "$(setup_status /api/send "${send[@]}")" = 403
test "$(setup_status /api/send "${send[@]}" --header 'X-Agents-Setup: 1')" = 200
wait_for_agents '.agents[2].screen | test("https://accounts.google.com/[^ ]+state=")'

# Stubs stand in for signed-in vendor CLIs, which need real accounts.
connect bash -s < "$(dirname "$0")/supervisor.sh"

# The entrypoint replaces a session that ended.
connect tmux -L agents kill-session -t =claude
wait_for_agents '.agents[0].state == "signed-out"'

# A package that is added to the running container must return after replacement.
connect 'sudo apt-get update -qq && sudo apt-get install -y -qq --no-install-recommends sl > /dev/null'
for ((attempt = 0; attempt < 20; attempt++)); do
    if connect grep -Fxq sl /state/apt-packages; then break; fi
    sleep 1
done
connect grep -Fxq sl /state/apt-packages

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
wait_for_agents "$waiting"
for ((attempt = 0; attempt < 60; attempt++)); do
    if connect test -x /usr/games/sl; then break; fi
    sleep 1
done
connect test -x /usr/games/sl

# SSH is optional.
AGENTS_AUTHORIZED_KEYS=/dev/null "${compose[@]}" up -d --force-recreate --no-build --pull never
wait_for_agents "$waiting"
