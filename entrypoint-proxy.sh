#!/bin/sh
set -eu
: "${SQUIDLOG:=/squidlog}"
mkdir -p "$SQUIDLOG"
sed "s|@SQUIDLOG@|${SQUIDLOG}|g" /etc/squid/squid.conf.template > /tmp/squid.conf
##
printf '\npid_filename /run/squid/squid.pid\n' >> /tmp/squid.conf
##
exec "$@"
