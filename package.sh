#!/bin/bash
# Fabrique les deux téléchargements prêts à l'emploi, modèle inclus :
#   dist/MiniHex-Precis.zip  (Whisper small q5_1)
#   dist/MiniHex-Max.zip     (Whisper large-v3-turbo q5_0)
# Prérequis : ./build.sh. Les modèles sont téléchargés dans ./models-cache s'ils manquent.
set -euo pipefail
cd "$(dirname "$0")"
[ -d build/MiniHex.app ] || { echo "Lance d'abord ./build.sh"; exit 1; }

HF=https://huggingface.co/ggerganov/whisper.cpp/resolve/main
mkdir -p models-cache dist

make_variant() {  # $1 = nom du zip, $2 = fichier modèle
  local name=$1 model=$2
  # Réutilise le modèle déjà installé pour MiniHex s'il existe, sinon le télécharge.
  local src="$HOME/Library/Application Support/MiniHex/models/$model"
  if [ ! -f "$src" ]; then
    src="models-cache/$model"
    [ -f "$src" ] || curl -L --fail -o "$src" "$HF/$model"
  fi
  local tmp; tmp=$(mktemp -d)
  cp -R build/MiniHex.app "$tmp/"
  mkdir -p "$tmp/MiniHex.app/Contents/Resources/models"
  cp "$src" "$tmp/MiniHex.app/Contents/Resources/models/"
  codesign --force --sign - "$tmp/MiniHex.app"
  rm -f "dist/$name.zip"
  ditto -c -k --keepParent "$tmp/MiniHex.app" "dist/$name.zip"
  rm -rf "$tmp"
  echo "dist/$name.zip  ($(du -h "dist/$name.zip" | cut -f1))"
}

make_variant MiniHex-Precis ggml-small-q5_1.bin
make_variant MiniHex-Max ggml-large-v3-turbo-q5_0.bin
