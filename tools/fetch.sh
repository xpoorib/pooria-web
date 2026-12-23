#!/usr/bin/env bash
# Fetch the pinned POORIA sources into .build/ (idempotent).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/tools/versions.env"
mkdir -p "$ROOT/.build"

fetch() { # name ref
  local dir="$ROOT/.build/$1" ref="$2"
  if [[ "$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)" != "$ref" || ! -d "$dir/.git" ]]; then
    rm -rf "$dir"
    git init --quiet "$dir"
    git -C "$dir" remote add origin "https://github.com/xpoorib/$1.git"
    git -C "$dir" fetch --quiet --depth 1 origin "$ref"
    git -C "$dir" checkout --quiet --detach FETCH_HEAD
  fi
  [[ "$(git -C "$dir" rev-parse HEAD)" == "$ref" ]] || { echo "$1: wrong commit" >&2; exit 1; }
}
fetch pooria-language "$POORIA_LANGUAGE_REF"
fetch pooria-framework "$POORIA_FRAMEWORK_REF"
fetch pooria-db "$POORIA_DB_REF"
