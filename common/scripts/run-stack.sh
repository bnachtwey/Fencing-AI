#!/bin/sh
set -u

if [ "$#" -lt 2 ]; then
    echo "Usage: $0 STACK SERVICE [RUN_OPTIONS...]" >&2
    echo "Stacks: claude-code mammouth opencode pi-dev" >&2
    exit 2
fi

stack=$1
service=$2
shift 2

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_dir=$(CDPATH= cd -- "${script_dir}/../.." && pwd)
stack_dir="${repo_dir}/stacks/${stack}"

case "$stack" in
    claude-code) project=claude ;;
    mammouth|opencode|pi-dev) project=$stack ;;
    *) echo "ERROR: unknown stack '${stack}'" >&2; exit 2 ;;
esac

if [ ! -f "${stack_dir}/compose.yaml" ] || [ ! -f "${stack_dir}/env" ]; then
    echo "ERROR: stack '${stack}' is missing compose.yaml or env" >&2
    exit 2
fi

PODMAN_COMPOSE=${PODMAN_COMPOSE:-podman-compose}
allow_dir="${stack_dir}/squid.d"
allow_file="${allow_dir}/allowlist.conf"
mkdir -p "${allow_dir}"
if [ ! -f "${allow_file}" ]; then
    : > "${allow_file}"
fi

podman_compose() {
    "$PODMAN_COMPOSE" -p "$project" --env-file env -f compose.yaml "$@"
}

# Compose paths are intentionally relative to the stack directory.
cd "${stack_dir}" || exit 1

# Tear down the whole stack after the one-off agent container exits, including
# when the session is interrupted. Keep the agent's exit status.
trap 'podman_compose down --remove-orphans || true' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

podman_compose run "$@" "$service"
status=$?
exit "$status"
