# klaus-lfs

A **Git web viewer with Git LFS support**, ready to run with a single
`docker compose up`.

[Klaus](https://github.com/jonashaag/klaus) is a lovely "just works" Git web
viewer and Smart-HTTP server, but it has **no Git LFS support**: any repository
that tracks files with LFS fails to clone, because the
`…/info/lfs/objects/batch` endpoint does not exist.

`klaus-lfs` fills that gap **without modifying Klaus**. It composes three
existing images behind one HTTP endpoint:

| Request | Handled by |
| --- | --- |
| Browse a repository in the browser | Klaus |
| `git clone` / `pull` / `push` (Smart HTTP) | Klaus |
| LFS object download / upload (`…/info/lfs/…`) | [rudolfs](https://github.com/jasonwhite/rudolfs) |

nginx sits in front, enforces one shared credential, and routes each request to
the right service. To the `git` client it all looks like a single server on a
single URL. **There is no application code in this repo** — only a
`docker-compose.yml`, an `nginx.conf` and a few config files.

---

## Quick start

```bash
git clone https://github.com/atallo/klaus-lfs.git
cd klaus-lfs

cp .env.example .env
# set a key inside .env:
#   RUDOLFS_KEY=$(openssl rand -hex 32)

docker compose up -d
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

## Security notes

- **Change the default credentials.** Edit `deploy/htpasswd`:
  ```bash
  htpasswd -B deploy/htpasswd <user>              # if you have apache2-utils
  # or, portably:
  printf '%s:%s\n' <user> "$(openssl passwd -apr1 <password>)" > deploy/htpasswd
  ```
  nginx enforces this for the web UI, git, **and** LFS.
- **Keep `RUDOLFS_KEY` safe.** Objects are encrypted at rest; losing the key
  makes them unrecoverable.
- **TLS.** This stack serves plain HTTP so LFS object URLs stay consistent out
  of the box. For real deployments, terminate TLS in a proxy in front (or in
  this nginx) and expose HTTPS, forwarding the public scheme/host via the
  `Host` / `X-Forwarded-Proto` headers already set in `deploy/nginx.conf`.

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

- **`klaus` container exits / uwsgi plugin error.** The alpine image loads the
  Python plugin via `--plugin python3`. If your image names it differently,
  drop that flag in `docker-compose.yml`, or swap the command for Klaus' own
  server: `klaus --host 0.0.0.0 --port 8080 --smarthttp /repos/*/`.
- **LFS batch returns 200 but object download fails.** rudolfs built an object
  URL with the wrong host. Confirm nginx forwards `Host $http_host` (it does)
  and that you reach the stack on the same host:port you cloned from.
- **`push` rejected.** Auth is done by nginx; make sure the git remote URL
  includes valid credentials present in `deploy/htpasswd`.

---

## Layout

```
docker-compose.yml     the whole stack (klaus + rudolfs + nginx)
deploy/nginx.conf      routing + shared Basic auth
deploy/htpasswd        credentials (change before exposing!)
deploy/seed-lfs.sh     upload pre-existing LFS objects
.env.example           configuration template
repos/                 drop your git repositories here
```
