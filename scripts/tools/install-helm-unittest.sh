#!/usr/bin/env bash
# Instala o helm-unittest (binário standalone `untt`) em .tools/bin, com checksum fixado.
# O plugin do Helm 4 exige verificação GPG; o binário standalone evita isso sem perder a integridade.
set -euo pipefail

version="1.3.0"
root="$(git rev-parse --show-toplevel)"
dest="$root/.tools/bin"

if [ -x "$dest/untt" ] && "$dest/untt" --help >/dev/null 2>&1 && [ -f "$dest/.untt-$version" ]; then
  echo "helm-unittest $version já instalado em .tools/bin"
  exit 0
fi

case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) platform="linux-amd64"; sum="086174ce86e866266a70d1144764a8eac7dc04b9825141df09df0900773b040a" ;;
  Linux-aarch64 | Linux-arm64) platform="linux-arm64"; sum="166bb056a03bd3d06bd7621157c01a3d386b17461a0a0f776311fe2670346e52" ;;
  Darwin-x86_64) platform="macos-amd64"; sum="e2d5c73ee7d09b26676ea4470777ee2aeaa59d12600551a20fef14a1a5d8de08" ;;
  Darwin-arm64) platform="macos-arm64"; sum="8935d30523bcfe29775ea0a42aa2a3947cc409a5a9037a92b2aaaa2430bfd5c4" ;;
  *) echo "Plataforma sem suporte: $(uname -s)-$(uname -m)" >&2; exit 1 ;;
esac

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
asset="helm-unittest-$platform-$version.tgz"
curl -sfSL -o "$tmp/$asset" "https://github.com/helm-unittest/helm-unittest/releases/download/v$version/$asset"
if command -v sha256sum >/dev/null 2>&1; then
  actual="$(sha256sum "$tmp/$asset" | cut -d' ' -f1)"
else
  actual="$(shasum -a 256 "$tmp/$asset" | cut -d' ' -f1)"
fi
[ "$actual" = "$sum" ] || { echo "Checksum inválido para $asset: $actual" >&2; exit 1; }

tar -xzf "$tmp/$asset" -C "$tmp"
bin="$(find "$tmp" -maxdepth 1 -type f -name 'untt*' | head -n 1)"
[ -n "$bin" ] || { echo "Binário untt não encontrado em $asset" >&2; exit 1; }
mkdir -p "$dest"
install -m 0755 "$bin" "$dest/untt"
rm -f "$dest"/.untt-*
touch "$dest/.untt-$version"
echo "helm-unittest $version instalado em .tools/bin/untt"
