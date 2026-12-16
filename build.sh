#!/bin/bash
# Compile MiniHex.app (universel Intel + Apple Silicon) contre whisper.cpp.
# whisper.cpp est cloné automatiquement dans ./whisper.cpp à la version testée.
# Usage : ./build.sh            -> build/MiniHex.app
#         ./build.sh --install  -> copie aussi dans /Applications
set -euo pipefail
cd "$(dirname "$0")"

WHISPER_TAG=v1.9.6
W=whisper.cpp
ARCHS=(x86_64 arm64)
APP=build/MiniHex.app

command -v cmake >/dev/null || { echo "cmake introuvable : brew install cmake"; exit 1; }

if [ ! -d "$W" ]; then
  git clone --depth 1 --branch "$WHISPER_TAG" https://github.com/ggml-org/whisper.cpp.git "$W"
fi

# whisper.cpp en bibliothèques statiques, une fois par architecture.
# GGML_NATIVE=OFF : pas d'instructions propres au processeur de la machine de compilation,
# pour que l'app tourne sur n'importe quel Mac.
for arch in "${ARCHS[@]}"; do
  B="$W/build-$arch"
  if [ ! -f "$B/src/libwhisper.a" ]; then
    cmake -S "$W" -B "$B" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
      -DCMAKE_OSX_ARCHITECTURES="$arch" -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
      -DGGML_NATIVE=OFF -DGGML_METAL=OFF -DGGML_BLAS=ON -DGGML_ACCELERATE=ON \
      -DWHISPER_BUILD_EXAMPLES=OFF -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF
    cmake --build "$B" --config Release -j "$(sysctl -n hw.ncpu)"
  fi
done

rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in "${ARCHS[@]}"; do
  B="$W/build-$arch"
  LIBS=$(find "$B/src" "$B/ggml/src" -name '*.a' | sort)
  # shellcheck disable=SC2086
  xcrun swiftc -O -target "$arch-apple-macosx13.0" \
    -import-objc-header bridging.h -Xcc -I$W/include -Xcc -I$W/ggml/include \
    main.swift -o "build/MiniHex-$arch" $LIBS \
    -lc++ -framework Accelerate -framework Foundation
done
lipo -create build/MiniHex-x86_64 build/MiniHex-arm64 -output "$APP/Contents/MacOS/MiniHex"
rm -f build/MiniHex-x86_64 build/MiniHex-arm64

cp Info.plist "$APP/Contents/Info.plist"
cp icon/MiniHex.icns "$APP/Contents/Resources/MiniHex.icns"
codesign --force --sign - "$APP"
echo "Compilé : $APP"

if [ "${1:-}" = "--install" ]; then
  rm -rf /Applications/MiniHex.app && cp -R "$APP" /Applications/
  echo "Installé : /Applications/MiniHex.app"
fi
