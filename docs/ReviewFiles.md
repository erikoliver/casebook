# Scanner review files

Keep review files in a private sample folder. Each file describes a whole puzzle and takes its name from the **first photo**. For two pages called `Study.jpeg` and `Study 2.jpeg`, list both on one [manifest row](Tools.md#how-the-tool-groups-photos) and use these names.

| File | Question | Reader |
| --- | --- | --- |
| `Study.expected.json` | What should the complete puzzle look like after review? | Scanner comparisons |
| `Study.diff.json` | What should the review tool change or supply to reproduce it? | [BuildReview](Tools.md#buildreview) |
| `Study.solution.json` | Where did the solver put everyone? | [Solutions](Tools.md#solutions) |

The app reads [case definitions](SaveFormat.md) and [player progress](Progress.md) from a library. It never looks up these sample files during an ordinary import. Keep answers out of the library. Use `replay` for read-only testing. The separate `apply` command **overwrites player progress**.

## Reviewed puzzle · .expected.json

The top level describes the review. The nested `puzzle` is the complete target, including cells the scanner already gets right. A correction to the source belongs here, followed by regeneration of the diff. Editing the map in the app changes neither file.

| Field | Contents |
| --- | --- |
| `version`, `key` | Format version `1` and the stable sample key. The key must agree with the manifest and `puzzle.key`. |
| `mapRevision`, `trainedOn` | Scanner revision and model training date at review time. A newer diff can target the same review. |
| `scannerSHA256`, `modelsSHA256` | Fingerprints of the scanner source inventory and the model and recognition files. They identify the inputs to the scan. |
| `reviewedCommit`, `reviewedOn` | Git revision recorded for the review and optional review date, in YYYY-MM-DD form. |
| `sourceErrors` | Optional array of source corrections. Each entry has `path`, `printed`, `corrected` and `reason`. Preserve the printed wording here and put the intended correction in the puzzle. |
| `allowMissingRaw`, `allowRawDimensions` | Optional, manually reviewed exceptions. `true` permits a rejected raw scan. An array such as `[[3,4,0]]` permits that specific raw layout, one `[rows, columns, page]` triple per board. Keep the correct layout in `puzzle.boards`. |

The review tools compare puzzle content independently of the app’s generated IDs. To obtain `puzzle` from a corrected review build, use the following mapping.

- Copy `sampleKey` to `key` and `grouping` to `group`. Keep `title`, `sourceTitle` and `rules`. The source title and page OCR can still contain scanner mistakes even when the roster and clues are correct.
- Keep the ordered `people` array with each person’s letter, name, role, clue and victim flag. Drop UUIDs.
- Replace each page with `source` and `text`. Use the original manifest filename for `source` and preserve the OCR string, including line breaks. A board’s `page` is a **zero-based** index into this list.
- Keep [boards and cells](SaveFormat.md#board) in order, including photo coordinates, labels, directions, boundaries and review flags. Drop board IDs and the scanner caches `checkedObjects`, `checkedMarkers` and `recoveredObjects`. Keep `cols` on boards. The correction and progress formats use `columns`.
- Exclude pencil marks, placements, trial state and all other player decisions.

### Worked example

This synthetic one-page case uses illustrative review metadata. Replace the sample dates, commit and placeholder digests with the actual review values. The chair is at R1C1, the first element of `cells`.

```json
{
  "version": 1,
  "key": "study-1",
  "mapRevision": 13,
  "trainedOn": "2026-12-30",
  "scannerSHA256": "0000000000000000000000000000000000000000000000000000000000000000",
  "modelsSHA256": "1111111111111111111111111111111111111111111111111111111111111111",
  "reviewedCommit": "abcdef0",
  "reviewedOn": "2026-12-30",
  "puzzle": {
    "key": "study-1",
    "group": "Examples",
    "title": "The Study",
    "sourceTitle": "The Study",
    "rules": "",
    "people": [
      {"key":"A","name":"Ada","clue":"She was in a chair.","role":"","victim":false},
      {"key":"V","name":"Val","clue":"The Victim.","role":"","victim":true}
    ],
    "pages": [{"source":"Study.jpeg","text":"The Study"}],
    "boards": [{
      "name": "Study",
      "rows": 2,
      "cols": 2,
      "page": 0,
      "corners": [[0,0],[1,0],[1,1],[0,1]],
      "labels": [],
      "uncertain": false,
      "partitioned": false,
      "manuallyEdited": true,
      "cells": [
        {"feature":"chair","edges":{"0":"wall","3":"wall"}},
        {"feature":"floor","edges":{"0":"wall","1":"wall"}},
        {"feature":"floor","edges":{"2":"wall","3":"wall"}},
        {"feature":"floor","edges":{"1":"wall","2":"wall"}}
      ]
    }]
  }
}
```

## Corrections · .diff.json

The [version 1 correction format](Development.md#sample-map-overrides) usually starts from the raw scan. A patch contains the manifest identity, the ordered grid dimensions, a `changes` array and any text or grid corrections. A `base` instead supplies the starting roster and empty grids for one JPEG. It can recover a page when the scan fails or the raw dimensions differ.

Here is a complete `Study.diff.json` for the example. Put it beside a single `Study.jpeg` in an otherwise empty sample folder. The base supplies the page text and roster, so any valid test JPEG works for this exercise. BuildReview generates fresh case, page and board IDs, applies the chair change and closes the perimeter. After normalization the result equals the `puzzle` above.

```json
{
  "version": 1,
  "key": "study-1",
  "group": "Examples",
  "title": "The Study",
  "base": {
    "corners": [[0,0],[1,0],[1,1],[0,1]],
    "people": [
      {"id":"60D1C2E7-B256-4865-8161-BDE2C15EA96A","key":"A","name":"Ada","clue":"She was in a chair.","role":"","victim":false},
      {"id":"9004A086-B72D-4B33-9D33-0AE42FDD0144","key":"V","name":"Val","clue":"The Victim.","role":"","victim":true}
    ],
    "pageText": "The Study"
  },
  "rules": "",
  "grids": [{"rows":2,"columns":2,"name":"Study","labels":[],"sizeConfirmed":true}],
  "changes": [
    {"board":1,"row":1,"column":1,"field":"feature","before":"floor","after":"chair"}
  ]
}
```

### Reading a generated diff

The comparison tool records more than the instructions BuildReview applies. The diff’s scanner revision, training date and fingerprints identify the run. `expectedSHA256` covers the complete expected document serialized by the comparison tool. The Swift builder reads the correction fields and skips this audit metadata.

- `rawComparison.cellEdits` counts differing fields on comparable boards. A cell may need multiple edits. A shared edge counts once and a room type change counts once per room.
- `rawComparison.otherEdits` records non-cell differences as `path`, `before` and `after`. Array positions in paths such as `/people/0/clue` start at zero. Cell edits use **one-based** board, row and column numbers.
- With a `base`, top-level `changes` builds the corrected map from blank squares. Use `rawComparison.changes` for the actual differences from the scanner.
- A rejected scan has `skipped: true`. A mismatched layout records `rawDimensions`. Both cases have `cellEdits: null` because there is no meaningful cell comparison. Track them separately from scans with zero errors.

## Private solution · .solution.json

Use the [progress format](Progress.md) with the **sample key** in place of the case UUID. This is a complete `Study.solution.json` for the example.

```json
{
  "version": 1,
  "key": "study-1",
  "grids": [{"rows":2,"columns":2,"placements":{"A":[1,1],"V":[2,2]}}]
}
```

## Verify without changing a library

Run these commands from the project root. Replace the plist path with the one printed by the first command.

```zsh
samples="/path/to/Samples"
bin/casebook-review --build-only "$samples"
bin/casebook-solutions replay "$samples" "/tmp/Casebook-Testing-….plist" study-1
```

BuildReview applies the diff and produces a plist. A separate comparison must check the normalized result against `puzzle`. Replay checks the saved layout against the rules the app can interpret. Passing replay alone cannot establish that a scan matches the photo or that a solution is unique.

For a real scanner comparison, also run `bin/casebook-review --build-only --raw "$samples"`. Inspect raw dimensions before comparing cells. When replacing a photo, verify both sets of corners, page text and label positions against the new image. Retain the reviewed roster, map and rules unless the new image provides evidence for a correction.
