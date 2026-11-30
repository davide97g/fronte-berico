# Fronte Berico dedicated server: stock Godot Linux binary (run --headless) + the exported pack.
#   deploy/deploy.sh exports build/server/fronte-berico.pck and builds this on the homelab.
FROM debian:bookworm-slim

ARG GODOT_VERSION=4.7.2

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl unzip libfontconfig1 \
 && curl -fsSL -o /tmp/godot.zip \
    "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-stable/Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip" \
 && unzip /tmp/godot.zip -d /tmp/godot \
 && mv /tmp/godot/Godot_v${GODOT_VERSION}-stable_linux.x86_64 /usr/local/bin/godot \
 && chmod +x /usr/local/bin/godot \
 && rm -rf /tmp/godot /tmp/godot.zip \
 && apt-get purge -y curl unzip && apt-get autoremove -y && rm -rf /var/lib/apt/lists/* \
 && useradd --create-home --uid 10001 game

COPY fronte-berico.pck /srv/fronte-berico.pck

USER game
WORKDIR /home/game
ENV PORT=8090 TIME=giorno SKILL=0.55 SEED=7
EXPOSE 8090
CMD ["sh", "-c", "exec godot --headless --audio-driver Dummy --main-pack /srv/fronte-berico.pck -- --server --port ${PORT} --time ${TIME} --skill ${SKILL} --seed ${SEED}"]
