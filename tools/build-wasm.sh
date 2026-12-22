#!/usr/bin/env bash
# Build the browser runtime: browser/dist/pooria-web.{wasm,js}
# The compiler is Zig's bundled clang + wasi-libc, installed from PyPI at the
# version in versions.env unless ZIG points at another one.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source tools/versions.env
bash tools/fetch.sh

if [[ -z "${ZIG:-}" ]]; then
  VENV="$PWD/.build/zig-$ZIG_VERSION"
  if [[ ! -x "$VENV/bin/python" ]] || ! "$VENV/bin/python" -m ziglang version >/dev/null 2>&1; then
    "${PYTHON:-python3}" -m venv "$VENV"
    "$VENV/bin/python" -m pip install --quiet --disable-pip-version-check "ziglang==$ZIG_VERSION"
  fi
  ZIG="$VENV/bin/python -m ziglang"
fi

L=.build/pooria-language/src
O=.build/obj-wasm
OUT=browser/dist
mkdir -p "$O" "$OUT"
FLAGS=(--target=wasm32-wasi -std=gnu11 -O2 -DNDEBUG -D_GNU_SOURCE -Dtmpfile=pw_tmpfile -Iruntime "-I$L")

compile() { # source object [flags]
  local src="$1" obj="$O/$2.o"; shift 2
  $ZIG cc "${FLAGS[@]}" "$@" -c "$src" -o "$obj"
  objects+=("$obj")
}
objects=()
for unit in common value vm gc bc format verify json binio; do compile "$L/$unit.c" "$unit"; done
compile "$L/natives.c" natives -Dnative_find=por_core_native_find
for unit in runtime/pw_native.c browser/pw_browser.c browser/host_absent.c; do
  compile "$unit" "$(basename "$unit" .c)" -Wall -Wextra
done
$ZIG cc --target=wasm32-wasi -mexec-model=reactor -s -Wl,--gc-sections -Wl,--max-memory=0x8000000 \
  -Wl,-z,stack-size=1048576 "${objects[@]}" -o "$OUT/pooria-web.wasm"
cp browser/pooria-web.js "$OUT/pooria-web.js"
echo "built $OUT/pooria-web.wasm ($(wc -c < "$OUT/pooria-web.wasm") bytes)"
