// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension Puzzle {
  // A clean copy for comparing or replacing maps without touching the solve.
  var definition: Puzzle {
    var result = self
    result.trial = nil
    result.markerGenders = [:]
    result.portraitLetters = [:]
    for i in result.people.indices {
      result.people[i].struck = false
      result.people[i].taskNote = nil
      result.people[i].mysteryRoleNote = nil
      result.people[i].presenceNote = nil
      result.people[i].rankNote = nil
      result.people[i].outlawNote = nil
      result.people[i].glyphNote = nil
    }
    for i in result.boards.indices where result.boards[i].hasMarks {
      result.boards[i].clearMarks()
    }
    return result
  }
}

// A completed solution and a partial solve use the same coordinates. Identify
// people by letter and grids by order so rescanning can generate fresh UUIDs.
struct SolveProgress: Codable, Equatable {
  struct Grid: Codable, Equatable {
    let rows, columns: Int
    var placements = [String: [Int]]()
    var regions: [String: String]?
    var notes: [String: [String]]?
    var onlyPerson: [String: String]?
    var excluded: [String]?

    private func coordinate(_ i: Int) -> String { "R\(i / columns + 1)C\(i % columns + 1)" }

    init(_ board: MapBoard) throws {
      rows = board.rows
      columns = board.cols
      guard (1...26).contains(rows), (1...26).contains(columns),
        board.cells.count == rows * columns else { throw Mismatch.grid }
      var marks = [String: [String]]()
      var restrictions = [String: String]()
      var crosses = [String]()
      var names = [String: String]()
      for (i, cell) in board.cells.enumerated() {
        if let occupant = cell.placed {
          guard placements[occupant] == nil else { throw Mismatch.placement }
          placements[occupant] = [i / columns + 1, i % columns + 1]
        }
        if !cell.notes.isEmpty { marks[coordinate(i)] = cell.notes }
        if let owner = cell.onlyPerson { restrictions[coordinate(i)] = owner }
        if cell.excluded { crosses.append(coordinate(i)) }
      }
      for label in board.labels ?? [] where label.unknown {
        if let name = label.assignment {
          let point = coordinate(board.labelCell(label))
          guard names[point] == nil else { throw Mismatch.region }
          names[point] = name
        }
      }
      notes = marks.isEmpty ? nil : marks
      onlyPerson = restrictions.isEmpty ? nil : restrictions
      excluded = crosses.isEmpty ? nil : crosses
      regions = names.isEmpty ? nil : names
    }

    var isEmpty: Bool {
      placements.isEmpty && regions == nil && notes == nil && excluded == nil && onlyPerson == nil
    }

    func apply(to board: inout MapBoard) throws {
      guard rows == board.rows, columns == board.cols,
        (1...26).contains(rows), (1...26).contains(columns),
        board.cells.count == rows * columns else { throw Mismatch.grid }
      board.clearMarks()
      for (key, point) in placements {
        guard point.count == 2, (1...rows).contains(point[0]), (1...columns).contains(point[1])
        else { throw Mismatch.placement }
        let i = (point[0] - 1) * columns + point[1] - 1
        guard board.cells[i].placed == nil else { throw Mismatch.placement }
        board.cells[i].placed = key
      }
      var marks = notes ?? [:]
      var restrictions = onlyPerson ?? [:]
      var crosses = Set(excluded ?? [])
      guard crosses.count == (excluded?.count ?? 0) else { throw Mismatch.grid }
      if !marks.isEmpty || !crosses.isEmpty || !restrictions.isEmpty {
        for i in board.cells.indices {
          let point = coordinate(i)
          if let list = marks.removeValue(forKey: point) { board.cells[i].notes = list }
          board.cells[i].onlyPerson = restrictions.removeValue(forKey: point)
          board.cells[i].excluded = crosses.remove(point) != nil
        }
        guard marks.isEmpty && crosses.isEmpty && restrictions.isEmpty else { throw Mismatch.grid }
      }
      var names = regions ?? [:]
      for (j, label) in (board.labels ?? []).enumerated() where label.unknown {
        let point = coordinate(board.labelCell(label))
        board.labels?[j].assignment = names.removeValue(forKey: point)
      }
      guard names.isEmpty else { throw Mismatch.region }
    }
  }

  struct Snapshot: Codable, Equatable {
    let grids: [Grid]
    let portraitLetters: [String: String]?
    let markerGenders: [String: MarkerGender]?
    let outlawNotes: [String: Bool]?
    let glyphNotes: [String: GlyphNote]?
    let taskNotes: [String: TaskNote]?
    let mysteryRoleNotes: [String: String]?
    let rankNotes: [String: Int]?
    let prototypeChoice: Int?
    let shipOrigin: [Int]?
    let presenceNotes: [String: Bool]?
    let struck: [String]?

    init(_ game: Puzzle) throws {
      portraitLetters = game.portraitLetters.isEmpty ? nil : game.portraitLetters
      markerGenders = game.markerGenders.isEmpty ? nil : game.markerGenders
      prototypeChoice = game.prototypeChoice
      if let i = game.frigateOrigin, let cols = game.boards.first?.cols, cols > 0 {
        shipOrigin = [i / cols + 1, i % cols + 1]
      } else { shipOrigin = nil }
      grids = try game.boards.map(Grid.init)
      var outlaws = [String: Bool]()
      var glyphs = [String: GlyphNote]()
      var tasks = [String: TaskNote]()
      var ranks = [String: Int]()
      var roles = [String: String]()
      var presence = [String: Bool]()
      var crossed = [String]()
      for person in game.people {
        outlaws[person.key] = person.outlawNote
        glyphs[person.key] = person.glyphNote
        tasks[person.key] = person.taskNote
        ranks[person.key] = person.rankNote
        roles[person.key] = person.mysteryRoleNote
        presence[person.key] = person.presenceNote
        if person.struck { crossed.append(person.key) }
      }
      outlawNotes = outlaws.isEmpty ? nil : outlaws
      glyphNotes = glyphs.isEmpty ? nil : glyphs
      taskNotes = tasks.isEmpty ? nil : tasks
      rankNotes = ranks.isEmpty ? nil : ranks
      mysteryRoleNotes = roles.isEmpty ? nil : roles
      presenceNotes = presence.isEmpty ? nil : presence
      struck = crossed.isEmpty ? nil : crossed
      try validate(for: game)
    }

    func validate(for game: Puzzle) throws {
      guard grids.count == game.boards.count else { throw Mismatch.grid }
      let roster = Set(game.people.map(\.key))
      if let letters = portraitLetters {
        guard Set(letters.keys).isSubset(of: roster), Set(letters.values).count == letters.count,
          Set(letters.values).isSubset(of: game.portraitKeys) else { throw Mismatch.person }
      }
      let crossed = Set(struck ?? [])
      guard roster.count == game.people.count, crossed.count == (struck?.count ?? 0),
        (markerGenders ?? [:]).keys.allSatisfy(symbols.contains),
        crossed.isSubset(of: roster),
        (outlawNotes ?? [:]).keys.allSatisfy(roster.contains),
        (glyphNotes ?? [:]).keys.allSatisfy(roster.contains),
        (mysteryRoleNotes ?? [:]).keys.allSatisfy(roster.contains),
        (rankNotes ?? [:]).keys.allSatisfy(roster.contains),
        (presenceNotes ?? [:]).keys.allSatisfy(roster.contains),
        (taskNotes ?? [:]).keys.allSatisfy(roster.contains) else { throw Mismatch.person }
      if let ranks = rankNotes {
        guard Set(ranks.values).count == ranks.count, ranks.values.allSatisfy({ (1...9).contains($0) })
        else { throw Mismatch.person }
      }
      let allowed = roster.union(symbols)
      var occupied = Set<String>()
      for grid in grids {
        guard (grid.onlyPerson ?? [:]).values.allSatisfy({ $0.isEmpty || roster.contains($0) })
        else { throw Mismatch.person }
        for key in grid.placements.keys {
          guard allowed.contains(key), occupied.insert(key).inserted else { throw Mismatch.placement }
        }
        for marks in (grid.notes ?? [:]).values {
          guard Set(marks).count == marks.count, marks.allSatisfy(allowed.contains)
          else { throw Mismatch.person }
        }
      }
    }

    func apply(to game: inout Puzzle) throws {
      try validate(for: game)
      game.portraitLetters = portraitLetters ?? [:]
      game.markerGenders = markerGenders ?? [:]
      for i in game.people.indices {
        let key = game.people[i].key
        game.people[i].struck = struck?.contains(key) == true
        game.people[i].taskNote = taskNotes?[key]
        game.people[i].mysteryRoleNote = mysteryRoleNotes?[key]
        game.people[i].rankNote = rankNotes?[key]
        game.people[i].presenceNote = presenceNotes?[key]
        game.people[i].outlawNote = outlawNotes?[key]
        game.people[i].glyphNote = glyphNotes?[key]
      }
      for i in game.boards.indices { try grids[i].apply(to: &game.boards[i]) }
      if let origin = shipOrigin {
        guard origin.count == 2, let map = game.boards.first,
          origin[0] > 0, origin[0] <= map.rows, origin[1] > 0, origin[1] <= map.cols,
          game.moveFrigate(to: (origin[0]-1)*map.cols + origin[1]-1) else { throw Mismatch.grid }
      }
      if let prototypeChoice, !game.choosePrototype(prototypeChoice) { throw Mismatch.grid }
    }
  }

  enum Mismatch: LocalizedError {
    case identity, grid, placement, person, region
    var errorDescription: String? {
      switch self {
      case .identity: return "The progress file has the wrong case key or format version."
      case .grid: return "The progress file does not match the grid dimensions."
      case .placement: return "A placement is duplicated or outside the puzzle."
      case .person: return "The progress file does not match the roster."
      case .region: return "A region assignment does not match a question mark on the map."
      }
    }
  }

  static func url(for id: UUID, in root: URL) -> URL {
    root.appending(path: "Progress", directoryHint: .isDirectory)
      .appending(path: id.uuidString + ".solution.json")
  }

  let version: Int
  let key: String
  let current: Snapshot
  let trial: Snapshot?

  var grids: [Grid] { current.grids }
  var outlawNotes: [String: Bool]? { current.outlawNotes }
  var taskNotes: [String: TaskNote]? { current.taskNotes }
  var struck: [String]? { current.struck }
  var isEmpty: Bool {
    trial == nil && current.portraitLetters == nil && current.markerGenders == nil && current.shipOrigin == nil && current.prototypeChoice == nil && grids.allSatisfy(\.isEmpty) && outlawNotes == nil && taskNotes == nil
      && current.glyphNotes == nil && current.rankNotes == nil && current.mysteryRoleNotes == nil && current.presenceNotes == nil && struck == nil
  }

  init(_ game: Puzzle, key: String? = nil) throws {
    version = 1
    self.key = key ?? game.id.uuidString
    current = try Snapshot(game)
    trial = game.trial?.snapshot
    // Never write a trial that can no longer roll back after a map edit.
    _ = try game.trial?.restoring(game)
  }

  func applying(to original: Puzzle, key: String? = nil) throws -> Puzzle {
    guard version == 1, self.key == (key ?? original.id.uuidString) else { throw Mismatch.identity }
    var game = original
    game.trial = nil
    if let trial {
      try trial.apply(to: &game)
      game.trial = try Trial(game)
    }
    try current.apply(to: &game)
    return game
  }

  // Store current marks at the top level, using the same fields inside "trial".
  private enum CodingKeys: String, CodingKey { case version, key, trial }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    version = try container.decode(Int.self, forKey: .version)
    key = try container.decode(String.self, forKey: .key)
    trial = try container.decodeIfPresent(Snapshot.self, forKey: .trial)
    current = try Snapshot(from: decoder)
  }

  func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(version, forKey: .version)
    try container.encode(key, forKey: .key)
    try container.encodeIfPresent(trial, forKey: .trial)
    try current.encode(to: encoder)
  }

  func saveData() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(self)
  }
}

// Rollback restores marks only. Map edits made during a trial stay with the case.
struct Trial: Equatable {
  let snapshot: SolveProgress.Snapshot
  private let boardIDs: [UUID]

  init(_ game: Puzzle) throws {
    snapshot = try SolveProgress.Snapshot(game)
    boardIDs = game.boards.map(\.id)
  }

  func original(_ board: MapBoard) -> MapBoard? {
    guard let index = boardIDs.firstIndex(of: board.id) else { return nil }
    var copy = board
    do {
      try snapshot.grids[index].apply(to: &copy)
      return copy
    } catch { return nil }
  }

  func restoring(_ game: Puzzle) throws -> Puzzle {
    var copy = game
    try snapshot.apply(to: &copy)
    copy.trial = nil
    return copy
  }
}
