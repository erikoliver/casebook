# Casebook map art

Open [the gallery](index.html) to review artwork by its in-game name. The gallery also previews native role symbols and the colors from [Icons/palette.json](Icons/palette.json).

## Replace artwork

1. Find the PNG in [Icons](Icons) and replace it with a transparent PNG at the same path. Keep its aspect ratio and padding. Each basename must be unique, even across categories.
2. Run `make app` and reopen `bin/Casebook.app`. Xcode copies the Icons folder into the app on both platforms. The gallery links directly to those same source files. Refresh the browser to see replacements.
3. For new icons use the exact feature key in [Model.swift](../Casebook/Model.swift), such as `punchingBag.png`. Update [catalog.js](catalog.js) after adding files or changing colors. Keep PNGs one level below Icons. Only place shippable artwork in Icons.


## Conventions

- Standard icons are square. Each mammoth or windmill occupies a 2 × 2 block as one drawing. Only a complete block in the same room is joined.
- A suffix like `-2` on a bed or yacht means two adjacent squares. The app rotates or mirrors the horizontal drawing. Leave the bed pillow on the left. A bus is three squares wide. Use boat.png for one square. Longer boats join a stern, zero or more middle tiles and a bow. Dragon boats use matching dragon tiles. Tracks rotate straight and curved tiles to join neighboring squares.
- A waterwheel occupies two squares. The jet spans three squares with its nose on the right. Its artwork is 3 × 1.5 squares to let the wingtips overlap neighboring scenery. Only the nose can be occupied.
- Parade floats alternate between `float-bird.png` and `float-turtle.png` in reading order. Each spans 4 × 2 squares with the four playable seats on the left.
- Cars have paired `-paint` (alpha mask) and `-trim` (fixed details) files. Use `car` for one square and `car-2` for two. Draw both facing right. The app mirrors or rotates them using the map direction. The puzzle can override the default paint.
- Lava, sand, path and open water use seamless square textures that fill each marked cell. Keep opposite edges aligned. Puddles use `water.png` and open water uses `waves.png`.
- The app repeats a faint stipple across joined tables. Carpets use two solid colors composited together at 64% opacity. An optional Surfaces/carpet.png can add a repeating finish. The palette sets table top, rim and legs, carpet center and outer band. The gallery derives the single square and corner from the same grid geometry as the app.
- The app still draws variable geometry, task badges, and system symbols directly. A matching PNG overrides the standard symbol for a map object.

The board uses warm paper and charcoal walls. Artwork renders at 88% saturation with a 10% Honey wash inside its silhouette. Case-specific vehicle paint, player marks, labels and grid lines retain their own colors. The gallery shows the source images before the wash.
