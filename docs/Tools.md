# Casebook tools

Build Casebook for **My Mac** in Xcode. Xcode puts five programs in `bin/` so you can work with puzzles from Terminal. To check what you’re about to share, see [Project scripts](Development.md#project-scripts).

| What do you want to do? | Tool |
| --- | --- |
| See what Casebook reads from one puzzle | [ImportPuzzle](#importpuzzle) |
| Check a saved case for mistakes in the file | [ValidateSave](#validatesave) |
| Scan a set of puzzles or refresh a test library | [BuildReview](#buildreview) |
| Check a reference answer, export a solve or replace progress | [Solutions](#solutions) |
| Check opening hints or follow hint sequences against saved answers | [HintAudit](#hintaudit) |

Open Terminal in the folder that contains `Casebook.xcodeproj`. If you only need the tools, run `make tools`. Git ignores the programs in `bin/`.

Replace `/path/to/…` with your own file names. Keep the quotes around paths with spaces. Your Mac can clear files in `/tmp`, so copy anything you want to keep to a private folder.

## Library documents

All five programs in `bin/` support [Casebook libraries](SaveFormat.md#library-documents). Close the document on your devices and wait for iCloud Drive to finish before using a command that writes to it. Use a private test copy. Commands that read a package take its path as an argument. Commands that write to a package take `--library FILE.casebook`. You can drag a library from Finder into Terminal to insert its actual path.

```zsh
library="$HOME/Library/Mobile Documents/com~apple~CloudDocs/Casebook/Testing.casebook"
samples="/path/to/Samples"
bin/casebook-validate "$library"
bin/casebook-solutions replay "$samples" "$library"
```

The two checks above leave the library unchanged. Replay requires matching sample keys and [reference solutions](ReviewFiles.md). The following commands change the named library or sample folder. Run only the ones you need.

| Operation | Command |
| --- | --- |
| Create or refresh a sample document from scans | `bin/casebook-review --library "$library" "$samples"` |
| Refresh it from a previously built plist | `bin/casebook-review --library "$library" --install /tmp/example.plist` |
| Replace one sample map | `bin/casebook-review --library "$library" --replace demo-1 "$samples"` |
| Append one photographed puzzle or create a new document | `bin/casebook-import --library "$library" "/path/to/page.jpg"` |
| Overwrite matching progress with saved answers | `bin/casebook-solutions --library "$library" apply "$samples"` |
| Export completed answers to the private sample folder | `bin/casebook-solutions export "$samples" "$library"` |

A normal document refresh keeps progress, case IDs and unrelated cases. It can replace manual map edits for matched sample keys. `--reset` discards all previous cases and progress. The tools do not follow the document the app last opened. Review installs and solution writes default to the [sandboxed local library](SaveFormat.md#validate-and-open-on-a-mac). Use `--standalone` immediately after the program name to target the unsandboxed local library. Choose either `--standalone` or `--library`. A review plist is a temporary snapshot of cases and JPEG bytes without player progress. Renaming a plist to `.casebook` cannot turn it into a document.

## ImportPuzzle

Use [ImportPuzzle.swift](../Tools/ImportPuzzle.swift) to see how Casebook reads **one puzzle** without adding it to your library.

Give the tool one photo, or list all pages of the same puzzle in order. Add `--check` to read the clue cards a second time and report differences. The tool keeps the first reading.

```zsh
bin/casebook-import "/path/to/page.jpg"
bin/casebook-import --check "/path/to/page-1.jpg" "/path/to/page-2.jpg"
```

Look for the title, number of people, grid sizes and any warnings. The last line tells you where to find the saved case (`.json`). The page photos are in the same folder. Without `--library`, each run creates its own folder under `/tmp`. With `--library`, a successful scan appends a new case or creates a new document. The last line then points inside that package. ImportPuzzle reads the images directly and ignores sample corrections. Run `bin/casebook-import --help` to see the syntax.

## ValidateSave

Use [ValidateSave.swift](../Tools/ValidateSave.swift) after creating or editing a case file. Try the included example first.

```zsh
bin/casebook-validate docs/examples/EF9A40EC-1195-4923-8F25-120794C299BD.json
```

You can pass several case paths or `.casebook` paths in one invocation. Keep any referenced photos beside their case files. A document check loads all its cases and matching progress, including trials. A direct case check reads only the case unless you also supply `--progress`. The validator expects an installed [case definition](SaveFormat.md#case). Use the [review workflow](ReviewFiles.md) for expected files, diffs and sample solutions.

The tool checks the file name, people, grids, photo references and shared walls. It verifies that referenced JPEG files exist without evaluating image quality. It also checks that saving and reopening the case preserves it. Your files stay unchanged.

- **Validated** means the file passed those checks. You still need to compare the puzzle with the original page.
- **Review** points out something worth checking even though the file passed.
- If the tool stops with an error, fix the first problem it names and run it again. See [how to edit and open a case](SaveFormat.md#validate-and-open-on-a-mac).

To check [progress](Progress.md) against a local puzzle, give the progress file first and the case file second. Run this example from the project folder after you copy the Gallery case into the app and make a move.

```zsh
library="$HOME/Library/Containers/net.valdemar.casebook/Data/Library/Application Support/Casebook"
id=EF9A40EC-1195-4923-8F25-120794C299BD
bin/casebook-validate --progress "$library/Progress/$id.solution.json" "$library/$id.json"
```

## BuildReview

Use [BuildReview.swift](../Tools/BuildReview.swift) to load a folder of puzzles for development. Put JPEG or PNG images and their [correction files](Development.md#sample-map-overrides) together. For example, keep `Puzzle 1.jpg` and `Puzzle 1.diff.json` in the same folder. BuildReview reads the diff. The [reviewed target](ReviewFiles.md) and private answer remain separate inputs for comparison and replay.

> [!NOTE]
> Quit Casebook before you refresh the library. By default the tool replaces maps and photos and keeps your progress. Use `--build-only` to create a plist without changing the library.

```zsh
bin/casebook-review "/path/to/Samples"
```

The tool builds a new library file in `/tmp`, prints its name, then matches each puzzle by key and keeps its local ID. You can change the title or reorder the puzzle list without losing moves. Launch Casebook normally and open **Cases**. If you have a Samples folder at the root of this project, you can run `bin/casebook-review` with no arguments.

| What you want to do | Command |
| --- | --- |
| Discard the entire library and start fresh | `bin/casebook-review --reset "/path/to/Samples"` |
| Rescan one puzzle and keep its progress | `bin/casebook-review --replace demo-1 "/path/to/Samples"` |
| Build a plist and leave the app library alone | `bin/casebook-review --build-only "/path/to/Samples"` |
| Test the scanner without corrections | `bin/casebook-review --build-only --raw "/path/to/Samples"` |
| Refresh from a plist and keep progress | `bin/casebook-review --install "/tmp/Casebook-Testing-….plist"` |

**What happens to my progress?** A rebuild and `--install` both keep your progress files, including active trials. If a puzzle has progress and the scan misses it or the new map can’t accept its marks, the tool keeps the previous map and photos, prints the reason and refreshes the rest. In a local library it removes unmatched cases without progress. In a `.casebook` document it retains all unmatched cases. Save any map edits you want to keep in the correction files before rebuilding.

**Start over.** Use `--reset` with a folder or with `--install` to replace the whole library and erase all progress. You can’t combine `--reset` with `--replace` or `--build-only`.

**Replace one puzzle.** Quit Casebook and use `--replace` with the key from the puzzle list. The tool rebuilds that case and its photos from the source, including any corrections. It keeps the installed case ID and leaves the progress file alone. If the new grids or roster cannot accept the marks, the tool stops before changing the case. Use `--raw` with `--replace` to try the scan without corrections.

Use the actual plist path the tool printed. A raw scan reports the recognized title, reference grid count, grid sizes and any pages it would split into separate cases. It lists puzzles it could not read and continues with the others. A normal build stops on an error before replacing the library.

Use `--build-only` by itself or with `--raw`. It cannot be combined with a destination, `--replace`, `--install` or `--reset`. Using `--raw` alone still installs the scan. The `--install` option reads a finished plist, so it cannot take `--raw` or `--replace`. See `bin/casebook-review --help` for the accepted combinations.

### How the tool groups photos

For one photo per puzzle, you can use a folder of images alone. The tool uses the filename without its extension as the title and key, and the folder name as the group. A correction file can supply a title, group and key. With `--raw`, only the key is read from that header.

For puzzles with several pages, put a list called `!manifest.tsv` beside the images. The tool uses only the rows in that list, in order. Use a tab between columns. Include the heading row and add more page columns as needed.

```text
Key	Group	Title	Page 1	Page 2
demo-1	Examples	Practice puzzle	First.jpg	Second.jpg
demo-2	Examples	Another puzzle	Third.jpg
```

You can also pass the manifest path directly. Give each puzzle a unique key. Keep that key when you rename the puzzle. List each photo once, in reading order, without gaps between page columns. Name the [review files](ReviewFiles.md) after the first photo, such as `First.expected.json`, `First.diff.json` and `First.solution.json`. A manifest supplies the title, group and key even in raw mode. BuildReview scans all listed rows. For book-only scanner benchmarks, pass a manifest that includes just the book cases.

## Solutions

Use [Solutions.swift](../Tools/Solutions.swift) with the same folder or manifest you gave BuildReview. Choose `replay` for a read-only check. Keep reference solutions in private storage.

| Command | Source | Destination |
| --- | --- | --- |
| `replay` | Sample solutions and a review plist or document | Terminal report only |
| `export` | Completed progress in a document, or local progress matched to a review plist | Private sample folder |
| `apply` | Sample solutions, including unfinished layouts | Progress in a local library or the document selected by `--library` |

For `export` and `replay`, pass the plist or document as the positional argument after the sample folder. With a plist, `export` uses the local library for the actual moves. Place `--standalone` before `export` if you need the unsandboxed library. Pass a sample key last to restrict any of the three commands to one puzzle.

**Apply known answers.** Quit Casebook, then run this command. The tool matches each puzzle by its sample key and replaces only its [progress file](Progress.md). It checks that unfinished saves fit the grid and roster and runs the solution checks when everyone has a placement. It leaves puzzles without a solution file alone. Reopen Casebook to see the results.

```zsh
bin/casebook-solutions apply "/path/to/Samples"
```

**Check answers without changing the library.** Use the plist path that BuildReview printed. Read the messages above the final count. Some clues may still need a person to check them even when the tool reports zero failures.

```zsh
bin/casebook-solutions replay "/path/to/Samples" "/tmp/Casebook-Testing-….plist"
```

**Export completed layouts.** This command writes each answer beside the first photo and **replaces any existing solution file**. The tool skips unfinished cases, active trials and answers that conflict with the rules it can check.

```zsh
bin/casebook-solutions export "/path/to/Samples" "/tmp/Casebook-Testing-….plist" demo-1
```

The last example selects one puzzle by key. Leave off `demo-1` to export all matching layouts. The tool also replays the exported layouts. An unfinished layout reports **In progress**. A run with no matching layouts or a failed check exits with an error.

## HintAudit

Run `make bin/casebook-hint-audit` to build the read-only audit. Supply a review folder with a manifest, reviewed maps and saved solutions. Add a library path to check its installed cases against those answers instead.

```sh
bin/casebook-hint-audit /path/to/Samples > /tmp/hints.jsonl
bin/casebook-hint-audit /path/to/Samples /path/to/Library.casebook > /tmp/library-hints.jsonl
```

Each line describes one case with all its grids cleared in memory. The tool generates suggestions before loading the answer. It checks every proposed placement, cross, shortlist and Nobody else restriction, and verifies that each candidate list includes the reference placement. A missing opening, unmatched library case or answer conflict produces a nonzero exit status. Matching one saved answer does not establish uniqueness. Keep the reports private because they include puzzle text and hints.

To check what happens after following the first hint, run the same tool with `--walk`.

```sh
bin/casebook-hint-audit --walk /path/to/Samples > /tmp/hint-walk.jsonl
```

Each walk starts with a clean puzzle and gives the solver four seconds to prepare a result. The saved answer is used only for verification. At each step the audit checks all suggestions against that answer and applies the first teaching action in memory. It adds all suggested pencil marks, including reservations, without toggling off existing notes. It keeps a history of these moves just as the app does.

Each case records `steps`, `teachingActions` and a `stop` reason. The walk ends when the grid is ready to check (`complete`), the user is offered an optional answer (`reveal`), no hint is available (`missing`), the user needs to make a decision (`review` or `portrait`), a state repeats (`repeat`), or 40 actions have been applied (`limit`). A repeat also produces a nonzero exit status. The steps include intermediate clues (`followUp`) and trial suggestions (`trialPrompt`) when present. A trial suggestion counts as a stop before the reveal, and the audit never accepts the answer.

The summary on standard error counts cases reaching at least two teaching actions, cases offering a reveal before then and cases showing a trial prompt. Solver timeouts can affect the counts.
