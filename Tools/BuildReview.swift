// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

let root = URL(fileURLWithPath: "/tmp/Casebook-review-\(UUID())", isDirectory: true)

@main struct BuildReview {
  static func main() async {
    do {
      try await run()
    } catch {
      FileHandle.standardError.write(Data("Review failed: \(error.localizedDescription)\n".utf8))
      exit(1)
    }
  }

  static func run() async throws {
    var args = Array(CommandLine.arguments.dropFirst())
    let help = """
      casebook-review [--standalone] [--reset] [--raw] [FOLDER]
      casebook-review [--standalone] [--raw] --replace KEY [FOLDER]
      casebook-review --build-only [--raw] [FOLDER]
      casebook-review [--standalone] [--reset] --install LIBRARY.plist
      --library FILE.casebook selects a document for refresh, --install or --replace.
      Default: build a fresh plist in /tmp and refresh maps and photos by key.
      Keep progress by default. --reset discards all existing cases and progress.
      Pass a folder with images and optional !manifest.tsv, or the manifest itself.
      --standalone targets a build that runs outside App Sandbox.
      --raw scans the images without applying corrections.
      """
    if args == ["--help"] { print(help); return }
    func take(_ flag: String) -> Bool {
      guard let i = args.firstIndex(of: flag) else { return false }
      args.remove(at: i)
      return true
    }
    let document = try LibraryPackage.takeOption(&args)
    let buildOnly = take("--build-only")
    let standalone = take("--standalone")
    let installOnly = take("--install")
    let raw = take("--raw")
    let reset = take("--reset")
    var replacement: String?
    if args.first == "--replace" {
      guard !buildOnly, !installOnly, !reset, args.count >= 2, !args[1].hasPrefix("-") else { print(help); exit(64) }
      replacement = args[1]
      args.removeFirst(2)
    }
    guard document == nil || (!standalone && !buildOnly), args.count <= 1, args.first?.hasPrefix("-") != true,
      !installOnly || (!raw && !buildOnly && args.count == 1),
      !(buildOnly && (standalone || reset)) else {
      print(help)
      exit(64)
    }
    let fm = FileManager.default
    let folder = document ?? casebookLibrary(standalone: standalone)
    if !buildOnly && replacement == nil {
      if reset {
        print("WARNING: This will discard all cases and progress at \(folder.path). Quit Casebook first.")
      } else {
        print("Refreshing maps and photos at \(folder.path), keeping progress. Quit Casebook first.")
      }
      fflush(stdout)
    }
    let decoder = PropertyListDecoder()
    if installOnly {
      let file = URL(fileURLWithPath: args[0])
      let library = try decoder.decode(ReviewLibrary.self, from: Data(contentsOf: file))
      try library.publish(at: folder, reset: reset)
      print("Updated library in \(folder.path)")
      return
    }
    let manifest = args.first.map { URL(fileURLWithPath: $0) }
      ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appending(path: "../Samples").standardizedFileURL
    let sources = try ReviewSource.read(manifest, raw: raw)
    try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: root) }
    if let key = replacement {
      guard let index = sources.firstIndex(where: { $0.key == key }) else {
        print("Unknown puzzle key", key)
        exit(1)
      }
      let result = try build(sources[index], number: index + 1, raw: raw)
      try LibraryPackage.coordinate(folder, writing: true) { destination in
        try ReviewLibrary.replaceCase(result.game, photos: result.photos, in: destination)
      }
      print("Replaced", key, "in", folder.path)
      return
    }
    let destination = URL(fileURLWithPath: "/tmp/Casebook-Testing-\(UUID()).plist")
    var library = ReviewLibrary()
    print("Building \(sources.count) cases from \(manifest.path)")
    fflush(stdout)
    // Limit concurrent scans and restore manifest order after the workers finish.
    var skipped = 0
    try await withThrowingTaskGroup(of: ResultCase?.self) { group in
      var next = 0
      func enqueue() {
        let index = next
        next += 1
        group.addTask {
          let source = sources[index]
          do {
            return try autoreleasepool {
              try build(source, number: index + 1, raw: raw)
            }
          } catch {
            if raw {
              print("Skipped", source.title, error.localizedDescription)
              return nil
            }
            throw NSError(domain: "BuildReview", code: 1, userInfo: [
              NSLocalizedDescriptionKey: "\(source.title): \(error.localizedDescription)"
            ])
          }
        }
      }
      for _ in 0..<min(4, sources.count) { enqueue() }
      for try await result in group {
        if next < sources.count { enqueue() }
        guard let result else { skipped += 1; continue }
        library.cases.append(result.game)
        library.photos.merge(result.photos) { first, _ in first }
        print("\(library.cases.count)/\(sources.count)", result.game.title,
              result.game.people.count, result.game.boards.map { "\($0.rows)×\($0.cols)" },
              result.game.importWarning ?? "")
        fflush(stdout)
      }
    }
    if skipped > 0 { print("Raw scan skipped \(skipped) of \(sources.count) cases.") }
    library.cases.sort { ($0.sampleNumber ?? 0) < ($1.sampleNumber ?? 0) }
    guard !library.cases.isEmpty,
      library.photos.count == library.cases.flatMap(\.pages).count,
      Set(library.cases.map(\.id)).count + skipped == sources.count
    else { throw CocoaError(.fileReadCorruptFile) }
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    let data = try encoder.encode(library)
    try data.write(to: destination, options: .withoutOverwriting)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
    let verified = try decoder.decode(ReviewLibrary.self, from: Data(contentsOf: destination))
    print("Built \(verified.cases.count) cases and \(verified.photos.count) images: \(destination.path)")
    if !buildOnly {
      try verified.publish(at: folder, reset: reset)
      print("Updated library in \(folder.path)")
    } else {
      try verified.writeLibrary(to: root.appending(path: "check"))
    }
  }

  struct ResultCase {
    var game = Puzzle()
    var photos = [String: Data]()
  }

  static func build(_ source: ReviewSource, number: Int, raw: Bool) throws -> ResultCase {
    let diff = raw ? nil : try SampleDiff.read(source)
    var game = Puzzle()
    var photos = [String: Data]()
    if let diff, let base = diff.base {
      // Some page layouts cannot produce a usable grid or roster from a scan.
      // A single page may contain several independent boards.
      guard source.pages.count == 1, !diff.grids.isEmpty,
        Set(base.people.map(\.key)).count == base.people.count
      else { throw CocoaError(.fileReadCorruptFile) }
      let filename = UUID().uuidString + ".jpg"
      let data = try Data(contentsOf: source.pages[0])
      guard data.starts(with: [0xff, 0xd8]) else { throw CocoaError(.fileReadCorruptFile) }
      photos[filename] = data
      game.pages = [Page(file: filename, text: base.pageText)]
      game.people = base.people
      game.title = source.title
      game.sourceTitle = base.sourceTitle ?? source.title
      game.mapRevision = Puzzle.currentMapRevision
      func valid(_ points: [CGPoint]) -> Bool {
        points.count == 4 && points.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) }
      }
      game.boards = try diff.grids.map { grid in
        let single = diff.grids.count == 1
        let corners = single ? base.corners : grid.corners
        let sheet = single ? base.referenceCorners : grid.referenceCorners
        guard (1...26).contains(grid.rows), (1...26).contains(grid.columns),
          let corners, valid(corners), sheet.map(valid) ?? true
        else { throw CocoaError(.fileReadCorruptFile) }
        var map = MapBoard(source.title, grid.rows, grid.columns)
        map.page = 0
        map.corners = corners
        map.referenceCorners = sheet
        map.partitioned = grid.partitioned ?? !(grid.labels ?? []).isEmpty
        map.manuallyEdited = true
        return map
      }
    } else {
      var scanned = [ImportPage]()
      for url in source.pages {
        let page = try ImportPage(scanning: Data(contentsOf: url))
        if raw { scanned.append(page) }
        try page.photo.write(to: root.appending(path: page.page.file))
        photos[page.page.file] = page.photo
        page.add(to: &game)
      }
      game.sourceTitle = game.title
      game.title = source.title
      game.grouping = source.group
      game.reconcile()
      if raw {
        let references = game.boards.filter { $0.referenceCorners != nil }.count
        let split = ImportPlan(scanned).cases.count != 1
        print(source.key, "recognized", game.sourceTitle ?? "", "reference grids", references,
              "of", game.boards.count, split ? "pages split across cases" : "")
      }
    }
    game.grouping = source.group
    game.sampleNumber = number
    game.sampleKey = source.key
    try diff?.apply(source, to: &game)
    for b in game.boards.indices { game.boards[b].closePerimeter() }
    guard !game.boards.isEmpty, !game.people.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    return ResultCase(game: game, photos: photos)
  }
}

// Local annotations belong to the test pack. Keep ordinary scans independent.
private struct SampleDiff: Decodable {
  struct Base: Decodable {
    let corners: [CGPoint]?
    let referenceCorners: [CGPoint]?
    let sourceTitle: String?
    let people: [Person]
    let pageText: String
  }
  let base: Base?
  struct Grid: Decodable {
    let rows, columns: Int
    let corners, referenceCorners: [CGPoint]?
    let partitioned: Bool?
    let cats: [Int]?
    let objectsConfirmed: Bool?
    let sizeConfirmed: Bool?
    let labels: [AreaLabel]?
    let name: String?
  }
  struct Change: Decodable {
    let board, row, column: Int
    let field, before, after: String
  }
  let version: Int
  let key, group, title: String
  let grids: [Grid]
  let changes: [Change]
  struct Rename: Decodable {
    let board: Int
    let before, after: String
  }
  let renames: [Rename]?
  struct PersonName: Decodable {
    let key, before, after: String
  }
  let personNames: [PersonName]?
  let roles: [String: String]?
  let portraitTraits: [String: [String: Bool]]?
  struct Clue: Decodable {
    let key, name, before, after: String
  }
  let clues: [Clue]?
  let rules: String?

  static func read(_ source: ReviewSource) throws -> Self? {
    let url = source.pages[0].deletingPathExtension().appendingPathExtension("diff.json")
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    let diff = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    guard diff.version == 1, diff.key == source.key,
      diff.group == source.group, diff.title == source.title
    else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path]) }
    return diff
  }

  func apply(_ source: ReviewSource, to game: inout Puzzle) throws {
    let diff = self
    let url = source.pages[0].deletingPathExtension().appendingPathExtension("diff.json")
    func invalid(_ reason: String) -> CocoaError {
      CocoaError(.fileReadCorruptFile, userInfo: [
        NSFilePathErrorKey: url.path, NSLocalizedDescriptionKey: reason
      ])
    }
    guard diff.grids.count == game.boards.count,
      zip(diff.grids, game.boards).allSatisfy({ $0.rows == $1.rows && $0.columns == $1.cols })
    else { throw invalid("Wrong version, case or grid dimensions") }

    if let rules = diff.rules { game.rules = rules }
    for (i, grid) in diff.grids.enumerated() {
      if let name = grid.name {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
          throw invalid("Blank grid name")
        }
        game.boards[i].name = name
        game.boards[i].manuallyEdited = true
      }
      if let cats = grid.cats {
        guard Set(cats).count == cats.count, cats.allSatisfy({
          $0 >= grid.columns && $0 < grid.rows * grid.columns && $0 % grid.columns != 0
        }) else { throw invalid("Invalid cat crossing on board \(i + 1)") }
        game.boards[i].cats = cats.sorted()
        game.boards[i].manuallyEdited = true
      }
      if let labels = grid.labels {
        guard labels.allSatisfy({
          (0..<1).contains($0.x) && (0..<1).contains($0.y)
            && (0...grid.rows).contains($0.line ?? 0)
            && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else { throw invalid("Invalid region labels on board \(i + 1)") }
        game.boards[i].labels = labels.map { label in
          var result = label
          result.manuallyNamed = true
          return result
        }
        game.boards[i].manuallyEdited = true
      }
      if let confirmed = grid.objectsConfirmed { game.boards[i].objectsConfirmed = confirmed }
      guard grid.sizeConfirmed == true else { continue }
      game.boards[i].uncertain = false
      print(diff.key, "confirmed board", i + 1, "size", grid.rows, "×", grid.columns)
    }

    let sides = ["top", "right", "bottom", "left"]
    var seen = Set<String>()
    for c in diff.changes {
      let location = "\(c.board) R\(c.row)C\(c.column) \(c.field)"
      guard c.board > 0, c.board <= game.boards.count else { throw invalid(location) }
      let b = c.board - 1
      var map = game.boards[b]
      guard c.row >= (c.field == "region" ? 0 : 1), c.row <= map.rows, c.column > 0, c.column <= map.cols,
        seen.insert(location).inserted
      else { throw invalid(location) }
      let i = (max(1, c.row) - 1) * map.cols + c.column - 1
      if c.field == "orientation" {
        guard [c.before, c.after].allSatisfy({ $0 == "none" || ObjectDirection(rawValue: $0) != nil })
        else { throw invalid(location) }
        map.cells[i].orientation = ObjectDirection(rawValue: c.after)
        map.manuallyEdited = true
        game.boards[b] = map
        continue
      }
      if c.field == "carpet" {
        guard ["none", "carpet"].contains(c.before), ["none", "carpet"].contains(c.after),
          map.cells[i].feature != .outside else { throw invalid(location) }
        map.cells[i].hasCarpet = c.after == "carpet"
        map.manuallyEdited = true
        game.boards[b] = map
        continue
      }
      if c.field == "area" {
        guard let kind = AreaKind(rawValue: c.after),
          c.before == "none" || AreaKind(rawValue: c.before) != nil,
          map.cells[i].feature != .outside else { throw invalid(location) }
        let room = map.room(containing: i)
        guard let anchor = room.min(), seen.insert("area \(c.board) \(anchor)").inserted
        else { throw invalid(location) }
        map.setRegionType(kind, at: i)
        map.manuallyEdited = true
        game.boards[b] = map
        continue
      }
      if c.field == "region" {
        let labels = map.labels ?? []
        let matches = labels.indices.filter {
          map.labelCell(labels[$0]) == i && (labels[$0].line ?? (i / map.cols + 1)) == c.row
        }
        guard matches.count <= 1,
          !c.after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw invalid(location) }
        if let j = matches.first {
          guard labels[j].text == c.before || labels[j].text == c.after else {
            throw invalid("Unexpected name at " + location)
          }
          if c.after == "none" {
            map.labels?.remove(at: j)
          } else {
            map.labels?[j].text = c.after
            map.labels?[j].manuallyNamed = true
          }
        } else if c.after != "none" {
          guard map.cells[i].feature != .outside else { throw invalid(location) }
          map.addRegionName(c.after, at: i, line: c.row)
        }
        map.manuallyEdited = true
        game.boards[b] = map
        continue
      }
      let side = sides.firstIndex(of: c.field)
      func value(_ name: String) throws -> Feature? {
        if name == "none" && (side != nil || c.field == "marker") { return nil }
        guard let f = Feature(rawValue: name) else { throw invalid(location) }
        if side != nil && f.edge { return f }
        if c.field == "marker" && (f.cornerMarker || f == .grass) && f != .crown { return f }
        if c.field == "feature" && f != .cat && !f.edge && !f.cornerMarker { return f }
        throw invalid(location)
      }
      let before = try value(c.before)
      let after = try value(c.after)
      let current: Feature?
      if let side {
        current = map.cells[i].edges[side]
        map.cells[i].edges[side] = after
        let r = c.row + [-1, 0, 1, 0][side]
        let col = c.column + [0, 1, 0, -1][side]
        if (1...map.rows).contains(r), (1...map.cols).contains(col) {
          let opposite = (side + 2) % 4
          guard seen.insert("\(c.board) R\(r)C\(col) \(sides[opposite])").inserted
          else { throw invalid(location) }
          map.cells[(r - 1) * map.cols + col - 1].edges[opposite] = after
        }
      } else if c.field == "marker" {
        current = map.cells[i].marker
        map.cells[i].marker = after
      } else if let after {
        current = map.cells[i].feature
        map.cells[i].feature = after
        if after == .outside { map.cells[i].area = nil }
      } else { throw invalid(location) }
      if current != before && current != after {
        print(diff.key, location, "scan changed to", current?.rawValue ?? "none", "using", c.after)
      }
      map.manuallyEdited = true
      game.boards[b] = map
    }
    for rename in diff.renames ?? [] {
      guard rename.board > 0, rename.board <= game.boards.count,
        let labels = game.boards[rename.board - 1].labels,
        !rename.after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { throw invalid(rename.before) }
      let matches = labels.indices.filter {
        labels[$0].text == rename.before || labels[$0].text == rename.after
      }
      guard matches.count == 1, let i = matches.first,
        seen.insert("label \(rename.board) \(i)").inserted
      else { throw invalid("Missing or ambiguous region \(rename.before)") }
      let b = rename.board - 1
      game.boards[b].labels?[i].text = rename.after
      game.boards[b].labels?[i].manuallyNamed = true
      game.boards[b].manuallyEdited = true
    }
    for (key, traits) in diff.portraitTraits ?? [:] {
      let matches = game.people.indices.filter { game.people[$0].key == key }
      guard matches.count == 1, let i = matches.first,
        traits.keys.allSatisfy({ PortraitReview.Trait(rawValue: $0) != nil })
      else { throw invalid("Invalid portrait traits or person key \(key)") }
      game.people[i].portraitTraits = traits.isEmpty ? nil : traits
    }
    for (key, role) in diff.roles ?? [:] {
      let matches = game.people.indices.filter { game.people[$0].key == key }
      guard matches.count == 1, let i = matches.first, ["Noble", "Knight", "Villager", "Penguin"].contains(role)
      else { throw invalid("Invalid role or person key \(key)") }
      game.people[i].role = role
    }
    for name in diff.personNames ?? [] {
      let matches = game.people.indices.filter { game.people[$0].key == name.key }
      guard matches.count == 1, let i = matches.first,
        [name.before, name.after].contains(game.people[i].name),
        seen.insert("person \(name.key)").inserted,
        !name.after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { throw invalid("Invalid or ambiguous person name for \(name.key)") }
      game.people[i].name = name.after
    }
    for clue in diff.clues ?? [] {
      let matches = game.people.indices.filter { game.people[$0].key == clue.key }
      guard matches.count == 1, let i = matches.first, game.people[i].name == clue.name,
        seen.insert("clue \(clue.key)").inserted,
        !clue.after.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { throw invalid("Invalid or ambiguous clue for \(clue.key) \(clue.name)") }
      let current = game.people[i].clue
      if current != clue.before && current != clue.after {
        print(diff.key, "OCR changed for", clue.key, "using reviewed clue")
      }
      game.people[i].clue = clue.after
    }
    print(diff.key, "applied", diff.changes.count, "map edits,",
      (diff.renames?.count ?? 0) + (diff.personNames?.count ?? 0), "renames and",
      diff.clues?.count ?? 0, "clue corrections")
  }
}
