# syntax=docker/dockerfile:1
FROM node:24-bookworm-slim AS node
FROM eclipse-temurin:25-jdk-noble AS java
FROM mcr.microsoft.com/dotnet/sdk:10.0-noble AS base

ENV LANG=C.UTF-8 \
    JAVA_HOME=/opt/java/openjdk \
    DOTNET_CLI_TELEMETRY_OPTOUT=1 \
    PATH=/opt/java/openjdk/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get -y dist-upgrade \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        bash bash-completion build-essential ca-certificates clang cmake coreutils curl \
        diffutils dnsutils file findutils gdb gh git git-lfs gnupg gzip htop iproute2 jq \
        less libatomic1 libssl-dev locales man-db maven ncurses-term ninja-build \
        openssh-client openssh-server patch pipx pkg-config procps python3 python3-dev \
        python3-pip python3-venv ripgrep rsync shellcheck sudo tar tini tmux tree \
        unzip vim-tiny wget xz-utils zip \
    && rm -rf /var/lib/apt/lists/* /etc/ssh/ssh_host_* \
    && groupadd --gid 10001 agent \
    && useradd --uid 10001 --gid agent --home-dir /state/home --shell /bin/bash agent \
    && passwd -d agent \
    && echo 'agent ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/agent \
    && chmod 0440 /etc/sudoers.d/agent \
    && install -d -m 0755 /state

COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
COPY --from=java /opt/java/openjdk /opt/java/openjdk
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
    && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx \
    && ln -s /usr/bin/python3 /usr/local/bin/python

FROM base AS vendor
RUN install -d -m 0755 -o agent -g agent /seed
USER agent
ENV HOME=/seed/home
WORKDIR /seed
RUN mkdir -p "$HOME" payload \
    && npm install --global --prefix /seed/payload --no-audit --no-fund --allow-scripts=@anthropic-ai/claude-code \
        @anthropic-ai/claude-code@latest @openai/codex@latest \
    && curl --fail --show-error --silent --location --retry 3 \
        https://antigravity.google/cli/install.sh --output /seed/install-agy.sh \
    && bash /seed/install-agy.sh --dir /seed/payload/bin \
    && curl --fail --show-error --silent --location --retry 3 \
        https://raw.githubusercontent.com/tedd/Tedd.DotNetLab/main/tools/install.sh --output /seed/install-dotnetlab.sh \
    && bash /seed/install-dotnetlab.sh --client none --skip-path --install-dir /seed/payload/lib/dotnetlab \
    && rm payload/lib/dotnetlab/dotnetlab \
    && payload/bin/claude --version \
    && payload/bin/codex --version \
    && payload/bin/agy --version \
    && tar --sort=name --mtime=@0 --owner=0 --group=0 -cf agents.tar -C payload . \
    && sha256sum agents.tar | cut -d ' ' -f 1 > agents.id

FROM base
LABEL org.opencontainers.image.source="https://github.com/Tedd/Tedd.AgentsContainer"
COPY --from=vendor /seed/agents.tar /seed/agents.id /opt/agents/
COPY --chmod=0755 container/entrypoint container/seed-agents container/agentctl container/run-agent \
    container/run-connection container/setup-server container/apt-state \
    container/dotnetlab /usr/local/bin/
COPY container/setup.html /usr/local/share/agents/
COPY container/codex.toml /etc/codex/config.toml
COPY container/tmux.conf /etc/agents-tmux.conf
COPY container/sshd_config /etc/agents-sshd.conf
COPY container/profile.sh /etc/profile.d/agents.sh
RUN for name in claude codex agy; do \
        ln -s "/state/home/.agent-binaries/current/bin/$name" "/usr/local/bin/$name"; \
    done \
    && apt-mark showmanual | LC_ALL=C sort -u > /opt/agents/apt-base
EXPOSE 2222 8080
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint"]
