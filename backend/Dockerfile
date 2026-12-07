FROM node:22-bookworm

# Copy official Deno binary (yt-dlp's primary JS runtime for YouTube EJS challenges)
COPY --from=denoland/deno:bin /deno /usr/local/bin/deno

# Install ffmpeg and python3 venv support
RUN apt-get update && \
    apt-get install -y --no-install-recommends ffmpeg python3-venv python3-pip && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY package*.json ./
RUN npm install

# Install the latest yt-dlp (with default extras like yt-dlp-ejs) in an isolated venv.
# Bump YTDLP_CACHE_BUST or use "Clear build cache & deploy" on Render to force a fresh yt-dlp upgrade.
ARG YTDLP_CACHE_BUST=2026-12-07
RUN python3 -m venv /opt/venv && \
    /opt/venv/bin/pip install --no-cache-dir --upgrade pip "yt-dlp[default]"

ENV PATH="/opt/venv/bin:$PATH"

COPY . .

EXPOSE 5000

CMD ["npm", "start"]
