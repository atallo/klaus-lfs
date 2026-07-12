#!/bin/sh
# Runtime setup for the klaus-lfs container, then hand off to supervisord.
set -e

# rudolfs needs an encryption key for objects at rest.
if [ -z "${RUDOLFS_KEY:-}" ]; then
    echo "ERROR: RUDOLFS_KEY is required. Generate one with: openssl rand -hex 32" >&2
    exit 1
fi

mkdir -p /repos /data

# Build the Basic-auth file from env (defaults: git / git), unless auth is
# disabled because something in front (your own nginx/TLS proxy) already
# authenticates requests.
if [ "${KLAUS_DISABLE_AUTH:-0}" = "1" ]; then
    echo "auth_basic off;" > /etc/nginx/klaus-lfs-auth.conf
    echo "[klaus-lfs] Basic auth DISABLED (KLAUS_DISABLE_AUTH=1)."
else
    USER_NAME="${KLAUS_USERNAME:-git}"
    USER_PASS="${KLAUS_PASSWORD:-git}"
    htpasswd -bcB /etc/nginx/htpasswd "$USER_NAME" "$USER_PASS" >/dev/null 2>&1 \
        || htpasswd -bc /etc/nginx/htpasswd "$USER_NAME" "$USER_PASS" >/dev/null 2>&1
    {
        echo 'auth_basic "klaus-lfs";'
        echo 'auth_basic_user_file /etc/nginx/htpasswd;'
    } > /etc/nginx/klaus-lfs-auth.conf
    if [ "$USER_PASS" = "git" ]; then
        echo "[klaus-lfs] WARNING: using default credentials git/git. Set KLAUS_PASSWORD." >&2
    fi
fi

exec "$@"
