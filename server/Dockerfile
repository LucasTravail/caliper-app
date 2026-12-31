# Ubuntu 24.04: Bambu Studio for Linux needs glibc 2.39
FROM ubuntu:24.04
ARG BAMBU_URL=https://github.com/bambulab/BambuStudio/releases/download/v02.09.02.65/BambuStudio_ubuntu24.04-v02.09.02.65-20261208142859.AppImage
ENV DEBIAN_FRONTEND=noninteractive PYTHONUNBUFFERED=1 \
    BAMBU_CLI=/opt/bambu/AppRun BAMBU_PROFILES=/opt/bambu/resources/profiles/BBL BAMBU_VERSION=2.9.2.65 \
    PATH=/opt/venv/bin:$PATH
RUN apt-get update && apt-get install -y --no-install-recommends \
        python3 python3-venv ca-certificates curl \
        libgl1 libglu1-mesa libegl1 libosmesa6 libxrender1 libxext6 libsm6 \
        libgtk-3-0t64 libwebkit2gtk-4.1-0 libgstreamer1.0-0 libgstreamer-plugins-base1.0-0 \
        libsecret-1-0 libsoup-3.0-0 libnotify4 xvfb xauth \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -m -u 1001 cad
# Bambu Studio, unpacked (no FUSE in a container)
RUN cd /opt && curl -fsSL -o bambu.AppImage "$BAMBU_URL" && chmod +x bambu.AppImage \
    && ./bambu.AppImage --appimage-extract > /dev/null && mv squashfs-root bambu && rm bambu.AppImage \
    && chmod -R a+rX /opt/bambu
RUN python3 -m venv /opt/venv
WORKDIR /srv
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY *.py ./
COPY static ./static
COPY ai_versions ./ai_versions
RUN mkdir -p /srv/projects && chown cad /srv/projects
USER cad
ENV HOME=/home/cad
EXPOSE 8000
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1"]
