# Tedd.AgentsContainer

An always-on Docker workstation for Claude Code, OpenAI Codex, and Google Antigravity CLI on Linux x64 and ARM64. All three start with the container and stay reachable through their vendor's Remote Control, so you can work in the container from a browser or phone. Git, compilers, and SDKs are included, and the agents can install more.

## Start

Install Docker with Compose and clone this repository. Copy your SSH **public** key into `authorized_keys` in the checkout, with one key per line. To run without SSH, set `AGENTS_AUTHORIZED_KEYS=/dev/null` instead.

You can put these settings in a `.env` file next to `compose.yaml`:

| Variable | Default | Use |
| --- | --- | --- |
| `AGENTS_NAME` | `agents` | Host name of the container. Use a different name on each computer to tell them apart in Remote Control. |
| `AGENTS_SETUP_PASSWORD` | Generated | Password of the setup page |
| `AGENTS_SETUP_BIND`, `AGENTS_SETUP_PORT` | `127.0.0.1`, `8080` | Host address and port of the setup page |
| `AGENTS_SSH_BIND`, `AGENTS_SSH_PORT` | `127.0.0.1`, `2222` | Host address and port of SSH |
| `AGENTS_AUTHORIZED_KEYS` | `./authorized_keys` | SSH public keys. Recreate the container after you change the file. |

Pull the image from GitHub Container Registry, or build it locally.

```sh
docker compose pull
docker compose up -d --no-build
```

```sh
# Build locally with current base images and packages.
docker compose build --pull --no-cache
docker compose up -d --no-build --pull never
```

The image does not contain the agents, because their licenses do not all permit redistribution. At its first start, the container downloads them from Anthropic, OpenAI, and Google with the vendors' own installers. This needs network access and about 2 GB in the volume. Your use of each agent is subject to its vendor's terms.

## Set up Remote Control

1. Run `docker compose logs agents` to find the generated password, unless you set one.
2. Open <http://127.0.0.1:8080> and sign in as `agent`. If Docker runs on another machine, first run `ssh -L 8080:127.0.0.1:8080 operator@docker-host` on your computer.
3. For each agent, select **Start sign-in**, open the link, and complete the sign-in. If the vendor gives you a code, paste it into the agent's input field.
4. Answer the questions in the agent's terminal. On its first start, Claude Code asks whether you trust the folder and whether to enable Remote Control.

| Agent | Control it from | Requirements |
| --- | --- | --- |
| Claude Code | [claude.ai/code](https://claude.ai/code) or the Claude app | A Claude subscription. API keys do not work. [Documentation](https://code.claude.com/docs/en/remote-control) |
| Codex | The ChatGPT app, after you select **Create pairing code** | Device-code login enabled in your ChatGPT settings. The Codex CLI marks this feature as experimental, and OpenAI documents device pairing only for its desktop app. [Documentation](https://developers.openai.com/codex/remote-connections) |
| Antigravity | [antigravity.google.com](https://antigravity.google.com) or Antigravity Mobile | A personal Google Account, or a work account with Remote Control enabled. [Documentation](https://antigravity.google/docs/remote-control) |

### Connect GitHub and Jira

These sign-ins are optional, and all agents share them. On the setup page, select **Connect** and answer the questions. Use the arrow buttons and **Enter** to choose from a list.

| Connection | Sign-in | Result |
| --- | --- | --- |
| GitHub | Choose the web browser for access to every repository that your account can reach. To limit access, choose the token option and paste a [fine-grained token](https://github.com/settings/personal-access-tokens). | `git` and `gh` use your account. The page also asks for the commit name and email. |
| Jira | Accept Atlassian's terms, open the link, and select your site. Your administrator may need to allow the app. | Installs [Teamwork Graph CLI](https://developer.atlassian.com/cloud/twg-cli/), Atlassian's recommended CLI, and its skills for the agents. It also covers Confluence and other Atlassian apps. |

Sign-ins persist in the volume. After a container restart, the agents connect again without the setup page. If an agent stops, its supervisor starts it again, with a longer delay after repeated failures.

The setup page controls the agents and their credentials, and it uses unencrypted HTTP. Keep it on loopback or a trusted private network. For access over other networks, use an SSH tunnel or an HTTPS reverse proxy.

## Use SSH

```sh
ssh -p 2222 agent@127.0.0.1
agentctl list
agentctl attach claude
agentctl restart claude
```

`agentctl attach` opens the same terminal as the setup page. Detach with **Ctrl+B**, then **D**. To work in a terminal conversation, run `claude`, `codex`, or `agy` in the SSH shell. From another machine, use `ssh -J operator@docker-host -p 2222 agent@127.0.0.1`.

SSH keys grant access to the shared `agent` account. Anyone with that access can use the three agents, the connected accounts, their saved credentials, and their files.

## Storage and tools

Codex uses the container as its sandbox because default Docker settings block the nested Linux sandbox. `/etc/codex/config.toml` sets this, and `~/.codex/config.toml` can override it. The `agent` user has `sudo` without a password, so an agent can become root in the container. Run this container with dedicated project data and preserve the default Docker isolation.

The Compose volume mounts at `/state`. It holds the full agent installations, the SSH host key, the generated setup password, and the agent home directory. Provider credentials and settings live under `/state/home`. Startup workspaces are `/state/home/work/claude`, `/state/home/work/codex`, and `/state/home/work/antigravity`. Mount a volume per running container. Back up the volume securely. `docker compose down -v` deletes it.

[DotNetLab](https://github.com/tedd/Tedd.DotNetLab) is installed for .NET performance work. Its MCP server and skill are registered with all three agents, and the `dotnetlab` command is available in the shell. Its workspace is `/state/home/.local/share/dotnetlab/workspace`. The container registers DotNetLab at each start and keeps your other agent settings.

Use the provided Bash shell, GNU utilities, Git, C/C++ compilers, CMake, Ninja, Python and pip, pipx, Node.js and npm, .NET SDK, and Java and Maven. Install more tools in either of these ways:

- **System packages:** run `sudo apt-get update && sudo apt-get install <package>`. The container records the package names in the volume. After you replace the container, it installs them again in the background, which needs network access. Packages from additional APT repositories, and files that you add outside `/state`, do not persist. Add those to the Dockerfile.
- **User tools:** run `npm install -g <package>` or `pipx install <package>`, or use a Python virtual environment under your home directory. These persist in the volume.

## Updates

The GitHub Actions workflow builds both architectures on native runners, checks startup, agent installation, and SSH, then publishes a single multi-platform image. It runs on pushes to `main`, on demand, and daily. Builds resolve the current DotNetLab release and current packages for Ubuntu 24.04, Node.js 24 LTS, .NET 10 LTS, and Java 25 LTS.

Run `docker compose pull && docker compose up -d --no-build` to replace a registry-based container. Run the local build commands again if you build from source. The volume keeps the agents, provider settings, and work.

The agents update separately from the image. Each container start runs the vendors' update commands, and so does **Restart** on the setup page or `agentctl restart <name>`. If an update fails, the installed version starts. The Codex Remote Control server is a separate copy that updates itself. DotNetLab comes with the image.
