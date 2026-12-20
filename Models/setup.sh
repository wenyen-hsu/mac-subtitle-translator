#!/bin/bash
set -euo pipefail
export HF_HUB_DISABLE_XET=1 HF_HUB_DOWNLOAD_TIMEOUT=120
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:$HOME/.local/bin:/usr/local/bin:$PATH"
envdir="$HOME/Library/Application Support/LiveCaptions/mlx-v1"
if [[ ! -x "$envdir/bin/python" ]]; then
    uv venv --python 3.12 "$envdir"
fi
uv pip install --python "$envdir/bin/python" 'mlx-audio @ https://github.com/Blaizzy/mlx-audio/archive/41fef3e98702bf59c75f2994a6227afdffefa62d.zip' mlx-lm==0.32.2 opencc-python-reimplemented==0.1.7
exec "$envdir/bin/python" -I worker.py install
