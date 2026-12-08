FROM node:22-bookworm

# Copy official Deno binary (yt-dlp's primary JS runtime for YouTube EJS challenges)
COPY --from=denoland/deno:bin /deno /usr/local/bin/deno

# Install ffmpeg, git, python3 venv support, and Cairo/Pango libs for bgutil PO Token server
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        ffmpeg \
        git \
        pkg-config \
        python3-venv \
        python3-pip \
        libcairo2-dev \
        libpango1.0-dev \
        libjpeg-dev \
        libgif-dev \
        librsvg2-dev && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY package*.json ./
RUN npm install

# Install the latest yt-dlp (with default extras like yt-dlp-ejs) and bgutil PO Token provider
# so YouTube unlocks full HD (480p/720p/1080p/4K) and audio formats on datacenter IPs.
ARG YTDLP_CACHE_BUST=2026-12-08-v3
RUN git clone --depth 1 https://github.com/Brainicism/bgutil-ytdlp-pot-provider.git /opt/bgutil && \
    cd /opt/bgutil/server && npm ci && npx tsc && \
    python3 -m venv /opt/venv && \
    /opt/venv/bin/pip install --no-cache-dir --upgrade pip "yt-dlp[default,curl-cffi]" bgutil-ytdlp-pot-provider

ENV PATH="/opt/venv/bin:$PATH"

COPY . .

EXPOSE 5000

CMD ["npm", "start"]
