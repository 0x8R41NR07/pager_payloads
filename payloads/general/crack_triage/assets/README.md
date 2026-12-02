# Crack Triage splash

Drop a file called **`splash.png`** in this folder and it becomes the start
screen (shown while Crack Triage opens).

Spec (same as Lure Lab's splash):

- **480 x 222** pixels, landscape.
- PNG, any mode (RGB/RGBA); it's flattened to RGB565 at build time.
- Dark background reads best on the panel; the splash fades in over ~1.3 s and
  any button skips it.

At build (`tools/install.sh general/crack_triage`), `tools/build-native.sh`
converts every `assets/*.png` here into `bin/<name>.raw`. `payload.sh` looks
for `bin/splash.raw`, so the file must be named `splash.png`.
