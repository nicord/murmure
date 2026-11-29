# Murmure

A small macOS app that transcribes audio files to text, locally, using
[mlx-whisper](https://github.com/ml-explore/mlx-examples/tree/main/whisper)
on Apple Silicon. Built for WhatsApp voice messages (`.opus`), but it accepts
any format ffmpeg can read (`.m4a`, `.mp3`, `.wav`, videos…).

The interface is in English or French, depending on the system language.

## Requirements

- Apple Silicon Mac, macOS 14 or later
- Apple Command Line Tools (`xcode-select --install`). Xcode is not required.
- [Homebrew](https://brew.sh) with `ffmpeg` (`brew install ffmpeg`), which also provides `ffprobe`
- [uv](https://docs.astral.sh/uv/) and mlx-whisper:

  ```sh
  uv tool install mlx-whisper
  ```

  For the **Skip silences (VAD)** option, install it with Silero VAD instead:

  ```sh
  uv tool install mlx-whisper --with silero-vad
  ```

The app looks for `mlx_whisper` and `ffprobe` in `~/.local/bin`, `/opt/homebrew/bin`
and `/usr/local/bin`.

## Installation

```sh
./build.sh
```

The script compiles the app with `swiftc`, installs it to `~/Applications/Murmure.app`
and registers it with macOS so it shows up in "Open With".
Run it again after every code change.

## Usage

1. To open a file in the app:
   - **Finder:** right-click an audio file → **Open With → Murmure**;
   - **drag and drop** onto the window or the Dock icon;
   - **⌘O** in the app.
2. Adjust the settings if needed, then click **Transcribe** (↩).
3. The text appears as it is transcribed. Once the transcription is done,
   it becomes editable so you can correct it.
4. **Copy** (⇧⌘C) puts the text on the clipboard.
   **Save .txt** (⌘S) writes `<audio-name>.txt` next to the audio file;
   the arrow next to it offers "Save As…" and "Show in Finder".

You can add several files: they are transcribed one after another.

### Settings

Settings are remembered between sessions.

| Setting | Effect |
|---|---|
| **Model** | The Whisper MLX model to use. The menu shows which ones are already downloaded. With "Other model…", you can enter any Hugging Face repo or local folder. A missing model is downloaded on first use. Default: `mlx-community/whisper-large-v3-mlx`. `whisper-large-v3-turbo` is about twice as fast, with very similar quality. |
| **Language** | The language spoken in the audio. Auto-detection works well, but forcing the language avoids mistakes on very short voice messages. |
| **Chain context** | Whisper splits audio into 30-second windows. With this option, the text already transcribed is fed to the model for the next window (`--condition-on-previous-text`). Proper names and punctuation are more consistent, but the model may get stuck repeating the same sentence. Off by default. |
| **Skip silences (VAD)** | Detects speech with [Silero VAD](https://github.com/snakers4/silero-vad) and transcribes only the spoken passages, like `vad_filter=True` in faster-whisper (same defaults: silences of 2 s or more are skipped, 400 ms of margin around speech). Avoids text invented during long silences. Timestamps stay those of the original file. Requires `silero-vad` (see Requirements). Off by default. |
| **Save .txt when done** | Automatically writes the `.txt` next to the audio at the end of each transcription, without clicking "Save". Handy for a batch of files. |

Hidden setting: to start transcribing as soon as a file is opened
(from the Finder, for example), without clicking Transcribe:

```sh
defaults write local.murmure.app autoStartOnOpen -bool YES
```

## Structure

```
build.sh              compiles and installs Murmure.app
Info.plist            app metadata (file types, languages)
make_icon.swift       generates the icon
Sources/
  App.swift           entry point, opening files from the Finder
  Model.swift         queue, mlx_whisper invocation, progress parsing
  Views.swift         SwiftUI interface
  vad.py              Silero VAD + mlx-whisper, passage by passage (copied into the app)
```

The app runs `mlx_whisper --verbose True` and reads its output as it streams:
each `[start --> end] text` line is displayed as soon as it arrives.
Progress is `end / duration`, with the duration obtained from `ffprobe`.
At the end, the displayed text is replaced with the `.txt` file produced by mlx_whisper.

With **Skip silences**, the app runs `Sources/vad.py` with the Python of the
mlx-whisper tool instead. The script finds the speech passages, then calls
`mlx_whisper.transcribe()` once per passage and prints the same lines. It doesn't
use `--clip-timestamps` with several passages because mlx-whisper doesn't skip
the gaps between clips: it transcribes everything from the first start to the last end.

### Building without Xcode

The Command Line Tools don't include the SwiftUI macros plugin, so
`@State` doesn't compile. The views use `@Observable`, `@Bindable` and
`@AppStorage` instead.
