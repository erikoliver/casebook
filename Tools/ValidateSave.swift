// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

// Read-only checks for independent cases and complete library documents.
@main struct ValidateSave {
  struct Issue: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
  }
  static func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw Issue(message) }
  }
  static func validate(_ url: URL, progress: URL? = nil) throws {
    let game = try JSONDecoder().decode(Puzzle.self, from: Data(contentsOf: url))
    try require(url.lastPathComponent == game.id.uuidString + ".json", "Use \(game.id).json")
    try require(!game.isLegacyDemo && !game.boards.isEmpty && !game.people.isEmpty,
                "Supply a playable board and roster")
    let ids = [game.id] + game.boards.map(\.id) + game.pages.map(\.id) + game.people.map(\.id)
    try require(Set(ids).count == ids.count, "Use distinct UUIDs")
    let roster = Set(game.people.map(\.key))
    try require(roster.count == game.people.count && roster.isSubset(of: keys),
                "Use unique uppercase A–Z keys")
    for page in game.pages {
      let file = url.deletingLastPathComponent().appendingPathComponent(page.file)
      try require(page.file == file.lastPathComponent && page.file.hasSuffix(".jpg")
        && FileManager.default.fileExists(atPath: file.path), "Missing or invalid JPEG \(page.file)")
    }
    for b in game.boards {
      try require((1...26).contains(b.rows) && (1...26).contains(b.cols)
        && b.cells.count == b.rows * b.cols, "\(b.name) has invalid dimensions or cell count")
      if let p = b.page { try require(game.pages.indices.contains(p), "Invalid page on \(b.name)") }
      for points in [b.corners, b.referenceCorners ?? []] where !points.isEmpty {
        try require(b.page != nil && points.count == 4 && points.allSatisfy {
          (0...1).contains($0.x) && (0...1).contains($0.y)
        }, "Invalid photo coordinates on \(b.name)")
      }
      for (i, c) in b.cells.enumerated() {
        let loc = "\(b.name) R\(i / b.cols + 1)C\(i % b.cols + 1)"
        try require(!c.feature.edge, "Put boundaries in edges at \(loc)")
        if c.carpetUnderneath == true {
          try require(![.floor, .carpet, .outside].contains(c.feature), "Invalid carpet layer at \(loc)")
        }
        if let marker = c.marker {
          try require((marker.cornerMarker || marker == .grass) && marker != .crown && !c.feature.cornerMarker
                      && c.feature != .outside, "Invalid or duplicate corner marker at \(loc)")
        }
        for (side, feature) in c.edges {
          try require((0...3).contains(side) && feature.edge, "Invalid edge at \(loc)")
          let r = i / b.cols + [-1, 0, 1, 0][side]
          let col = i % b.cols + [0, 1, 0, -1][side]
          if (0..<b.rows).contains(r), (0..<b.cols).contains(col) {
            let other = b.cells[r * b.cols + col]
            if other.feature != .outside && c.feature != .outside {
              try require(other.edges[(side + 2) % 4] == feature, "Unmatched edge at \(loc)")
            }
          }
        }
      }
    }
    if let progress {
      let marks = try JSONDecoder().decode(SolveProgress.self, from: Data(contentsOf: progress))
      _ = try marks.applying(to: game)
    }
    let copy = try JSONDecoder().decode(Puzzle.self, from: game.saveData())
    try require(copy == game, "Save and reload changed the case")
    print("Validated", game.title, "·", game.people.count, "people ·", game.boards.count, game.boards.count == 1 ? "grid" : "grids")
    if let warning = game.importWarning { print("Review:", warning) }
  }
  static func main() {
    do {
      try require(CommandLine.arguments.count > 1, "Supply a case JSON path")
      let args = CommandLine.arguments
      if args[1] == "--progress" {
        try require(args.count == 4, "Use casebook-validate --progress PROGRESS.json CASE.json")
        try validate(URL(fileURLWithPath: args[3]), progress: URL(fileURLWithPath: args[2]))
        return
      }
      for file in args.dropFirst() {
        let url = URL(fileURLWithPath: file)
        if LibraryPackage.isDocument(url) {
          let games = try LibraryPackage.records(in: url)
          for game in games {
            let solve = SolveProgress.url(for: game.id, in: url)
            try validate(url.appending(path: game.id.uuidString + ".json"),
                         progress: FileManager.default.fileExists(atPath: solve.path) ? solve : nil)
          }
          print("Validated", games.count, "cases in", url.lastPathComponent)
        } else {
          try validate(url)
        }
      }
    } catch {
      FileHandle.standardError.write(Data("\(error)\n".utf8))
      exit(1)
    }
  }
}
