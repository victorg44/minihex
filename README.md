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

### 1. Choisir sa version

Deux téléchargements prêts à l'emploi sont proposés sur la page [Releases](../../releases/latest). Le modèle de transcription est déjà inclus : rien d'autre à installer.

| | **MiniHex-Precis.zip** | **MiniHex-Max.zip** |
|---|---|---|
| Modèle inclus | Whisper *small* (q5_1) | Whisper *large-v3-turbo* (q5_0) |
| Taille du téléchargement | ~180 Mo | ~510 Mo |
| Précision | bonne pour le langage courant, se trompe sur les termes techniques | quasi parfaite, y compris sur le vocabulaire spécialisé |
| Vitesse | rapide | lente sur Mac Intel, correcte sur Apple Silicon |
| Pour qui | dictée du quotidien (mails, messages, notes) | textes techniques ou médicaux, quand la précision compte plus que la vitesse |

**Test réel** sur un Mac Intel (macOS 13), avec 13 secondes de français médical lues à voix haute :

| Modèle | Temps de transcription | Résultat |
|---|---|---|
| base (Rapide, à télécharger à part) | 5 s | « une **10 autonomie** avec **tachycardia** orthostatique […] le score **qu'on passe** 31 » |
| small (**Precis**) | 13 s | « une **disautonomie** avec **taquicardioreto-statique** […] stimulation **d'une air vague** […] le score **compasse** 31 » |
| large-v3-turbo (**Max**) | 64 s | « une dysautonomie avec tachycardie orthostatique […] stimulation du nerf vague auriculaire. Le score **COMPAS** 31 » : une seule faute |

Sur un Mac Apple Silicon (M1 et suivants), les temps sont nettement plus courts, ce qui rend la version **Max** confortable au quotidien. Sur un Mac Intel, **Precis** reste le meilleur choix pour dicter au fil de l'eau ; garde **Max** pour les textes où chaque mot compte.

Tu peux avoir les deux : le menu **Modèle** liste les modèles inclus dans l'app et ceux du dossier `~/Library/Application Support/MiniHex/models`.

### 2. Installer

1. Décompresse le zip et glisse `MiniHex.app` dans **Applications**.
2. L'app n'est pas notarisée par Apple : au premier lancement, fais **clic droit → Ouvrir**, puis **Ouvrir**.
   Si macOS bloque quand même : `xattr -dr com.apple.quarantine /Applications/MiniHex.app`

**Ajouter d'autres modèles** : tout modèle `ggml-*.bin` de [whisper.cpp](https://huggingface.co/ggerganov/whisper.cpp/tree/main) déposé dans ce dossier apparaît dans le menu, par exemple le modèle rapide :

```bash
mkdir -p ~/Library/Application\ Support/MiniHex/models
cd ~/Library/Application\ Support/MiniHex/models
curl -LO https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin
```

**Compiler toi-même** (outils Xcode en ligne de commande et `cmake`, par exemple via `brew install cmake`) :

```bash
git clone https://github.com/victorg44/minihex.git
cd minihex
./build.sh --install   # clone whisper.cpp, compile, installe dans /Applications (sans modèle)
./package.sh           # optionnel : fabrique dist/MiniHex-Precis.zip et dist/MiniHex-Max.zip
```

L'app compilée seule (`MiniHex.zip` dans les Releases) ne contient pas de modèle : ajoute-en un dans le dossier ci-dessus.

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

1. **Pick a download** from [Releases](../../releases/latest), model included:
   - `MiniHex-Precis.zip` (~180 MB, Whisper small): fast, good for everyday dictation, makes mistakes on technical terms.
   - `MiniHex-Max.zip` (~510 MB, Whisper large-v3-turbo): near-perfect, even on specialised vocabulary, but slow on Intel Macs (64 s for 13 s of speech in our test, vs 13 s for Precis). Comfortable on Apple Silicon.
2. **Install:** move the app to Applications (right-click → Open the first time). Or build it yourself with `./build.sh --install` (requires Xcode command line tools and cmake) and add any whisper.cpp `ggml-*.bin` model to `~/Library/Application Support/MiniHex/models`.
3. **Grant permissions:** Microphone and Accessibility.
4. **Use:** hold Right Option ⌥, speak, release. The key, model and language (French, English or auto) can be changed from the menu bar icon. The interface is in French.

Inspired by [Hex](https://github.com/kitlangton/Hex): MiniHex is an independent minimal take on it, built to run on Macs Hex doesn't support (macOS 13 Ventura, Intel Macs).

## Licence

MIT. whisper.cpp est sous licence MIT (© The ggml authors) ; les modèles Whisper inclus dans les téléchargements sont sous licence MIT (© OpenAI).
