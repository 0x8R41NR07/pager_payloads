# assets

Drop `splash.png` here (480×222, the Pager panel size) for a splash screen shown
while the dossier builds. `tools/build-native.sh` converts it to `bin/splash.raw`
(RGB565); `payload.sh` shows it via the shared `pks_splash`.

Bench palette for a matching splash (AP Dossier is the **iris** desk — distinct
from Crack Triage's cyan and Grader's amber):

- background  `#07080c` (near-black, faint blue)
- accent/iris `#aab0ff`
- mid text    `#9696be`
- dim/labels  `#60627f`

Grade colours (shared traffic light, if you want them on the splash):
`TOUGH #68e094 · SOLID #60d8c8 · FAIR #e6da60 · WEAK #ffb547 · FLIMSY #ff843c · OPEN #ff6060`
