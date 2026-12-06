#!/usr/bin/env bash

# fullpodremoval.sh - completely wipe podman state:
#   1. kill + remove all pods
#   2. kill + remove all containers (incl. leftovers/orphans)
#   3. remove all images
#
# Optional: --volumes  also remove all volumes, networks and secrets
#           -y         do not ask for confirmation
#
# Note: podman is per-user. Run as root (sudo) to clean rootful podman,
#       run as your normal user to clean rootless podman.

set -u

WIPE_EXTRAS=false
ASSUME_YES=false

for arg in "$@"
do
        case "$arg" in
                --volumes) WIPE_EXTRAS=true ;;
                -y|--yes)  ASSUME_YES=true ;;
                -h|--help)
                        sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
                        exit 0 ;;
                *) echo "Unknown option: $arg" >&2; exit 1 ;;
        esac
done

command -v podman >/dev/null 2>&1 || { echo "podman not found" >&2; exit 1; }

echo "This will REMOVE ALL pods, containers and images for user: $(id -un)"
$WIPE_EXTRAS && echo "... and all volumes, networks and secrets."

if ! $ASSUME_YES
then
        read -r -p "Continue? [y/N] " answer
        [[ "$answer" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }
fi

echo "==> Killing and removing all pods"
podman pod kill --all 2>/dev/null
podman pod rm --all --force --ignore 2>/dev/null

echo "==> Killing and removing all containers"
podman kill --all 2>/dev/null
podman rm --all --force --ignore 2>/dev/null

echo "==> Removing leftover containers not tracked by podman (buildah/storage)"
podman container prune --force --external 2>/dev/null
podman rm --all --force --storage 2>/dev/null

echo "==> Removing all images"
podman rmi --all --force 2>/dev/null

if $WIPE_EXTRAS
then
        echo "==> Removing volumes, networks and secrets"
        podman volume rm --all --force 2>/dev/null
        podman network prune --force 2>/dev/null
        podman secret rm --all 2>/dev/null
fi

echo "==> Final prune of anything left over"
podman system prune --all --force --external 2>/dev/null || podman system prune --all --force 2>/dev/null

echo
echo "==> Remaining state (should be empty):"
echo "--- pods ---";       podman pod ps
echo "--- containers ---"; podman ps -a --external
echo "--- images ---";     podman images -a
