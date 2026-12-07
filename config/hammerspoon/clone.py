"""Your cloned voice, on the Mac, with Chatterbox Multilingual (Resemble AI, MIT licence).

Usage: clone.py speak <reference.wav> <language> <text file> <out.wav>
       clone.py check
  speak  says the text in the voice of the reference clip, 5 to 15 seconds of you, into out.wav.
  check  loads the model, for clone-voice.sh install; exits non-zero on failure.

Runs in the environment clone-voice.sh install makes in ~/.local/share/omv/voice-clone. Each
output carries Resemble's inaudible watermark, as every Chatterbox output does.
"""

import sys


def load():
    import torch
    from chatterbox.mtl_tts import ChatterboxMultilingualTTS

    device = "mps" if torch.backends.mps.is_available() else "cpu"
    return ChatterboxMultilingualTTS.from_pretrained(device=device)


def speak(reference, language, text_file, out):
    import torchaudio

    with open(text_file, encoding="utf-8") as handle:
        text = handle.read().strip()
    if not text:
        print("problem\tno text", flush=True)
        return 1
    model = load()
    wav = model.generate(text, language_id=language, audio_prompt_path=reference)
    torchaudio.save(out, wav, model.sr)
    print("audio\t" + out, flush=True)
    return 0


def main(arguments):
    if len(arguments) == 1 and arguments[0] == "check":
        load()
        print("ready", flush=True)
        return 0
    if len(arguments) == 5 and arguments[0] == "speak":
        return speak(*arguments[1:])
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
