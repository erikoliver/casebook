// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

extension MapBoard {
  // Only the centerline belongs to a jet. Its painted wings can extend under other objects.
  func jetArtwork() -> [ObjectSpan] {
    var used = Set<Int>()
    var spans = [ObjectSpan]()
    for nose in cells.indices where cells[nose].feature == .jet {
      let candidates = ObjectDirection.allCases.enumerated().compactMap { side, direction -> ObjectSpan? in
        let back = (side + 2) % 4
        guard let middle = neighbor(nose, back), let tail = neighbor(middle, back),
          [middle, tail].allSatisfy({ cells[$0].feature == .blocked && !used.contains($0) }),
          [nose, middle, tail].allSatisfy({ cells[$0].orientation == nil || cells[$0].orientation == direction }),
          !cells[nose].dividesRoom(back), !cells[middle].dividesRoom(side),
          !cells[middle].dividesRoom(back), !cells[tail].dividesRoom(side)
        else { return nil }
        return ObjectSpan(kind: .jet, cells: [nose, middle, tail].sorted(), vertical: direction.vertical)
      }
      guard candidates.count == 1, let span = candidates.first else { continue }
      used.formUnion(span.cells)
      spans.append(span)
    }
    return spans
  }

  func artworkSpans(parade: Bool) -> [ObjectSpan] {
    let objects = objectSpans(parade: parade)
    return MapArtwork.images["jet-3"] == nil ? objects : jetArtwork() + objects
  }
}

extension Feature {
  func tiledTerrain(openWater: Bool) -> Bool {
    self == .lava || self == .sand || self == .path || (self == .water && openWater)
  }

  func drawsFootprint(openWater: Bool) -> Bool {
    self == .table || self == .carpet || tiledTerrain(openWater: openWater)
  }
}

// Draw independently of the artwork. A change of selection only changes
// this transparent layer. Adjacent beds keep separate outlines.
struct ClueOutlines: View {
  let board: MapBoard
  let marks: [Int: ObjectConstraint.Mark]
  let spans: [ObjectSpan]
  let step: CGFloat
  let openWater: Bool

  func paths() -> (required: Path, forbidden: Path) {
    var required = Path(), forbidden = Path()
    var owner = [Int: Int]()
    var targets = marks
    for (index, span) in spans.enumerated() {
      guard let mark = span.cells.compactMap({ marks[$0] }).first,
        mark.kind == span.kind || mark.kind == .animal || mark.kind == .container else { continue }
      for i in span.cells {
        owner[i] = index
        if board.cells[i].feature == .blocked { targets[i] = mark }
      }
    }
    func joined(_ i: Int, _ side: Int) -> Bool {
      guard let mark = targets[i], let j = board.neighbor(i, side), targets[j] == mark,
        board.cells[i].area == board.cells[j].area,
        !board.cells[i].dividesRoom(side), !board.cells[j].dividesRoom((side + 2) % 4) else { return false }
      return mark.kind.drawsFootprint(openWater: openWater) || (owner[i] != nil && owner[i] == owner[j])
    }
    let inset = step * 0.065
    for (i, mark) in targets {
      let rect = CGRect(x: CGFloat(i % board.cols) * step, y: CGFloat(i / board.cols) * step,
        width: step, height: step)
      let inner = rect.insetBy(dx: inset, dy: inset)
      var piece = Path(roundedRect: inner, cornerRadius: step * 0.14)
      let right = joined(i, 1), below = joined(i, 2)
      if right { piece.addRect(CGRect(x: rect.midX, y: inner.minY, width: step, height: inner.height)) }
      if below { piece.addRect(CGRect(x: inner.minX, y: rect.midY, width: inner.width, height: step)) }
      if right && below && joined(i + 1, 2) && joined(i + board.cols, 1) {
        piece.addRect(CGRect(x: rect.midX, y: rect.midY, width: step, height: step))
      }
      switch mark.ring {
      case .required: required.addPath(piece)
      case .forbidden: forbidden.addPath(piece)
      }
    }
    return (required.isEmpty ? Path() : required.normalized(eoFill: false),
            forbidden.isEmpty ? Path() : forbidden.normalized(eoFill: false))
  }

  var body: some View {
    Canvas { context, _ in
      guard !marks.isEmpty else { return }
      let outlines = paths()
      Self.stroke(&context, outlines, step: step)
    }.allowsHitTesting(false).accessibilityHidden(true)
  }

  static func stroke(_ context: inout GraphicsContext, _ outlines: (required: Path, forbidden: Path), step: CGFloat) {
    let diameter = min(4.6, max(2.6, step * 0.072))
    var dots = StrokeStyle(lineWidth: diameter + 1.3, lineCap: .round, lineJoin: .round,
      dash: [0.1, diameter * 1.85])
    context.stroke(outlines.required, with: .color(.white.opacity(0.94)), style: dots)
    dots.lineWidth = diameter
    context.stroke(outlines.required, with: .color(Color(red: 0, green: 0.61, blue: 0.24)), style: dots)
    context.stroke(outlines.forbidden, with: .color(.red),
      style: StrokeStyle(lineWidth: min(2.4, max(1.4, step * 0.037)), lineJoin: .round))
  }
}

// Build a single outline for each kind of furniture in 100-point grid units.
// Only the drawing is joined. Cells retain their own rules, marks and hit targets.
struct FurnitureFootprints {
  var tabletops = Path()
  var legs = Path()
  var terrain = [Feature: Path]()
  var carpets = Path()
  var carpetTrim = Path()

  init(_ board: MapBoard, margin: CGFloat = 14, openWater: Bool = false) {
    let cells = board.cells
    let cols = board.cols
    // Use a single texture origin across bends, islands and interior holes.
    for i in cells.indices where cells[i].feature.tiledTerrain(openWater: openWater) {
      terrain[cells[i].feature, default: Path()].addRect(
        CGRect(x: (i % cols) * 100, y: (i / cols) * 100, width: 100, height: 100))
    }
    terrain = terrain.mapValues { $0.normalized(eoFill: false) }
    for kind in [Feature.carpet, .table] {
      func contains(_ i: Int) -> Bool {
        kind == .carpet ? cells[i].hasCarpet && cells[i].feature != .towel : cells[i].feature == kind
      }
      func joined(_ i: Int, _ side: Int) -> Bool {
        let j = i + (side == 2 ? cols : 1)
        guard cells.indices.contains(j), side == 2 || i / cols == j / cols else { return false }
        return contains(i) && contains(j) && cells[i].area == cells[j].area
          && !cells[i].dividesRoom(side) && !cells[j].dividesRoom((side + 2) % 4)
      }

      for i in cells.indices where contains(i) {
        let x = CGFloat(i % cols) * 100
        let y = CGFloat(i / cols) * 100
        let right = joined(i, 1)
        let below = joined(i, 2)
        // Fill the crossing only when all four squares connect. This leaves
        // the inside of an L, a missing cell or a partial wall unobstructed.
        let crossing = right && below && joined(i + 1, 2) && joined(i + cols, 1)
        func extend(_ path: inout Path, inset: CGFloat, vertical: CGFloat, lift: CGFloat = 0) {
          let width = 100 - 2 * inset
          let height = 100 - 2 * vertical - lift
          path.addRect(
            CGRect(
              x: x + inset, y: y + vertical,
              width: right ? 150 - inset : width, height: crossing ? 150 - vertical : height))
          if below && !crossing {
            path.addRect(CGRect(x: x + inset, y: y + 50, width: width, height: 100))
          }
        }
        if kind == .table {
          extend(&tabletops, inset: cells[i].hasCarpet ? 25 : 15, vertical: margin, lift: 17)
          if !below {
            // A support at each end of a continuous front edge.
            if i == 0 || !joined(i - 1, 1) || joined(i - 1, 2) {
              legs.addRect(CGRect(x: x + 19, y: y + 83 - margin, width: 9, height: 17))
            }
            if !right || joined(i + 1, 2) {
              legs.addRect(CGRect(x: x + 72, y: y + 83 - margin, width: 9, height: 17))
            }
          }
        } else {
          extend(&carpets, inset: 14, vertical: margin)
          extend(&carpetTrim, inset: 22, vertical: margin + 8)
        }
      }
    }
    tabletops = tabletops.normalized(eoFill: false)
    carpets = carpets.normalized(eoFill: false)
    carpetTrim = carpetTrim.normalized(eoFill: false)
  }
}

struct FurnitureArt: View {
  let board: MapBoard
  var openWater = false

  static func icon(_ feature: Feature, openWater: Bool) -> Self {
    var single = MapBoard("", 1, 1)
    single.cells[0].feature = feature
    return Self(board: single, openWater: openWater)
  }

  var body: some View {
    Canvas { context, size in
      let scale = min(size.width / CGFloat(board.cols), size.height / CGFloat(board.rows)) / 100
      guard scale > 0 else { return }
      context.scaleBy(x: scale, y: scale)
      let art = FurnitureFootprints(board, openWater: openWater)
      // Repeat a replaceable, transparent finish under the continuous outline.
      func finish(_ context: inout GraphicsContext, _ name: String, in path: Path) {
        guard let tile = MapArtwork.images[name] else { return }
        let image = Image(decorative: tile, scale: CGFloat(tile.width) / 100)
        context.fill(path, with: .tiledImage(image))
      }
      if !art.carpets.isEmpty {
        // Fade the completed rug together so the dark border cannot bleed through the center.
        var rug = context
        rug.opacity *= 0.64
        rug.drawLayer { layer in
          let trim = MapArtwork.color("carpetEdge", fallback: Color(red: 0.19, green: 0.49, blue: 0.46))
          layer.fill(art.carpets, with: .color(trim))
          let center = MapArtwork.color("carpet", fallback: .white)
          layer.fill(art.carpetTrim, with: .color(center))
          finish(&layer, "carpet", in: art.carpetTrim)
          layer.stroke(
            art.carpets, with: .color(trim), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
          layer.stroke(art.carpetTrim, with: .color(center), lineWidth: 1)
        }
      }
      for (kind, path) in art.terrain {
        let name = kind == .water ? "waves" : kind.rawValue
        if MapArtwork.images[name] != nil {
          var terrain = context
          terrain.opacity *= 0.72
          finish(&terrain, name, in: path)
        } else {
          let color: Color = kind == .lava ? .orange : kind == .water ? .cyan : .brown
          context.fill(path, with: .color(color.opacity(0.35)))
        }
      }
      if !art.tabletops.isEmpty {
        let rim = MapArtwork.color("tableEdge", fallback: Color(red: 0.19, green: 0.30, blue: 0.35))
        context.fill(art.legs, with: .color(rim))
        var apron = context
        apron.translateBy(x: 0, y: 6)
        apron.fill(art.tabletops, with: .color(rim))
        context.fill(art.tabletops, with: .color(MapArtwork.color("table", fallback: Color(red: 0.58, green: 0.72, blue: 0.78))))
        finish(&context, "table", in: art.tabletops)
        context.stroke(
          art.tabletops, with: .color(rim), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
      }
    }
    .boardWash()
    .allowsHitTesting(false).accessibilityHidden(true)
  }
}

// A shallow bow and rounded stern leave the corner squares usable on wider ships.
struct ShipArt: View {
  let board: MapBoard
  var frigate: Frigate?
  var preview: CGSize?

  private var decks: [CGRect] {
    if let preview { return [CGRect(origin: .zero, size: preview)] }
    var result = board.shipDecks
    if let frigate, let i = board.cells.firstIndex(where: \.frigateStart), frigate.origins.contains(i) {
      result.append(CGRect(x: i % board.cols, y: i / board.cols, width: frigate.width, height: frigate.height))
    }
    return result
  }

  var body: some View {
    Canvas { context, size in
      let step = min(size.width / (preview?.width ?? CGFloat(board.cols)), size.height / (preview?.height ?? CGFloat(board.rows)))
      for deck in decks {
        var hull = context
        hull.translateBy(x: deck.midX * step, y: deck.midY * step)
        if deck.height > deck.width { hull.rotate(by: .degrees(-90)) }
        hull.scaleBy(x: step, y: step)
        let x = max(deck.width, deck.height) / 2 - 0.08
        let y = min(deck.width, deck.height) / 2 - 0.09
        func outline(_ inset: CGFloat) -> Path {
          let w = x - inset, h = y - inset
          let bow = min(0.5, h), stern = min(0.2, h / 2)
          return Path { p in
            p.move(to: CGPoint(x: -w + stern, y: -h))
            p.addLine(to: CGPoint(x: w - bow, y: -h))
            p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w - 0.09, y: -h))
            p.addQuadCurve(to: CGPoint(x: w - bow, y: h), control: CGPoint(x: w - 0.09, y: h))
            p.addLine(to: CGPoint(x: -w + stern, y: h))
            p.addQuadCurve(to: CGPoint(x: -w, y: h - stern), control: CGPoint(x: -w, y: h))
            p.addLine(to: CGPoint(x: -w, y: -h + stern))
            p.addQuadCurve(to: CGPoint(x: -w + stern, y: -h), control: CGPoint(x: -w, y: -h))
            p.closeSubpath()
          }
        }
        let rim = Color(red: 0.43, green: 0.29, blue: 0.16)
        let rail = outline(0), planks = outline(0.065)
        var border = rail
        border.addPath(planks)
        hull.fill(border, with: .color(rim.opacity(0.32)), style: FillStyle(eoFill: true))
        hull.fill(planks, with: .color(Color(red: 0.82, green: 0.59, blue: 0.28).opacity(0.19)))
        hull.stroke(rail, with: .color(rim.opacity(0.8)), lineWidth: 0.032)
        hull.stroke(planks, with: .color(rim.opacity(0.55)), lineWidth: 0.018)
        hull.clip(to: planks)
        var seams = Path()
        for row in 0..<Int(min(deck.width, deck.height)) {
          for offset: CGFloat in [0.32, 0.68] {
            let v = CGFloat(row) + offset - y - 0.09
            seams.move(to: CGPoint(x: -x, y: v))
            seams.addLine(to: CGPoint(x: x, y: v))
          }
        }
        hull.stroke(seams, with: .color(rim.opacity(0.18)), lineWidth: 0.012)
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}
