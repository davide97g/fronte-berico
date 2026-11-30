# Fronte Berico

FPS militare moderno, originale, ambientato nel centro storico di Vicenza (dati reali OpenStreetMap):
Team Deathmatch 6 contro 6, LEONI contro CORVI, tra Piazza dei Signori, la Basilica Palladiana, la Torre
Bissara, il Capitaniato, le contrà e il Duomo. Per ora single player contro bot; il multiplayer viene dopo.

Godot 4.7, renderer Forward+ (SSAO, SSIL, ombre a 4 cascate, glow, AgX), fisica Jolt.

## Giocare

    make run           # menu: arma principale, orario (giorno/tramonto/notte), livello nemici
    godot --path . -- --play --primary falco --time notte --skill 0.85

WASD muovi · Shift scatto · C/Ctrl accovacciati (in scatto: scivolata) · Spazio salta · tasto dx mira ·
sx spara · R ricarica · 1/2 o rotella cambia arma · G granata · Tab punteggi · Esc pausa.

Armi: ARIETE AR-9 (fucile d'assalto), LINCE SMG-5 (mitraglietta), FALCO .338 (cecchino, ottica),
VIPERA P-17 (pistola), 2 granate. Serie di uccisioni: 3 = drone (nemici sulla minimappa 30 s),
5 = mortai sui nemici, 8 = bombardamento. Primi a 50 uccisioni o 10 minuti.

## Multigiocatore

Server dedicato sull'homelab: `wss://fronte.davideghiotto.it/ws` (menu → MULTIGIOCATORE → ENTRA).
12 posti: chi entra prende il posto di un bot nella squadra con meno umani, chi esce torna bot.
Il tuo movimento parte dal client (risposta immediata); salute, uccisioni, respawn, punteggi,
granate e serie li decide il server. Trasporto WebSocket (il tunnel Cloudflare porta solo HTTP).

    godot --path . -- --server --port 8090              # server locale (headless)
    godot --path . -- --connect ws://127.0.0.1:8090 --name Davide
    deploy/deploy.sh                                     # pack server -> homelab ~/fronte-berico (docker compose, 127.0.0.1:8805)

Test di rete headless: `--autopilot` (il giocatore mira e spara da solo), sul server `--hunt`
(i bot cercano gli umani). Tunnel: regola in `homelab/cloudflare/tunnels.json`.

## Struttura

- `scripts/fps/` — il gioco: `main.gd` (menu, caricamento, pausa, screenshot), `match.gd` (squadre,
  spari hitscan, granate, respawn, serie), `fps_player.gd` (movimento, armi, viewmodel su SubViewport
  layer 11), `soldier.gd` (IA: visione, reazione, raffiche, strafe, percorso), `nav.gd` (grafo A*
  sulle strade OSM + scorciatoie nelle piazze), `weapons.gd` (statistiche; modelli Blender in `assets/guns/` da `tools/blender/guns/build_guns.py`, `make guns`), `rifle_rig.gd` (postura col fucile: busto, IK braccia sulle impugnature, per soldati e corpo in prima persona),
  `fx.gd` (vampate, traccianti, fori, esplosioni), `facade_detail.gd` (cornicioni, marcapiani, cornici e davanzali, persiane, balconi, tende dei negozi, pluviali: stesso layout delle finestre dipinte dallo shader), `cover.gd` (ripari: sacchi di sabbia, new jersey, auto bruciate e in sosta, dehors, fioriere, bancarelle, casse, cassonetti; le piazze si trovano misurando lo spazio aperto), `hud.gd`, `sfx.gd` (audio sintetizzato, autoload), `net.gd` (rete: handshake, stato 20/30 Hz, colpi, uccisioni, respawn).
- `scripts/geo/` — builder OSM di ciamioncino (via Vicenza Underground / ULA); `scripts/world/`
  — streaming tile, monumenti procedurali (`landmarks.gd`), persone Quaternius (`person.gd`).
- `data/map/` — 16 tile da 400 m attorno a Piazza dei Signori; `data/dem/` rilievo.

## Test (headless, nessuna finestra)

    make bots          # 6v6 bot, 3 minuti: punteggio, colpi/centri, K/D per soldato

`make shots` apre una finestra fuori schermo per pochi secondi e salva screenshot in `build/shots/`.

## Crediti

Mappa © OpenStreetMap contributors (ODbL). Personaggi e animazioni: Quaternius (CC0).
Armi, effetti e suoni generati dal codice.
