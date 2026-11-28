#!/bin/sh
set -u

if [ "$#" -lt 4 ]; then
    echo "Usage: $0 PROJECT ENV_FILE COMPOSE_FILE SERVICE [RUN_OPTIONS...]" >&2
    exit 2
fi

project=$1
env_file=$2
compose_file=$3
service=$4
shift 4

PODMAN_COMPOSE=${PODMAN_COMPOSE:-podman-compose}

podman_compose() {
    "$PODMAN_COMPOSE" -p "$project" --env-file "$env_file" -f "$compose_file" "$@"
}

# Tear down the whole stack after the one-off agent container exits, including
# when the session is interrupted. Keep the agent's exit status.
trap 'podman_compose down --remove-orphans || true' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

podman_compose run "$@" "$service"
status=$?
exit "$status"
