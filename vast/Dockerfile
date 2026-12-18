# GEM-X Laufzeit-Image fuer vast.ai (Linux x86-64, NVIDIA-GPU).
# Build-Kontext ist die Repo-Wurzel:  docker build -f vast/Dockerfile .
# Gewichte und SOMA-Assets sind NICHT im Image. Sie werden auf der Instanz
# mit /opt/gemx/fetch_weights.sh geladen (eigene Lizenzen, teils Zugang noetig).

ARG BASE_IMAGE=python:3.12-slim
FROM ${BASE_IMAGE}

# PyTorch mit CUDA-Laufzeit aus dem offiziellen Wheel-Index. cu128 laeuft mit
# den NVIDIA-Treibern, die auf vast.ai ueblich sind (Filter cuda_max_good>=12.8).
ARG TORCH_VERSION=2.10.0
ARG TORCH_INDEX=https://download.pytorch.org/whl/cu128
# render = Open3D 0.19 fuer Kontrollvideos (nur Python <= 3.12).
ARG GEM_EXTRAS=video,hand,render
ARG DEBIAN_FRONTEND=noninteractive

# Wie im Original-Dockerfile: PyTorch-Praezision nicht durch TF32 ueberschreiben.
ENV TORCH_ALLOW_TF32_CUBLAS_OVERRIDE=0 \
    PIP_NO_CACHE_DIR=1 \
    PYTHONUNBUFFERED=1 \
    HF_HUB_DISABLE_TELEMETRY=1

RUN apt-get update && apt-get install -y --no-install-recommends \
        libglib2.0-0 libgomp1 ffmpeg \
        libegl1 libegl-mesa0 libgl1 libgl1-mesa-dri \
        ca-certificates curl unzip rsync procps \
        openssh-server openssh-client tmux \
    && rm -rf /var/lib/apt/lists/*

# vast.ai haengt im SSH-Modus jede Sitzung an tmux. Abschalten, damit
# Skript-Kommandos (ssh host befehl) direkt laufen. tmux bleibt fuer Handarbeit.
RUN touch /root/.no_auto_tmux

RUN python -m pip install --upgrade pip \
    && python -m pip install "torch==${TORCH_VERSION}" --index-url "${TORCH_INDEX}"

WORKDIR /opt/gem
COPY pyproject.toml setup.py setup.cfg README.md LICENSE ATTRIBUTIONS.md ./
COPY LICENSES ./LICENSES
COPY gem ./gem
COPY docs/configs ./docs/configs

# Normales pip behaelt das oben installierte CUDA-PyTorch.
RUN set -eu; \
    package="."; \
    if [ -n "${GEM_EXTRAS}" ]; then package=".[${GEM_EXTRAS}]"; fi; \
    python -m pip install "${package}" "huggingface_hub[cli]"; \
    python -c "import torch, gem; print('torch', torch.__version__, 'cuda build', torch.version.cuda)"

COPY vast/remote/ /opt/gemx/
RUN chmod +x /opt/gemx/*.sh

WORKDIR /workspace
CMD ["gem-infer", "--help"]
