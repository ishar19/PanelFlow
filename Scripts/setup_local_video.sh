#!/usr/bin/env bash
set -euo pipefail

APP_SUPPORT="${HOME}/Library/Application Support/PanelFlow"
VENV_DIR="${APP_SUPPORT}/mlx-video-venv"

# Pick the best available Python >= 3.11 (preferring 3.12/3.13, falling back to 3.14/3.11)
PYTHON_BIN=""
for candidate in \
    /opt/homebrew/bin/python3.12 \
    /opt/homebrew/bin/python3.13 \
    /usr/local/bin/python3.12 \
    /usr/local/bin/python3.13 \
    /opt/homebrew/bin/python3.11 \
    /opt/homebrew/bin/python3.14 \
    "$(command -v python3.12 2>/dev/null || true)" \
    "$(command -v python3.13 2>/dev/null || true)" \
    "$(command -v python3.11 2>/dev/null || true)" \
    "$(command -v python3 2>/dev/null || true)"; do
    if [[ -n "${candidate}" && -x "${candidate}" ]]; then
        if "${candidate}" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' 2>/dev/null; then
            PYTHON_BIN="${candidate}"
            break
        fi
    fi
done

if [[ -z "${PYTHON_BIN}" ]]; then
    echo "Python 3.11+ is required for Apple MLX video generation. Install via: brew install python@3.12" >&2
    exit 1
fi

echo "==> Setting up isolated PanelFlow Local AI (MLX) runtime..."
echo "    Python: ${PYTHON_BIN} ($("${PYTHON_BIN}" --version))"
echo "    Venv:   ${VENV_DIR}"

mkdir -p "${APP_SUPPORT}"
if [[ ! -x "${VENV_DIR}/bin/python" ]]; then
    "${PYTHON_BIN}" -m venv "${VENV_DIR}"
fi

"${VENV_DIR}/bin/python" -m pip install --upgrade pip wheel setuptools
"${VENV_DIR}/bin/python" -m pip install --upgrade \
    "mlx>=0.22.0" \
    "huggingface_hub[hf_xet]" \
    "sentencepiece" \
    "protobuf" \
    "git+https://github.com/Blaizzy/mlx-video.git"

"${VENV_DIR}/bin/python" -c "import mlx.core as mx; import mlx_video; print('MLX ready:', mx.__version__, 'device:', mx.default_device())"
echo "==> Done! PanelFlow Free Local AI (MLX) runtime is installed at ${VENV_DIR}"
