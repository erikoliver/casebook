// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

struct MapKey: View {
  let game: Puzzle
  @Environment(\.dismiss) var dismiss

  var body: some View {
    let rules = game.interpretation
    let cells = game.boards.indices.flatMap { game.displayBoard($0).cells }
    let squares = Set(cells.map(\.feature)).union(cells.contains(where: \.hasCarpet) ? [Feature.carpet] : []).union(cells.compactMap(\.marker)).subtracting([.outside, .crown, .ship])
    let edges = Set(cells.flatMap { $0.edges.values })
    let hasCats = game.boards.contains { $0.cats?.isEmpty == false }
    let hasNoble = cells.contains { $0.area == .noble || $0.feature == .crown }
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Map key").font(.system(.title2, design: .serif, weight: .bold))
        Spacer()
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
            .frame(width: 36, height: 36)
        }.buttonStyle(.plain).accessibilityLabel("Close").keyboardShortcut(.cancelAction)
      }
      let entries =
        VStack(alignment: .leading, spacing: 18) {
          group("Can occupy", items: squares.filter { !rules.blocks($0) }, color: teal)
          group("Cannot occupy", items: squares.filter { rules.blocks($0) }, color: ink)
          if cells.contains(where: { $0.orientation != nil && $0.feature.showsFrontMarker }) {
            Label {
              Text("The arrow marks the front.").font(.callout)
            } icon: {
              FrontMarker(size: 20)
            }
          }
          if !edges.isEmpty || hasCats || hasNoble {
            VStack(alignment: .leading, spacing: 8) {
              Text("Map markers").font(.headline)
              LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(edges.sorted { $0.label < $1.label }, id: \.self) { edge in
                  ZStack {
                    Rectangle().fill(.black).frame(width: 36, height: 3)
                    if edge == .finishLine {
                      Canvas { context, _ in
                        drawFinishLine(&context, x: 18, y: 3, step: 36, vertical: false)
                      }.frame(width: 36, height: 6)
                    } else if edge != .wall {
                      Rectangle().fill(edge == .window ? Color.cyan : Color.orange)
                        .frame(width: 20, height: 5)
                    }
                  }.keyTile(edge.label, color: ink)
                }
                if hasCats {
                  ZStack {
                    CatHalo(step: 40)
                    CatBadge(step: 58)
                  }.keyTile("Cat · All four touching squares count as beside it", color: .brown)
                }
                if hasNoble {
                  MapSymbol(item: .crown).keyTile("Noble area", color: .purple)
                }
              }
            }
          }
        }
      ViewThatFits(in: .vertical) {
        entries.fixedSize(horizontal: false, vertical: true)
        ScrollView { entries }
      }
    }.padding(18).background(paper).foregroundStyle(ink).tint(teal).preferredColorScheme(.light)
      #if os(macOS)
        .frame(width: 328).frame(maxHeight: 450).fixedSize(horizontal: true, vertical: true)
      #else
        .frame(idealWidth: 340, idealHeight: 400).presentationDetents([.medium, .large])
      #endif
  }

  private let columns = [GridItem(.adaptive(minimum: 52, maximum: 60), spacing: 8)]

  @ViewBuilder private func group(_ title: String, items: Set<Feature>, color: Color) -> some View {
    if !items.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        Text(title).font(.headline).foregroundStyle(color)
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
          ForEach(items.sorted { $0.label < $1.label }, id: \.self) { item in
            let rules = game.interpretation
            let name = rules.taskNames[item]
            MapSymbol(item: item, title: name, openWater: rules.openWater, stoneBlock: game.usesStoneBlocks).keyTile(name ?? item.mapLabel(openWater: rules.openWater), color: item.cornerMarker ? item.tint : color)
          }
        }
      }
    }
  }
}

extension View {
  fileprivate func keyTile(_ name: String, color: Color) -> some View {
    frame(width: 28, height: 28).foregroundStyle(color)
      .frame(width: 52, height: 52)
      .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
      .accessibilityElement(children: .ignore).accessibilityLabel(name).help(name)
  }
}

struct PortraitNotice: View {
  var body: some View {
    Label("Choose a portrait above the grid to assign its letter to a gamer tag.", systemImage: "info.circle.fill")
      .font(.callout.weight(.medium)).foregroundStyle(ink)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading).padding(9)
      .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 9))
      .padding(.horizontal, 8)
  }
}

struct CaseHints: View {
  let game: Puzzle
  let compact: Bool
  var body: some View {
    let rules = game.interpretation

    if let issue = rules.conflicts(in: game).first {
      Label(issue, systemImage: "exclamationmark.triangle").font(.caption.bold()).foregroundStyle(
        .red)
    }
    if !rules.glyphs.isEmpty {
      HStack(spacing: 12) {
        if rules.glyphs.contains(.anubis) {
          Label {
            Text("Anubis · Alone in area")
          } icon: {
            MapSymbol(item: .anubis).frame(width: 18, height: 18).accessibilityHidden(true)
          }.foregroundStyle(ink)
        }
        if rules.glyphs.contains(.ra) {
          Label {
            Text("Ra · With others in area")
          } icon: {
            MapSymbol(item: .ra).frame(width: 18, height: 18).accessibilityHidden(true)
          }.foregroundStyle(ink)
        }
      }.font(.caption.bold()).minimumScaleFactor(0.8).padding(7).background(
        .white, in: RoundedRectangle(cornerRadius: 10))
    }
    let tasks = Feature.tasks.filter { rules.tasks.contains($0) }
    if compact && !tasks.isEmpty {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack {
          ForEach(tasks, id: \.self) { kind in
            let count = rules.totals[kind]
            HStack(spacing: 4) {
              MapSymbol(item: kind, title: rules.taskNames[kind]).frame(width: 16, height: 16)
              Text((rules.taskNames[kind] ?? kind.label) + (count.map { " ×\($0)" } ?? " ×?"))
            }.font(.caption.bold()).foregroundStyle(ink).padding(6).background(.white, in: Capsule())
          }
        }
      }
    }
  }
}

struct PortraitMatrix: View {
  let game: Puzzle
  let folder: URL
  let tileWidth: CGFloat
  let tileHeight: CGFloat
  let assign: (String, String?) -> Void
  @State private var images = [CGImage]()

  var body: some View {
    let portraits = GamerPortraits(game)
    PortraitLayout(tileWidth: tileWidth, tileHeight: tileHeight) {
      ForEach(Array(game.portraitKeys.enumerated()), id: \.element) { index, letter in
        let current = game.people.first { game.portraitLetters[$0.key] == letter }
        let detail = game.rules.components(separatedBy: .newlines).first { $0.hasPrefix(letter + " ") }
        PortraitButton(letter: letter, image: images.indices.contains(index) ? images[index] : nil,
          detail: detail, current: current, game: game, portraits: portraits) { assign(letter, $0) }
      }
    }
    .layoutPriority(1)
    .task(id: game.pages.first?.id) {
      images = await Self.crops(game, folder: folder)
    }
  }

  // The portrait panel is printed to the left of the board. Anchor its
  // three rows to the board so camera margins don't affect the crops.
  private nonisolated static func crops(_ game: Puzzle, folder: URL) async -> [CGImage] {
    guard let board = game.boards.first, board.corners.count == 4,
      game.pages.indices.contains(board.page ?? 0),
      let photo = loadPage(game.pages[board.page ?? 0], in: folder) else { return [] }
    let origin = board.corners[0]
    let w = CGFloat(photo.width), h = CGFloat(photo.height)
    let side = (board.corners[1].x - origin.x) * w
    guard side > 0 else { return [] }
    var result = [CGImage]()
    for index in game.portraitKeys.indices {
      let x = origin.x * w + side * (-1.20 + CGFloat(index % 3) * 0.335)
      let y = origin.y * h + side * (0.14 + CGFloat(index / 3) * 0.235)
      let rect = CGRect(x: x, y: y, width: side * 0.295, height: side * 0.245).integral
      guard let crop = photo.cropping(to: rect) else { return [] }
      result.append(crop)
    }
    return result
  }
}

// Preserve reading order from the printed portrait panel.
private struct PortraitLayout: Layout {
  let tileWidth: CGFloat
  let tileHeight: CGFloat
  private let gap: CGFloat = 4

  private func sizing(_ proposal: ProposedViewSize, count: Int) -> (Int, CGSize, CGSize) {
    let columns = max(1, Int(ceil(sqrt(Double(count)))))
    let rows = (count + columns - 1) / columns
    let width = min(proposal.width ?? .infinity, CGFloat(columns) * (tileWidth + gap) - gap)
    let side = max(0, (width + gap) / CGFloat(columns) - gap)
    let tile = CGSize(width: side, height: tileHeight)
    let size = CGSize(width: width, height: max(0, CGFloat(rows) * (tile.height + gap) - gap))
    return (columns, tile, size)
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    sizing(proposal, count: subviews.count).2
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let (columns, tile, _) = sizing(ProposedViewSize(bounds.size), count: subviews.count)
    for (i, view) in subviews.enumerated() {
      let row = i / columns
      let count = min(columns, subviews.count - row * columns)
      let left = bounds.midX - (CGFloat(count) * (tile.width + gap) - gap) / 2
      view.place(at: CGPoint(x: left + CGFloat(i % columns) * (tile.width + gap),
        y: bounds.minY + CGFloat(row) * (tile.height + gap)), anchor: .topLeading, proposal: ProposedViewSize(tile))
    }
  }
}

private struct PortraitButton: View {
  let letter: String
  let image: CGImage?
  let detail: String?
  let current: Person?
  let game: Puzzle
  let portraits: GamerPortraits?
  let assign: (String?) -> Void
  @State private var choosing = false

  var body: some View {
    let traits = portraits?.traits[letter]?.sorted().joined(separator: " · ").capitalized ?? ""
    let conflict = current.map { portraits?.mismatch($0, letter: letter) == true } ?? false
    Button { choosing = true } label: {
      VStack(spacing: 0) {
        if let image {
          Image(decorative: image, scale: 1).resizable().scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          Image(systemName: "person.crop.square").font(.title)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        Text(letter + (current.map { " · " + $0.name } ?? ""))
          .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.65).frame(height: 17)
        Text(traits)
          .font(.system(size: 12, weight: .medium)).multilineTextAlignment(.center)
          .lineLimit(2).minimumScaleFactor(0.72).allowsTightening(true)
          .frame(maxWidth: .infinity).frame(height: 30, alignment: .top)
          .padding(.horizontal, 2)
      }
      .foregroundStyle(current == nil ? ink : Color.white)
      .background(current == nil ? Color.white : (conflict ? Color.red : teal), in: RoundedRectangle(cornerRadius: 6))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Portrait \(letter), \(current?.name ?? "unassigned")")
    .accessibilityValue(traits)
    .help(detail ?? "Assign portrait \(letter)")
    .popover(isPresented: $choosing) {
      ScrollView {
        VStack(alignment: .leading, spacing: 2) {
          if let detail { Text(detail).font(.callout.bold()).padding(.bottom, 6) }
          ForEach(game.people) { person in
            Button {
              choosing = false
              assign(person.key)
            } label: {
              HStack {
                Text(person.name)
                Spacer()
                if portraits?.mismatch(person, letter: letter) == true {
                  Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .accessibilityLabel("Conflicts with the appearance clue")
                }
                if let existing = game.portraitLetters[person.key] {
                  Text(existing).bold()
                }
              }.padding(7).contentShape(Rectangle())
            }
            .background(current?.id == person.id ? teal.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
          }
          if current != nil {
            Divider()
            Button("Clear match") { choosing = false; assign(nil) }.padding(7)
          }
        }.buttonStyle(.plain).padding(12)
      }
      .frame(idealWidth: 230, idealHeight: 410)
      .presentationCompactAdaptation(.popover)
    }
  }
}
