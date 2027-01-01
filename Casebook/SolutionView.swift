// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

struct SolutionButton: View {
  let game: Puzzle
  let compact: Bool
  @State private var showing = false

  var body: some View {
    let ready = game.readyToCheck
    Button {
      showing = true
    } label: {
      if compact {
        Image(systemName: "checkmark.seal").frame(width: 26, height: 26)
      } else {
        Label("Check Solution", systemImage: "checkmark.seal")
      }
    }
    .fixedSize().disabled(!ready)
    .accessibilityLabel("Check Solution")
    .help(ready ? "Check placements, rules and clues" : "Place every person first. Shapes reserve squares.")
    .popover(isPresented: $showing) {
      let report = SolutionReport(game)
      SolutionResults(report: report)
        #if os(macOS)
          .frame(width: report.passes || report.singleWarning != nil ? nil : 360)
        #else
          .presentationDetents([.medium, .large])
        #endif
    }
  }
}

private struct SolutionResults: View {
  let report: SolutionReport
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if report.passes {
        Label(report.headline, systemImage: "checkmark.seal.fill")
          .font(.headline).foregroundStyle(teal)
          .fixedSize(horizontal: false, vertical: true)
      } else if let warning = report.singleWarning {
        Text(report.headline).font(.headline)
        Label(warning, systemImage: "exclamationmark.triangle")
          .font(.callout).foregroundStyle(.secondary)
      } else {
        HStack {
          Text(report.headline).font(.headline)
          Spacer()
          Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        ViewThatFits(in: .vertical) {
          details.fixedSize(horizontal: false, vertical: true)
          ScrollView { details }
        }
        #if os(macOS)
        .frame(maxHeight: 340)
        #endif
      }
    }.padding(16).textSelection(.enabled)
  }

  private var details: some View {
    VStack(alignment: .leading, spacing: 10) {
      if !report.confirmed.isEmpty {
        Label("Placements look valid", systemImage: "checkmark.circle.fill")
          .font(.subheadline.bold()).foregroundStyle(teal)
        Text(report.confirmed.joined(separator: " · ")).fixedSize(horizontal: false, vertical: true)
      }
      section("Conflicts", report.conflicts, icon: "exclamationmark.triangle", color: .red)
      section("Couldn’t verify", report.review, icon: "questionmark.circle", color: .orange)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private func section(_ title: String, _ lines: [String], icon: String, color: Color) -> some View {
    if !lines.isEmpty {
      Label(title, systemImage: icon).font(.subheadline.bold()).foregroundStyle(color)
      ForEach(lines.indices, id: \.self) { i in
        Text(lines[i]).fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

struct HintButton: View {
  let game: Puzzle
  let compact: Bool
  let history: [Puzzle]
  @State private var showing = false
  let solutions: PuzzleSolver.Solutions?

  var body: some View {
    Button { showing = true } label: {
      if compact {
        Image(systemName: "lightbulb").frame(width: 26, height: 26)
      } else {
        Label("Give Me a Hint", systemImage: "lightbulb")
      }
    }
    .fixedSize()
    .help("Give me a hint")
    .accessibilityLabel("Give me a hint")
    .popover(isPresented: $showing) {
      HintRequest(game: game, history: history, solutions: solutions)
        .id(game.id)
        #if os(macOS)
          .frame(width: 380)
        #else
          .presentationDetents([.medium, .large])
        #endif
    }
  }
}

private struct HintRequest: View {
  let game: Puzzle
  let history: [Puzzle]
  let solutions: PuzzleSolver.Solutions?
  @State private var hints: [ClueHint]?
  @State private var trialPrompt = ""

  var body: some View {
    Group {
      if let hints {
        HintCard(game: game, hints: hints, trialPrompt: trialPrompt)
      } else {
        ProgressView("Checking the clues…").padding()
      }
    }
    .task(id: solutions?.exhaustive) {
      guard hints?.isEmpty != false else { return }
      let work = Task.detached(priority: .userInitiated) { [game, solutions, history] in
        let options = ClueHint.suggestions(game, solutions: solutions, history: history)
        return (options, options.first?.trialPrompt(game) ?? "")
      }
      let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
      if !Task.isCancelled { trialPrompt = result.1; hints = result.0 }
    }
  }
}

private struct HintCard: View {
  let game: Puzzle
  let hints: [ClueHint]
  let trialPrompt: String
  @State private var placementCheck: String?
  @State private var index = 0
  @State private var level = 0
  @Environment(\.dismiss) private var dismiss
  private var reviewing: Bool {
    if case .review = hints.first?.action { return true }
    return false
  }

  var body: some View {
    let reminder = GamerPortraits(game) == nil ? PortraitReview(game).reminder : nil
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Label("Hint", systemImage: "lightbulb.fill").font(.headline).foregroundStyle(teal)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      if game.readyToCheck && !reviewing {
        Text("Everyone is placed. Try Check Solution to review the clues.")
      } else if hints.isEmpty {
        if let placementCheck {
          Text(placementCheck)
        } else {
          Text(reminder ?? "I can’t prove a new placement or a square to cross off.")
          if !game.placed.isEmpty {
            Button("Check Placements") {
              placementCheck = ClueHint.placementCheck(game)
            }.buttonStyle(.borderedProminent)
          }
        }
      } else {
        let hint = hints[index % hints.count]
        let finalLevel = hint.followUp == nil ? 2 : 3
        if hint.isReveal {
          Text("Try a branch").font(.headline)
          Text(trialPrompt)
          if level == 0 {
            Text("I couldn’t find another short deduction. Revealing an answer gives away a move.")
              .font(.callout).foregroundStyle(.secondary)
          }
        } else {
          Text(hint.title).font(.headline)
          if level >= 1 && !hint.focus.isEmpty { Text(hint.focus) }
          if level >= 2, let followUp = hint.followUp { Text(followUp) }
        }
        if level >= finalLevel {
          Text(hint.explanation).fontWeight(.medium)
          if let reminder {
            Label(reminder, systemImage: "person.crop.rectangle").font(.callout).foregroundStyle(.secondary)
          }
        }
        HStack {
          if hint.isReveal && level == 0 {
            Button("Reveal Answer") { level = finalLevel }.buttonStyle(.bordered)
          } else if level < finalLevel {
            Button(level == 0 ? "Why?" : level + 1 == finalLevel ? "Show the Move" : "Next Clue") {
              level += 1
            }.buttonStyle(.borderedProminent)
          }
          if hints.count > 1 {
            Button("Different Hint") {
              index = (index + 1) % hints.count
              level = 0
            }
          }
        }
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .padding()
  }
}
