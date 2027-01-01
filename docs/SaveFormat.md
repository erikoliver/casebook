# How Casebook saves a case

Casebook keeps the maps, roster, clues and rules in a case file named `<id>.json`. It keeps any page photos beside that file as JPEGs. When you start playing, Casebook saves [your progress](Progress.md) in `Progress/<id>.solution.json`. You can replace a map without replacing what you’ve played.

The **On This Device** library uses [Application Support](#validate-and-open-on-a-mac). A document library lives at the location you choose in Finder or Files. The app shows you the puzzle title and uses the case’s unique ID (`id`) to name the file (`<id>.json`). You can rename or edit the puzzle without changing its ID or filename.

[Complete 3×3 example](examples/EF9A40EC-1195-4923-8F25-120794C299BD.json) · [Validate a file](#validate-and-open-on-a-mac) · [Case](#case) · [Board](#board) · [Cell](#cell) · [Feature names](#allowed-cell-features)

## Which file do I need?

| To inspect or change… | Open… |
| --- | --- |
| All your puzzles, photos and moves | The [`.casebook` library](#library-documents) in Casebook |
| One map, its roster and the printed rules | [`<case-id>.json`](#case) at the library root |
| Moves, trial state or deductions | [`Progress/<case-id>.solution.json`](Progress.md) |
| The reviewed target for a scanner test | [`<first-photo>.expected.json`](ReviewFiles.md) in the private sample folder |
| Corrections to replay on a scan | [`<first-photo>.diff.json`](Development.md#sample-map-overrides) in the private sample folder |
| A reference solution for testing | [`<first-photo>.solution.json`](ReviewFiles.md) beside the sample photo |

The app treats **every JSON file at the library root as a case**. Keep review files and answer keys outside the library. The [worked example](ReviewFiles.md#worked-example) shows how a reviewed case relates to its corrections and solution.

## Library documents

A `.casebook` document is a file package. Finder and Files present it as a single item. Its type identifier is `net.valdemar.casebook.library`. You can keep several libraries in iCloud Drive, for example `iCloud Drive/Casebook/Testing.casebook`. In Finder, **Show Package Contents** lets you inspect a copy.

```text
Testing.casebook/
  Casebook.version
  Sidebar.plist
  <case-id>.json
  <photo-uuid>.jpg
  Progress/
    <case-id>.solution.json
```

The marker contains the ASCII digit 1 followed by a newline. Package version, progress version and the map recognition revision are independent. The JSON and JPEG formats match the local library. There is no progress file for a blank solve. Casebook can save a move without rewriting the case or its photos.

Each case filename must match the uppercase UUID in its `id`. A photo’s filename comes from `pages[].file` and can differ from its page ID. A case can have no photos or several. Several cases can reference the same photo. A library without saved moves can omit `Progress/`.

Use **Save Library As…** to make a portable copy. The app copies case definitions, their referenced JPEGs, corresponding progress and sidebar state. Keep the package intact when moving it. Wait for all files to download before opening it on another device. A missing marker, a symbolic link in place of a required file or an unresolved iCloud conflict can prevent loading. On a Mac, [validate the entire document](Tools.md#library-documents) to check definitions and progress together.

The optional `Sidebar.plist` contains a sorted array of collapsed group names. An empty string stands for **Ungrouped**. If the file is absent, all groups start expanded. Changing a group’s visibility writes only this file. **Save Library As…** and normal review refreshes preserve it. A full review reset clears it. The temporary **Last import** section lasts only for the current session.

Casebook uses coordinated file access and listens for document changes. It checks for stale edits before writing and preserves compatible map and progress changes. For competing iCloud packages with matching case and photo inventories, Casebook selects the newest file for each map, solve and sidebar by modification time. A solve found in only one copy survives. It validates the selected progress against the selected map before writing. Different moves on the same puzzle do not combine. The later solve wins. Tied timestamps with different contents, incompatible progress, different photos and case additions or deletions may require manual review. Before editing individual files, close the library everywhere and back it up.

The selected document bookmark, current case, transparency and overlay cache are device preferences or caches. They are excluded from the package.

## Create a case without the scanner

Start with the [Gallery example](examples/EF9A40EC-1195-4923-8F25-120794C299BD.json). It works without photos. If you’re writing a converter or transcribing a page, use UTF-8 text and keep the items in each list in order. The app accepts compact or indented JSON and writes indented JSON with sorted keys.

1. **Create one case per puzzle.** Casebook requires six fields in every case file. Include `id`, `title`, `people`, `rules`, `boards` and `pages`. If the puzzle has no rules, use `"rules": ""`. If you have no photos, use `"pages": []`. Since you’re creating the case without Casebook’s scanner, leave out the optional `mapRevision` field.
2. **Generate fresh IDs.** Use a distinct uppercase, hyphenated UUID for the case and each person, board and page. On a Mac, `uuidgen` prints one UUID per invocation. Name the JSON file after the case ID.
3. **Enter the suspects and the victim in printed order.** Add each person’s name and clue to `people`. Give each person a unique letter A–Z across the whole case. Set `victim` to `true` only for the victim and use V for their key if available. Keep printed role headings in the clue. Set `role` to `""` if the puzzle lists no role for that person.
4. **Separate case rules from personal clues.** Put global instructions and occupancy captions in `rules`, one per line. For example, `"Horse can be occupied.\nLion cannot be occupied."`. Include exceptions about empty rows, columns or grids.
5. **Create one board per grid.** Include `id`, `name`, `rows`, `cols`, `cells` and `corners`. Use dimensions from 1 to 26. Without a photo, set `corners` to `[]` and omit `page` and `referenceCorners`.
6. **Fill every cell.** Start with `{"feature":"floor","edges":{}}`. Use `outside` for missing squares so the board stays rectangular. Use `blocked` for an unidentified obstacle.
7. **Draw boundaries before naming rooms.** Record both sides of every internal edge. Rooms follow connected squares. A label gives a room its name but never splits it. In the Gallery example, each square in row 1 has a bottom wall (`{"2":"wall"}`) and each square in row 2 has a matching top wall (`{"0":"wall"}`). The Lobby label sits on that wall (`line` 1) and the Studio label sits on the bottom edge of the board (`line` 3).
8. **Check the result.** Add up the shorter dimension of each grid, using the printed capacity whenever the puzzle gives one. Two 12×12 grids normally imply 24 people. Allow for empty-space rules. Check that each grid has one cell per square and that neighboring cells agree on any wall, door, window or finish line they share. Record uncertainties outside the JSON. Leave out comments and custom fields.

> [!NOTE]
> **What does `mapRevision` do?** Casebook uses this number to track which version of the scanner last processed the maps. Casebook automatically applies legacy map migrations through revision 6. For newer scanner changes, it offers a comparison when a saved photo is available. Accepting the scan advances the revision. Keeping the existing case leaves the revision unchanged. Casebook manages this field for you.

### Validate and open on a Mac

Casebook draws the grids from the cells and boundaries you entered in the JSON file. With `"pages": []`, you need only that file. Skip **Import**, which scans images.

1. Run [ValidateSave](Tools.md#validatesave) on your file or the [Gallery example](examples/EF9A40EC-1195-4923-8F25-120794C299BD.json). The tool checks the file and leaves it where it is.
2. Quit Casebook. In Finder, press ⇧⌘G, paste the library folder path for your version of Casebook from the table below and press Return.
3. Copy the `.json` file into that folder. If the folder already contains a file with that name, give your new case a fresh `id` and change its filename to match.
4. Reopen Casebook and choose **Cases**. Look for the title you entered in `title`. If you copied the example, select **After Hours at the Gallery**.
5. Check the grid, names and clues against the puzzle you intended to create. ValidateSave checks the file’s structure, but only you can tell whether you put a wall or a chair in the right square.

| Mac build | Library folder |
| --- | --- |
| Standalone | `~/Library/Application Support/Casebook/` |
| Sandboxed | `~/Library/Containers/net.valdemar.casebook/Data/Library/Application Support/Casebook/` |

Quit Casebook before editing a file in its library. Otherwise, the app may overwrite your changes the next time it saves.

### Optional photos

For each page add an object such as `{"id":"8C9392AC-DA94-4749-91DE-B7A2A73F33E5","file":"26BB7F85-51FE-4E76-83DB-F170DB55A84E.jpg","text":""}` to `pages`. Give the JPEG a unique UUID basename and put it beside the JSON. Set each board’s `page` to the zero-based page index.

Use `corners` to tell Casebook where the grid sits in the photo. List the grid’s four corners clockwise in this order — top left, top right, bottom right, bottom left.

Write each point as `[x, y]`. Use fractions of the **whole photo**.

- `x` measures distance from the left edge. Use `0` for the left edge and `1` for the right.
- `y` measures distance from the top edge. Use `0` for the top edge and `1` for the bottom.

For example, `[0.25, 0.5]` means 25% of the way across from the left and 50% of the way down from the top. If the grid fills the entire photo, use `"corners": [[0,0],[1,0],[1,1],[0,1]]`.

If the photo also shows a small reference grid, use the same method for `referenceCorners`. Otherwise, leave out that field. Casebook may refresh the map when you open a case with photos.

## Case

In the tables below, a question mark after a field name means you can leave it out. For example, `grouping?` means you can let Casebook choose a group or pick one yourself. To pick a group, write `"grouping": "Book 2"` in your file, without the question mark.

| Field | Meaning |
| --- | --- |
| `id`, `title` | Casebook uses `id` for the filename and displays `title` in the app. Puzzle numbers can repeat across books. |
| `grouping?` | An optional string such as `"Book 2"`, `"Online"` or a custom group. Omit it to allow automatic grouping. Use `""` to keep a case ungrouped. |
| `sourceTitle?` | The title before you renamed the case. |
| `sampleKey?`, `sampleNumber?` | The developer tools use the key to match a test puzzle across scans and the number to record its position in the list. |
| `rules` | Case-wide rule text. Line breaks appear as `\n`. |
| `rulesEdited?` | When you edit case rules, Casebook sets this to `true` so it keeps your wording when you reopen the case. |
| `people` | The roster includes the suspects and the victim. Each entry has a UUID `id`, unique letter `key`, `name`, `clue`, `role` string and optional `victim` boolean. For puzzles with nobles, use `"Noble"`, `"Knight"` or `"Villager"` for each person’s role. Use `""` for no role. |
| `pages` | List the puzzle photos in page order. For each photo, include its unique ID (`id`), JPEG filename (`file`) and any text Casebook read from the photo (`text`). Keep the JPEGs beside the JSON file. Use `[]` if you have no photos. |
| `boards` | Casebook uses each entry to draw a playable map. If one photo shows several grids, include a separate entry for each grid. |
| `mapRevision?` | Casebook tracks which version of the scanner last processed the maps. Leave this field out when you create a case without the scanner. |

## Board

Each board has a UUID `id`, a `name`, integer `rows` and `cols`, and exactly `rows × cols` entries in `cells`. Read cells left to right, then top to bottom. For a printed row R and column C starting at 1, the array index is `(R - 1) * cols + C - 1`. R8C8 on a 12-column board is `cells[91]`.

| Field | Meaning |
| --- | --- |
| `page?` | Zero-based index into the case’s pages. |
| `corners`, `referenceCorners?` | Illustrated grid and helper grid outlines. For each outline, list four [x, y] points clockwise from the grid’s top left. Measure each coordinate from the photo’s top left on a scale from 0 to 1. The corners array may be empty. |
| `labels?` | Region names with `text`, board-relative `x` and `y` from 0 to 1, and optional boolean `crown`. Set `manuallyNamed` to true to protect a corrected name from automatic text completion. Optional integer `line` pins the preferred horizontal line from 0 (top) to the row count (bottom). Keep x and y at the center of the owning square above that line, or in row 1 for line 0. Omit the line for automatic placement. Keep a printed question mark in `text`. Set `ship` to true for a deck that should keep its ship outline when the player assigns a name. Casebook saves your proposed name in [progress](Progress.md). |
| `recoveredObjects?` | Casebook sets this to true when a second scan finds objects the first scan missed. On photographed boards with at least 36 inside squares, this raises the object review threshold from one eighth to one fifth of those squares. Omit for hand-authored boards. |
| `manuallyEdited?` | True after a map correction. Automatic map refresh skips that board to preserve its contents. Explicitly changing grid dimensions rebuilds the board. |
| `uncertain?` | True requests a size check. Confirming the size saves false. |
| `capacity?` | Explicit number of occupants for a filled grid. |
| `cats?` | For each interior intersection, use the index of the cell immediately below and to the right. |
| `partitioned?`, `checkedMarkers?`, `checkedObjects?` | Recognition state. The first two are flags. List the feature names in `checkedObjects` in any order. |

## Cell

This square contains a chair and has a wall along the top edge.

```json
{
  "edges": { "0": "wall" },
  "feature": "chair"
}
```

- `feature` uses the exact spelling from the Swift Feature enum. Common values include `floor`, `blocked` for an unidentified obstacle and `outside` for a missing square. Rules can change which features allow occupants.
- Player saves encode `confetti` as `"feature":"crumbs"` with `"confetti":true` so older builds keep the square playable. Plain crumbs remain distinct.
- For compatibility, player saves store `locker` and `punchingBag` as `"feature":"blocked"` with the exact object name in `obstacle`. Older builds still see a blocked square. Both objects block placement by default.
- A gas pump uses `gasPump` in a review file. A player save writes `"feature":"blocked"` with `"gasPump":true` so older builds can still open the map and block that square.
- `area?` is `noble` or `common`. For a whole room, set it on each inside square and set the room label’s `crown` to true for noble or false for common.
- For carpet alone use `"feature": "carpet"`. For a plant on a carpet use `"feature": "plant", "carpetUnderneath": true`. The foreground object controls occupancy. A corner marker can also share the square. Omit `carpetUnderneath` on floor, standalone carpet and outside cells.
- By default, `rubble` blocks a square and `mud` allows a person to stand there.
- `marker?` is an independent top-left glyph or task. Use exactly one of `anubis`, `ra`, `wolfTamer`, `hunter`, `fisher`, `gatherer` or `toolmaker`. Omit it if the square has no marker. Keep the underlying object in `feature`, even if it is just `floor`. Markers do not replace objects or determine whether a person can occupy the square. Older files may store a standalone marker in `feature`. Do not set both fields to markers.
- `edges` maps side numbers to `wall`, `door`, `window` or `finishLine`. A finish line marks the edge without splitting the room. Keys 0, 1, 2 and 3 mean top, right, bottom and left. Adjacent cells share the same boundary on opposite sides. Every edge facing the outside of the grid or an `outside` square is a wall unless a door or window occupies that edge. The editor also draws these outlines for older files that omit them.

### Squares with two symbols

For a Ra glyph on a carpet, store both values on the same square. A player here counts toward carpet clues and must have company in the room. Anubis requires the player to be alone.

```json
{ "feature": "carpet", "marker": "ra", "edges": {} }
```

For a wolf tamer on a bed, the bed remains visible and the task counts separately.

```json
{ "feature": "bed", "marker": "wolfTamer", "edges": {} }
```

On a printed reference grid, a small filled dot near the upper left indicates Anubis and a hollow dot indicates Ra. A small outlined square marks a task. Check the illustration to identify which one. A larger rounded outline indicates seating. An inset outline can trace a carpet across multiple cells.

### Objects that span squares

Record every cell the object covers individually, including carpet cells under other objects. For a bed, hammock or yacht, set the same feature on both neighboring squares. Casebook pairs horizontal neighbors first, then vertical neighbors, without crossing boundaries. A lone square keeps its single icon.

Use the optional `orientation` field for a vehicle’s front or a bed’s pillow end. Set the same value on every square in the span. Use `north` (up), `east` (right), `south` (down) or `west` (left), aligned with the object’s long axis. Omit it on every square if direction is unknown. For example, these two adjacent cells form a car facing right.

```json
[
  {"feature":"car","orientation":"east","edges":{}},
  {"feature":"car","orientation":"east","edges":{}}
]
```

In a [correction file](Development.md#cell-and-room-changes), change the object first, then set the direction on each square. Replacing an object clears its previous direction.

## Allowed cell features

Use these exact, case-sensitive strings in `feature` for new cells. Put `gatherer` and other tasks in `marker`. A crown belongs on the room label. Only `wall`, `door`, `window` and `finishLine` go in `edges`.

```text
animal barrel basket bear bed bicycle block blocked blood boar boat bonsai boulder
buffalo bus cactus camel cannon car carpet carriage cart catapult chair chest
chicken coal computer cone confetti cow crate crocodile crumbs dynamite easel fire flag
floor flowers framedPainting gasPump golfCart grain grass hammock horse house iceHole jar jerrycan jet
lamppost lava lilyPad lion locker mammoth monkey mud obelisk oilSlick outside ox palm papyrus path
phoneBooth piano pig pillar plant present punchingBag raft register rope rubble sack safe sand
shark shelf shrub statue table tank teddyBear tee tomatoSplatter tombstone tracks
trashcan treasure tree tv water waterwheel weaponsRack windmill wineSpill yacht
```

Put cats in the grid’s `cats` list. Each cat sits where four squares meet and leaves the objects in those squares intact.

To draw a ship, enclose a rectangular region and name it with a word such as “Ship”, “Sloop” or “Frigate”. Each square keeps its own object.
