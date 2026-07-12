#!/usr/bin/env bash
# Seed the klaus-lfs (rudolfs) object store from an existing clone that already
# holds the LFS objects locally.
#
# A fresh LFS server starts empty: it can only serve objects that were uploaded
# to it. If you migrated from another server (or recovered objects into a local
# clone's .git/lfs/objects), run this from that clone to push every object up.
#
# Usage:
#   deploy/seed-lfs.sh <lfs-server-url> [git-remote-name]
#
# Example:
#   cd /path/to/clone-with-objects
#   /path/to/klaus-lfs/deploy/seed-lfs.sh https://git:git@myhost:8005/anaco/
#
# The URL is the SAME base URL you clone from; the transparent nginx mapping
# routes the LFS traffic to rudolfs automatically.
set -euo pipefail

URL="${1:?Usage: seed-lfs.sh <lfs-server-url> [remote-name]}"
REMOTE="${2:-klaus-lfs-seed}"

if ! git rev-parse --git-dir >/dev/null 2>&1; then
  echo "error: run this from inside a git repository (a clone that has the LFS objects)." >&2
  exit 1
fi

echo ">> Local LFS objects available to upload:"
git lfs ls-files -s || true

# Use a throwaway remote so we don't disturb the real 'origin'.
git remote remove "$REMOTE" 2>/dev/null || true
git remote add "$REMOTE" "$URL"

echo ">> Pushing ALL LFS objects (all refs) to $URL ..."
git lfs push "$REMOTE" --all

git remote remove "$REMOTE" 2>/dev/null || true
echo ">> Done. Verify with:  git clone $URL /tmp/verify-clone"
