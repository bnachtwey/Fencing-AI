#!/bin/sh
# Usage:
#   fence-acl.sh STACK allow DOMAIN [--exact]
#   fence-acl.sh STACK block DOMAIN
#   fence-acl.sh STACK list
#   fence-acl.sh STACK blocked [N]
set -u

if [ "$#" -lt 2 ]; then
    echo "Usage: $0 STACK {allow|block|list|blocked} [DOMAIN] [--exact]" >&2
    exit 2
fi

stack=$1
action=$2
domain=${3:-}
mode=${4:-}

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_dir=$(CDPATH= cd -- "${script_dir}/../.." && pwd)
stack_dir="${repo_dir}/stacks/${stack}"
env_file="${stack_dir}/env"

case "$stack" in
    claude-code|mammouth|opencode|pi-dev) ;;
    *) echo "ERROR: unknown stack '${stack}'" >&2; exit 2 ;;
esac

if [ ! -f "${env_file}" ]; then
    echo "ERROR: env file ${env_file} not found" >&2
    exit 2
fi

# load variables from the env file
set -a
. "${env_file}"
set +a

# Resolve relative log paths from the stack, just as Compose does.
cd "${stack_dir}" || exit 1

allow_dir="${stack_dir}/squid.d"
allow_file="${allow_dir}/allowlist.conf"
backup_file="${allow_file}.bak"
lock_file="${allow_dir}/.lock"
audit_file="${allow_dir}/audit.log"
log_file="${SQUIDLOG_DIR}/access.log"
proxy="${PROXY_CONTAINER_NAME}"

mkdir -p "${allow_dir}"
if [ ! -f "${allow_file}" ]; then
    : > "${allow_file}"
fi

proxy_running() {
    state=$(podman container inspect -f '{{.State.Running}}' "${proxy}" 2>/dev/null || echo false)
    if [ "${state}" = "true" ]; then
        return 0
    fi
    return 1
}

valid_domain() {
    case "$1" in
        ""|.*|*..*|*[!A-Za-z0-9.-]*)
            return 1
            ;;
    esac
    case "$1" in
        *.*)
            return 0
            ;;
    esac
    return 1
}

restore_backup() {
    cat "${backup_file}" > "${allow_file}"
}

apply_change() {
    # $1 = "add" or "remove", $2 = entry
    op=$1
    entry=$2

    if ! proxy_running; then
        echo "WARNING: container ${proxy} is not running, change not applied" >&2
        return 1
    fi

    exec 9>"${lock_file}"
    if ! flock -n 9; then
        echo "ERROR: another change is in progress" >&2
        return 1
    fi

    cp "${allow_file}" "${backup_file}"

    if [ "${op}" = "add" ]; then
        if grep -qxF "${entry}" "${allow_file}"; then
            echo "Already present: ${entry}"
            return 0
        fi
        printf '%s\n' "${entry}" >> "${allow_file}"
    else
        if ! grep -qxF "${entry}" "${allow_file}"; then
            echo "Not present: ${entry}"
            return 0
        fi
        grep -vxF "${entry}" "${backup_file}" > /tmp/fence-acl.$$ || true
        cat /tmp/fence-acl.$$ > "${allow_file}"
        rm -f /tmp/fence-acl.$$
    fi

    if ! podman exec "${proxy}" squid -k parse -f /tmp/squid.conf >/dev/null 2>&1
    then
        echo "ERROR: squid config check failed, restoring previous allowlist" >&2
        restore_backup
        return 1
    fi

    if ! podman kill --signal HUP "${proxy}" >/dev/null
    then
        echo "ERROR: reload failed, restoring previous allowlist" >&2
        restore_backup
        podman kill --signal HUP "${proxy}" >/dev/null 2>&1 || true
        return 1
    fi

    printf '%s %s %s\n' "$(date -Iseconds)" "${op}" "${entry}" >> "${audit_file}"
    echo "OK: ${op} ${entry}"
    return 0
}

case "${action}" in
    allow)
        if ! valid_domain "${domain}"; then
            echo "ERROR: invalid domain '${domain}'" >&2
            exit 2
        fi
        if [ "${mode}" = "--exact" ]; then
            entry="${domain}"
        else
            entry=".${domain}"
        fi
        apply_change add "${entry}"
        exit $?
        ;;
    block)
        if ! valid_domain "${domain}"; then
            echo "ERROR: invalid domain '${domain}'" >&2
            exit 2
        fi
        # remove both the exact and the subdomain variant
        status=0
        apply_change remove ".${domain}" || status=1
        apply_change remove "${domain}" || status=1
        exit "${status}"
        ;;
    list)
        cat "${allow_file}"
        ;;
    blocked)
        count=${domain:-20}
        if [ ! -f "${log_file}" ]; then
            echo "No log file at ${log_file}" >&2
            exit 1
        fi
        # native squid format: field 4 = result/status, field 7 = URL
        awk '$4 ~ /TCP_DENIED/ {
                 host = $7
                 sub(/:[0-9]+$/, "", host)
                 sub(/^[a-z]+:\/\//, "", host)
                 sub(/\/.*/, "", host)
                 n[host]++
                 last[host] = $1
             }
             END {
                 for (h in n) {
                     printf "%6d  %s\n", n[h], h
                 }
             }' "${log_file}" | sort -rn | head -n "${count}"
        ;;
    *)
        echo "ERROR: unknown action '${action}'" >&2
        exit 2
        ;;
esac
