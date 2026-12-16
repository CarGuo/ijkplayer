#!/usr/bin/env bash
# Additive initializer. Existing FFmpeg 5 and legacy OpenSSL inputs are untouched.
set -euo pipefail
cd "$(dirname "$0")"
checkout_exact() {
  local url=$1 dir=$2 sha=$3 patch=${4:-}
  if [[ ! -e "$dir" ]]; then
    mkdir -p "$(dirname "$dir")"
    git init -q "$dir"
    git -C "$dir" remote add origin "$url"
    git -C "$dir" fetch --depth 1 origin "$sha"
    git -C "$dir" checkout --detach "$sha"
  fi
  [[ -e "$dir/.git" && "$(git -C "$dir" rev-parse HEAD)" == "$sha" ]] ||
    { echo "Unexpected source at $dir; no overwrite performed" >&2; exit 1; }
  if [[ -n "$patch" ]]; then
    if [[ -z "$(git -C "$dir" status --porcelain --untracked-files=normal)" ]]; then
      git -C "$dir" apply --check "$patch"
      git -C "$dir" apply "$patch"
    fi
    # Allow only the tracked dependency patch on repeated initialization.
    if [[ "$(git -C "$dir" status --porcelain --untracked-files=normal)" == ' M source/SoundTouch/TDStretch.cpp' ]] &&
       git -C "$dir" diff --full-index --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ HEAD -- |
         cmp -s "$patch" -; then
      return
    fi
    echo "Unexpected SoundTouch changes in $dir; no overwrite performed" >&2
    exit 1
  fi
  [[ -z "$(git -C "$dir" status --porcelain --untracked-files=normal)" ]] ||
    { echo "Local changes in $dir; no overwrite performed" >&2; exit 1; }
}
checkout_exact https://github.com/CarGuo/FFmpeg.git extra/ffmpeg6 7b4aad19e204f16200e23756e6a3fa9d1b3097d4
checkout_exact https://github.com/openssl/openssl.git extra/openssl-3.5.10 938b2b47eb2a7c2d12fd0f23aa14b560249883ca
checkout_exact https://github.com/Bilibili/libyuv.git ijkmedia/ijkyuv a0c7dd3e4b095649881f39152655437b8cde1589
checkout_exact https://github.com/Bilibili/soundtouch.git ijkmedia/ijksoundtouch 6bf39cd3bf6b0c156267d12446b0d6bdcfcd53c2 \
  "$PWD/patches/soundtouch/0001-signed-window-energy-delta.patch"
