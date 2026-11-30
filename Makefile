GODOT ?= godot

.PHONY: run editor import map bots shots guns rig

run:
	$(GODOT) --path .

editor:
	$(GODOT) --path . --editor

import:
	$(GODOT) --headless --path . --import

# Re-bake the OSM tiles + landmarks (data/raw/centro-osm.json.gz, tools/map/centro.overpassql).
map:
	$(GODOT) --headless --path . -s tools/map/bake_map.gd
	python3 -I tools/map/reframe_landmarks.py ../vicenza-underground/data/map/landmarks.json

# Headless, silent: 6v6 bots for 3 minutes, prints score, shots/hits, K/D.
bots:
	$(GODOT) --headless --audio-driver Dummy --path . -- --bots-only --quit-after 180

# Off-screen window: 2 screenshots over a bot's shoulder -> build/shots/
shots:
	mkdir -p build/shots
	$(GODOT) --path . --audio-driver Dummy --position -5000,-5000 --resolution 1600x900 -- --bots-only --follow 2 --shot build/shots/bot.png --shot-tour "0,0,0;0,0,0" --shot-after 6

# Weapon models (Blender, headless) -> assets/guns/*.glb, then reimport
guns:
	blender -b --python tools/blender/guns/build_guns.py -- assets/guns
	$(GODOT) --headless --path . --import

# Off-screen window: the rifle rig in 7 poses -> build/shots/rig.png
rig:
	mkdir -p build/shots
	$(GODOT) --path . --audio-driver Dummy --position -5000,-5000 --resolution 1600x900 -- --rig-test build/shots/rig.png
