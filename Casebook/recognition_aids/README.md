# Recognition aids

Casebook uses these seven text files to recognize objects and boundaries in a puzzle image you supply. They contain numerical data for computer vision and example-based machine learning. The scanner measures a small patch of your image and compares it with patterns calculated from calibration samples and reviewed corrections. It combines those scores with the grid geometry and the puzzle rules.

Xcode compiles [RoomDivider](../RoomDivider.mlpackage/) and [CellOccupancy](../CellOccupancy.mlpackage/) for local boundary and placement checks. Their weights were trained offline. The [recognition notes](../../docs/Recognition.md#scanner-p11) describe the checks that restrict its changes.

For example, two squares may have similar average brightness. Their edges and the distribution of light and dark areas can help distinguish a chair from a table. A weak or ambiguous match can still need a manual correction.

| File | What the scanner uses |
| --- | --- |
| DirectionProfiles.txt | Contrast profiles for the front or head of a multi-square object. Each row has a class and a 20×10 grid of quantized values. |
| ObjectAndEdgePatterns.txt | 385 examples of objects, doors and windows. Each has two 8×8 masks plus brightness and contrast measurements. |
| SupplementalObjectPatterns.txt | 488 examples covering other drawing styles and parts of larger objects. |
| BrightnessProfiles.txt | 192 profiles. Each records four brightness statistics and nine averages across a 3×3 grid. |
| CellProfiles.txt | 142 single-cell profiles, seven small-room profiles, five shaded-cell profiles, 15 legend-assisted profiles (including two-cell spans) and 17 profiles for maps with heraldic cards. |
| InteriorPatterns.txt | Five averaged brightness and contrast profiles for finding missed objects. |
| CorrectionPatterns.txt | Fourteen profiles learned from reviewed corrections. Some describe patches spanning several cells. |

The masks retain coarse shapes and can be displayed as small binary images. The files contain no full page photos, puzzle layouts, clues or answer keys. They ship with the app and stay fixed during play. Editing a map changes your saved case without retraining the bundled data.

For contributors, see `Casebook/Features.swift` for the matching code and `docs/Recognition.md` for the file formats. Xcode copies this directory into the app. Keep calibration photos, annotations, saves and experimental files outside it.

## License

The Casebook recognition data is distributed under the Apache License, Version 2.0 (`Apache-2.0`). The license covers the project's contributions. It grants no rights to third-party books, puzzle pages or artwork. See `LICENSE` at the project root or in the app resources.
