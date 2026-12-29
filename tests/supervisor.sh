#!/usr/bin/env bash
# Runs inside the container. Checks run-agent and run-connection with stubs in place of the vendor CLIs.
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
cat > "$scratch/bin/dotnetlab" <<'STUB'
#!/usr/bin/env bash
echo "dotnetlab $*" >> "$STUBS/log"
STUB
cat > "$scratch/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >> "$STUBS/log"
case "$*" in
    'auth token') test -e "$STUBS/gh-signed-in" ;;
    'auth login '*) touch "$STUBS/gh-signed-in" ;;
    'api user '*users.noreply*) echo '1+octocat@users.noreply.github.com' ;;
    'api user '*) echo 'Octo Cat' ;;
esac
STUB
cat > "$scratch/bin/twg" <<'STUB'
#!/usr/bin/env bash
echo "twg $*" >> "$STUBS/log"
case "$*" in
    'auth profile list '*)
        if [[ -e $STUBS/twg-signed-in ]]; then echo '{"data":{"profiles":[{}]}}'; else echo '{"data":{"profiles":[]}}'; fi ;;
    setup) touch "$STUBS/twg-signed-in" ;;
esac
STUB
chmod +x "$scratch"/bin/*

expect() {
    for ((attempt = 0; attempt < 30; attempt++)); do
        if (( $(grep -Fxc -- "$2" "$scratch/$1") >= ${3:-1} )); then return; fi
        sleep 1
    done
    echo "Missing in $1: $2" >&2
    tail -n +1 "$scratch"/{log,claude,codex,antigravity,github,jira} >&2 || true
    exit 1
}

for name in claude codex antigravity; do
    "${server[@]}" new-session -d -s "$name" -c "$scratch" \
        "PATH=$scratch/bin:$PATH STUBS=$scratch AGENTS_RUNTIME=$scratch exec run-agent $name"
done
for name in github jira; do
    "${server[@]}" new-session -d -s "$name" -c "$scratch" \
        "HOME=$scratch PATH=$scratch/bin:$PATH STUBS=$scratch AGENTS_RUNTIME=$scratch exec run-connection $name"
done

# Claude: sign in on request, then restart Remote Control after it exits.
expect claude signed-out
expect log 'claude update'
expect log 'dotnetlab install claude --scope user'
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

# GitHub: connect on request, then accept the suggested name and enter an email address.
expect github not-connected
"${server[@]}" send-keys -t github Enter
expect log 'gh auth setup-git --hostname github.com'
sleep 1
"${server[@]}" send-keys -t github Enter
sleep 1
"${server[@]}" send-keys -t github agent@example.com Enter
expect github connected
test "$(git config --file "$scratch/.gitconfig" user.name)" = 'Octo Cat'
test "$(git config --file "$scratch/.gitconfig" user.email)" = agent@example.com

# Jira: use the setup command when the CLI is present, then sign in again on request.
expect jira not-connected
"${server[@]}" send-keys -t jira Enter
expect jira connected
"${server[@]}" send-keys -t jira s Enter
expect log 'twg login --force'
echo 'Supervisor checks passed.'
