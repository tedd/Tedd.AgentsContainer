# Tedd.AgentsContainer

A Docker environment for Claude Code, OpenAI Codex, and Google Antigravity CLI on Linux x64 and ARM64. All three start in separate terminal sessions under the unprivileged `agent` user. Connect with SSH to sign in, send prompts, and approve commands. Sessions continue when you detach.

## Start

Install Docker with Compose and clone this repository. Copy your SSH **public** key into `authorized_keys` in the checkout. Add one public key per line if several operators need access. Keep the private keys on the client.

Pull the image from GitHub Container Registry, or build it locally.

```sh
# For the private GHCR image, use a GitHub token with read:packages.
docker login ghcr.io -u YOUR_GITHUB_LOGIN
docker compose pull
docker compose up -d --no-build
```

```sh
# Build locally with current base images and packages.
docker compose build --pull --no-cache
docker compose up -d --no-build --pull never
```

```sh
ssh -p 2222 agent@127.0.0.1
agentctl list
agentctl attach claude
agentctl attach codex
agentctl attach antigravity
```

Detach from a session with **Ctrl+B**, then **D**. If an agent exits or needs to reload its sign-in, use `agentctl restart <name>`. Starting a fresh terminal does not automatically resume the prior conversation. Use the CLI's own session history to resume it.

SSH listens on host loopback by default. From another machine, you can connect through the Docker host's SSH server with `ssh -J operator@docker-host -p 2222 agent@127.0.0.1`. Alternatively set `AGENTS_SSH_BIND` to the host's private network or VPN address. Set `AGENTS_SSH_PORT` to change the host port and `AGENTS_AUTHORIZED_KEYS` to use another public-key file. Recreate the container after updating the key file.

## Sign in to the providers

Run these steps over SSH as `agent`. Open links in a browser on your computer.

| Agent | Sign-in |
| --- | --- |
| Claude Code | Attach to `claude` and follow the sign-in prompt, or run `claude auth login` in the SSH shell. [Claude documentation](https://code.claude.com/docs/en/quickstart) |
| Codex | Run `codex login --device-auth` and follow the device-code instructions. Enable device-code login in your ChatGPT account or workspace settings first. Restart the `codex` session if it still displays the sign-in screen. [Codex documentation](https://developers.openai.com/codex/auth) |
| Antigravity | Run `agy` in the SSH shell to use Google's SSH sign-in flow. Open the authorization URL and paste the resulting code into the CLI. Exit that invocation and restart the `antigravity` session to pick up the credentials. [Antigravity documentation](https://antigravity.google/docs/install/?tab=cli) |

SSH keys grant access to the shared `agent` account. Anyone with that access can use the three agents, their saved credentials, and their files.

## Storage and tools

The startup Codex session uses Docker as its sandbox because default Docker settings block the nested Linux sandbox. Codex can access the full container workspace and can request approvals in its terminal. Run this container with dedicated project data and preserve the default Docker isolation.

The Compose volume mounts at `/state`. It holds the full agent installations, the SSH host key, and the agent home directory. Provider credentials and settings live under `/state/home`. Startup workspaces are `/state/home/work/claude`, `/state/home/work/codex`, and `/state/home/work/antigravity`. Mount a volume per running container. Back up the volume securely. `docker compose down -v` deletes it.

Use the provided Bash shell, GNU utilities, Git, C/C++ compilers, CMake, Ninja, Python and pip, pipx, Node.js and npm, .NET SDK, and Java and Maven. Install additional tools as `agent` with `npm install -g <package>`, `pipx install <package>`, or a Python virtual environment under your home directory. These installs persist in the volume. To add a system package, a Docker operator can run `docker compose exec --user root agents bash` and install it with APT. Add recurring system dependencies to the Dockerfile so they survive container replacement.

## Updates

The GitHub Actions workflow builds both architectures on native runners, checks startup and SSH, then publishes a single multi-platform image. It runs on pushes to `main`, on demand, and daily. Builds resolve current vendor CLI releases and current packages for Ubuntu 24.04, Node.js 24 LTS, .NET 10 LTS, and Java 25 LTS.

Run `docker compose pull && docker compose up -d --no-build` to replace a registry-based container. Run the local build commands again if you build from source. At startup, the container activates the image's bundled CLI versions from the volume and preserves provider settings and work. Older binary bundles remain under `/state/home/.agent-binaries` for rollback.
