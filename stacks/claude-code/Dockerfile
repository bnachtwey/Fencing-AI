# Dockerfile.claude
FROM docker.io/library/alpine:3.20

# Host UID/GID are passed from compose so bind-mounted files retain host ownership.
ARG HOST_UID=59999
ARG HOST_GID=59999

# Add the CLI and basic tools, then create a non-root user matching the host ID.
RUN apk add --no-cache nodejs npm git bash ripgrep libgcc libstdc++ \
 && npm install -g @anthropic-ai/claude-code \
 && set -eu; \
    grp="$(getent group "${HOST_GID}" | cut -d: -f1 || true)"; \
    if [ -z "$grp" ]; then addgroup -g "${HOST_GID}" claude; grp=claude; fi; \
    adduser -D -u "${HOST_UID}" -G "$grp" -s /bin/bash claude; \
    mkdir -p /work; \
    chown "${HOST_UID}:${HOST_GID}" /work

# add ponytail plugin
RUN git clone --depth 1 https://github.com/DietrichGebert/ponytail /opt/ponytail \
 && chmod -R a+rx,go-w /opt/ponytail

 # Skeleton files copied into an empty $HOME at startup
RUN mkdir -p /etc/skel \
 && printf 'export PATH="$HOME/.local/bin:$PATH"\nalias ll="ls -la"\n' > /etc/skel/.bashrc \
 && printf '[ -f ~/.bashrc ] && . ~/.bashrc\n' > /etc/skel/.bash_profile \
 && mkdir -p /etc/skel/.claude

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod a+rx,go-w /usr/local/bin/entrypoint.sh

ENV HOME=/home/claude
USER claude
WORKDIR /work
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["claude"]
