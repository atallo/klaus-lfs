#!/bin/sh
# Runtime setup for the klaus-lfs container, then hand off to supervisord.
#
# Auth model is chosen from the environment:
#   * KLAUS_HTDIGEST_FILE set  -> DIGEST for web+git (handled by Klaus itself,
#                                 reusing your htdigest), BASIC for the LFS
#                                 endpoint (git-lfs cannot do Digest).
#   * KLAUS_DISABLE_AUTH=1      -> no auth (something in front authenticates).
#   * otherwise                 -> BASIC everywhere (KLAUS_USERNAME/PASSWORD).
set -e

if [ -z "${RUDOLFS_KEY:-}" ]; then
    echo "ERROR: RUDOLFS_KEY is required. Generate one with: openssl rand -hex 32" >&2
    exit 1
fi

mkdir -p /repos /data

# nginx pulls auth for the two route groups from these includes (always exist,
# possibly empty). "klaus" = web UI + Git Smart HTTP; "lfs" = the LFS endpoint.
AUTH_KLAUS=/etc/nginx/klaus-lfs-auth-klaus.conf
AUTH_LFS=/etc/nginx/klaus-lfs-auth-lfs.conf
: > "$AUTH_KLAUS"
: > "$AUTH_LFS"

htpasswd_create() {  # <file> <user> <pass>
    htpasswd -bcB "$1" "$2" "$3" >/dev/null 2>&1 || htpasswd -bc "$1" "$2" "$3" >/dev/null 2>&1
}

# Basic-auth file guarding the LFS endpoint. Prefer a mounted multi-user file;
# otherwise build a single credential from env.
lfs_basic_setup() {
    if [ -n "${KLAUS_LFS_HTPASSWD_FILE:-}" ] && [ -f "${KLAUS_LFS_HTPASSWD_FILE}" ]; then
        cp "${KLAUS_LFS_HTPASSWD_FILE}" /etc/nginx/lfs.htpasswd
    else
        htpasswd_create /etc/nginx/lfs.htpasswd \
            "${KLAUS_LFS_USERNAME:-${KLAUS_USERNAME:-git}}" \
            "${KLAUS_LFS_PASSWORD:-${KLAUS_PASSWORD:-git}}"
    fi
    {
        echo 'auth_basic "klaus-lfs (LFS)";'
        echo 'auth_basic_user_file /etc/nginx/lfs.htpasswd;'
    } > "$AUTH_LFS"
}

if [ -n "${KLAUS_HTDIGEST_FILE:-}" ]; then
    # ---- Hybrid: Digest (Klaus) for web+git, Basic (nginx) for LFS ----------
    if [ ! -f "${KLAUS_HTDIGEST_FILE}" ]; then
        echo "ERROR: KLAUS_HTDIGEST_FILE=${KLAUS_HTDIGEST_FILE} not found (mount it read-only)." >&2
        exit 1
    fi
    # Let Klaus perform Digest exactly as before; nginx must NOT auth these
    # routes. 'unauthenticated_push' is incompatible with browser auth.
    export KLAUS_REQUIRE_BROWSER_AUTH=1
    unset KLAUS_UNAUTHENTICATED_PUSH || true
    lfs_basic_setup
    echo "[klaus-lfs] Auth: DIGEST for web+git (Klaus, ${KLAUS_HTDIGEST_FILE}); BASIC for LFS."

elif [ "${KLAUS_DISABLE_AUTH:-0}" = "1" ]; then
    # ---- No auth (a proxy in front is expected to authenticate) -------------
    export KLAUS_UNAUTHENTICATED_PUSH=1
    echo "[klaus-lfs] Auth: DISABLED (KLAUS_DISABLE_AUTH=1)."

else
    # ---- Basic everywhere ---------------------------------------------------
    export KLAUS_UNAUTHENTICATED_PUSH=1
    USER_NAME="${KLAUS_USERNAME:-git}"
    USER_PASS="${KLAUS_PASSWORD:-git}"
    htpasswd_create /etc/nginx/htpasswd "$USER_NAME" "$USER_PASS"
    {
        echo 'auth_basic "klaus-lfs";'
        echo 'auth_basic_user_file /etc/nginx/htpasswd;'
    } > "$AUTH_KLAUS"
    cp "$AUTH_KLAUS" "$AUTH_LFS"
    [ "$USER_PASS" = "git" ] && \
        echo "[klaus-lfs] WARNING: using default credentials git/git. Set KLAUS_PASSWORD." >&2
    echo "[klaus-lfs] Auth: BASIC everywhere."
fi

exec "$@"
