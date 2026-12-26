"""Offline speech and translation worker. stdin is mono Float32 PCM at 16 kHz."""
import json
import os
from pathlib import Path
import sys

ROOT = Path.home() / 'Library/Application Support/LiveCaptions/models-v1'
MODELS = {
    'speech': ('mlx-community/cohere-transcribe-2.0-nano-8bit', 'a672c2ff33b580749bd81473b4526a1a0b021e9f'),
    'translation': ('netprojects/Hy-MT3-1.8B-MLX-4bit', 'a572655f84438b228263a278e4da57e79c3a3806'),
}
TARGET_LANGUAGES = {
    'en': 'English',
    'zh-Hant': 'Traditional Chinese',
    'zh-Hans': 'Simplified Chinese',
    'ja': 'Japanese',
    'ko': 'Korean',
    'fr': 'French',
    'de': 'German',
    'es': 'Spanish',
    'it': 'Italian',
    'pt-BR': 'Portuguese',
    'hi': 'Hindi',
    'ar': 'Arabic',
    'nl': 'Dutch',
    'pl': 'Polish',
    'vi': 'Vietnamese',
    'id': 'Indonesian',
    'ru': 'Russian',
    'th': 'Thai',
    'tr': 'Turkish',
    'uk': 'Ukrainian',
}
os.environ['HF_HUB_DISABLE_TELEMETRY'] = '1'
os.environ['HF_HUB_DISABLE_IMPLICIT_TOKEN'] = '1'


def install():
    from huggingface_hub import snapshot_download
    for name, (repo, revision) in MODELS.items():
        snapshot_download(repo, revision=revision, token=False, local_dir=ROOT / name,
                          allow_patterns=['*.json', '*.safetensors', '*.jinja', 'LICENSE*', 'NOTICE'])
    load_models('zh-Hant')
    (ROOT / 'ready').touch()


def load_models(target):
    os.environ['HF_HUB_OFFLINE'] = '1'
    from mlx_audio.stt import load
    speech = load(str(ROOT / 'speech'))
    if not target:
        return speech, None
    import mlx_lm
    from opencc import OpenCC
    model, tokenizer = mlx_lm.load(str(ROOT / 'translation'))
    convert = OpenCC('s2twp') if target == 'zh-Hant' else None
    language = TARGET_LANGUAGES.get(target)
    if language is None:
        raise ValueError(f'Unsupported translation target: {target}')

    def translate(text):
        request = (f'Translate the following text into {language}. Note that you should only output '
                   f'the translated result without any additional explanation:\n\n{text}')
        prompt = tokenizer.apply_chat_template([{'role': 'user', 'content': request}],
                                                add_generation_prompt=True, tokenize=False)
        result = mlx_lm.generate(model, tokenizer, prompt=prompt, max_tokens=128, verbose=False).strip()
        return convert.convert(result) if convert else result

    return speech, translate


def stream(source_locale, target, show_original):
    import numpy as np
    from opencc import OpenCC
    speech, translate = load_models(target)
    source = source_locale.split('-')[0].lower()
    convert = OpenCC('s2twp') if source_locale == 'zh-TW' else None

    def emit(original, translated=''):
        print(json.dumps([original, translated]), flush=True)

    emit('正在聆聽…')
    # Accumulate 100 ms frames into phrases, revising the current phrase as it grows.
    frames = []
    quiet = 0
    previous = ''
    while True:
        packet = sys.stdin.buffer.read(1600 * 4)
        samples = np.frombuffer(packet, dtype='<f4')
        if samples.size and np.max(np.abs(samples)) > 0.003:
            quiet = 0
        elif not frames:
            if not packet:
                break
            continue
        else:
            quiet += 1
        frames.append(samples)
        final = quiet >= 5 or len(frames) >= 80 or not packet
        # Keep the full context for final decoding. Space out speculative passes
        # after 2 seconds so we never splice words at an arbitrary audio cut.
        interval = 10 if len(frames) <= 20 else 20
        if not final and len(frames) % interval:
            continue
        if len(frames) > quiet + 1:
            text = speech.generate(np.concatenate(frames), language=source,
                                   transcript_mode='clean', word_timestamps=False).text.strip()
            if convert:
                text = convert.convert(text)
            if text and text != previous:
                previous = text
                if show_original:
                    emit(text)
                if translate:
                    emit(text, translate(text))
        if final:
            frames.clear()
            previous = ''
            quiet = 0
        if not packet:
            break


if __name__ == '__main__':
    if sys.argv[1] == 'install':
        install()
    else:
        stream(sys.argv[1], sys.argv[2], sys.argv[3] == 'both')
