// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension LibraryPackage {
  static func takeOption(_ args: inout [String]) throws -> URL? {
    guard let i = args.firstIndex(of: "--library") else { return nil }
    guard args.indices.contains(i + 1), !args[i + 1].hasPrefix("-"),
      args.lastIndex(of: "--library") == i else { throw Issue.invalid }
    let folder = URL(fileURLWithPath: args[i + 1], isDirectory: true).standardizedFileURL
    guard isDocument(folder) else { throw Issue.invalid }
    args.removeSubrange(i...(i + 1))
    return folder
  }

  static func append(_ game: Puzzle, from source: URL, to folder: URL) throws {
    let fm = FileManager.default
    guard !game.isEmptyCase else { throw Issue.invalid }
    if !fm.fileExists(atPath: folder.path) {
      try snapshot(of: source).write(to: folder, options: [], originalContentsURL: nil)
      return
    }
    try coordinate(folder, writing: true) { url in
      var added = [URL]()
      do {
        for page in game.pages {
          let photo = url.appending(path: page.file)
          try fm.copyItem(at: source.appending(path: page.file), to: photo)
          added.append(photo)
        }
        try game.saveData().write(to: url.appending(path: game.id.uuidString + ".json"),
                                  options: .withoutOverwriting)
      } catch {
        for file in added { try? fm.removeItem(at: file) }
        throw error
      }
    }
  }
}
