#!/bin/bash
# Downloads the helper programs Video Boss bundles, pinned by version and SHA-256, into build/vendor.
# Cached: a file whose checksum already matches is not downloaded again. Bump a version by changing
# its URL and checksum together (take the checksum from the project's own published checksum file).
set -euo pipefail
cd "$(dirname "$0")/.."
VENDOR=build/vendor
mkdir -p "$VENDOR"

fetch() {  # name url sha256
  local file="$VENDOR/$1"
  if [ -f "$file" ] && [ "$(shasum -a 256 "$file" | cut -d' ' -f1)" = "$3" ]; then return; fi
  echo "Downloading $1…"
  curl -fL --retry 3 -o "$file.part" "$2"
  local got; got=$(shasum -a 256 "$file.part" | cut -d' ' -f1)
  [ "$got" = "$3" ] || { rm -f "$file.part"; echo "Checksum mismatch for $1: got $got, expected $3"; exit 1; }
  mv "$file.part" "$file"
}

# ffmpeg 9.1 static, Apple Silicon, by Martin Riedl (GPLv3: --enable-gpl --enable-version3, includes libx264).
fetch ffmpeg-9.1.zip "https://ffmpeg.martin-riedl.de/download/macos/arm64/1795207104_9.1/ffmpeg.zip" \
  1f66e9a690a7f1c9e60b012379f8869c11818d1797f45b21dbb2f2564ba61ae1
# deno 2.9.9 (yt-dlp needs a JavaScript runtime for YouTube).
fetch deno-2.9.9.zip "https://github.com/denoland/deno/releases/download/v2.9.9/deno-aarch64-apple-darwin.zip" \
  09a92f9c78ae8f6215631156dd5585f038aa81f9e20d185d6f8a7dcfe925e17f
# yt-dlp 2026.12.06 standalone (the in-app updater installs newer ones into Application Support).
fetch yt-dlp-2026.12.06 "https://github.com/yt-dlp/yt-dlp/releases/download/2026.12.06/yt-dlp_macos" \
  4cc85940e10e5d7f8705d1461dba87fda6d9f703fc3ea3de978349c4492c1417

OUT="$VENDOR/bin"; rm -rf "$OUT"; mkdir -p "$OUT"
ditto -x -k "$VENDOR/ffmpeg-9.1.zip" "$OUT"
ditto -x -k "$VENDOR/deno-2.9.9.zip" "$OUT"
cp "$VENDOR/yt-dlp-2026.12.06" "$OUT/yt-dlp"
chmod 755 "$OUT"/*
ls "$OUT"
