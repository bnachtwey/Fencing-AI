# Fencing-AI

Podman Compose sandboxes for coding and CLI agents. Each agent runs as a non-root user with a host-mounted project directory and a network path restricted through its own Squid proxy allowlist.

The project supports **Claude Code**, **OpenCode**, **Mammouth Code**, and **pi.dev**. Each stack has its own configuration and persistent runtime state under `stacks/`; shared proxy and management scripts live under `common/`.

## Layout

```text
common/
  Dockerfile.proxy
  entrypoint-proxy.sh
  scripts/
    fence-acl.sh
    run-stack.sh
stacks/
  claude-code/
  mammouth/
  opencode/
  pi-dev/
work/                    # shared project mount, gitignored
```

Each stack directory contains its `compose.yaml`, agent `Dockerfile`, `entrypoint.sh`, `env`, `squid.conf`, and persistent `home/`, `logs/`, and `squid.d/` directories. The `home/` directories contain credentials and settings; `squid.d/allowlist.conf` holds runtime ACL additions. These state directories are gitignored.

Every stack's `env` defaults `WORK_DIR=../../work`, so all four agents share the repository's `work/` directory. Change that stack's `WORK_DIR` if it should work on a different checkout. Paths in the env files are relative to their stack directory; invoke the launch scripts below from the repository root.

The Mammouth experimental env files `env.mammouth-FAI` and `env.mammouth-debsetup`, along with the `*FAI*` paths, are intentionally left where they were and ignored by git; they are not part of this four-stack layout.

## Security model and limitations

Each compose file defines two networks:

- The agent joins only `isolated`, an internal network with no external route.
- Its Squid proxy joins `isolated` and `egress`. The proxy is the agent's only intended outbound path and allows HTTPS CONNECT only to the hostnames in that agent's Squid config.

This restricts **runtime network egress**, not the agent's filesystem capabilities. The agent can read and modify everything under its mounted `WORK_DIR`, and it can access its mounted home directory. Choose those host paths accordingly; do not mount sensitive directories unnecessarily. These containers are not a replacement for reviewing agent actions or keeping backups.

Image builds are separate from runtime networking: package installation, fetching agent binaries, and Claude's Ponytail clone happen during image builds using the build host's network. The Squid runtime allowlist does not constrain build-time downloads.

## Quick start

Run commands from the repository root. Build and start an interactive session with the corresponding command:

```sh
# Claude Code
sh common/scripts/run-stack.sh claude-code claude --build --rm

# OpenCode
sh common/scripts/run-stack.sh opencode opencode --build --rm

# Mammouth Code
sh common/scripts/run-stack.sh mammouth mammouth --build --rm

# pi.dev
sh common/scripts/run-stack.sh pi-dev pi --build --rm
```

`run-stack.sh` changes to the selected stack directory, uses its `env` and `compose.yaml`, and tears down that Compose project when the agent exits or is interrupted. The aliases in `aliases` provide `run-claude`, `run-opencode`, `run-mammouth`, and `run-pi` shortcuts with the same cleanup behavior. Source that file from the repository root if you want to use them.

Authenticate inside the sandbox; each stack's `home/` mount preserves credentials and settings between runs. To launch a stack in the background, use `up --build -d` instead of `run ...`, for example:

```sh
cd stacks/opencode
podman-compose -p opencode --env-file env -f compose.yaml up --build -d
podman-compose -p opencode --env-file env -f compose.yaml logs -f opencode
podman-compose -p opencode --env-file env -f compose.yaml down
```

## Stack details

### Claude Code — `stacks/claude-code/`

- Installs `@anthropic-ai/claude-code` in the stack's `Dockerfile`.
- The default Squid allowlist is `.claude.ai`, `.claude.com`, and `.anthropic.com`.
- **Ponytail is intentionally included:** the image clones `https://github.com/DietrichGebert/ponytail` into `/opt/ponytail`; `entrypoint.sh` registers that local marketplace and installs the plugin on startup. Keep both the image clone and entrypoint registration if changing Claude's setup.
- Claude-specific environment settings include `USE_BUILTIN_RIPGREP=0` and `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`.

### OpenCode — `stacks/opencode/`

- Installs `@opencode/cli` with npm; `OPENCODE_VERSION` and `OPENCODE_CACHEBUST` are build arguments in `env`.
- Its default Squid allowlist includes `.models.dev` and `.opencode.ai`. Add the chosen LLM provider's domain to `squid.conf`; without it, model requests may be denied.
- Disables OpenCode auto-update and automatic LSP downloads through compose environment variables.
- Authenticate with `opencode auth login` inside the container.

### Mammouth Code — `stacks/mammouth/`

- Downloads the version-pinned Linux musl release binary; `MAMMOUTH_VERSION` and `MAMMOUTH_ARCH` (`x64` or `arm64`) are set in `env`.
- The default Squid allowlist is in `squid.conf`; inspect denied requests before allowing any additional hostnames.
- Authenticate Mammouth Code with a Mammouth API key inside the container.
- Upgrade by changing `MAMMOUTH_VERSION` to a reviewed release and rebuilding the image.

### pi.dev — `stacks/pi-dev/`

- Installs the official npm package `@earendil-works/pi-coding-agent` at the pinned `PI_VERSION` in `env`; the image uses Node.js 24 Alpine and disables npm lifecycle scripts during installation, following Pi's container guidance. It also installs Alpine's `fd` package alongside `ripgrep`, as Pi tooling and extensions may require both search utilities.
- Pi stores its agent configuration, credentials, packages, and sessions under `~/.pi/agent`. The stack sets `PI_CODING_AGENT_DIR=/home/pi/.pi/agent` and persists the home under `stacks/pi-dev/home/`.
- The proxy defaults to the narrow `pi.dev` hostname, needed for the documented version check and remote provider model-catalog refresh. `PI_TELEMETRY=0` disables Pi's telemetry; `PI_SKIP_VERSION_CHECK` is not set so the version check remains available. Provider API hosts are deliberately not pre-authorized: authenticate with `/login`, inspect `stacks/pi-dev/logs/access.log`, and add only the exact provider hosts needed to `squid.conf` or the runtime ACL.
- Upgrade by changing `PI_VERSION` to a reviewed npm release and rebuilding the image. Pi package and extension installs performed at runtime also need npm/Git hosts allowed by the proxy, so permit these only if you intend to install packages from inside the sandbox.

## Proxy logs and allowlists

Each stack writes Squid's `access.log` and `cache.log` to its own `logs/` directory. Follow requests (including denied requests) with:

```sh
tail -f stacks/claude-code/logs/access.log
tail -f stacks/opencode/logs/access.log
tail -f stacks/mammouth/logs/access.log
tail -f stacks/pi-dev/logs/access.log
```

When a required request is blocked, find its `TCP_DENIED` line and add only the needed hostname to the corresponding stack's `squid.conf` `allowed_domains` ACL, or add it dynamically with `fence-acl.sh`. Recreate/restart the stack's proxy after editing `squid.conf`; runtime ACL changes reload the proxy automatically. Avoid broad wildcard domains unless logs show they are necessary.

The configs allow HTTPS CONNECT on port 443 only. They do not inspect encrypted request paths or content; the allowlist is hostname-based.

## Managing the allowlist at runtime

Use `common/scripts/fence-acl.sh` to allow or block domains, list the dynamic allowlist, or inspect recently blocked hosts:

```sh
sh common/scripts/fence-acl.sh STACK allow DOMAIN [--exact]
sh common/scripts/fence-acl.sh STACK block DOMAIN
sh common/scripts/fence-acl.sh STACK list
sh common/scripts/fence-acl.sh STACK blocked [N]
```

`STACK` is one of `claude-code`, `mammouth`, `opencode`, or `pi-dev`. For example:

```sh
sh common/scripts/fence-acl.sh mammouth allow api.example.com
sh common/scripts/fence-acl.sh pi-dev blocked 20
```

Changes are applied by sending SIGHUP to the proxy container. The corresponding stack must be running for changes to be applied. Runtime allowlist files are not tracked in git.

## UID/GID and Podman

The agent containers run as non-root users with `HOST_UID`/`HOST_GID` mapped through `userns_mode: keep-id`, so files created in mounted project and home directories are usable by the host user. The Squid containers similarly use `SQUID_UID`/`SQUID_GID` from the env files so their bind-mounted log files are host-readable. Adjust these values for your host if needed.

The `:Z` suffix on bind mounts is for SELinux relabeling. Keep the `isolated` network internal and ensure the proxy is the only service attached to `egress` when editing compose files; that topology is central to the runtime network fence. Claude uses a fixed proxy IP (`10.89.6.7`) on its isolated `10.89.6.0/24` network because service-name DNS is failing in its containers. The agent's proxy environment points at that address; preserve the fixed address and isolated subnet together if changing Claude's network setup.
