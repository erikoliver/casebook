// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

extension Puzzle {
  func rescanned(in folder: URL) throws -> Puzzle {
    let photos = try LibraryPackage.coordinate(folder, writing: false) { location in
      try pages.map { try Data(contentsOf: location.appending(path: $0.file)) }
    }
    var fresh = Puzzle()
    for (page, data) in zip(pages, photos) {
      try Task.checkCancellation()
      let scan = try Scan(data, prior: self)
      var savedPage = page
      savedPage.text = scan.lines.map(\.text).joined(separator: "\n")
      ImportPage(photo: data, page: savedPage, title: scan.title, people: scan.people,
                 boards: scan.maps, rules: scan.rules).add(to: &fresh)
    }
    fresh.id = id
    fresh.title = title
    fresh.sourceTitle = sourceTitle
    fresh.grouping = grouping
    fresh.sampleKey = sampleKey
    fresh.sampleNumber = sampleNumber
    fresh.reconcile(in: folder)
    guard !fresh.boards.isEmpty, !fresh.people.isEmpty, fresh.mapRevision == Self.currentMapRevision
    else { throw CocoaError(.fileReadCorruptFile) }
    let solve = try SolveProgress(self)
    if solve.isEmpty { return fresh }
    // A reused letter must not silently transfer a solve to a different person.
    for person in people {
      guard fresh.people.contains(where: { $0.key == person.key && $0.name == person.name }) else {
        throw SolveProgress.Mismatch.person
      }
    }
    guard boards.map(\.page) == fresh.boards.map(\.page) else { throw SolveProgress.Mismatch.grid }
    let restored = try solve.applying(to: fresh)
    let rules = restored.interpretation
    guard !restored.boards.contains(where: { board in
      board.cells.contains { $0.placed != nil && rules.blocks($0.feature) }
    }) else { throw SolveProgress.Mismatch.placement }
    return restored
  }
}

struct ScannerUpdate: View {
  let game: Puzzle
  let folder: URL
  let accept: (Puzzle) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var result: Puzzle?
  @State private var failure: String?

  private func summary(_ puzzle: Puzzle) -> some View {
    let objects = puzzle.boards.flatMap(\.cells).filter { $0.feature != .floor && $0.feature != .outside }
    let unidentified = objects.filter { $0.feature == .blocked }.count
    return VStack(alignment: .leading, spacing: 5) {
      Text("\(puzzle.people.count) people · \(objects.count) objects · \(unidentified) unidentified")
        .font(.headline)
      Text(puzzle.people.map(\.name).joined(separator: ", "))
      if !puzzle.rules.isEmpty { Text(puzzle.rules).foregroundStyle(.secondary) }
    }
  }

  var body: some View {
    NavigationStack {
      List {
        Section("Current case") { summary(game) }
        if let result {
          Section("New scan") {
            summary(result)
            if let warning = result.importWarning {
              Label(warning, systemImage: "exclamationmark.triangle")
            }
            Text("Using this scan replaces maps, people, clues and rules, including manual corrections. Your photos and progress stay in the library.")
          }
          ForEach(result.boards.indices, id: \.self) { i in
            let board = result.boards[i]
            Section("\(board.name) · \(board.rows) × \(board.cols)") {
              Text((board.labels ?? []).map(\.text).joined(separator: " · "))
              ForEach(board.cells.indices, id: \.self) { j in
                let old = game.boards.indices.contains(i) && game.boards[i].cols == board.cols
                  && game.boards[i].rows == board.rows ? game.boards[i].cells[j].feature : nil
                let new = board.cells[j].feature
                if old != new {
                  Text("R\(j / board.cols + 1) C\(j % board.cols + 1)   \(old?.rawValue ?? "—") → \(new.rawValue)")
                }
              }
            }
          }
          Section("New clues") {
            ForEach(result.people) { person in
              Text("\(person.name) · \(person.clue)")
            }
          }
        } else if let failure {
          Text("Your case is unchanged. \(failure)")
        } else {
          ProgressView("Reading saved photos…")
        }
      }
      .navigationTitle("Compare scans")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Keep Current") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Use New Scan") {
            if let result { accept(result); dismiss() }
          }.disabled(result == nil)
        }
      }
    }
    #if os(macOS)
      .frame(width: 560, height: 600)
    #endif
    .task {
      let work = Task.detached(priority: .userInitiated) { try game.rescanned(in: folder) }
      do {
        result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
      } catch { failure = error.localizedDescription }
    }
  }
}
