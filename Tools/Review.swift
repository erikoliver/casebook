// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

// The Mac target enables App Sandbox. Unsigned standalone builds use the
// command-line process's own Application Support directory instead.
func casebookLibrary(standalone: Bool) -> URL {
  if standalone { return URL.applicationSupportDirectory.appending(path: "Casebook") }
  return FileManager.default.homeDirectoryForCurrentUser
    .appending(path: "Library/Containers/net.valdemar.casebook/Data/Library/Application Support/Casebook")
}

struct ReviewLibrary: Codable {
  var cases = [Puzzle]()
  var photos = [String: Data]()

  func publish(at folder: URL, reset: Bool) throws {
    if LibraryPackage.isDocument(folder), FileManager.default.fileExists(atPath: folder.path) {
      try LibraryPackage.coordinate(folder, writing: true) { destination in
        try replaceLibrary(at: destination, reset: reset)
      }
    } else {
      try replaceLibrary(at: folder, reset: reset)
    }
  }

  // Build the entire replacement beside the destination before dropping the old library.
  func replaceLibrary(at folder: URL, reset: Bool = false) throws {
    let fm = FileManager.default
    let staged = folder.deletingLastPathComponent().appending(path: ".Casebook-\(UUID())")
    defer { try? fm.removeItem(at: staged) }
    guard !cases.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    var incoming = self
    var retained = [Puzzle]()
    if !reset && fm.fileExists(atPath: folder.path) {
      retained = try incoming.matchInstalledCases(in: folder)
    }
    if incoming.cases.isEmpty { return }
    try incoming.writeLibrary(to: staged)
    if LibraryPackage.isDocument(folder) {
      try LibraryPackage.version.write(to: staged.appending(path: LibraryPackage.marker))
    }
    if !reset {
      try LibraryPackage.copyUserState(from: folder, to: staged)
      for game in retained {
        let file = game.id.uuidString + ".json"
        try fm.copyItem(at: folder.appending(path: file), to: staged.appending(path: file))
        for page in game.pages {
          guard page.file == (page.file as NSString).lastPathComponent, page.file.hasSuffix(".jpg")
          else { throw CocoaError(.fileReadCorruptFile) }
          let target = staged.appending(path: page.file)
          if !fm.fileExists(atPath: target.path) {
            try fm.copyItem(at: folder.appending(path: page.file), to: target)
          }
        }
      }
    }
    if fm.fileExists(atPath: folder.path) {
      guard renameatx_np(AT_FDCWD, staged.path, AT_FDCWD, folder.path, UInt32(RENAME_SWAP)) == 0
      else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
      try fm.removeItem(at: staged)
    } else {
      try fm.moveItem(at: staged, to: folder)
    }
  }

  // Match by source key, even if a rescan changes every UUID, title and photo.
  // Keep the previous definition when the scan cannot carry its solve.
  private mutating func matchInstalledCases(in folder: URL) throws -> [Puzzle] {
    var indices = [String: Int]()
    for (i, game) in cases.enumerated() {
      guard let key = game.sampleKey, indices.updateValue(i, forKey: key) == nil
      else { throw CocoaError(.fileReadCorruptFile) }
    }
    var seen = Set<String>()
    var skipped = Set<Int>()
    var retained = [Puzzle]()
    for old in try Self.installed(in: folder) {
      let file = SolveProgress.url(for: old.id, in: folder)
      let hasProgress = FileManager.default.fileExists(atPath: file.path)
      guard let key = old.sampleKey, let i = indices[key] else {
        if hasProgress || LibraryPackage.isDocument(folder) {
          print("Keeping", old.title, "with its progress (missing from this build).")
          retained.append(old)
        }
        continue
      }
      guard seen.insert(key).inserted else {
        throw NSError(domain: "Review", code: 1, userInfo: [
          NSLocalizedDescriptionKey: "Multiple installed cases have the key \(key)."
        ])
      }
      cases[i].id = old.id
      if hasProgress {
        do {
          try Self.checkProgress(for: cases[i], in: folder)
        } catch {
          print("Keeping existing map for", key, old.title, error.localizedDescription)
          retained.append(old)
          skipped.insert(i)
        }
      }
    }
    cases = cases.enumerated().compactMap { skipped.contains($0.offset) ? nil : $0.element }
    return retained
  }

  func writeLibrary(to folder: URL) throws {
    guard !cases.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    for game in cases {
      guard
        !game.pages.isEmpty, !game.boards.isEmpty, !game.people.isEmpty,
        game.pages.allSatisfy({ page in
          let file = page.file
          return file.hasSuffix(".jpg") && UUID(uuidString: String(file.dropLast(4))) != nil
        }),
        game.boards.allSatisfy({ map in
          (1...keys.count).contains(map.rows) && (1...keys.count).contains(map.cols)
            && map.cells.count == map.rows * map.cols
            && map.page.map { game.pages.indices.contains($0) } == true
        })
      else { throw CocoaError(.fileReadCorruptFile) }
      let save = folder.appending(path: game.id.uuidString + ".json")
      for page in game.pages {
        guard let photo = photos[page.file] else { throw CocoaError(.fileReadCorruptFile) }
        try photo.write(to: folder.appending(path: page.file), options: .withoutOverwriting)
      }
      try game.saveData().write(to: save, options: .withoutOverwriting)
    }
  }
}

struct ReviewSource {
  let key: String
  let group: String
  let title: String
  let pages: [URL]

  struct Header: Decodable {
    let key, group, title: String
  }

  static func read(_ input: URL, raw: Bool = false) throws -> [Self] {
    let fm = FileManager.default
    var directory: ObjCBool = false
    let folder = fm.fileExists(atPath: input.path, isDirectory: &directory) && directory.boolValue
    let url = folder ? input.appending(path: "!manifest.tsv") : input
    var keys = Set<String>()
    var images = Set<String>()
    func invalid(_ reason: String) -> NSError {
      NSError(domain: "Puzzle list", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(url.path): \(reason)"])
    }
    if folder && !fm.fileExists(atPath: url.path) {
      let files = try fm.contentsOfDirectory(at: input, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
      guard !files.isEmpty else { throw invalid("No puzzle images in folder") }
      return try files.map { file in
        let stem = file.deletingPathExtension()
        let diff = stem.appendingPathExtension("diff.json")
        var header = Header(key: stem.lastPathComponent, group: input.lastPathComponent, title: stem.lastPathComponent)
        if fm.fileExists(atPath: diff.path) {
          // A raw scan ignores corrections but still identifies the same puzzle.
          if raw {
            if let source = try? JSONDecoder().decode(Header.self, from: Data(contentsOf: diff)) {
              header = Header(key: source.key, group: header.group, title: header.title)
            }
          } else {
            header = try JSONDecoder().decode(Header.self, from: Data(contentsOf: diff))
          }
        }
        guard keys.insert(header.key).inserted else { throw invalid("Duplicate key \(header.key)") }
        return Self(key: header.key, group: header.group, title: header.title, pages: [file])
      }
    }
    let lines = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline)
    let header = lines.first?.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) ?? []
    guard header.count >= 4, header == ["Key", "Group", "Title"] + (1...(header.count - 3)).map({ "Page \($0)" }),
      lines.count > 1 else { throw invalid("Expected Key, Group, Title, Page 1 and at least one puzzle") }
    return try lines.dropFirst().enumerated().map { index, row in
      var fields = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
      while fields.last == "" { fields.removeLast() }
      guard fields.count >= 4, fields.count <= header.count, fields.allSatisfy({ !$0.isEmpty }),
        keys.insert(fields[0]).inserted else { throw invalid("Missing value or duplicate key at row \(index + 2)") }
      let pages = try fields.dropFirst(3).map { name in
        let file = url.deletingLastPathComponent().appending(path: name)
        guard images.insert(file.standardizedFileURL.path).inserted, fm.isReadableFile(atPath: file.path)
        else { throw invalid("Duplicate or missing image: \(name)") }
        return file
      }
      return Self(key: fields[0], group: fields[1], title: fields[2], pages: pages)
    }
  }
}

extension ReviewLibrary {
  static func installed(in folder: URL) throws -> [Puzzle] {
    let decoder = JSONDecoder()
    return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "json" }
      .map { try decoder.decode(Puzzle.self, from: Data(contentsOf: $0)) }
  }

  private static func checkProgress(for game: Puzzle, in folder: URL) throws {
    let progress = SolveProgress.url(for: game.id, in: folder)
    guard FileManager.default.fileExists(atPath: progress.path) else { return }
    let saved = try JSONDecoder().decode(SolveProgress.self, from: Data(contentsOf: progress))
    _ = try saved.applying(to: game)
  }

  // A fresh scan gives every photo a new filename. Publish the definition last.
  static func replaceCase(_ replacement: Puzzle, photos: [String: Data], in folder: URL) throws {
    let cases = try installed(in: folder)
    let matches = cases.filter { $0.sampleKey == replacement.sampleKey }
    guard let key = replacement.sampleKey, matches.count == 1, let old = matches.first else {
      throw NSError(domain: "Review", code: 1, userInfo: [
        NSLocalizedDescriptionKey: "Expected one installed case with this sample key."
      ])
    }
    var game = replacement
    game.id = old.id
    let fm = FileManager.default
    try checkProgress(for: game, in: folder)
    let staged = folder.appending(path: ".replace-\(UUID())")
    defer { try? fm.removeItem(at: staged) }
    try ReviewLibrary(cases: [game], photos: photos).writeLibrary(to: staged)
    var added = [URL]()
    do {
      for page in game.pages {
        let target = folder.appending(path: page.file)
        try fm.moveItem(at: staged.appending(path: page.file), to: target)
        added.append(target)
      }
      try game.saveData().write(to: folder.appending(path: game.id.uuidString + ".json"), options: .atomic)
    } catch {
      for url in added { try? fm.removeItem(at: url) }
      throw error
    }
    let shared = Set(cases.filter { $0.sampleKey != key }.flatMap(\.pages).map(\.file))
    for page in old.pages where !shared.contains(page.file) && page.file.hasSuffix(".jpg")
      && UUID(uuidString: String(page.file.dropLast(4))) != nil {
      try? fm.removeItem(at: folder.appending(path: page.file))
    }
  }
}
