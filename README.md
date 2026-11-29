# Murmure

Petite app macOS pour transcrire des fichiers audio en texte, en local, avec
[mlx-whisper](https://github.com/ml-explore/mlx-examples/tree/main/whisper)
sur Apple Silicon. Pensée pour les vocaux WhatsApp (`.opus`), mais elle accepte
tous les formats lus par ffmpeg (`.m4a`, `.mp3`, `.wav`, vidéos…).

L'interface est en français ou en anglais selon la langue du système.

## Prérequis

- Mac Apple Silicon, macOS 14 ou plus récent
- Command Line Tools d'Apple (`xcode-select --install`). Xcode n'est pas nécessaire.
- [Homebrew](https://brew.sh) avec `ffmpeg` (`brew install ffmpeg`), qui fournit aussi `ffprobe`
- [uv](https://docs.astral.sh/uv/) et mlx-whisper :

  ```sh
  uv tool install mlx-whisper
  ```

L'app cherche `mlx_whisper` et `ffprobe` dans `~/.local/bin`, `/opt/homebrew/bin`
et `/usr/local/bin`.

## Installation

```sh
./build.sh
```

Le script compile l'app avec `swiftc`, l'installe dans `~/Applications/Murmure.app`
et l'enregistre auprès de macOS pour qu'elle apparaisse dans « Ouvrir avec ».
Relance-le après chaque modification du code.

## Utilisation

1. Pour ouvrir un fichier dans l'app :
   - **Finder :** clic droit sur un fichier audio → **Ouvrir avec → Murmure** ;
   - **glisser-déposer** dans la fenêtre ou sur l'icône du Dock ;
   - **⌘O** dans l'app.
2. Choisis les réglages si besoin, puis clique sur **Transcrire** (↩).
3. Le texte s'affiche au fur et à mesure. Une fois la transcription terminée,
   il est modifiable, pour que tu puisses le corriger.
4. **Copier** (⇧⌘C) envoie le texte dans le presse-papier.
   **Enregistrer .txt** (⌘S) écrit `<nom-de-l'audio>.txt` à côté du fichier audio ;
   la flèche à côté propose « Enregistrer sous… » et « Afficher dans le Finder ».

Tu peux ajouter plusieurs fichiers : ils sont transcrits l'un après l'autre.

### Réglages

Ils sont mémorisés d'une fois sur l'autre.

| Réglage | Effet |
|---|---|
| **Modèle** | Le modèle Whisper MLX à utiliser. Le menu indique ceux déjà téléchargés. Avec « Autre modèle… », tu peux saisir n'importe quel dépôt Hugging Face ou dossier local. Un modèle absent est téléchargé au premier usage. Par défaut : `mlx-community/whisper-large-v3-mlx`. `whisper-large-v3-turbo` est environ deux fois plus rapide, pour une qualité très proche. |
| **Langue** | Langue parlée dans l'audio. La détection automatique fonctionne bien, mais forcer la langue évite des erreurs sur les vocaux très courts. |
| **Contexte enchaîné** | Whisper découpe l'audio en fenêtres de 30 s. Avec cette option, le texte déjà transcrit est donné au modèle pour la fenêtre suivante (`--condition-on-previous-text`). Les noms propres et la ponctuation sont plus cohérents, mais le modèle risque de répéter la même phrase en boucle. Désactivé par défaut. |
| **Enregistrer le .txt à la fin** | Écrit automatiquement le `.txt` à côté de l'audio à la fin de chaque transcription, sans cliquer sur « Enregistrer ». Pratique pour un lot de fichiers. |

Réglage caché : pour lancer la transcription dès qu'un fichier est ouvert
(depuis le Finder par exemple), sans cliquer sur Transcrire :

```sh
defaults write local.murmure.app autoStartOnOpen -bool YES
```

## Structure

```
build.sh              compile et installe Murmure.app
Info.plist            métadonnées de l'app (types de fichiers, langues)
make_icon.swift       génère l'icône
Sources/
  App.swift           point d'entrée, ouverture des fichiers depuis le Finder
  Model.swift         file d'attente, appel de mlx_whisper, lecture de la progression
  Views.swift         interface SwiftUI
```

L'app lance `mlx_whisper --verbose True` et lit sa sortie au fil de l'eau :
chaque ligne `[début --> fin] texte` est affichée dès qu'elle arrive.
La progression correspond à `fin / durée`, la durée étant obtenue avec `ffprobe`.
À la fin, le texte affiché est remplacé par le fichier `.txt` produit par mlx_whisper.

### Limite de la compilation sans Xcode

Les Command Line Tools ne contiennent pas le plugin de macros SwiftUI, donc
`@State` ne compile pas. Les vues utilisent `@Observable`, `@Bindable` et
`@AppStorage` à la place.
