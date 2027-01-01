// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

@main struct Solutions {
  static func main() {
    var args = CommandLine.arguments
    let document: URL?
    do { document = try LibraryPackage.takeOption(&args) }
    catch { print("Use --library FILE.casebook"); exit(64) }
    let standalone = args.dropFirst().first == "--standalone"
    if standalone { args.remove(at: 1) }
    let apply = args.dropFirst().first == "apply"
    guard document == nil || (apply && !standalone) else { exit(64) }
    guard (apply && (3...4).contains(args.count)) ||
      ((4...5).contains(args.count) && ["export", "replay"].contains(args[1])) else {
      print("""
        casebook-solutions [--standalone | --library FILE.casebook] apply FOLDER [KEY]
        casebook-solutions [--standalone] export FOLDER LIBRARY.plist|FILE.casebook [KEY]
        casebook-solutions replay FOLDER LIBRARY.plist|FILE.casebook [KEY]
        """)
      exit(64)
    }
    do {
      let folder = casebookLibrary(standalone: standalone)
      let sources = try ReviewSource.read(URL(fileURLWithPath: args[2]))
      let key = args.dropFirst(apply ? 3 : 4).first
      let selected = sources.filter { key == nil || $0.key == key }
      if apply {
        try LibraryPackage.coordinate(document ?? folder, writing: true) { destination in
          try installSolutions(selected, in: destination)
        }
      } else {
        try run(export: args[1] == "export", folder: folder, sources: selected,
                library: URL(fileURLWithPath: args[3]))
      }
    } catch {
      FileHandle.standardError.write(
        Data("Solution check failed. \(error.localizedDescription)\n".utf8))
      exit(1)
    }
  }

  static func installSolutions(_ sources: [ReviewSource], in folder: URL) throws {
    let cases = try ReviewLibrary.installed(in: folder)
    var updates = [UUID: Puzzle]()
    for source in sources {
      let file = source.pages[0].deletingPathExtension().appendingPathExtension("solution.json")
      guard FileManager.default.fileExists(atPath: file.path) else { continue }
      let matches = cases.filter { $0.sampleKey == source.key }
      guard matches.count == 1, let game = matches.first else {
        print("Expected one installed case for", source.title, "found", matches.count)
        exit(1)
      }
      let layout = try JSONDecoder().decode(SolveProgress.self, from: Data(contentsOf: file))
      let solved = try layout.applying(to: game, key: source.key)
      if solved.readyToCheck {
        let report = SolutionReport(solved)
        guard report.conflicts.isEmpty else {
          print(source.title, report.conflicts.joined(separator: " / "))
          exit(1)
        }
      }
      guard updates[game.id] == nil else { throw CocoaError(.fileReadCorruptFile) }
      updates[game.id] = solved
    }
    guard !updates.isEmpty else { print("No matching solution files"); exit(1) }
    for game in updates.values {
      try CaseStorage.write(SolveProgress(game), for: game.id, in: folder)
    }
    print("Applied", updates.count, "solutions in", folder.path)
  }

  static func run(export: Bool, folder: URL, sources: [ReviewSource], library: URL) throws {
    let package = LibraryPackage.isDocument(library)
    let cases = package ? try LibraryPackage.records(in: library)
      : try PropertyListDecoder().decode(ReviewLibrary.self, from: Data(contentsOf: library)).cases
    let decoder = JSONDecoder()
    let fm = FileManager.default
    let live = package ? cases : export ? try ReviewLibrary.installed(in: folder) : []
    var count = 0
    var failed = 0
    for source in sources {
      let url = source.pages[0].deletingPathExtension().appendingPathExtension("solution.json")
      guard
        let base = cases.first(where: {
          $0.sampleKey == source.key
        })
      else {
        if fm.fileExists(atPath: url.path) {
          print("Missing case", source.title)
          failed += 1
        }
        continue
      }
      if export {
        let candidates = live.filter { $0.sampleKey == source.key }
        if candidates.isEmpty { continue }
        guard candidates.count == 1 else {
          print("Ambiguous or invalid", source.title)
          failed += 1
          continue
        }
        let game = package ? candidates[0] : try CaseStorage.restoringProgress(candidates[0], in: folder)
        guard game.readyToCheck, game.trial == nil else { continue }
        let layout = try SolveProgress(game, key: source.key)
        let report = SolutionReport(try layout.applying(to: base, key: source.key))
        guard report.conflicts.isEmpty else {
          print("Skipped", source.title, report.conflicts.joined(separator: " / "))
          failed += 1
          continue
        }
        try (layout.saveData() + Data([10])).write(to: url, options: .atomic)
      }
      guard fm.fileExists(atPath: url.path) else { continue }
      let layout = try decoder.decode(SolveProgress.self, from: Data(contentsOf: url))
      let game = try layout.applying(to: base, key: source.key)
      count += 1
      guard game.readyToCheck else {
        print(source.title, "In progress")
        continue
      }
      let report = SolutionReport(game)
      if !report.conflicts.isEmpty { failed += 1 }
      print(
        source.title, report.headline, (report.conflicts + report.review).joined(separator: " / "))
    }
    print(count, "layouts,", failed, "failures")
    if failed > 0 || count == 0 { exit(1) }
  }
}
