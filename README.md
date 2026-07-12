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

An `nginx` inside the container is the single entry point (port 8080): it applies
authentication and routes each request to Klaus or rudolfs. `entrypoint.sh`
starts and supervises the three processes. **Klaus itself is unmodified** — the
LFS support is added purely by packaging.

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
       - "8005:8080"         # unchanged — the internal nginx also listens on 8080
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

It appears at `http://localhost:8005/anaco/` and can be cloned via either form
(`/anaco` or `/anaco.git` — nginx strips the `.git` before Klaus):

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

## Authentication

Three models, chosen from the environment.

### Basic everywhere (default)

One credential set for web, git and LFS. Both `git` and `git-lfs` speak Basic,
so this is the simplest and uniform choice. Set `KLAUS_USERNAME` /
`KLAUS_PASSWORD`. The password travels base64-encoded — put TLS in front for
anything exposed.

### Hybrid — Digest for web + git, Basic for LFS

Keeps your existing multi-user **Digest** login (an `htdigest` file) for browsing
and `git clone`/`push` — Klaus performs that itself, exactly as before. The
**LFS endpoint uses Basic**, because the `git-lfs` client does not implement
Digest ([git-lfs#4001](https://github.com/git-lfs/git-lfs/issues/4001)) — a
client limitation, not a server choice.

Enable it by setting `KLAUS_HTDIGEST_FILE` and mounting your credential files:

```yaml
services:
  klaus:
    image: ghcr.io/atallo/klaus-lfs:latest
    restart: unless-stopped
    # no 'command:' — the image runs Klaus + rudolfs + nginx itself
    ports:
      - "7777:8080"
    environment:
      RUDOLFS_KEY: "<openssl rand -hex 32>"
      KLAUS_SITE_NAME: MisGITs
      KLAUS_HTDIGEST_FILE: /htdigest           # <- switches to hybrid mode
      KLAUS_LFS_HTPASSWD_FILE: /lfs.htpasswd    # Basic users for LFS
    volumes:
      - /volume1/docker/gitstack/repos:/repos
      - /volume1/docker/gitstack/lfs:/data
      - /volume1/docker/gitstack/htdigest:/htdigest:ro
      - /volume1/docker/gitstack/lfs.htpasswd:/lfs.htpasswd:ro
```

Drop your old `KLAUS_REQUIRE_BROWSER_AUTH` / `KLAUS_USE_SMARTHTTP` env vars — the
image sets what Klaus needs.

**Credential matching (important).** `git-lfs` reuses the *same* git credentials
the user typed for the clone. So every user who uses LFS must appear in **both**
files with the **same username and password**:

- `htdigest` (Digest, web + git) — your existing file, unchanged.
- `lfs.htpasswd` (Basic, LFS) — maintain with `htpasswd`:
  ```bash
  htpasswd -B lfs.htpasswd <user>      # use the SAME password as in htdigest
  ```

Prefer not to keep per-user LFS credentials? Skip the file and set a single
shared `KLAUS_LFS_USERNAME` / `KLAUS_LFS_PASSWORD` instead — then all LFS traffic
uses that one credential.

### None

`KLAUS_DISABLE_AUTH=1` — when a reverse proxy in front already authenticates.

---

## Configuration

All via environment variables (see `.env.example`):

| Variable | Default | Purpose |
| --- | --- | --- |
| `RUDOLFS_KEY` | — (**required**) | 32-byte hex key encrypting LFS objects at rest (`openssl rand -hex 32`) |
| `KLAUS_HTTP_PORT` | `8080` | Port nginx listens on inside the container; your port mapping must target it (set to `80` to keep an old `<host>:80` mapping) |
| `KLAUS_EXTERNAL_SCHEME` | — | Set to `https` when a TLS proxy in front terminates HTTPS, so rudolfs builds `https://` LFS object URLs (otherwise uploads/downloads fail) |
| `KLAUS_SITE_NAME` | `klaus-lfs` | Name in the web header |
| `KLAUS_USERNAME` / `KLAUS_PASSWORD` | `git` / `git` | Basic-auth credentials (Basic mode) |
| `KLAUS_HTDIGEST_FILE` | — | Path to a mounted htdigest file → enables **hybrid** mode |
| `KLAUS_LFS_HTPASSWD_FILE` | — | Path to a mounted htpasswd for LFS Basic auth (hybrid) |
| `KLAUS_LFS_USERNAME` / `KLAUS_LFS_PASSWORD` | falls back to `KLAUS_USERNAME`/`PASSWORD` | Single shared LFS credential (hybrid, if no htpasswd file) |
| `KLAUS_DISABLE_AUTH` | `0` | `1` to skip auth (a proxy in front authenticates) |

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
ghcr.io/atallo/klaus-lfs:<version>     e.g. ghcr.io/atallo/klaus-lfs:0.2.0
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

- **Container keeps restarting.** `entrypoint.sh` runs `rudolfs`, `klaus`
  (uwsgi) and `nginx`, and exits if any of them exits (so the restart policy
  recovers it). The last lines before the exit name the failing process.
- **rudolfs won't start.** `RUDOLFS_KEY` must be set (32-byte hex).
- **uwsgi plugin error.** The base image loads the Python plugin via
  `--plugin python3` in `deploy/entrypoint.sh`; drop that flag if your base
  names it differently.
- **LFS batch returns 200 but object download fails.** rudolfs built an object
  URL with the wrong host. Reach the stack on the same host:port you cloned from
  (the internal nginx forwards `Host`).
- **Hybrid mode: web/git works but `git lfs` gets 401.** The LFS Basic file
  (`lfs.htpasswd` or `KLAUS_LFS_*`) must contain the same username/password the
  user has in the `htdigest` — `git-lfs` reuses the git credentials.
- **`git lfs push` fails with "Client error" and an `http://` object URL, but
  you connect via `https://`.** A TLS proxy in front terminates HTTPS, so the
  container sees plain HTTP and rudolfs builds `http://` URLs. Set
  `KLAUS_EXTERNAL_SCHEME=https` and recreate the container.

---

## Layout

```
Dockerfile               bundles Klaus + rudolfs + nginx
docker-compose.yml       single-service example
deploy/nginx.conf        in-container routing (localhost upstreams)
deploy/entrypoint.sh     sets up auth, then starts/supervises the 3 processes
deploy/seed-lfs.sh       upload pre-existing LFS objects
.env.example             configuration template
repos/                   drop your git repositories here
```
