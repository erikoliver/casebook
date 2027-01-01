# Developing Casebook

Open `Casebook.xcodeproj` in Xcode 27.3. Select **Casebook**, choose **My Mac** or an iOS simulator and press ⌘R. For a physical device, select a development team under **Signing & Capabilities**. The app runs on macOS 14 and iOS/iPadOS 17 or later. It needs no server or external packages.

[Project scripts](#project-scripts) · [Puzzle tools](Tools.md) · [Record corrections](#sample-map-overrides) · [JSON format](SaveFormat.md)

## Versioning

The library menu shows the app version and parser revision together, for example **1.0.0-p8**. Use the same combination with a leading `v` for release tags, such as `v1.0.0-p8`. The suffix identifies the parser used for new scans.

Set Xcode’s Marketing Version to `major.minor.patch`. Increment the major version for breaking changes, minor for new features and patch for fixes. Increase the integer build number independently for each distributed build.

Increment `Puzzle.currentMapRevision` when scanner changes warrant offering a new scan of existing maps. The menu derives the suffix from this value. Changing the app version alone leaves existing scans current.

## Build the Mac app and tools

From the project folder, run the following commands to build and open the macOS Release app.

```zsh
make
open bin/Casebook.app
```

`make app` runs the same build. Xcode keeps intermediate files under `/tmp`. After a successful build, the [Makefile](../Makefile) refreshes `bin/Casebook.app`.

Both the command-line build and **My Mac** in Xcode run `make tools` to build five programs from [Tools](../Tools/) into `bin/`. Git ignores that folder. The app ships without the tools or test data. The iOS build skips this step.

To update the tools without building the app, run `make tools` from the project folder. Make rebuilds only the programs whose source files changed. See [Tools.md](Tools.md) for examples.

## Find the code

| Task | Start here |
| --- | --- |
| Change what a case stores | [Model.swift](../Casebook/Model.swift) defines puzzle data, moves and import grouping. [Progress.swift](../Casebook/Progress.swift) records moves and trials. [CaseStorage.swift](../Casebook/CaseStorage.swift) reads and writes the two files. [Casebook.swift](../Casebook/Casebook.swift) manages imports and autosaves. [Library.swift](../Casebook/Library.swift) presents the case list and review screens. |
| Trace an import | [Scan.swift](../Casebook/Scan.swift) reads pages and cards. [Outlines.swift](../Casebook/Outlines.swift) locates grids. [MapImage.swift](../Casebook/MapImage.swift) aligns photos and reconciles pages. [ClueReview.swift](../Casebook/ClueReview.swift) checks the cards again on request. |
| Change object matching | [Features.swift](../Casebook/Features.swift) reads the [recognition patterns](Recognition.md#symbol-reference-files). |
| Check a placement | [Rules.swift](../Casebook/Rules.swift) interprets case rules. [Play.swift](../Casebook/Play.swift) presents the board. [Solution.swift](../Casebook/Solution.swift) checks the completed board and [SolutionView.swift](../Casebook/SolutionView.swift) displays the result. |
| Change the editor | [MapEditor.swift](../Casebook/MapEditor.swift) presents the tools and preview. [MapEditing.swift](../Casebook/MapEditing.swift) applies strokes and finds similar objects. |

## Project scripts

### Distribution audit

Run [check_distribution.py](../scripts/check_distribution.py) before sharing the project or a Mac release. You need Git, [uv](https://docs.astral.sh/uv/) and a copy of the project with its full Git history.

**Check the project.** Stage the files you plan to commit, then run the following command.

```zsh
UV_CACHE_DIR=/tmp/uv-cache uv run --no-project python scripts/check_distribution.py
```

The script checks what you staged, the history of your local branches and tags, and the files currently in `Casebook/`. It flags unexpected files such as private photos, case files and testing libraries. It can flag a file in an earlier commit even if you deleted it later.

The audit also checks the filenames and contents of the map icons, palette and gallery in `Artwork/`. If you intentionally change the artwork, inspect the [gallery](../Artwork/index.html) and review the full diff before accepting a new digest. Move the previous `ARTWORK` digest to `PAST_ARTWORK` in the checker and set `ARTWORK` to the reviewed digest reported for the working tree. Stage the complete set and rerun the audit. Older digests apply only to Git history.

**Check the Mac app too.** Build the Mac app in Xcode using the Release configuration. Replace the example path with the path to the app you plan to share.

```zsh
UV_CACHE_DIR=/tmp/uv-cache uv run --no-project python scripts/check_distribution.py "/path/to/Casebook.app"
```

This also checks for missing or unexpected files and images inside the app. It checks the reviewed hashes of the Core ML source packages and matches the compiled weights to those packages. It compares the bundled `LICENSE`, icons, palette and [recognition aids](../Casebook/recognition_aids/) against the working copy.

Look for `Distribution file checks passed.` If you see `No app supplied. Bundle checks skipped.`, the script checked only the project. If it reports a problem, review the file and commit it names. The script changes no project files. Review the text and code yourself for private material.

## Build the app from Terminal

To check that both versions of the app build, run these commands.

```zsh
xcodebuild -project Casebook.xcodeproj -scheme Casebook -destination 'platform=macOS' -derivedDataPath /tmp/casebook-mac CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Casebook.xcodeproj -scheme Casebook -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/casebook-sim build
```

## Import a puzzle from Terminal

Follow [ImportPuzzle](Tools.md#importpuzzle) to scan a single puzzle. Use [ValidateSave](Tools.md#validatesave) to check a saved case.

## Testing an iCloud Drive library

In **Cases → Save Library As…**, save the test document at **iCloud Drive → Casebook → Testing.casebook**. This folder is directly under iCloud Drive. Alternatively use the [document commands](Tools.md#library-documents) to target it explicitly. Existing local progress is included when saving a copy in the app.

The app opens user-selected packages in place. The Mac sandbox allows read/write access to selected files and uses app-scoped bookmarks. This setup uses the file provider chosen by the user. It does not require a dedicated app iCloud container. The type declaration is in `Casebook.xcodeproj/LibraryTypes.plist`.

For a cross-device test, open the same disposable package on two signed-in devices. Make a move on one, wait for the upload and check the other. Reverse direction with a map correction and confirm the move remains. Test a trial, rollback, and a new import. Check that each library retains its own transparency locally. An injected simulator copy tests reading and writing the data only. It cannot establish that iCloud delivered a change.

## Local testing library

Use a folder of your own sample photos outside the checkout.

**Quit Casebook first.** The first command refreshes the maps and photos and keeps progress by puzzle key. Run the second command only when you want to overwrite matching progress with the known solutions.

```zsh
bin/casebook-review /path/to/Samples
bin/casebook-solutions apply /path/to/Samples
```

Launch Casebook normally and open **Cases**. The tool writes ordinary case files and JPEGs to the [Mac app’s library folder](SaveFormat.md#validate-and-open-on-a-mac). Remove any old `--temporary-library` launch argument in Xcode so the app opens that folder.

[BuildReview](Tools.md#buildreview) prints the path to a fresh plist in `/tmp`. Use `--install` with that file to refresh maps without scanning again. Add `--reset` to either command to erase all progress and install a clean library. See [how the tool handles missing or incompatible maps](Tools.md#buildreview). Rebuild from the images after changing the scanner. Use `--build-only --raw` to see what the scanner reads without corrections or changes to your installed puzzles.

## Replace one map

Quit the app and run `bin/casebook-review --replace demo-1 /path/to/Samples` with the puzzle’s key from `!manifest.tsv`. Use the same folder you used for the original import. The tool keeps the local case ID and [player progress](Progress.md). To keep your map edits across scans, record them in the correction file first.

## Export and replay solutions

[Solutions](Tools.md#solutions) can apply saved answers to installed cases, check answers against a plist, or export completed layouts from the app. The plist contains only puzzles and photos. The app and the tools share the [version 1 progress format](Progress.md).

## Sample map overrides

The [review file guide](ReviewFiles.md) shows a complete expected puzzle, correction file and solution. An override records corrections for a single case across all its boards. Compare the original scan with the edited [case JSON](SaveFormat.md). Write only the differences you want to keep. The editor updates the case JSON and leaves the override file alone.

Place the UTF-8 JSON file beside the **first** photo. Replace just the extension, keeping any page suffix. For example, `Example Page 1.jpeg` pairs with `Example Page 1.diff.json`. Normal app imports ignore this file. Without a manifest, `--raw` reads only the puzzle key from the file so that the scan keeps the same progress.

This example adds a table, keeps a window on its right and fixes a person’s name and clue.

```json
{
  "version": 1,
  "key": "example-1",
  "group": "Example",
  "title": "1 · Example",
  "grids": [{"rows": 3, "columns": 3}],
  "changes": [
    {"board": 1, "row": 2, "column": 3, "field": "feature", "before": "floor", "after": "table"},
    {"board": 1, "row": 2, "column": 3, "field": "right", "before": "window", "after": "window"}
  ],
  "personNames": [{"key": "A", "before": "Aiex", "after": "Alex"}],
  "clues": [{"key": "A", "name": "Alex", "before": "He sat by a wndow.", "after": "He sat by a window."}]
}
```

Copy `key`, `group` and `title` exactly from the first three manifest columns. List every grid in board order with its scanned dimensions. Include `"changes": []` even when the only change is a name, clue or size confirmation. Rebuild the testing library after editing.

### When the scanner cannot find the grid or the people

For a single JPEG, you can supply a starting board in the same version 1 correction file. Add a `base` object with `corners`, `people` and `pageText`. Use the [saved case format](SaveFormat.md) for the four corners and the list of people. Put the page’s text in `pageText` and the puzzle rules in the top-level `rules` field.

BuildReview starts with an empty board for each entry in `grids`, uses the supplied corners and people, and applies `changes` in order. For one board, put `corners` and optional `referenceCorners` in `base`. For multiple boards on one JPEG, put each outline in the corresponding `grids` entry. Use `base.sourceTitle` if the page title differs from `title`. Set `partitioned` on a base grid to override the default, which is true when it has labels. Describe objects as changes from `floor` and boundaries as changes from `none`. The tool adds the outer walls. Use `--raw` to test the scanner without any of these instructions.

### Cell and room changes

Board, row and column start at **1**, with R1C1 at the top left. Changes run in array order. Give each target once. For an object, marker or boundary, `before` documents the scan and `after` sets the reviewed value. If the scan now gives a third value, the builder reports it and applies `after`. Matching values pin a detail you’ve verified.

| `field` | Values and order |
| --- | --- |
| `feature` | Use a [cell feature](SaveFormat.md#allowed-cell-features). Use `floor` to clear it. |
| `orientation` | Use `north`, `east`, `south`, `west` or `none`. Set the [same direction on every covered square](SaveFormat.md#objects-that-span-squares) after assigning its feature. |
| `carpet` | Use `carpet` or `none`. To put carpet under an object, set the object first. |
| `marker` | Use a [corner marker](SaveFormat.md#cell) or `none`. Set crowns through `area`. |
| `top`, `right`, `bottom`, `left` | Use `wall`, `door`, `window`, `finishLine` or `none`. A finish line keeps both squares in the same region. Specify a shared edge once. The builder updates the other side. |
| `area` | Finish the walls first. Pick one inside square per room. Set `after` to `noble` or `common` to update the whole room and its crowns. An unclassified room has `before` set to `none`. |
| `region` | Supply the label text or `none`. See the anchor rules below. |

Invalid versions, identities, sizes, coordinates, values and duplicate targets stop the build before it replaces the output.

### Region names and grid settings

- **Correct cats.** Set `cats` on the grid to the full list of crossings. Count squares from zero, left to right and top to bottom. Use the square just below and to the right of each cat. On a four-column grid, `"cats": [5]` places one cat between rows 1 and 2 and columns 1 and 2. Use `[]` to remove all cats.

- **Fix one spelling.** Add `"renames": [{"board": 1, "before": "KITCHFN", "after": "KITCHEN"}]` at the top level. Exactly one label must match either spelling. The anchor and crown stay put.
- **Add or remove a label.** Use `{"board": 1, "row": 2, "column": 3, "field": "region", "before": "none", "after": "OFFICE"}` in `changes`. Swap the names to remove it. To move it, remove it at the old anchor and add it at the new one. The anchor is the bottom edge of the given row, centered on the column. Row 0 means the top border for labels only. Automatic labels use their owning square. A conflicting name or multiple labels at the anchor stops the build. Restore missing squares before placing labels on them.
- **Confirm a grid size.** Add `"sizeConfirmed": true` to that entry in `grids`. This clears the prompt only if the dimensions match. It cannot resize a grid.
- **Change a heading or the rules.** Set `name` on an individual grid or `rules` at the top level. Omit either to keep the scanned text.

To replace several missing or duplicated labels, supply the full `labels` array on a grid. The builder marks them as manually named before applying individual changes. An empty array removes them all.

```json
{"rows": 3, "columns": 3, "labels": [
  {"text": "Gallery", "x": 0.5, "y": 0.5, "line": 2},
  {"text": "Garden", "x": 0.5, "y": 0.833333, "line": 3}
]}
```

Use coordinates from 0 inclusive to 1 exclusive, measured from the upper left. Center the label in its room with `x = (column - 0.5) / columns` and `y = (row - 0.5) / rows`. Optional `line` sets the horizontal rule as in the editor.

### People and clues

To correct roles, add a top-level `roles` object with each person’s letter and role, for example `"roles": {"A": "Knight", "B": "Noble", "V": "Villager"}`. Include only the people you want to change.

To correct case-wide clues, put the full text in the top-level `rules` string. Separate rules with `\n`. The builder replaces all the rules it read from the photo with this text.

The optional top-level `personNames` and `clues` arrays use the person’s unique letter key. The builder applies name corrections first and accepts either spelling in `personNames`. Use the **corrected** name in `clues` and copy the full clue into `before` and `after`. A new OCR reading gets logged and the reviewed text wins. A repeated key, mismatched name or blank replacement stops the build.
