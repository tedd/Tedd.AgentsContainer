#!/usr/bin/env bash
# Runs inside the container. Checks run-agent with stubs in place of the vendor CLIs.
set -euo pipefail

scratch=$(mktemp -d)
server=(tmux -L supervisor-test)
cleanup() {
    "${server[@]}" kill-server 2>/dev/null || true
    rm -rf -- "$scratch"
}
trap cleanup EXIT
mkdir "$scratch/bin"

cat > "$scratch/bin/claude" <<'STUB'
#!/usr/bin/env bash
echo "claude $*" >> "$STUBS/log"
case "$*" in
    'auth status') test -e "$STUBS/claude-signed-in" ;;
    'auth login') touch "$STUBS/claude-signed-in" ;;
    # Exit at once, to check that the supervisor starts it again.
    remote-control) exit 1 ;;
esac
STUB
cat > "$scratch/bin/codex" <<'STUB'
#!/usr/bin/env bash
echo "codex $*" >> "$STUBS/log"
STUB
cat > "$scratch/bin/agy" <<'STUB'
#!/usr/bin/env bash
echo "agy $*" >> "$STUBS/log"
if [[ $* == *' serve' ]]; then exec sleep 60; fi
STUB
chmod +x "$scratch"/bin/*

expect() {
    for ((attempt = 0; attempt < 30; attempt++)); do
        if (( $(grep -Fxc -- "$2" "$scratch/$1") >= ${3:-1} )); then return; fi
        sleep 1
    done
    echo "Missing in $1: $2" >&2
    tail -n +1 "$scratch"/{log,claude,codex,antigravity} >&2 || true
    exit 1
}

for name in claude codex antigravity; do
    "${server[@]}" new-session -d -s "$name" -c "$scratch" \
        "PATH=$scratch/bin:$PATH STUBS=$scratch AGENTS_RUNTIME=$scratch exec run-agent $name"
done

# Claude: sign in on request, then restart Remote Control after it exits.
expect claude signed-out
"${server[@]}" send-keys -t claude Enter
expect log 'claude auth login'
expect log 'claude remote-control' 2

# Codex: start the daemon, then create a pairing code on request.
expect log 'codex app-server daemon version'
expect codex running
"${server[@]}" send-keys -t codex p Enter
expect log 'codex remote-control pair'

# Antigravity: Ctrl+C stops the CLI, but not its supervisor.
expect log "agy --add-dir $scratch remote-control serve"
"${server[@]}" send-keys -t antigravity C-c
expect log "agy --add-dir $scratch remote-control serve" 2
echo 'Supervisor checks passed.'
