# klaus-lfs — a single image that bundles everything needed to serve a Git
# repository over the web *with* Git LFS:
#
#   * Klaus    — Git web viewer + Git Smart HTTP (clone / pull / push)
#   * rudolfs  — Git LFS object server (the piece Klaus lacks)
#   * nginx    — one entry point on port 80, shared auth, request routing
#   * supervisord — runs the three processes inside the one container
#
# Drop-in usage: point your existing compose at this image, set RUDOLFS_KEY,
# and give it a volume for /data (LFS objects). See README.md.

FROM jonashaag/klaus:latest

# rudolfs' published image is `FROM scratch` with a self-contained (static)
# binary at /rudolfs, so it runs as-is on this Alpine base.
COPY --from=jasonwhite0/rudolfs:latest /rudolfs /usr/local/bin/rudolfs

# nginx (proxy) + supervisord (process manager) + htpasswd/openssl (runtime auth)
RUN apk add --no-cache nginx supervisor apache2-utils openssl

COPY deploy/nginx.conf       /etc/nginx/http.d/default.conf
COPY deploy/supervisord.conf /etc/supervisord.conf
COPY deploy/entrypoint.sh    /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh /usr/local/bin/rudolfs

# Fixed internal Klaus configuration. Push authorization (unauthenticated_push
# vs. Digest browser auth) is decided at runtime by entrypoint.sh, per the
# chosen auth model. KLAUS_SITE_NAME can be overridden at runtime.
ENV KLAUS_REPOS_ROOT=/repos \
    KLAUS_USE_SMARTHTTP=1 \
    KLAUS_SITE_NAME=klaus-lfs

# /repos : your git repositories   |   /data : LFS object storage (persist it!)
VOLUME ["/repos", "/data"]
# nginx front door — same port plain Klaus listened on, so existing port
# mappings keep working unchanged.
EXPOSE 8080

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["/usr/bin/supervisord", "-c", "/etc/supervisord.conf"]
