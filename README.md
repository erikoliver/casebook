# Casebook

Play puzzles from your **Murdoku** books on a Mac, iPhone or iPad. Photograph a page and Casebook turns the map and clues into a board you can mark up without writing in the book. You supply the puzzles. Keep your library on this device or save it as a single document in iCloud Drive.

[Fix a scan](#fix-a-scan) · [Edit a map](#edit-a-map) · [Mac shortcuts](#mac-shortcuts) · [Developer guide](docs/Development.md) · [JSON format](docs/SaveFormat.md)

## Try the sample map

[After Hours at the Gallery](docs/examples/EF9A40EC-1195-4923-8F25-120794C299BD.json) is a 3×3 puzzle you can play without a photo. On a Mac, [add the JSON file to your library](docs/SaveFormat.md#validate-and-open-on-a-mac), then open **Cases** and select **After Hours at the Gallery**.


## About this fan project

[Manuel Garand](https://www.murdoku.com/about) created Murdoku. You can explore [the books](https://www.murdoku.com/book) and try free puzzles on [Murdoku.com](https://www.murdoku.com/).

I’m a fan of the books. I built Casebook so I could solve puzzles on screen without writing in my copies. Getting the scanner to recognize the same object across different illustration styles has been one of the most enjoyable challenges.

Casebook is an independent, open-source fan project. It is not affiliated with or endorsed by Manuel Garand, Digivoid Studios Inc. or the books’ publishers. Murdoku™ is a trademark of Digivoid Studios Inc.

Casebook includes no Murdoku puzzles. It’s designed for personal use with photos of puzzles from books you own. The [Apache 2.0 license](#license) covers Casebook’s own contributions and grants no rights to the books, puzzles or artwork.

## How recognition works

Casebook starts with an empty library. It uses on-device text recognition to read your clues and compares small regions of your map with [recognition aids](Casebook/recognition_aids/README.md) to identify objects, doors and windows. These files contain measurements and patterns learned from calibration examples. They include coarse 8×8 masks that preserve some visual detail. [Core ML models](docs/Recognition.md#scanner-p11) check room boundaries and whether uncertain squares can hold a person on your device. Your corrections update your saved case without changing the bundled recognition data.

## Libraries and iCloud Drive

Open **Cases** and choose the library menu beside the heading. Casebook starts with **On This Device**.

- **Save Library As…** copies the current library, including photos and progress, and opens the copy. Choose **iCloud Drive → Casebook** and give it a name such as `Testing.casebook`. The original stays where it was.
- **Open Library…** switches to an existing document. On another Mac, iPhone or iPad, choose the same document in iCloud Drive. Wait for the first upload to finish before opening it there.
- **New Library…** starts an empty document. **On This Device** returns to the original local library.

Casebook saves changes as you work. Each device remembers its last library, plus the last puzzle you opened and the grid transparency for each library. Opening a puzzle without making a move still updates your selection. If access expires, choose **Open Library…** again. **Refresh Library** rereads the current document after changes arrive.

If iCloud saves competing copies of the same library, Casebook compares the save times of each puzzle and its progress separately. For two different solves of the same puzzle, the later save wins. Changes to different puzzles can both survive. If Casebook can’t safely choose, it leaves the versions unresolved.

A library can contain private page photos and clues. Choose a private folder. Deleting a case from a shared document affects every device using that document. Allow changes to sync before editing the same case elsewhere. See [how cases and progress stay separate](docs/SaveFormat.md#library-documents).

## Play your first case

1. **Photograph the whole puzzle.** Hold the camera directly above the page in even light. Include the rules, clue cards, map and small reference grid if present. That grid helps Casebook find walls and blocked squares.
2. **Choose Import → Photos or Image Files.** Select both pages of a two-page puzzle together. You can also drop images onto the Mac window or choose **Camera** on a supported iPhone or iPad.
3. **Set the transparency.** Move the slider under the board left to see more of the photo or right to see more of the drawn map. Check that the walls and objects line up. Casebook remembers the transparency setting across puzzles and launches.
4. **Select a person.** Tap or click their name again to deselect them and hide the clue rings. With a person selected, tap a square to pencil in their initial. Repeat to remove the initial. When you’re sure of where the person belongs, press and hold the square for one second.

Placing someone crosses off the rest of their row and column on that grid. Their other pencil marks disappear across all grids and return if you erase the placement.

When you select someone, a **dotted green ring** marks objects their clue requires and a **solid red ring** marks objects it rules out. For “beside a shelf or a chair,” both shelves and chairs get green rings. Either kind counts. A multi-square object has one outline around its perimeter. Look for squares sharing a side with one of them without crossing a wall. The rings also work for direct clues about being on or in an object. For “in front of” or “beside” a window or door, the ring surrounds the opening itself. Rings disappear when you switch tools or deselect the person. Casebook skips unresolved references.

With a keyboard, press `-` to select the cross-out tool or `0` to select the eraser. You can also use the backtick (&#96;) for cross-out and `~` for erase.

The **Scratch grid** button beside Undo opens a 5×5 notepad in the upper right. Type in any cell and use the layout to show relationships. Click minus to keep a miniature grid visible while you play. Click the miniature to edit again or the toolbar button to hide it. Notes stay on this device for this puzzle, separate from board marks, trial moves and the solver.

Choose **Give Me a Hint** (the lightbulb) for a question about the board. Casebook checks for clear placement mistakes first. Choose **Why?** to see the reasoning and **Show the Move** for the exact action. **Different Hint** starts another hint from its first step. You may be able to narrow someone down to a room, reserve two rows for two people or cross off squares before you know where anyone belongs. For a longer deduction, **Next Clue** connects the first observation to another clue. When only an answer is available, you’ll see a Trial mode suggestion. **Reveal Answer** is a separate choice.

Hints leave your board unchanged. The engine uses placements and Nobody else marks to narrow the possibilities. It can flag a cross that hides a forced placement. When a suggestion depends on your manual crosses, it asks you to verify them first. If you have placed someone and no move is available, choose **Check Placements** to check the supported clues.

On Mac, Casebook prepares hints in the background, starting with the current case. Two workers give each case up to three seconds. When both workers are free and the short queue is empty, timed-out cases get a second pass of up to 120 seconds, one at a time. Opening a case moves it to the front of its queue.

On iPhone and iPad, only the current case runs. Switching cases cancels the old search. The budget is seven seconds on battery or 120 seconds on external power. Low Power Mode limits background work to one three-second pass on the current case.

A completed board that passes Check Solution can supply hints immediately. Otherwise, on supported single grids the solver searches for arrangements that satisfy the checked clues. If several fit, it looks for moves they agree on. An unfinished search cannot establish that a move is forced.

Casebook stores completed results in the library’s `Solutions` directory, separate from your marks in `Progress`. Opening the same `.casebook` document through iCloud Drive lets another device reuse a matching result. Exported copies also include saved results. Each device keeps a local cache as a fallback. Playing, undoing, renaming or regrouping a case preserves its cache. Changes to the map, roster, clues, rules or solver version invalidate it. Partial searches stay off disk.

The device keeps a local log at `Library/Caches/net.valdemar.casebook/SolverTimings.jsonl` in its app container. It spans launches and resets at 2 MB. Each entry includes a shortened map fingerprint, finish timestamp, power policy, time budget and outcome. `elapsedMS` measures wall-clock time for the attempt. `waitMS` measures queue delay separately. Filter for `solved` to exclude cache reads, adopted boards and interrupted attempts.

To show solver status beside cases on Mac, add `CASEBOOK_SOLVER_INDICATORS` to the target’s Active Compilation Conditions. By default the sidebar skips both the symbols and their one-second refresh. Background solving and timing logs run either way.

The Mac app accepts live queue commands while a library is open. Run these from the repository root.

```sh
open -a "$PWD/bin/Casebook.app" --args --solver-paused
./scripts/solver.zsh catalog
./scripts/solver.zsh probe 10 KEY1 KEY2
./scripts/solver.zsh stop
./scripts/solver.zsh status
./scripts/solver.zsh list
./scripts/solver.zsh next KEY1 KEY2
./scripts/solver.zsh pause
./scripts/solver.zsh budgets 3 120
./scripts/solver.zsh resume
```

Launch with `--solver-paused` to hold the queue from the start. In a running app, `stop` interrupts active searches and holds normal work for `resume`. Use `catalog` for all known keys, including saved cases. A `probe` pauses normal work and tests the named maps from scratch in order, with a separate time budget in seconds for each. Read the results with `status`. These timings carry `probe: true` in the local log. The queue stays paused until you resume it.

With the queue paused and idle, use `./scripts/solver.zsh quick KEY1 KEY2` to run only those pending first passes. The app saves successful results and leaves longer retries paused.

Use the sample keys or fingerprints printed by `list`. Priority applies within each pass, including later retries. Pause lets running jobs finish. Budgets are in seconds and apply to future jobs only. Settings reset on quit. Commands cannot modify saved answers or puzzle data. For puzzles with alternate room layouts or a repeated parrot clue, Casebook tries each choice separately. Each choice gets up to three seconds on Mac or seven on iPhone and iPad. Low Power Mode splits three seconds across all choices. These searches never get a longer retry. Casebook saves a result only if exactly one choice works and every search finishes. A repeated clue must also give a unique placement.

For extra suspects, the solver eliminates impossible cards before searching. It saves a result only if the remaining people fill the roster exactly and one layout passes the original clues. For portrait matching, the solver checks all compatible assignments together with the grid and saves only a unique combination. It leaves your own matches unchanged. Choose a portrait in the matrix to give its letter to a gamer tag. Appearance clues use the traits listed for that portrait. An orange triangle flags a mismatch before assignment. Matching a tag already in use swaps the two assignments. Matches are saved with play progress.

Launching with `--solver-benchmark` bypasses saved answers and disk cache reads and writes, and logs to `Benchmark.jsonl`. On Mac this samples up to 36 additional cases one at a time. On iPhone and iPad it measures only the current case. Relaunch normally to exit benchmark mode.

For a targeted benchmark, add `--solver-keys=<key>,<key>` using the fingerprints from the log and `--solver-seconds=7` for a seven-second budget. These options require `--solver-benchmark`. Low Power Mode caps the budget at three seconds.

Automatic pencil hints start when you pencil the same initial or shape into at least two squares across the puzzle. The last open option is highlighted in yellow until you place the person or reserve the shape. If every marked option for a person is ruled out, their card gets a red outline. Red × marks show which squares were crossed off and whose options ran out. These hints reflect your notes across all grids, so a red warning can also mean you missed a possible square.

When one person and one available square remain, both are highlighted.

## While you solve

Use **Trial mode → Start** to explore a scenario. New initials and crosses appear in dark blue. **Rollback** restores your marks from before Start and keeps any map corrections. **Commit** keeps the changes as one undoable move. Both buttons exit trial mode.

Additional controls appear when the case rules support them.

- Tap the star beside a name to cycle among unmarked, outlaw and ruled out.
- Tap the person icon to mark a suspect present, absent or undecided. Confirmed people stay marked.
- Tap the question mark beside a name to cycle through the available roles. A book genre has its own symbol and color.
- Tap a question mark on a region to assign its name.
- Tap a miniature layout to try it in the matching room. Tap it again to clear your choice.
- Select a name in each numbered rank slot. A lock marks a rank given by the clues.

Other features:
 * **Only one person allowed here?** Select Nobody else (5) and tap their pencil mark, or on Mac select a person and Command-click a square. A slash on an empty square binds to the first initial you add. Hints use that restriction without reserving a row or column. Another initial turns the slash red. Tap with 5 again to remove the restriction.
 * **Know the square but not the person?** Choose a shape (1–4). Tap to leave a note or hold to reserve the row and column. To replace a shape, select a person and hold the square. Only people count toward progress.
 * **Know only their gender?** Hold a shape button (1–4) and choose **M** or **F**. The label follows that shape across the puzzle, including existing notes and reservations. Hold the button again and choose **Clear label** to keep the shape without the letter. A red outline warns when a penciled or placed person’s clue contradicts the label. Unknown genders stay unflagged. Labels are personal notes and don’t affect hints.
 * **Rule out one square.** Double-tap it on iPhone or iPad, or right-click on Mac. Repeat to remove the ×. Your selected person and pencil marks stay intact.
 * **Want to rule out several squares?** Select × and drag across them. **Undo** reverses the whole stroke.
 * **Need to check the book?** Open **Map key** (the list icon) to see which objects people can occupy. Open **Puzzle pages** to zoom in. On narrow screens, **•••** next to the map key contains **Puzzle pages** and **Import**. If Casebook straightened the page, choose **Original** to see the photo as taken.
 * **Need the full clues?** On smaller screens, open **All clues and rules**. The information button beside the case rules shows the source wording.
 * **Start a puzzle over** Hover over the eraser on Mac or hold it on a touchscreen for one second to clear the active grid. **Undo** restores the marks.

### Check your solution

Once you’ve placed every person, choose **Check Solution** above the board. If exactly one person shares the victim’s area, Casebook names that person as the murderer. In cases without a victim, Casebook can identify the perpetrator from a top-row or object clue. It flags the board if nobody or more than one person matches.

Read any warnings below the name. **Placements look valid** lists people whose clues passed. **Couldn’t verify** lists clues or rules you still need to check yourself. The checker uses the imported board and text, so a missed wall can change the verdict. Use the book’s answer key for final confirmation.

Use **Place Ghost Frigate** above the map to select the ship’s position. You can still place people and notes in all six squares. Tap a question mark on an unnamed ship to choose its name.

The race checker follows the track from the finish line, including across the West and East grids. If the track or car colors leave the order uncertain, the checker asks for review.

The checker uses the placements to match unknown occupations to people. If more than one assignment remains possible, it asks you to review the roles. It also checks teams defined by column ranges, book genres marked on the grid and the room layout you selected in Area 51.

In The PC Bang, Mahjong Tournament and Kaiten Sushi, the checker shows a single reminder to check portraits, ranks or sushi plates yourself. It still reports conflicts it finds in other clues.

The checker can combine distances, named rooms and counts. For example, “Everyone in her room was beside a table” includes the speaker, while “another person” excludes her. When a puzzle specifies a number of outlaws, the checker looks for a single assignment that satisfies the restrictions together. Your pencil notes don’t decide who counts as an outlaw. A passing check applies to the placements you made. It doesn’t prove that the puzzle has only one solution.

## Fix a scan

| Problem | What to do |
| --- | --- |
| Wrong grid size | Choose **Check grid size**, count the printed rows, adjust the number and choose **Play this size**. |
| Missing page or people | Compare the cards with **Puzzle pages**. If the clues continue on another page, choose **Add Page** there. |
| Older scan | Choose **New scanner available · Compare scans** above the puzzle. **Keep Current** leaves the saved case unchanged. **Use New Scan** replaces maps, cards and rules, including manual edits. Finish any active trial first. |
| Missing person | Choose **Review Clues → Add Person** or the person-plus button in **Edit Map**. Choose a free letter, enter the name and clue, and mark the victim if needed. Existing letters and placements stay in place. |
| Wrong name, role or clue | Choose **Review Clues** beside **People**, then **All**. Edit anyone’s name, role or clue, including the victim’s. **Needs Review** shows clues the scanner flagged. Choose **Save Changes** when you finish. |
| Missing or incorrect case rule | Open **Review Clues** → **Case Rules**. Enter one rule per line, then choose **Save Changes**. Casebook shows these rules above **People**. |
| Open square marked as blocked | Choose **Edit Map → Squares → Open**, tap the square, then choose **Done**. |
| Missing objects or incorrect walls | Choose **Edit Map** or follow **Check objects** to the affected grid. |
| Errors throughout the page | Flatten the book, reduce glare and take another photo. Importing it creates a separate case. |

## Edit a map

Choose **Edit Map** above the grid. The editor’s slider starts 70% of the way toward **Map**. Casebook remembers your last setting separately from the slider you use during play. The photo button shows the printed grid and its margins. On wide windows you can keep the photo alongside the map and click it to enlarge it.

| Tool | How to use it |
| --- | --- |
| **Objects** | Search or pick a recent item. Click a square to add or replace an object. Click again with the same object to clear it. Drag to paint several squares without erasing matches. |
| **Objects → Cat** | Click where four squares meet to add a cat. Click the same crossing again to remove it. Each square keeps its own object. |
| **Walls** | Click to toggle a wall or drag along a boundary. Doors appear orange and windows blue. Choose **Finish line** for a checkered edge that keeps both squares in the same region. Use **Remove boundary** to erase an opening or finish line. At the outer edge this restores the wall. Labels hide while you work. The tag button shows them again. |
| **Regions** | Click a square to name the region along its bottom edge. R1C3 centers the name below row 1 in column 3. Click the top border for R0. Drag a name to move it, click to rename it or use the trash button to remove just the label. |
| **Squares** | Set open floor, an unidentified obstacle or a square outside the map. You can also remove just the corner marker. |
| **Capacity** | Set the number of people on a full grid. Choose **Use grid rules** to clear the override. |

**Repeated objects.** Choose an object and **Find Similar**. Select an example on the photo or use the square you just painted. Click any square to add a missed match or remove a false match. Choose **Apply** to update the current grid in one step.

**Objects that overlap or span squares.** Paint each square separately. Tables and carpets join within a room. Paint two adjacent bed, hammock or yacht squares horizontally or vertically to draw a pair as one object. Add a carpet and a foreground object in either order. Click again with the same tool to remove just that layer. Corner symbols such as Ra can share an object’s square.

**Ships.** Draw a rectangular region and give it a name such as “Sloop A” or “Merchant Ship” under **Regions**. The hull appears beneath the objects on deck. Changing the walls to a nonrectangular shape hides the hull.

**Noble rooms.** Under **Regions**, choose **Noble** and click inside the room to add a crown and purple shading. **Common** removes both. Choose **Names** to edit labels again.

Clear any play marks before blocking a square. Edits save automatically. **Undo** reverses one stroke or batch. Choose **Done** to resume play.

## Import several puzzles

Casebook groups related pages automatically. If it asks **Which photos go together?**, assign matching pages the same group number. **One case** combines all the photos. **One per photo** separates them.

**Cases → Last import** highlights cases to check and files to retry. The list clears on the next import or launch. The cases remain in the library.

## Organize and resume cases

Use the left and right arrows beside the puzzle title to move to the previous or next puzzle. They follow group and puzzle order, including cases hidden by a search or a collapsed group.

Open **Cases** and search by title, group or room name. The number beside the library name shows the total case count, even during a search. A warning triangle under a recent import tells you what to check. Casebook suggests a book when possible. Different books can share a puzzle number.

Select a group heading to collapse or expand its cases. Each library remembers which groups you collapsed, including when you open the same `.casebook` on another device. Searching temporarily expands matching groups. Clear the search to restore your saved view. **Last import** starts expanded with each new import.

Open **•••** beside a case to **Move to Group** or **Rename or Edit Group…**. You can enter a new group or clear it. **Delete…** removes the case, progress and imported photos from Casebook. Your original photos remain unchanged.

## Mac shortcuts

| Key or gesture | Action |
| --- | --- |
| ⌘O | Browse saved cases |
| A–Z | Select a person, including X |
| Minus (-) | Select the × exclusion tool |
| Secondary click | Exclude a square directly |
| 1–4 | Select triangle, circle, square or star |
| 5 | Select Nobody else |
| ⌘-click | Pencil the selected person and add Nobody else |
| 0 | Select the eraser |
| Arrow keys | Move around the grid |
| Space / Return / Delete | Pencil in / confirm / clear |
| Tab / Shift-Tab | Move to the next or previous grid |
| ⌘Z | Undo |

## For programmers and tool authors

- [Developer guide](docs/Development.md) explains how to build the app and find the relevant Swift code.
- Use the [project scripts](docs/Development.md#project-scripts) in `scripts/` to check files before sharing a release.
- Run `make` to build `bin/Casebook.app` and the five [puzzle tools](docs/Tools.md). Launch the app with `open bin/Casebook.app`.
- The [map artwork guide](Artwork/README.md) explains how to replace PNGs, recolor cars and furniture, and open the local gallery.
- [Progress and solutions](docs/Progress.md) explains how Casebook saves your moves separately from each puzzle.
- [JSON save format](docs/SaveFormat.md) explains how to create and validate a playable case independently of the photo scanner, with a complete example.
- [Recognition notes](docs/Recognition.md) describe how the scanner works and its limitations.

## License

Copyright (C) 2026 Erik Oliver

Casebook is licensed under the [Apache License, Version 2.0](LICENSE). The SPDX license identifier is `Apache-2.0`. The license covers the project’s contributions. Users supply their own puzzle material. Third-party books, artwork and puzzle pages remain subject to their respective owners’ rights.
