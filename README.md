# MiniHex 🎙️

**Dictée vocale locale pour macOS** : maintiens une touche, parle, relâche, et le texte s'écrit là où se trouve ton curseur, dans n'importe quelle app.

- **100 % local** : la transcription tourne sur ton Mac avec [whisper.cpp](https://github.com/ggml-org/whisper.cpp). L'app ne contient aucun code réseau, et l'audio n'est jamais enregistré ni envoyé.
- **macOS 13 Ventura et plus récent**, Intel et Apple Silicon.
- Un seul fichier Swift (~850 lignes), facile à relire.

*English version below.*

> Inspiré de [Hex](https://github.com/kitlangton/Hex), dont MiniHex est une version minimale indépendante, conçue pour tourner sur des Mac que Hex ne prend pas en charge (macOS 13 Ventura, Mac Intel).

## Fonctionnalités

- Dictée en maintenant une touche : Option droite ⌥ (par défaut), Option gauche, Commande droite ⌘ ou Fn/🌐.
- Choix du modèle (rapide ou précis) et de la langue (français, anglais ou détection automatique).
- Le texte est collé directement ; ton presse-papiers d'origine peut être restauré ensuite.
- Sons de début et de fin (désactivables), « Copier la dernière dictée », ouverture au démarrage.
- Les longues dictées sont découpées automatiquement.

## Installation

### 1. L'app

**Télécharger** : prends `MiniHex.zip` sur la page [Releases](../../releases/latest), décompresse-le et glisse `MiniHex.app` dans **Applications**.
L'app n'est pas notarisée par Apple : au premier lancement, fais **clic droit → Ouvrir**, puis **Ouvrir**.
Si macOS bloque quand même : `xattr -dr com.apple.quarantine /Applications/MiniHex.app`

**Ou compiler toi-même** (outils Xcode en ligne de commande et `cmake`, par exemple via `brew install cmake`) :

```bash
git clone https://github.com/victorg44/minihex.git
cd minihex
./build.sh --install   # clone whisper.cpp, compile, installe dans /Applications
```

### 2. Un modèle de transcription

Les modèles ne sont pas inclus (150 à 190 Mo). Télécharge au moins l'un des deux :

```bash
mkdir -p ~/Library/Application\ Support/MiniHex/models
cd ~/Library/Application\ Support/MiniHex/models
# Précis (recommandé, ~190 Mo)
curl -LO https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin
# Rapide (~150 Mo)
curl -LO https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin
```

Tout autre modèle `ggml-*.bin` de whisper.cpp déposé dans ce dossier apparaît dans le menu **Modèle**.

### 3. Les autorisations

Au premier lancement, macOS demande :
- **Micro** : pour t'entendre pendant que tu maintiens la touche.
- **Accessibilité** (Réglages Système → Confidentialité et sécurité → Accessibilité) : pour détecter la touche et coller le texte. Le menu de MiniHex propose un raccourci vers ce réglage.

## Utilisation

1. Place ton curseur dans n'importe quel champ de texte.
2. **Maintiens** Option droite ⌥, parle, puis **relâche**.
3. Le texte apparaît après quelques secondes.

Tu peux aussi cliquer sur l'icône du Dock ou utiliser « Démarrer la dictée » dans le menu.

Test hors interface : `/Applications/MiniHex.app/Contents/MacOS/MiniHex --transcribe fichier.wav` (WAV 16 kHz mono).

Journal de diagnostic (sans le texte dicté) : `~/Library/Logs/MiniHex.log`.

## Désinstallation

```bash
rm -rf /Applications/MiniHex.app ~/Library/Application\ Support/MiniHex ~/Library/Logs/MiniHex.log
defaults delete local.minihex 2>/dev/null
```

---

## English

**MiniHex** is a local push-to-talk dictation app for macOS 13+ (Intel and Apple Silicon): hold a key, speak, release, and the text is pasted at your cursor. Transcription runs entirely on your Mac with whisper.cpp, and the app contains no networking code.

1. **Install:** download `MiniHex.zip` from [Releases](../../releases/latest) and move the app to Applications (right-click → Open the first time). Or build it yourself with `./build.sh --install` (requires Xcode command line tools and cmake).
2. **Get a model:** download `ggml-small-q5_1.bin` (accurate) or `ggml-base.bin` (fast) into `~/Library/Application Support/MiniHex/models` (see the `curl` commands above).
3. **Grant permissions:** Microphone and Accessibility.
4. **Use:** hold Right Option ⌥, speak, release. The key, model and language (French, English or auto) can be changed from the menu bar icon. The interface is in French.

Inspired by [Hex](https://github.com/kitlangton/Hex): MiniHex is an independent minimal take on it, built to run on Macs Hex doesn't support (macOS 13 Ventura, Intel Macs).

## Licence

MIT. whisper.cpp est sous licence MIT (© The ggml authors).
