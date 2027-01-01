# How Casebook reads a page

[Run a scan from Terminal](Tools.md#importpuzzle) · [Build a testing library](Tools.md#buildreview) · [Pattern formats](#symbol-reference-files)

## Water on scanned maps

Blue scenery alone leaves a square as floor. The scanner accepts a water feature when the clues mention puddles or specify water at square level, such as a person beside water or an occupancy rule. Mud puddles remain mud. Once room boundaries are available, a named body of water such as a sea or lake supplies the region without duplicating the feature on each square. The scanner keeps manual edits.

## Scanner p14

P14 uses the P13 model weights. When a fresh import rebuilds rooms after the initial scan, it runs the divider and window checks again on eligible boards so that the new room outlines retain those corrections.

On worksheets with door clues, the scanner looks for both solid and outlined doors. A solid door widens through the middle of the edge and tapers near an end. An outlined door has two parallel strokes around a light center, with short strokes closing the ends. The length check helps reject boxes that fill a whole cell.

For exterior windows, the scanner compares the middle of the edge with the wall at its ends. A projecting rim is evidence only when the frame also encloses two bright panes with a dark divider. This extra check skips cells with area labels.

After the first occupancy pass, the object model can reconsider an unmarked table, TV or generic obstacle under default placement rules. A strong carpet reading can restore the carpet. An occupancy margin of −2.5 or lower can reopen the square if the object model lacks convincing evidence for a solid object. This matters where a carpet border resembles a tabletop.

## Scanner p13

The two most important checks are **can a person stand here?** and **which squares share a room?** A tree read as a plant counts as an object error. It counts as a placement error only if the puzzle's rules treat those objects differently.

### Grid shape and rooms

On a stepped map, the scanner follows blank paper inward from gaps in the illustrated perimeter. It checks for a dark boundary where that paper meets the rooms. A continuous dark rectangular frame can reject a false cut in the worksheet. Where the worksheet has heavy outlines, the scanner checks for missing interior rulings and uses parallel lines to restore squares cut off by mistake. Train maps also check for paired black corners at a narrow engine nose.

The divider model scores each ordinary shared edge. The first pass over the artwork contributes one additional logit in favor of its reading. The scanner processes the strongest evidence first, joining rooms through open edges and recording which rooms must stay separate. This lets several faint wall segments support each other. Existing doors, windows and finish lines stay fixed. A second pass looks along existing walls for two bright panes separated and framed by three dark strokes.

### Placement and object recognition

The occupancy model combines illustration color with worksheet shading. Its margin is the blocked logit minus the open logit. A margin of at least 3 can block floor. The scanner keeps a bright square open if the worksheet has a usable shading pattern, the square reads as open and its center is less than six grayscale levels darker than the column's paper estimate. A margin of −4.6 or lower can reopen a generic obstacle. A table or TV inferred from artwork requires a margin of −7 or lower to reopen. Explicit placement rules, markers, carpets, outside squares and manual edits restrict these changes.

The object model has 51 outputs, including floor and an unknown class. On unmarked floor and generic obstacles, an object with the same placement rule needs a score of at least 0.80. Changing playability requires a finite occupancy result and no strong disagreement from that model. A table needs 0.90, other solid objects need 0.99 and only a chair at 0.99 can reopen a generic obstacle in this pass. Scores are model outputs, not calibrated probabilities. The import still works if a model is unavailable.

## Scanner p12

### Direction on multi-square objects

The scanner compares a contrast profile across neighboring squares with the profile in reverse. It checks the intervening boundaries, road labels and available space before assigning a direction. A weak or conflicting match can leave the direction unknown. The optional `orientation` field on each constituent square points north, east, south or west toward the front, bow or pillow. Older files can omit it. The drawing and clue checker use the same grouping so vehicles in touching lanes can have different axes. The checker asks for review when it cannot identify the relevant seat.

In **Edit Map → Objects**, select a vehicle or bed and choose **Direction**. Tap the front or pillow square to place the whole object on open squares. **Flip** reverses an existing object. Choose **Paint one square** to return to the ordinary brush. **Squares** also provides direction and flip tools. **Clear direction** removes the assignment. Prefilled jet noses and float fronts also determine which squares are blocked. Their footprint must be edited to move those seats.

The initial direction regression set covered 74 objects on 13 boards. The raw scanner assigned 65 correctly and left nine unknown. A wider check of 98 more objects found 86 correct, three reversed and nine unknown. These figures include calibration examples. A fresh comparison across 255 cases with matching geometry corrected 30 primary features without introducing another primary-feature mismatch. Direction errors are counted separately.

### Object recognition

[CellObject.mlpackage](../Casebook/CellObject.mlpackage/) identifies 23 common objects and surfaces, including chairs, beds, carpets and trees. The model reads a 32×32 RGB crop of the illustration and a grayscale channel normalized for local contrast. The other two classes represent empty floor and the remaining features. Predictions in either of those classes leave the scan unchanged.

The object pass runs after occupancy. It accepts scores of 0.95 or higher only on unmarked floor and unidentified obstacles. The predicted object must preserve the placement rule for that square. For example, a chair may replace playable floor and a table may replace an unidentified obstacle. On ship maps, a hull can resemble the end of a bed. A proposed bed must have an adjacent half in the same area, either previously identified or proposed in the same pass. The scanner preserves named objects, carpets, markers, outside cells, marked boards and manual edits. If the object model is missing or fails, the scanner keeps the earlier result.

A rectangular scene can use a printed count of empty columns when the roster, physical aspect and worksheet or illustrated rulings agree. A square worksheet with pencil marks at triple the roster frequency can use the roster count when a victim is present. A stepped scene with no usable worksheet needs a unique outline, both illustrated axes matching the roster and at least two printed room names.

## Scanner p11

If the binding hides the first worksheet column, the scanner looks for regular vertical strokes beyond the detected left edge. Both halves of the worksheet must support the expanded frame, and both axes must agree with the roster. Tall grids can also use a printed row count when the empty rows and column count agree with the number of people.

[CellOccupancy.mlpackage](../Casebook/CellOccupancy.mlpackage/) checks whether an unmarked square can hold a person. It uses the illustration and, when available, worksheet shading relative to the paper in each column. It can switch between empty floor and an unidentified obstacle at a model score of at least 0.9999. The scanner also rejects a new obstacle when the worksheet is less than six grayscale levels darker than the column’s paper estimate. Named objects, corner markers, carpets, outside squares and player corrections are preserved. The model runs locally during import. It cannot identify the kind of object.

When a shadow crosses the worksheet diagonally, the brightest paper in each column can look uniform even though one corner is much darker. On larger grids the scanner estimates nearby paper brightness from the upper quartile of each 3×3 neighborhood. It switches to local contrast only when the paper shows a gradual range of shades and the printed obstacles form a distinct darker group.

If the outline of a square worksheet includes a paper shadow, the scanner can search inside that frame for printed rulings. It estimates each axis in two strips, then checks continuous strokes on both axes before changing the corners. This retry preserves the selected row and column counts. A separate card-page retry can recover missing people when worksheet measurements indicate a larger roster. It requires a complete set of distinct keys and one victim.

[RoomDivider.mlpackage](../Casebook/RoomDivider.mlpackage/) contains a binary classifier trained offline on reviewed ordinary dividers. Xcode compiles it into the app. Standalone Mac scanner tools compile it when first used. The scanner samples 32×32 strips across shared edges, using grayscale and local contrast from the illustration and worksheet. If inference fails, it keeps the original boundaries.

A proposed change needs a score of at least 0.99 and must change whether adjacent squares share a room when all proposals are considered together. This permits a multi-segment wall while ignoring isolated strokes. The scanner preserves known doors, windows, finish lines and outside edges. The model cannot name objects, close a playable square or change a clue. Player corrections never retrain it.

## Straightening photographed pages

A curved page can push part of the first row outside the four detected corners. For boards with 4–26 rows and 4–26 columns, `BoardAlignment` in [MapImage.swift](../Casebook/MapImage.swift) searches 12.5% beyond each edge. It traces the border and interior lines, pooling measurements from neighboring cells to reduce interference from objects. If the fit improves too little, the overlay keeps the four-corner perspective correction.

Play, the editor and its wider photo inset share that mapping. The saved corners always refer to the original photo.

The full-page viewer estimates rotation from board edges or text lines. It blends local corrections for boards and reference grids into the surrounding page. Choose **Original** to compare the two. If neither rotation nor a local correction has enough evidence, the viewer shows the original alone.

## Region boundaries

**With a reference grid**, the scanner samples seven cross sections of each divider and estimates two ink levels for the page. Thin rules connect squares. Doors and windows separate rooms. To accept the layout, the scanner checks that the room count matches the number of printed names or exceeds it by one, no room consists of a single square and at most 3% of links inside a connected room look heavy. A river or sea can have two disconnected sections with one name.

**Without a reference grid**, the scanner compares stroke widths in the illustration. A blank corner needs two heavy inner borders and white space inside the image frame. When line thickness gives too little evidence, the scanner grows rooms from the detected names.

## Clue review

Vision reads the page and can reread individual cards. [ClueReview.swift](../Casebook/ClueReview.swift) compares a separate reading of each matched card with the current clue. On supported devices, Apple Intelligence can flag suspicious wording for review. Suggested replacements come from Vision. The player decides which to accept.

## Symbol reference files

[Features.swift](../Casebook/Features.swift) uses six data files in [recognition_aids](../Casebook/recognition_aids/README.md). Keep calibration photos and annotations separate from these files. Test on different photos to measure how well new patterns generalize.

| Resource | Contents |
| --- | --- |
| [CellProfiles.txt](../Casebook/recognition_aids/CellProfiles.txt) | 142 single-cell profiles, seven small-room profiles, five shaded-cell profiles, 15 legend-assisted profiles and 17 profiles for maps with heraldic cards. |
| [ObjectAndEdgePatterns.txt](../Casebook/recognition_aids/ObjectAndEdgePatterns.txt) | 385 patterns for objects, doors and windows. |
| [SupplementalObjectPatterns.txt](../Casebook/recognition_aids/SupplementalObjectPatterns.txt) | 488 patterns for alternate drawing styles, including carpet sections. |
| [InteriorPatterns.txt](../Casebook/recognition_aids/InteriorPatterns.txt) | Average brightness and contrast patterns for recovering missed objects. |
| [CorrectionPatterns.txt](../Casebook/recognition_aids/CorrectionPatterns.txt) | Patterns learned from reviewed corrections, including patches spanning multiple cells. |
| [BrightnessProfiles.txt](../Casebook/recognition_aids/BrightnessProfiles.txt) | 192 brightness profiles used to compare cell interiors. |

### Single-cell profiles

Each row contains a feature, the number of examples, a minimum score in percent and 288 signed integers. The first 144 describe brightness and the rest describe local contrast. Each channel is a normalized 12×12 grid. Training aligns similar examples, averages their vectors, normalizes the result to unit root mean square and rounds each component after multiplying by 32. The acceptance threshold is at least 64% and more than three percentage points above the strongest observed training match for another class.

The scanner measures 25 positions around each estimated cell center and divides each dot product by 32 × 288. It skips known objects, marked corners and manually edited maps. A match must agree with any worksheet mask. If multiple features pass, the scanner leaves the cell unchanged. Check both new matches and lost matches on cases held out from calibration.

### Small rooms

Rows prefixed with `room` use the same two channels. Training adjusts the average toward weak positive matches and away from strong matches of other classes. Training requires at least two examples per profile. A match normally needs a score of 58%. When the symbol detector already recognizes part of a bed, a paired match can score seven percentage points lower.

On square maps five to eight cells wide, the scanner checks 49 positions per candidate. A bed spans two cells in the same room. The vertical detector transposes the horizontal weights. The scanner takes the highest scoring nonoverlapping matches and requires at least two before revising earlier guesses. It respects worksheet occupancy, marked corners and manual edits. Where no occupancy mask exists, it checks for ink above the caption area before keeping an isolated table or an extra bed.

### Shaded worksheet cells

A shadow can make a blank square darker than a printed obstacle. On large grids with a strong lighting gradient, the scanner ignores a brightness mask covering less than 5% of the cells. It can recover shading from the worksheet’s color balance when two groups of colors separate clearly and at least 90% of five or more known obstacles agree. It checks ring markings separately on maps with horses.

The five rows prefixed with `shaded` classify only cells supported by that worksheet shading. Training aligns reviewed examples and separates weak matches from examples of other objects. The scanner checks 25 nearby positions. Ambiguous matches remain blocked without a name.

### Brightness profiles

Each row starts with a group and a feature name, followed by 13 integers from 0 to 255. The first four are brightness values at sorted sample indices 24, 120, 270 and 490 of a 24×24 patch. The final nine are the averages of its 8×8 blocks in row order. The scanner selects groups according to the board and clues. Preserve row order within a group because the first equal match wins.

### Choosing a drawing style

For each board, `GridSample.identify` counts strong cell matches in each set of masks with a distance limit of 8. The supplemental set must win outright with at least two matches. Otherwise the primary set wins. Doors and windows always use the primary set.

The scanner also checks shading, line geometry, corner marks and illustration colors. For example, a hollow dot in the reference grid and a gold mark in the illustration can identify Ra on top of a carpet.

### Reading the two mask files

Each row contains a case-sensitive [Feature](../Casebook/Model.swift) name followed by one or more 36-digit hexadecimal strings. Separate fields with whitespace. A `#` starts a comment through the end of the line. The reader skips unknown features and invalid tokens. A second row for the same feature replaces the first. The generator sorts names, removes duplicates within each row and rewrites the header. Make permanent header changes in `SymbolPrint.patternFile`.

For example, split `07ff81818183838735fd831915879e1e6a5a` at these zero-based offsets.

| Characters | Example | Meaning |
| --- | --- | --- |
| 0–15 | `07ff818181838387` | Ink mask. A set bit marks a sample darker than the mean. |
| 16–31 | `35fd831915879e1e` | Edge mask. A set bit means either comparison sample is more than 10 brightness levels lighter. |
| 32–33 | `6a` | Mean brightness, 106 in decimal. |
| 34–35 | `5a` | Contrast, 90 in decimal. |

`SymbolPrint` divides a 24×24 grayscale patch into 3×3 blocks. It averages each block with integer division, producing 64 values from 0 to 255. Index them in row order from the top left. Index zero is the least significant bit of each 8×8 mask. The edge comparisons for index `j` use `(j + 1) mod 64` and `(j + 8) mod 64`. Contrast is sorted sample 57 minus sample 5, both zero-based. Boundary samples straddle the right or bottom edge after orientation is normalized.

Distance is the count of differing bits across both masks plus `abs(mean difference) / 4` and `abs(contrast difference) / 4`. Each division truncates separately. Lower scores are closer. The matcher also checks the margin over the runner-up, reference-grid occupancy and applicable rules.

The masks retain coarse shading and edge locations. They discard the original colors and resolution. The rows contain no page numbers, case identifiers, coordinates, clue text or solutions.

### Recovering missed objects

For a sparse board, `InteriorPrint.recover` can check unmarked floor and unidentified obstacles against averages from reviewed patches. It skips boards with manual edits or play marks. This matters especially when the reference grid lacks obstacle shading.

Both remaining files use 288 numeric weights per row, 144 for brightness and 144 for local contrast. The loader divides the stored values by `32 × 288`. In `InteriorPatterns.txt`, the feature name comes immediately before the weights. In `CorrectionPatterns.txt`, the prefix is `feature width height sampleCount`. Width and height each range from 1 to 3 cells. The loader requires at least two samples.
