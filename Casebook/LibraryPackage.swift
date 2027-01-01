// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

// A document uses the same on-disk layout as the local library. Never put
// bookmarks, overlay caches or other device state in the package.
enum LibraryPackage {
  static let marker = "Casebook.version"
  static let sidebar = "Sidebar.plist"
  static let solutions = "Solutions"
  static let version = Data("1\n".utf8)
  static func isDocument(_ folder: URL) -> Bool {
    folder.pathExtension.lowercased() == "casebook"
  }

  enum Issue: LocalizedError {
    case invalid, changed, conflict
    var errorDescription: String? {
      switch self {
      case .invalid: return "This library is incomplete or uses an unsupported format. Check that the document has finished downloading."
      case .changed: return "This case changed elsewhere. Reload the library before editing it again."
      case .conflict: return "Casebook couldn’t safely merge the library versions. Let iCloud finish downloading and refresh the library. If this continues, review the versions in iCloud Drive."
      }
    }
  }

  private static func check(_ url: URL) throws {
    let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .ubiquitousItemHasUnresolvedConflictsKey])
    if info.isSymbolicLink == true { throw Issue.invalid }
    if info.ubiquitousItemHasUnresolvedConflicts == true { throw Issue.conflict }
  }

  // Optional derived data. A missing or unreadable result never prevents
  // opening a case. Only accept regular, bounded files for known case IDs.
  private static func solutionData(_ id: UUID, at root: URL) -> Data? {
    let dir = root.appending(path: solutions)
    let file = dir.appending(path: id.uuidString + ".json")
    guard (try? check(dir)) != nil, (try? check(file)) != nil,
      let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
      info.isRegularFile == true, let size = info.fileSize, size > 0, size <= 1_048_576 else { return nil }
    return try? Data(contentsOf: file)
  }

  static func solution(_ id: UUID, in folder: URL) -> Data? {
    try? coordinate(folder, writing: false) { solutionData(id, at: $0) }
  }

  static func storeSolution(_ data: Data, for id: UUID, in folder: URL,
    matches: (Puzzle) -> Bool) throws {
    try coordinate(folder, writing: true) { url in
      let file = url.appending(path: id.uuidString + ".json")
      try check(file)
      let definition = try JSONDecoder().decode(Puzzle.self, from: Data(contentsOf: file))
      guard definition.id == id, matches(definition) else { throw Issue.changed }
      let dir = url.appending(path: solutions)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try check(dir)
      let target = dir.appending(path: file.lastPathComponent)
      if FileManager.default.fileExists(atPath: target.path) { try check(target) }
      try data.write(to: target, options: .atomic)
    }
  }

  // iCloud versions the entire package. Compare each case and its progress
  // independently so an unrelated map refresh cannot roll back a solve.
  static func mergeVersions(in folder: URL, others: [URL]) throws {
    let fm = FileManager.default
    let roots = [folder] + others
    func contents(_ url: URL) throws -> Set<String> {
      let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
      guard info.isSymbolicLink != true, info.isDirectory == true else { throw Issue.invalid }
      return Set(try fm.contentsOfDirectory(atPath: url.path))
    }
    func regular(_ url: URL) throws -> Date {
      let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey])
      guard info.isSymbolicLink != true, info.isRegularFile == true,
        let date = info.contentModificationDate else { throw Issue.invalid }
      return date
    }
    let names = try contents(folder).subtracting(["Progress", solutions, sidebar, ".DS_Store"])
    var progressNames = Set<String>()
    for root in roots {
      guard try contents(root).subtracting(["Progress", solutions, sidebar, ".DS_Store"]) == names else {
        throw Issue.conflict // An import or deletion needs an explicit choice.
      }
      let dir = root.appending(path: "Progress")
      if fm.fileExists(atPath: dir.path) { progressNames.formUnion(try contents(dir)) }
    }
    var pending = [(URL, Data, Date)]()
    var derived = [(UUID, Data)]()
    func latest(_ path: String) throws -> Data? {
      let target = folder.appending(path: path)
      var best: (URL, Date)?
      for root in roots {
        let file = root.appending(path: path)
        guard fm.fileExists(atPath: file.path) else { continue }
        let date = try regular(file)
        if let (other, time) = best {
          if date == time && !fm.contentsEqual(atPath: file.path, andPath: other.path) { throw Issue.conflict }
          if date <= time { continue }
        }
        best = (file, date)
      }
      guard let (file, time) = best else { return nil }
      let data = try Data(contentsOf: file)
      if file != target {
        pending.append((target, data, time))
      }
      return data
    }
    guard names.contains(marker) else { throw Issue.invalid }
    for name in names {
      if name.hasSuffix(".json") {
        guard let data = try latest(name) else { throw Issue.invalid }
        let game = try JSONDecoder().decode(Puzzle.self, from: data)
        guard name == game.id.uuidString + ".json", !game.isEmptyCase,
          game.boards.allSatisfy({ (1...keys.count).contains($0.rows) && (1...keys.count).contains($0.cols)
            && $0.cells.count == $0.rows * $0.cols }),
          game.pages.allSatisfy({ $0.file.hasSuffix(".jpg") && names.contains($0.file) }) else { throw Issue.invalid }
        let solve = game.id.uuidString + ".solution.json"
        // Solutions carry their own definition fingerprint. Union missing
        // entries without treating independent searches as player edits.
        if solutionData(game.id, at: folder) == nil,
          let bytes = others.lazy.compactMap({ solutionData(game.id, at: $0) }).first {
          derived.append((game.id, bytes))
        }
        if progressNames.remove(solve) != nil {
          guard let bytes = try latest("Progress/" + solve) else { throw Issue.invalid }
          _ = try JSONDecoder().decode(SolveProgress.self, from: bytes).applying(to: game)
        }
      } else {
        // Never discard a different photo or an unrecognized file.
        let file = folder.appending(path: name)
        for root in roots {
          let peer = root.appending(path: name)
          _ = try regular(peer)
          guard fm.contentsEqual(atPath: file.path, andPath: peer.path) else { throw Issue.conflict }
        }
        if name == marker, try Data(contentsOf: file) != version { throw Issue.invalid }
      }
    }
    guard progressNames.subtracting([".DS_Store"]).isEmpty else { throw Issue.conflict }
    if let bytes = try latest(sidebar) {
      _ = try PropertyListDecoder().decode([String].self, from: bytes)
    }
    // Validate every selection before writing. Keep the original save time
    // so a retry or another device can compare the same timestamps.
    for (target, data, date) in pending {
      try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      try data.write(to: target, options: .atomic)
      try fm.setAttributes([.modificationDate: date], ofItemAtPath: target.path)
    }
    let answers = folder.appending(path: solutions)
    if !derived.isEmpty {
      try? fm.createDirectory(at: answers, withIntermediateDirectories: true)
      guard (try? check(answers)) != nil else { return }
      for (id, bytes) in derived {
        try? bytes.write(to: answers.appending(path: id.uuidString + ".json"), options: .withoutOverwriting)
      }
    }
  }

  private static func resolveIfNeeded(_ folder: URL) throws {
    var fresh = folder
    fresh.removeCachedResourceValue(forKey: .ubiquitousItemHasUnresolvedConflictsKey)
    let info = try fresh.resourceValues(forKeys: [.ubiquitousItemHasUnresolvedConflictsKey])
    guard info.ubiquitousItemHasUnresolvedConflicts == true else { return }
    var error: NSError?
    var result: Result<Void, Error>?
    NSFileCoordinator().coordinate(writingItemAt: folder, options: .forMerging, error: &error) { url in
      result = Result {
        let versions = NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []
        guard !versions.isEmpty, versions.allSatisfy({ $0.hasLocalContents }) else { throw Issue.conflict }
        try mergeVersions(in: url, others: versions.map(\.url))
        for version in versions { version.isResolved = true }
      }
    }
    if let error { throw error }
    guard let result else { throw Issue.conflict }
    try result.get()
  }

  static func coordinate<T>(_ folder: URL, writing: Bool, _ action: (URL) throws -> T) throws -> T {
    guard isDocument(folder) else { return try action(folder) }
    try resolveIfNeeded(folder)
    var error: NSError?
    var result: Result<T, Error>?
    let coordinator = NSFileCoordinator()
    func access(_ url: URL) {
      result = Result {
        try check(url)
        let header = url.appending(path: marker)
        try check(header)
        guard try Data(contentsOf: header) == version else { throw Issue.invalid }
        let progress = url.appending(path: "Progress")
        if FileManager.default.fileExists(atPath: progress.path) { try check(progress) }
        return try action(url)
      }
    }
    if writing {
      coordinator.coordinate(writingItemAt: folder, options: [], error: &error, byAccessor: access)
    } else {
      coordinator.coordinate(readingItemAt: folder, options: [], error: &error, byAccessor: access)
    }
    if let error { throw error }
    guard let result else { throw Issue.invalid }
    return try result.get()
  }

  // Within a coordinated read or write, preserve optional sidebar data verbatim
  // when exporting the library or refreshing its cases.
  private static func sidebarData(at folder: URL) throws -> Data? {
    let file = folder.appending(path: sidebar)
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    try check(file)
    return try Data(contentsOf: file)
  }

  static func copyUserState(from folder: URL, to staged: URL) throws {
    guard FileManager.default.fileExists(atPath: folder.path) else { return }
    if let data = try sidebarData(at: folder) {
      try data.write(to: staged.appending(path: sidebar))
    }
    let progress = folder.appending(path: "Progress")
    if FileManager.default.fileExists(atPath: progress.path) {
      try FileManager.default.copyItem(at: progress, to: staged.appending(path: "Progress"))
    }
    for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      where file.pathExtension == "json" {
      guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
        let data = solutionData(id, at: folder) else { continue }
      let dir = staged.appending(path: solutions)
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try data.write(to: dir.appending(path: file.lastPathComponent))
    }
  }

  private static func readCollapsedGroups(at folder: URL) throws -> Set<String> {
    guard let data = try sidebarData(at: folder) else { return [] }
    return try PropertyListDecoder().decode(Set<String>.self, from: data)
  }

  static func collapsedGroups(in folder: URL) throws -> Set<String> {
    try coordinate(folder, writing: false, readCollapsedGroups)
  }

  // Apply one disclosure change to the latest saved set. Two windows changing
  // different groups need not overwrite each other's preferences.
  static func setCollapsed(_ collapsed: Bool, group: String, in folder: URL) throws -> Set<String> {
    try coordinate(folder, writing: true) { url in
      var groups = try readCollapsedGroups(at: url)
      guard groups.contains(group) != collapsed else { return groups }
      if collapsed { groups.insert(group) } else { groups.remove(group) }
      let data = try PropertyListEncoder().encode(groups.sorted())
      try data.write(to: url.appending(path: sidebar), options: .atomic)
      return groups
    }
  }

  static func records(in folder: URL) throws -> [Puzzle] {
    try coordinate(folder, writing: false) { url in
      let files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
      var games = [Puzzle]()
      for file in files where file.pathExtension == "json" {
        try check(file)
        guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { throw Issue.invalid }
        let progress = SolveProgress.url(for: id, in: url)
        if FileManager.default.fileExists(atPath: progress.path) { try check(progress) }
        let game = try CaseStorage.load(file)
        guard game.boards.allSatisfy({
          (1...keys.count).contains($0.rows) && (1...keys.count).contains($0.cols)
            && $0.cells.count == $0.rows * $0.cols
            && ($0.page.map { game.pages.indices.contains($0) } ?? true)
        }) else { throw Issue.invalid }
        for page in game.pages {
          guard page.file.hasSuffix(".jpg"), UUID(uuidString: String(page.file.dropLast(4))) != nil
          else { throw Issue.invalid }
          try check(url.appending(path: page.file))
        }
        games.append(game)
      }
      return games
    }
  }

  // Preserve raw bytes including trial state. A new package only contains
  // files referenced by saved cases, never arbitrary files beside them.
  static func snapshot(of folder: URL) throws -> FileWrapper {
    try coordinate(folder, writing: false) { url in
      var files = [marker: FileWrapper(regularFileWithContents: version)]
      if let data = try sidebarData(at: url) {
        files[sidebar] = FileWrapper(regularFileWithContents: data)
      }
      var progress = [String: FileWrapper]()
      var answers = [String: FileWrapper]()
      for file in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        where file.pathExtension == "json" {
        try check(file)
        let game = try CaseStorage.load(file)
        files[file.lastPathComponent] = try FileWrapper(url: file, options: .immediate)
        if let data = solutionData(game.id, at: url) {
          answers[file.lastPathComponent] = FileWrapper(regularFileWithContents: data)
        }
        for page in game.pages where files[page.file] == nil {
          guard page.file.hasSuffix(".jpg"), UUID(uuidString: String(page.file.dropLast(4))) != nil
          else { throw Issue.invalid }
          let photo = url.appending(path: page.file)
          try check(photo)
          files[page.file] = try FileWrapper(url: photo, options: .immediate)
        }
        let solve = SolveProgress.url(for: game.id, in: url)
        if FileManager.default.fileExists(atPath: solve.path) {
          try check(solve)
          progress[solve.lastPathComponent] = try FileWrapper(url: solve, options: .immediate)
        }
      }
      files["Progress"] = FileWrapper(directoryWithFileWrappers: progress)
      if !answers.isEmpty { files[solutions] = FileWrapper(directoryWithFileWrappers: answers) }
      return FileWrapper(directoryWithFileWrappers: files)
    }
  }

  // Compare map and solve independently against the last state this window
  // saw. Disjoint changes merge, incompatible changes never overwrite a peer.
  static func save(_ game: Puzzle, replacing previous: Puzzle?, in folder: URL) throws -> Puzzle {
    try coordinate(folder, writing: true) { url in
      let file = url.appending(path: game.id.uuidString + ".json")
      if !isDocument(folder) || previous == nil {
        if isDocument(folder), FileManager.default.fileExists(atPath: file.path) { throw Issue.changed }
        try CaseStorage.save(game, replacing: previous, in: url)
        return game
      }
      guard let previous, previous.id == game.id, FileManager.default.fileExists(atPath: file.path)
      else { throw Issue.changed }
      try check(file)
      let progress = SolveProgress.url(for: game.id, in: url)
      if FileManager.default.fileExists(atPath: progress.path) { try check(progress) }
      let disk = try CaseStorage.load(file)
      func merge<T: Equatable>(_ base: T, _ local: T, _ remote: T) throws -> T {
        if local == base { return remote }
        if remote == base || remote == local { return local }
        throw Issue.changed
      }
      let definition = try merge(previous.definition, game.definition, disk.definition)
      let solve = try merge(SolveProgress(previous), SolveProgress(game), SolveProgress(disk))
      let combined = try solve.applying(to: definition)
      try CaseStorage.save(combined, replacing: disk, in: url)
      return combined
    }
  }
}

// The file provider delivers changes asynchronously. Coalesce bursts (a map
// and its progress can arrive together) and also reread on app activation.
final class LibraryChanges: NSObject, NSFilePresenter, @unchecked Sendable {
  let presentedItemURL: URL?
  let presentedItemOperationQueue = OperationQueue()
  private let continuation: AsyncStream<Void>.Continuation

  private init(_ url: URL, _ continuation: AsyncStream<Void>.Continuation) {
    presentedItemURL = url
    presentedItemOperationQueue.maxConcurrentOperationCount = 1
    self.continuation = continuation
  }

  static func observe(_ folder: URL) -> AsyncStream<Void> {
    AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
      let watcher = LibraryChanges(folder, continuation)
      NSFileCoordinator.addFilePresenter(watcher)
      continuation.onTermination = { _ in NSFileCoordinator.removeFilePresenter(watcher) }
      continuation.yield()
    }
  }

  func presentedItemDidChange() { continuation.yield() }
  func presentedSubitemDidChange(at url: URL) { continuation.yield() }
  func presentedSubitemDidAppear(at url: URL) { continuation.yield() }
  func presentedItemDidMove(to newURL: URL) { continuation.yield() }
  func accommodatePresentedItemDeletion(completionHandler: @escaping (Error?) -> Void) {
    completionHandler(nil)
    continuation.yield()
  }
}
