# klaus-lfs

A **Git web viewer with Git LFS support**, packaged as a **single container**.

[Klaus](https://github.com/jonashaag/klaus) is a lovely "just works" Git web
viewer and Smart-HTTP server, but it has **no Git LFS support**: any repository
that tracks files with LFS fails to clone, because the
`…/info/lfs/objects/batch` endpoint does not exist.

`klaus-lfs` bundles Klaus with the missing pieces inside one image, so it stays
a drop-in replacement:

| Request | Handled by |
| --- | --- |
| Browse a repository in the browser | Klaus |
| `git clone` / `pull` / `push` (Smart HTTP) | Klaus |
| LFS object download / upload (`…/info/lfs/…`) | [rudolfs](https://github.com/jasonwhite/rudolfs) |

An `nginx` inside the container is the single entry point (port 80): it enforces
one shared credential and routes each request to Klaus or rudolfs. `supervisord`
keeps the three processes running. **Klaus itself is unmodified** — the LFS
support is added purely by packaging.

---

## Already running plain Klaus from compose? Switch in three lines

`klaus-lfs` is meant to slot into an existing Klaus compose service. The change
is: **point at this image, add a key, add a volume for LFS objects.**

```diff
 services:
   klaus:
-    image: jonashaag/klaus:latest
+    image: ghcr.io/atallo/klaus-lfs:latest
     ports:
-      - "8005:8080"
+      - "8005:80"           # the bundled nginx listens on 80
     environment:
+      RUDOLFS_KEY: "<openssl rand -hex 32>"   # required
     volumes:
       - ./repos:/repos
+      - lfs-data:/data      # persist LFS objects
+
+volumes:
+  lfs-data:
```

That's it — LFS-tracked repos now clone. Optional env vars: `KLAUS_PASSWORD`
(default `git`), `KLAUS_SITE_NAME`, and `KLAUS_DISABLE_AUTH=1` if a proxy in
front already authenticates.

> The published image is built by CI from this repo (see below). Until the first
> build runs you can build it yourself: `docker build -t klaus-lfs:latest .` and
> use `image: klaus-lfs:latest`.

---

## Quick start (from scratch)

```bash
git clone https://github.com/atallo/klaus-lfs.git
cd klaus-lfs

cp .env.example .env
# set a key inside .env:
#   RUDOLFS_KEY=$(openssl rand -hex 32)

docker compose up -d --build
```

Open `http://localhost:8005/` — default credentials **git** / **git**.

### Add a repository

Drop a git repository into `repos/` (bare repositories are recommended for a
server). Klaus auto-discovers everything under `/repos`:

```bash
git clone --bare https://example.com/anaco.git repos/anaco.git
git --git-dir=repos/anaco.git update-server-info
```

It appears at `http://localhost:8005/anaco.git/` and can be cloned:

```bash
git clone http://git:git@localhost:8005/anaco.git/
```

---

## How LFS works

Two ways to point a repository's LFS traffic at rudolfs:

1. **Transparent (default, nothing to configure).** nginx rewrites
   `/<repo>.git/info/lfs/<…>` → `/api/git/<repo>/<…>` (rudolfs' native scheme),
   so a normal `git clone` / `git lfs pull` resolves LFS automatically.

2. **Explicit, via `.lfsconfig`** (rudolfs' documented style — use it if you
   prefer to be unambiguous, or behind extra proxies). Commit into the repo:

   ```ini
   [lfs]
       url = http://<host>:8005/api/git/<repo>
   ```

### Seeding existing objects

A fresh LFS server is **empty**: it only serves objects that were uploaded to
it. When migrating from another server (or after recovering objects into a
local clone), push them up once from a clone that has them:

```bash
cd /path/to/clone-with-objects
/path/to/klaus-lfs/deploy/seed-lfs.sh http://git:git@<host>:8005/<repo>/
```

See [`deploy/seed-lfs.sh`](deploy/seed-lfs.sh).

---

## Configuration

All via environment variables (see `.env.example`):

| Variable | Default | Purpose |
| --- | --- | --- |
| `RUDOLFS_KEY` | — (**required**) | 32-byte hex key encrypting LFS objects at rest (`openssl rand -hex 32`) |
| `KLAUS_USERNAME` / `KLAUS_PASSWORD` | `git` / `git` | Basic-auth credentials (created at startup) |
| `KLAUS_SITE_NAME` | `klaus-lfs` | Name in the web header |
| `KLAUS_DISABLE_AUTH` | `0` | `1` to skip the built-in auth (when a proxy in front authenticates) |

**Persist two paths:** `/repos` (your repositories) and `/data` (LFS objects —
losing it loses the LFS content). **Keep `RUDOLFS_KEY` safe**: without it, stored
objects can't be decrypted.

**TLS:** the container serves plain HTTP so LFS object URLs stay consistent. For
real deployments, terminate TLS in a proxy in front and forward `Host` /
`X-Forwarded-Proto` (already honored by the internal nginx).

---

## Continuous builds

Pushing a version tag (`v*`) or publishing a release triggers
`.github/workflows/docker-push.yml`, which builds this image and publishes it to
the GitHub Container Registry:

```
ghcr.io/atallo/klaus-lfs:<version>     e.g. ghcr.io/atallo/klaus-lfs:0.1.0
ghcr.io/atallo/klaus-lfs:latest
```

(GitHub disables Actions on brand-new repositories until you enable them once in
the **Actions** tab. GHCR packages start private — make the package public if you
want to `docker pull` without logging in.)

---

## Verifying it works

```bash
# 1. Web UI + auth
curl -u git:git http://localhost:8005/                       # 200, HTML

# 2. LFS batch endpoint answers (was 500/405 on plain Klaus)
curl -u git:git -X POST \
  http://localhost:8005/<repo>.git/info/lfs/objects/batch \
  -H 'Accept: application/vnd.git-lfs+json' \
  -H 'Content-Type: application/vnd.git-lfs+json' \
  -d '{"operation":"download","transfers":["basic"],"objects":[{"oid":"<oid>","size":<n>}]}'

# 3. End-to-end
git clone http://git:git@localhost:8005/<repo>/              # LFS files materialize
```

---

## Troubleshooting

- **`docker compose logs` shows a process flapping.** `supervisord` runs three
  programs — `rudolfs`, `klaus` (uwsgi) and `nginx`. The logs are prefixed per
  program; the flapping one names the problem.
- **rudolfs won't start.** `RUDOLFS_KEY` must be set (32-byte hex).
- **uwsgi plugin error.** The base image loads the Python plugin via
  `--plugin python3` in `deploy/supervisord.conf`; drop that flag if your base
  names it differently.
- **LFS batch returns 200 but object download fails.** rudolfs built an object
  URL with the wrong host. Reach the stack on the same host:port you cloned from
  (the internal nginx forwards `Host`).

---

## Layout

```
Dockerfile               bundles Klaus + rudolfs + nginx + supervisord
docker-compose.yml       single-service example
deploy/nginx.conf        in-container routing (localhost upstreams)
deploy/supervisord.conf  runs the three processes
deploy/entrypoint.sh     builds auth + validates env, then starts supervisord
deploy/seed-lfs.sh       upload pre-existing LFS objects
.env.example             configuration template
repos/                   drop your git repositories here
```
