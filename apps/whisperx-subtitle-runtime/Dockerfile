FROM python:3.12-slim-bookworm

ARG PIP_INDEX_URL=https://pypi.org/simple

ENV PYTHONUNBUFFERED=1 \
    WHISPERX_SUBTITLE_CONFIG=/config/runtime.json \
    WHISPERX_MODEL_DIR=/models \
    WHISPERX_WORKSPACE=/workspace \
    WHISPERX_STATE_DIR=/state \
    WHISPERX_FFMPEG_BIN=/usr/lib/jellyfin-ffmpeg/ffmpeg

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /app /config /models /state /workspace

COPY python-requirements.lock /tmp/python-requirements.lock
RUN python -m pip install --no-cache-dir --upgrade pip \
 && python -m pip install --no-cache-dir --index-url "${PIP_INDEX_URL}" -r /tmp/python-requirements.lock

COPY runtime /app/runtime
COPY config/runtime.example.json /config/runtime.json

WORKDIR /app
EXPOSE 8080
CMD ["python", "-m", "runtime.server"]
