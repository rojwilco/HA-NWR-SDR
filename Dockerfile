# HA-NWR-SDR radio publisher: rtl_fm -> multimon-ng SAME decoder -> MQTT, plus MP3 stream.
FROM debian:trixie-slim

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        rtl-sdr multimon-ng ffmpeg python3 python3-venv ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY pi/requirements.txt /tmp/requirements.txt
RUN python3 -m venv /opt/venv \
    && /opt/venv/bin/pip install --no-cache-dir --disable-pip-version-check -r /tmp/requirements.txt \
    && rm /tmp/requirements.txt

# Unprivileged runtime account. /config holds config.env and settings that
# must survive image updates, so mount a volume there.
RUN groupadd --system --gid 1000 nwr \
    && useradd --system --uid 1000 --gid nwr --groups plugdev --home-dir /config --shell /usr/sbin/nologin nwr \
    && install -d -o nwr -g nwr -m 0750 /config

COPY --chmod=0755 pi/nwr_parser.py /app/nwr_parser.py

ARG NWR_BUILD_VERSION=dev
ARG NWR_BUILD_SHA=
ARG NWR_BUILD_DATE=
ENV NWR_BUILD_VERSION=${NWR_BUILD_VERSION} \
    NWR_BUILD_SHA=${NWR_BUILD_SHA} \
    NWR_BUILD_DATE=${NWR_BUILD_DATE} \
    NWR_CONFIG=/config/config.env \
    NWR_HEARTBEAT_FILE=/tmp/nwr-heartbeat \
    AUDIO_STREAM_PORT=8765 \
    PYTHONUNBUFFERED=1

LABEL org.opencontainers.image.title="HA-NWR-SDR" \
      org.opencontainers.image.description="NOAA Weather Radio SAME decoder, MQTT publisher and MP3 stream for Home Assistant" \
      org.opencontainers.image.licenses="MIT"

VOLUME ["/config"]
EXPOSE 8765
USER nwr
WORKDIR /config

# The parser touches the heartbeat file every few seconds while the radio
# pipeline is running; a stale or missing file means the pipeline is down.
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD ["/opt/venv/bin/python3", "-c", "import os,sys,time; p=os.environ.get('NWR_HEARTBEAT_FILE','/tmp/nwr-heartbeat'); sys.exit(0 if os.path.exists(p) and time.time()-os.path.getmtime(p) < 30 else 1)"]

CMD ["/opt/venv/bin/python3", "/app/nwr_parser.py"]
