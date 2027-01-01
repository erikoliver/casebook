// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

// loadPage reads from this directory during reconciliation and clue review.
let root = URL(fileURLWithPath: "/tmp/Casebook-import-\(UUID())", isDirectory: true)

@main struct ImportPuzzle {
  static func main() async {
    var files = Array(CommandLine.arguments.dropFirst())
    let document: URL?
    do { document = try LibraryPackage.takeOption(&files) }
    catch { print("Use --library FILE.casebook"); exit(64) }
    let check = files.first == "--check"
    if check { files.removeFirst() }
    guard !files.isEmpty, files.first != "--help" else {
      print("Usage: casebook-import [--library FILE.casebook] [--check] PAGE [PAGE ...]   (one puzzle, in page order)")
      exit(files.isEmpty ? 64 : 0)
    }
    let fm = FileManager.default
    do {
      try fm.createDirectory(at: root, withIntermediateDirectories: false)
    } catch {
      FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
      exit(1)
    }
    do {
      var game = Puzzle()
      for file in files {
        try autoreleasepool {
          let page = try ImportPage(scanning: Data(contentsOf: URL(fileURLWithPath: file)))
          try page.photo.write(to: root.appending(path: page.page.file))
          page.add(to: &game)
        }
      }
      game.reconcile()
      let save = root.appending(path: game.id.uuidString + ".json")
      try game.saveData().write(to: save, options: .atomic)
      let grids = game.boards.map { "\($0.rows)×\($0.cols)" }.joined(separator: ", ")
      print("\(game.title) · \(game.people.count) people · \(grids)")
      if let warning = game.importWarning { print(warning) }
      if check {
        let review = try await ClueReview.run(game, useModel: false)
        for item in review.checks {
          guard let reason = item.reason else { continue }
          print("\(item.person.name) · \(reason)")
          if let reading = item.reading { print("  \(reading)") }
        }
      }
      if let document {
        try LibraryPackage.append(game, from: root, to: document)
        try? fm.removeItem(at: root)
        print(document.appending(path: save.lastPathComponent).path)
      } else {
        print(save.path)
      }
    } catch {
      try? fm.removeItem(at: root)
      FileHandle.standardError.write(Data("Import failed. \(error.localizedDescription)\n".utf8))
      exit(1)
    }
  }
}
