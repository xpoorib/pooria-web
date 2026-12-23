#!/usr/bin/env bash
# Pack bin/pooria-web and the browser runtime for the current platform.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
version="$(cat VERSION)"
arch="$(uname -m)"
[[ "$arch" == aarch64 ]] && arch=arm64
os="$(uname -s | tr '[:upper:]' '[:lower:]')"
name="pooria-web-$version-${os/darwin/macos}-$arch"
rm -rf "dist/$name"
mkdir -p "dist/$name/bin" "dist/$name/share/pooria-web"
install -m 755 bin/pooria-web "dist/$name/bin/"
strip "dist/$name/bin/pooria-web"
install -m 644 browser/dist/pooria-web.wasm browser/dist/pooria-web.js "dist/$name/share/pooria-web/"
cp README.md VERSION "dist/$name/"
cp tools/versions.env "dist/$name/SOURCES"
cd dist
tar czf "$name.tar.gz" "$name"
rm -r "$name"
if command -v sha256sum >/dev/null; then sha256sum "$name.tar.gz"; else shasum -a 256 "$name.tar.gz"; fi > "$name.tar.gz.sha256"
echo "dist/$name.tar.gz"
