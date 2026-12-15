#!/usr/bin/env bash
# Additive initializer. Existing FFmpeg 5 and legacy OpenSSL inputs are untouched.
set -euo pipefail
cd "$(dirname "$0")"
checkout_exact() {
  local url=$1 dir=$2 sha=$3
  if [[ ! -e "$dir" ]]; then
    mkdir -p "$(dirname "$dir")"
    git init -q "$dir"
    git -C "$dir" remote add origin "$url"
    git -C "$dir" fetch --depth 1 origin "$sha"
    git -C "$dir" checkout --detach "$sha"
  fi
  [[ -e "$dir/.git" && "$(git -C "$dir" rev-parse HEAD)" == "$sha" ]] ||
    { echo "Unexpected source at $dir; no overwrite performed" >&2; exit 1; }
  [[ -z "$(git -C "$dir" status --porcelain --untracked-files=normal)" ]] ||
    { echo "Local changes in $dir; no overwrite performed" >&2; exit 1; }
}
checkout_exact https://github.com/CarGuo/FFmpeg.git extra/ffmpeg6 01c4ac01ced506b2676d4a573caa86fc53e4329a
checkout_exact https://github.com/openssl/openssl.git extra/openssl-3.5.10 938b2b47eb2a7c2d12fd0f23aa14b560249883ca
checkout_exact https://github.com/Bilibili/libyuv.git ijkmedia/ijkyuv a0c7dd3e4b095649881f39152655437b8cde1589
checkout_exact https://github.com/Bilibili/soundtouch.git ijkmedia/ijksoundtouch 6bf39cd3bf6b0c156267d12446b0d6bdcfcd53c2
