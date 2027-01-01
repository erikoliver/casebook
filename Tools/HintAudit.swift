// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

// Read-only, offline audit. Neither the reference maps nor the answers are
// app resources. Produce one JSON record per case so results can be compared.
@main struct HintAudit {
  struct Result: Encodable {
    let key, group, title, kind: String
    let grids, suggestions, squares: Int
    let hint, focus, more: String
    let errors: [String]
    var followUp: String?
    var trialPrompt: String?
  }

  // Review exports omit app-local identifiers and use source filenames for
  // page images. Hints need only the board definitions and the printed text.
  static func reference(_ stem: URL) throws -> Puzzle {
    let data = try Data(contentsOf: stem.appendingPathExtension("expected.json"))
    guard let file = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      var puzzle = file["puzzle"] as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
    puzzle["pages"] = []
    puzzle["id"] = UUID().uuidString
    puzzle["mapRevision"] = file["mapRevision"]
    for key in ["people", "boards"] {
      guard let items = puzzle[key] as? [[String: Any]] else { throw CocoaError(.fileReadCorruptFile) }
      puzzle[key] = items.map { item in
        var copy = item
        copy["id"] = UUID().uuidString
        return copy
      }
    }
    return try JSONDecoder().decode(Puzzle.self, from: JSONSerialization.data(withJSONObject: puzzle))
  }

  static func answer(_ source: ReviewSource, for game: Puzzle) throws -> Puzzle {
    let url = source.pages[0].deletingPathExtension().appendingPathExtension("solution.json")
    let progress = try JSONDecoder().decode(SolveProgress.self, from: Data(contentsOf: url))
    return try progress.applying(to: game, key: source.key)
  }

  // Recheck every available alternative, even though the walk only takes the first.
  static func inspect(_ source: ReviewSource, game: Puzzle, solved: Puzzle, hints: [ClueHint],
    opening: Bool) -> Result {
    var errors = [String]()
    if opening && hints.isEmpty { errors.append("Missing opening") }
    for option in ClueHint.options(game) {
      if !option.choices.contains(where: { solved.boards[0].cells[$0].placed == option.person.key }) {
        errors.append("Ruled out the answer for " + option.person.key)
      }
    }
    func occupant(_ spot: ClueHint.Spot) -> String? {
      solved.boards[spot.board].cells[spot.cell].placed
    }
    var kind = "missing", squares = 0
    for (index, hint) in hints.enumerated() {
      let label: String, count: Int
      switch hint.action {
      case .placeOnBoard(let key, let spot):
        label = "place"
        count = 1
        if occupant(spot) != key { errors.append("Wrong board or square for " + key) }
      case .place(let key, let i):
        label = "place"
        count = 1
        if solved.boards[0].cells[i].placed != key { errors.append("Wrong placement for " + key) }
      case .cross(let cells):
        label = "cross"
        count = cells.count
        if cells.contains(where: { solved.boards[0].cells[$0].placed != nil }) { errors.append("Crossed an answer") }
      case .pencil(let key, let spots, let exclusive):
        label = exclusive ? "only" : "pencil"
        count = spots.count
        let people = spots.compactMap(occupant)
        // A later hint may only name the missing notes in a partially marked list.
        let alreadyMarked = game.boards.enumerated().contains { b, board in
          board.cells.indices.contains { i in
            let cell = board.cells[i]
            return !cell.excluded && cell.notes.contains(key) && solved.boards[b].cells[i].placed == key
          }
        }
        if !alreadyMarked && !people.contains(key) { errors.append("Shortlist misses " + key) }
        if exclusive && people.contains(where: { $0 != key }) { errors.append("Wrong restriction for " + key) }
      case .portraits(let key, let letters):
        label = "portraits"
        count = letters.count
        if let expected = solved.portraitLetters[key], !letters.contains(expected) { errors.append("Missing portrait for " + key) }
      case .review:
        label = "review"
        count = 0
      }
      if (count == 0 && (opening || label != "review")) || hint.explanation.isEmpty { errors.append("No action") }
      if index == 0 { kind = label; squares = count }
    }
    return Result(key: source.key, group: source.group, title: source.title, kind: kind,
      grids: game.boards.count, suggestions: hints.count, squares: squares,
      hint: hints.first?.title ?? "", focus: hints.first?.focus ?? "", more: hints.first?.explanation ?? "", errors: errors)
  }

  static func audit(_ source: ReviewSource, _ puzzle: Puzzle) throws -> Result {
    var game = puzzle
    for b in game.boards.indices { game.boards[b].clearMarks() }
    let hints = ClueHint.suggestions(game)
    let solved = try answer(source, for: game)
    return inspect(source, game: game, solved: solved, hints: hints, opening: true)
  }

  struct Walk: Encodable {
    let key: String
    let reusableSolution: Bool
    var steps = [Result]()
    var teachingActions = 0
    var stop = "limit"
    var errors = [String]()
  }

  // Never feed the private answer into the hint engine or use it to choose a move.
  static func walk(_ source: ReviewSource, _ puzzle: Puzzle) throws -> Walk {
    var game = puzzle.definition
    let cache = PuzzleSolver.solve(game, duration: .seconds(4))
    let solved = try answer(source, for: game)
    var report = Walk(key: source.key, reusableSolution: cache?.reusable == true)
    var history = [Puzzle]()
    for step in 1...40 {
      let hints = ClueHint.suggestions(game, solutions: cache, history: history)
      var result = inspect(source, game: game, solved: solved, hints: hints, opening: false)
      if let first = hints.first {
        result.followUp = first.followUp
        if first.isReveal { result.trialPrompt = first.trialPrompt(game) }
      }
      report.steps.append(result)
      report.errors += result.errors.map { "Step \(step) · \($0)" }
      guard let hint = hints.first else {
        report.stop = "missing"
        if step == 1 { report.errors.append("Missing opening") }
        break
      }
      if hint.isReveal { report.stop = "reveal"; break }
      let before = game
      switch hint.action {
      case .placeOnBoard(let key, let spot):
        game.mark(key, spot.board, spot.cell, commit: true)
      case .place(let key, let i):
        game.mark(key, 0, i, commit: true)
      case .cross(let cells):
        for i in cells where !game.boards[0].cells[i].excluded { game.mark(exclusionTool, 0, i) }
      case .pencil(let key, let spots, let exclusive):
        for spot in spots where exclusive || !game.boards[spot.board].cells[spot.cell].notes.contains(key) {
          game.mark(key, spot.board, spot.cell, exclusive: exclusive)
        }
      case .portraits(let key, let letters):
        if letters.count == 1 { game.portraitLetters[key] = letters[0] }
        else { report.stop = "portrait" }
      case .review: report.stop = "review"
      }
      if report.stop != "limit" { break }
      if game == before || history.contains(game) {
        report.stop = "repeat"
        report.errors.append("Step \(step) repeats a board state")
        break
      }
      history.append(before)
      report.teachingActions += 1
      if game.readyToCheck { report.stop = "complete"; break }
    }
    return report
  }

  static func main() throws {
    var args = CommandLine.arguments
    let walking = args.dropFirst().first == "--walk"
    if walking { args.remove(at: 1) }
    guard (2...3).contains(args.count) else {
      print("casebook-hint-audit [--walk] SAMPLES [LIBRARY.casebook]")
      exit(64)
    }
    let sources = try ReviewSource.read(URL(fileURLWithPath: args[1]))
    let installed = args.count == 3 ? try ReviewLibrary.installed(in: URL(fileURLWithPath: args[2])) : nil
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    var failed = false
    var seen = Set<String>()
    var stops = [String: Int]()
    var actions = 0, second = 0, earlyReveals = 0, trialPrompts = 0
    for source in sources {
      let puzzle: Puzzle
      if let installed {
        guard let match = installed.first(where: { $0.sampleKey == source.key }) else { continue }
        puzzle = match
      } else {
        puzzle = try reference(source.pages[0].deletingPathExtension())
      }
      if walking {
        let report = try walk(source, puzzle)
        print(String(decoding: try encoder.encode(report), as: UTF8.self))
        if !report.errors.isEmpty { failed = true }
        stops[report.stop, default: 0] += 1
        actions += report.teachingActions
        if report.teachingActions >= 2 { second += 1 }
        if report.teachingActions < 2 && report.stop == "reveal" { earlyReveals += 1 }
        if report.steps.last?.trialPrompt?.isEmpty == false { trialPrompts += 1 }
      } else {
        let result = try audit(source, puzzle)
        print(String(decoding: try encoder.encode(result), as: UTF8.self))
        if !result.errors.isEmpty { failed = true }
      }
      seen.insert(source.key)
    }
    if walking {
      let counts = stops.keys.sorted().map { "\($0)=\(stops[$0]!)" }.joined(separator: " ")
      let summary = "cases=\(seen.count) teachingActions=\(actions) twoOrMore=\(second) "
        + "earlyReveals=\(earlyReveals) trialPrompts=\(trialPrompts) \(counts)\n"
      FileHandle.standardError.write(Data(summary.utf8))
    }
    if seen.isEmpty || seen.count != (installed?.count ?? sources.count) {
      FileHandle.standardError.write(Data("Empty audit or unmatched cases\n".utf8))
      failed = true
    }
    if failed { exit(1) }
  }
}
