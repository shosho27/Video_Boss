#!/bin/bash
# Builds whisper.cpp's whisper-cli (static, Metal) from the official v1.9.2 source, checked by SHA-256.
# Needs Xcode command line tools and CMake at build time only; the result has no outside dependencies.
# Cached in build/whisper; prints the path to whisper-cli.
set -euo pipefail
cd "$(dirname "$0")/.."
VER=1.9.2
SHA=a6abd064fcca8b85e794d205abf328c522e9451db43a3eadc178b883b7d0e9cd
OUT=build/whisper
CLI="$OUT/build/bin/whisper-cli"
if [ ! -x "$CLI" ]; then
  command -v cmake >/dev/null || { echo "CMake is needed to build whisper-cli (https://cmake.org/download/)." >&2; exit 1; }
  mkdir -p "$OUT"
  TAR="$OUT/whisper.cpp-$VER.tar.gz"
  [ -f "$TAR" ] || curl -fsSL -o "$TAR" "https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v$VER.tar.gz"
  echo "$SHA  $TAR" | shasum -a 256 -c - >&2 || { rm -f "$TAR"; echo "whisper.cpp source checksum mismatch" >&2; exit 1; }
  rm -rf "$OUT/whisper.cpp-$VER"; tar xzf "$TAR" -C "$OUT"
  cmake -S "$OUT/whisper.cpp-$VER" -B "$OUT/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
    -DWHISPER_BUILD_EXAMPLES=ON -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_COMMON_FFMPEG=OFF \
    -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON >&2
  cmake --build "$OUT/build" --target whisper-cli -j"$(sysctl -n hw.ncpu)" >&2
fi
echo "$CLI"
