# How Casebook saves progress

Casebook uses one format for a first pencil mark, a trial and a finished solution. It keeps the [puzzle](SaveFormat.md) in `<id>.json` and saves your moves in `Progress/<id>.solution.json` inside the same [library document](SaveFormat.md#library-documents) or local library folder. The case ID connects the two files. In a local library, clearing the last saved decision removes the progress file once there is no active trial. In a shared .casebook document, a reset saves empty grids so the reset has a modification time and outranks older moves. A puzzle with no progress file opens with a blank board.

## An unfinished solve

In the [Gallery example](examples/EF9A40EC-1195-4923-8F25-120794C299BD.json), you put Ada in the top left chair and cross her name off the roster. You pencil Ben into the middle square and cross out the square to its right.

```json
{
  "version": 1,
  "key": "EF9A40EC-1195-4923-8F25-120794C299BD",
  "grids": [
    {
      "rows": 3,
      "columns": 3,
      "placements": { "A": [1, 1] },
      "notes": { "R2C2": ["B"] },
      "excluded": ["R2C3"]
    }
  ],
  "struck": ["A"]
}
```

Count rows from the top and columns from the left, starting at 1. Both `[2, 3]` and `R2C3` mean row 2, column 3. Use the letter in each person’s `key`, even if you change their name.

## What goes in the file

Always include `version` (currently `1`), `key` and `grids`. In the app, use the case UUID for `key`. Include one entry in `grids` for each board, in the same order as the case. Each entry needs `rows`, `columns` and `placements`. Use `{}` for placements on an empty grid. Omit any other field when you have no marks of that kind.

| Grid field | What it records |
| --- | --- |
| `placements` | Each person or shape and the square they occupy, such as `{"A":[1,1],"▲":[2,3]}`. Each can occupy only one square across all grids. A shape reserves the row and column. |
| `notes` | Pencil marks by square, such as `{"R2C3":["B","★"]}`. You can pencil the same person or shape into several squares. Use ▲, ●, ■ or ★ for shapes. |
| `onlyPerson` | Optional square restrictions, e.g. `{"R1C3":"B"}`. An empty string waits for the first initial. Pencil and placement conflicts remain visible and reversible. |
| `excluded` | Squares you crossed out. The letter X still identifies a person. |
| `regions` | Proposed names for question marks. For example, `{"R1C2":"Harbor"}` names the region whose question mark sits in row 1, column 2. |

Put `struck` beside `grids`. It lists the letters of people whose names you crossed out. Once you place everyone, Casebook can check the solution. It needs no separate completion flag.

An optional `markerGenders` object beside `grids` stores labels for the four shape buttons. For example, `{"▲":"M","★":"F"}` applies to both pencil marks and reservations on every grid of the case. Omit unassigned shapes. The stored marks still use their original symbols.

### Special puzzle types

Put these optional dictionaries beside `grids`. Use person letters as keys. Omitting a letter means the player has made no decision for that person.

- **Tasks.** Use `"taskNotes": {"A":"hunter"}` for a guess about Ada. You can also use `gatherer`, `fisher`, `wolfTamer`, `toolmaker`, `anyRole` (some task) or `noRole` (no task). The victim can have a task. Casebook checks the printed role and clue first, then the person’s square, then your note.
- **Outlaws.** Use `"outlawNotes": {"A":true,"B":false}` to give Ada a filled star and Ben a slashed star. Omit anyone you haven’t marked. Casebook always shows a slashed star for the victim.
- **Glyphs.** Use `"glyphNotes":{"A":"anubis","B":"ra","C":"neither"}`. The values indicate Anubis, Ra or an explicit choice of no glyph. These notes leave the printed clues and the cell’s `marker` unchanged.
- **Mystery roles.** On a card marked “Role unknown,” tap the role icon to cycle through the printed roles and back to Unknown. A guess such as `"mysteryRoleNotes": {"A":"Tour Guide"}` leaves the original clue intact. Check Solution still asks you to review these assignments.

When the printed rules specify a smaller suspect pool, tap the person icon to cycle through **Unknown**, **In puzzle** and **Out of puzzle**. The victim and confirmed people stay in. Placing a person counts them in until you remove the placement. The remaining decisions use `"presenceNotes": {"B":true,"C":false}` beside `grids`. Omit undecided people. Check Solution requires the specified number of placements, including everyone marked in and nobody marked out. Only placed people’s clues are checked.

## Room layouts and ranks

For the Ghost Frigate, `shipOrigin` stores the one-based row and column of the top-left square as a two-element array. The ship covers a fixed rectangle of clear water. Moving it changes room membership and leaves all marks in place. Omit the field when the ship is off the board.

When a case lists alternative layouts, tap a miniature grid above the map to try it in the named room. Tap it again to clear the choice. A layout that would block a placed person is disabled. Progress stores the zero-based layout index in `prototypeChoice`. The original map remains unchanged.

For a ranking puzzle, select a name in each numbered slot. A printed rank is locked. Clear a rank before moving a person to another slot. The optional `rankNotes` dictionary maps people’s letters to distinct integers from 1 through 9. These are manual deductions.

## Trial mode

**Start** saves a copy of your current marks in `trial`. That object contains its own `grids` and any `markerGenders`, `struck`, `taskNotes`, `outlawNotes`, `glyphNotes`, `mysteryRoleNotes`, `presenceNotes`, `prototypeChoice`, `shipOrigin` and `rankNotes` you had when you started. It shares the file’s key and version. For example, if you start with a blank Gallery board, Casebook adds this field to the file as you try moves.

```json
{ "trial": { "grids": [{ "rows": 3, "columns": 3, "placements": {} }] } }
```

The top level always holds your latest moves. Reopen the case to continue a trial. **Rollback** restores the earlier marks and keeps map corrections. **Commit** keeps the latest moves. Both remove `trial`. Casebook keeps individual undo steps only while you play.

## Check a save

The [validator](Tools.md#validatesave) can check a complete library or an individual case and progress pair. Both the current marks and any trial snapshot must fit the same board order and dimensions. Each placement must be in bounds and unique across the grids. Two occupants cannot share a square. A notes list cannot repeat a letter or symbol. Exclusions must be distinct and proposed room names must match unknown labels. Passing these checks establishes that the app can restore the moves. Use **Check Solution** to evaluate a completed layout.

## Replacing a puzzle or a solve

Quit Casebook before changing files. Keep the case ID, board order, dimensions, person letters and question mark locations consistent when you replace a map. You can change the board and person UUIDs. To start over, remove only the progress file. Deleting a case in the app removes both files and any photos that no other case uses.

For test puzzles, [BuildReview](Tools.md#buildreview) keeps progress when you rebuild or install a plist. Use `--reset` to start the whole library over.

[Solutions](Tools.md#solutions) uses the sample key from the puzzle list or source photo instead of the local UUID. It keeps `Puzzle 1.solution.json` beside `Puzzle 1.jpg`. This lets you replay the same answer against a fresh scan. The tool translates the key when you apply or export a solution. Use `replay` to check a [private reference solution](ReviewFiles.md) without changing your current game.
