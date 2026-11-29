"""Transcribe only the speech in an audio file: Silero VAD + mlx-whisper.

Usage: python vad.py <audio> <model> <language|auto> <True|False> <output.txt>
  (the fourth argument is condition_on_previous_text)

Run with the mlx-whisper tool's Python, which needs silero-vad
(uv tool install mlx-whisper --with silero-vad).

Prints the same "[start --> end] text" lines as `mlx_whisper --verbose True`,
with timestamps from the original file, then writes the text to <output.txt>.

Each speech passage is transcribed with its own transcribe() call, because
mlx-whisper's --clip-timestamps does not skip the gaps between clips: it
transcribes everything from the first start to the last end.
"""
import sys
import warnings

import mlx.core as mx
import numpy as np
import torch
from mlx_whisper import transcribe
from mlx_whisper.audio import N_FRAMES, N_SAMPLES, SAMPLE_RATE, load_audio, log_mel_spectrogram, pad_or_trim
from mlx_whisper.tokenizer import LANGUAGES
from mlx_whisper.transcribe import ModelHolder
from silero_vad import get_speech_timestamps, load_silero_vad

# Same defaults as faster-whisper's vad_filter.
MIN_SILENCE_MS = 2000
SPEECH_PAD_MS = 400


def detect_language(model_path: str, audio: mx.array) -> str:
    """Detect the language on up to 30 s of audio starting at the first speech."""
    model = ModelHolder.get_model(model_path, mx.float16)
    if not model.is_multilingual:
        return "en"
    mel = log_mel_spectrogram(audio[:N_SAMPLES], n_mels=model.dims.n_mels, padding=N_SAMPLES)
    _, probs = model.detect_language(pad_or_trim(mel, N_FRAMES, axis=-2).astype(mx.float16))
    return max(probs, key=probs.get)


def main() -> None:
    warnings.filterwarnings("ignore")
    audio_path, model_path, language, condition, out_path = sys.argv[1:6]
    condition_on_previous = condition == "True"

    audio = load_audio(audio_path)
    spans = get_speech_timestamps(
        torch.from_numpy(np.array(audio)),
        load_silero_vad(),
        sampling_rate=SAMPLE_RATE,
        min_silence_duration_ms=MIN_SILENCE_MS,
        speech_pad_ms=SPEECH_PAD_MS,
        return_seconds=True,
    )
    print(f"Speech passages: {len(spans)}", flush=True)

    lines: list[str] = []
    if spans:
        if language == "auto":
            language = detect_language(model_path, audio[int(spans[0]["start"] * SAMPLE_RATE):])
            print(f"Detected language: {LANGUAGES[language].title()}", flush=True)

        previous = None
        for span in spans:
            result = transcribe(
                audio,
                path_or_hf_repo=model_path,
                verbose=True,
                language=language,
                condition_on_previous_text=condition_on_previous,
                initial_prompt=previous,
                clip_timestamps=[span["start"], span["end"]],
            )
            texts = [s["text"].strip() for s in result["segments"] if s["text"].strip()]
            lines += texts
            if condition_on_previous and texts:
                previous = " ".join(texts)[-500:]

    with open(out_path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
