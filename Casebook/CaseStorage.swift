// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

enum CaseStorage {
  static func load(_ url: URL) throws -> Puzzle {
    let puzzle = try JSONDecoder().decode(Puzzle.self, from: Data(contentsOf: url))
    guard !puzzle.isLegacyDemo && !puzzle.isEmptyCase,
      url.lastPathComponent == puzzle.id.uuidString + ".json"
    else { throw CocoaError(.fileReadCorruptFile) }
    return try restoringProgress(puzzle, in: url.deletingLastPathComponent())
  }

  static func restoringProgress(_ game: Puzzle, in folder: URL) throws -> Puzzle {
    let url = SolveProgress.url(for: game.id, in: folder)
    let data: Data
    do { data = try Data(contentsOf: url) }
    catch CocoaError.fileReadNoSuchFile { return game }
    return try JSONDecoder().decode(SolveProgress.self, from: data).applying(to: game)
  }

  static func write(_ solve: SolveProgress?, for id: UUID, in folder: URL) throws {
    let url = SolveProgress.url(for: id, in: folder)
    let fm = FileManager.default
    // A reset in a shared document needs a timestamp to outrank older moves.
    if let solve, !solve.isEmpty || folder.pathExtension.lowercased() == "casebook" {
      try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try solve.saveData().write(to: url, options: .atomic)
    } else if fm.fileExists(atPath: url.path) {
      try fm.removeItem(at: url)
    }
  }

  static func save(_ game: Puzzle, replacing previous: Puzzle?, in folder: URL) throws {
    let mapChanged = previous?.definition != game.definition
    let old = try previous.map { try SolveProgress($0) }
    let solve = try SolveProgress(game)
    let priorReset = solve.isEmpty && old?.isEmpty == true && old != solve
      && FileManager.default.fileExists(atPath: SolveProgress.url(for: game.id, in: folder).path)
    let changed = solve.isEmpty ? old?.isEmpty == false || priorReset : old != solve
    if changed { try write(solve, for: game.id, in: folder) }
    guard mapChanged else { return }
    do {
      let file = folder.appending(path: game.id.uuidString + ".json")
      try game.saveData().write(to: file, options: .atomic)
    } catch {
      // Adding a page can change the roster or grid sizes in both files.
      if changed { try write(old, for: game.id, in: folder) }
      throw error
    }
  }

  // Read page references from disk so a second window's imports are protected too.
  static func delete(_ id: UUID, in folder: URL) throws -> Set<String> {
    struct Record: Decodable {
      struct Photo: Decodable { let file: String }
      let id: UUID
      let pages: [Photo]
    }
    let fm = FileManager.default
    let decoder = JSONDecoder()
    let file = folder.appending(path: id.uuidString + ".json")
    let data = try Data(contentsOf: file)
    let record = try decoder.decode(Record.self, from: data)
    guard record.id == id else { throw CocoaError(.fileReadCorruptFile) }
    // Only filenames issued by the app can be deleted, never arbitrary paths from JSON.
    var photos = Set(record.pages.map(\.file).filter {
      $0.hasSuffix(".jpg") && UUID(uuidString: String($0.dropLast(4))) != nil
    })
    let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    for url in files where url.pathExtension == "json" && url.lastPathComponent != file.lastPathComponent {
      guard !photos.isEmpty else { break }
      guard let other = try? decoder.decode(Record.self, from: Data(contentsOf: url)) else {
        // An unreadable case may still reference any of the photos.
        photos.removeAll()
        break
      }
      let shared = Set(other.pages.map { $0.file.lowercased() })
      photos = photos.filter { !shared.contains($0.lowercased()) }
    }
    try fm.removeItem(at: file)
    do { try write(nil, for: id, in: folder) }
    catch {
      try data.write(to: file, options: .atomic)
      throw error
    }
    return photos
  }
}
