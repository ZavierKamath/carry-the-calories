# Photos while dictating

The concept videos. The real thing is in `iphone/Sources/Carry/{Camera,Viewfinder,Photos}.swift` and `backend/src/photo.rs`.

- `stage.html` draws the iPhone screens at a given time from `scenes.json`.
- `scenes.py` voices the scripts and records real model replies and their delays. Billed.
- `render.mjs` captures frames with Chromium, `mix.py` adds the audio.

The stage directory also needs the three fonts and Gram art from `iphone/`, plus the photos. Plates: Liat Portal for Foodie Disorder, Wikimedia Commons, CC BY-SA 4.0. Label: Open Food Facts, CC BY-SA.
