// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Accelerate
import Foundation

extension GridSample {
  // Contrast and texture summaries of the center of a cell, independent of scale.
  func descriptor(_ i: Int, _ rows: Int, _ cols: Int) -> [Int] {
    var values = [Int]()
    let x = i % cols
    let y = i / cols
    for v in 0..<24 {
      for u in 0..<24 {
        values.append(
          at(
            Int((Double(x) + 0.1 + Double(u) / 30) * 360 / Double(cols)),
            Int((Double(y) + 0.1 + Double(v) / 30) * 360 / Double(rows))))
      }
    }
    let sorted = values.sorted()
    var result = [sorted[24], sorted[120], sorted[270], sorted[490]]
    for block in 0..<9 {
      var shades = [Int]()
      for j in 0..<8 {
        for k in 0..<8 { shades.append(values[(block / 3 * 8 + j) * 24 + block % 3 * 8 + k]) }
      }
      result.append(shades.reduce(0, +) / 64)
    }
    return result
  }
}

private func recognitionAid(_ name: String) -> String {
  let folder = "recognition_aids"
  var url = Bundle.main.url(forResource: name, withExtension: "txt", subdirectory: folder)
  #if os(macOS)
    // Standalone scanner tools and tests run without an app bundle.
    if url == nil && Bundle.main.bundleURL.pathExtension != "app" {
      url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appending(path: folder).appending(path: name + ".txt")
    }
  #endif
  guard let url else { return "" }
  return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
}

enum BrightnessProfiles {
  enum Group: String { case standard, compact, stationery, seat, outdoor, horseTable }
  typealias Row = (Feature, [Int])

  private static let groups = parse(recognitionAid("BrightnessProfiles"))

  static func rows(_ group: Group) -> [Row] { groups[group] ?? [] }

  static func parse(_ text: String) -> [Group: [Row]] {
    var result = [Group: [Row]]()
    for line in text.split(separator: "\n") {
      let fields = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
      guard fields.count == 15, let group = Group(rawValue: String(fields[0])),
        let kind = Feature(rawValue: String(fields[1])) else { continue }
      let values = fields.dropFirst(2).compactMap { UInt8($0).map(Int.init) }
      if values.count == 13 { result[group, default: []].append((kind, values)) }
    }
    return result
  }
}

extension GridSample {
  func identify(
    _ board: inout MapBoard, worksheet: GridSample?, references: Set<Feature>, rules: CaseRules,
    vocabulary: String = ""
  ) {
    board.checkedObjects = references
    board.checkedMarkers = true
    let rows = board.rows
    let cols = board.cols
    let mask = worksheet?.occupancyMask(rows, cols)
    board.referenceCorners = worksheet?.corners
    if worksheet != nil && mask == nil {
      // Outlines alone don't indicate occupancy. Leave the floor open
      // unless the illustration supplies a recognizable obstacle.
      for i in board.cells.indices where board.cells[i].feature == .blocked {
        board.cells[i].feature = .floor
      }
    }
    if let mask {
      for i in board.cells.indices where board.cells[i].feature != .outside {
        board.cells[i].feature = mask[i] ? .blocked : .floor
        board.cells[i].edges = [:]
      }
    }
    // Older editions use a different print style. Choose the family
    // supported by the strongest matches across the entire illustration.
    let shapes = board.cells.indices.map { SymbolPrint(self, $0, rows: rows, cols: cols) }
    func support(_ book: Bool) -> Int {
      shapes.indices.filter {
        shapes[$0].match(blocked: mask?[$0], rules: rules, limit: 8, book: book) != nil
      }.count
    }
    let older = support(true)
    let book = older >= 2 && older > support(false)
    var prints = board.cells.indices.map {
      shapes[$0].match(blocked: mask?[$0], rules: rules, book: book)
    }
    // Once several distinctive shapes agree, avoid much weaker texture
    // guesses on empty tiles. A shaded square still stays blocked.
    // Repeated floor textures establish only the flooring. They do not
    // establish how the illustrator draws chairs, tables or other objects.
    let distinctive = prints.compactMap { $0 }.filter { $0 != .carpet }
    let matchingStyle = (book && distinctive.count >= 2)
      || distinctive.count >= max(4, board.cells.count / 12)
    if matchingStyle {
      // On unshaded sheets, shifted matches alone can turn blank squares
      // into obstacles. Retry only symbols already repeated on this board
      // when enough centered samples establish the print style.
      let repeated = Dictionary(grouping: prints.compactMap { $0 }, by: { $0 })
        .filter { $0.value.count >= 2 }
      let retryBook = book && mask == nil && worksheet != nil
        && older >= max(8, board.cells.count / 12)
      // Resampling and slight skew can shift fine strokes one lattice
      // point. Retry nearby centers only after this printing style is
      // established. Conflicting results leave the square unnamed.
      for i in board.cells.indices where prints[i] == nil && (!book || mask != nil || retryBook) {
        var closeMatches = 0
        var hits = [Feature: Int]()
        for y in -1...1 {
          for x in -1...1 {
            let shifted = SymbolPrint(self, i, rows: rows, cols: cols, dx: x, dy: y)
            if let kind = shifted.match(
              blocked: mask?[i], rules: rules, limit: 22, book: book)
            {
              hits[kind, default: 0] += 1
              if mask == nil,
                let samples = (book ? SymbolPrint.bookSamples : SymbolPrint.samples)[kind],
                let score = samples.map({ shifted.distance($0) }).min()
              {
                if score <= 18 { closeMatches += 2 } else if score <= 20 { closeMatches += 1 }
              }
            }
          }
        }
        guard hits.count == 1, let hit = hits.first else { continue }
        if retryBook {
          // Continuous floor textures can bleed across the cell boundary.
          guard ![.carpet, .water, .sand, .mud, .lava].contains(hit.key),
            repeated[hit.key] != nil, references.contains(hit.key),
            closeMatches >= 2, hit.value >= 2 else { continue }
          prints[i] = hit.key
          continue
        }
        // On an unshaded board, require one strong match or multiple
        // close matches before an object can close a playable square.
        if mask == nil && hit.key.solid && closeMatches < 2
          && !(closeMatches == 1 && hit.value >= 3)
        {
          continue
        }
        let needed = mask?[i] == true ? 1 : hit.key.solid ? 2 : 4
        if hit.value >= needed { prints[i] = hit.key }
      }
    }
    // A flat tile can match the middle of a rug. For an isolated match
    // require a distinct outline rather than relying on the background.
    let rugs = Set(prints.indices.filter { prints[$0] == .carpet })
    for i in rugs {
      let neighbors = [i - cols, i + cols, i - 1, i + 1]
      if !neighbors.contains(where: { rugs.contains($0) && abs(i % cols - $0 % cols) <= 1 }),
        shapes[i].match(blocked: mask?[i], rules: rules, limit: 6, book: book) != .carpet {
        prints[i] = nil
      }
    }
    var candidates = board.capacity == nil ? [] : BrightnessProfiles.rows(.compact)
    candidates += BrightnessProfiles.rows(.standard)
    if references.contains(.papyrus) { candidates += BrightnessProfiles.rows(.stationery) }
    // Dark upholstered seats have a different silhouette from wooden chairs.
    let seating = mask != nil && vocabulary.contains("chair")
    if seating && vocabulary.contains("horse") {
      candidates += BrightnessProfiles.rows(.horseTable)
    }
    for i in board.cells.indices where board.cells[i].feature != .outside {
      if let match = prints[i] {
        // On worksheets with outlined seats, a blank cell should not
        // become a chair on the strength of a weak texture match.
        if match == .chair, let worksheet, mask != nil,
          shapes[i].match(blocked: false, rules: rules, limit: 8, book: book) != .chair {
          let outline = worksheet.descriptor(i, rows, cols)
          if outline[3] - outline[0] < 30 { continue }
        }
        board.cells[i].feature = match
        continue
      }
      if matchingStyle { continue }
      let features = descriptor(i, rows, cols)
      var best = 13 * 13 * features.count
      var choices = candidates
      if seating, let sheet = worksheet, mask?[i] == false {
        let outline = sheet.descriptor(i, rows, cols)
        if outline[3] - outline[0] >= 30 {
          choices += BrightnessProfiles.rows(.seat).filter { $0.0 != .horse || vocabulary.contains("horse") }
        }
      }
      for (kind, profile) in choices {
        if [.hunter, .gatherer, .fisher].contains(kind) && !references.contains(kind)
          && !vocabulary.contains(kind.rawValue)
        {
          continue
        }
        if [.chicken, .jerrycan, .papyrus].contains(kind) && !references.contains(kind) {
          continue
        }
        if [.chair, .bed].contains(kind) && features[3] - features[0] < 50
          && profile[3] - profile[0] >= 50
        {
          continue
        }
        if [.anubis, .ra].contains(kind) && !vocabulary.contains("anubis")
          && !references.contains(kind)
        {
          continue
        }
        if [.bus, .car].contains(kind) && references.isDisjoint(with: [.car, .bus])
          && !vocabulary.contains("car") && !vocabulary.contains("bus")
        {
          continue
        }
        if kind == .plant && !vocabulary.contains("plant") && !references.contains(kind) {
          continue
        }
        if (kind.cornerMarker || [.car, .bus, .plant, .tv].contains(kind))
          && zip(features, profile).reduce(0, { $0 + abs($1.0 - $1.1) }) > 80
        {
          continue
        }
        // Compare against the printed mask, never the previous candidate.
        if let mask, mask[i] != rules.blocks(kind) { continue }
        if kind == .bed && board.capacity == nil && !references.contains(.bed)
          && !vocabulary.contains("bed")
        {
          continue
        }
        let distance = zip(features, profile).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
        // Text can break close visual ties, never override the worksheet or create an object alone.
        // Small irregular maps often include room tags within a cell.
        if board.capacity != nil && distance > 5 * 5 * features.count { continue }
        if kind == .chair && features[3] - features[1] < 30 { continue }
        guard distance < 13 * 13 * features.count else { continue }
        let score = references.contains(kind) ? distance * 3 / 4 : distance
        if score < best {
          board.cells[i].feature = kind
          best = score
        }
      }
    }
    // A few weak texture guesses can hide an otherwise sparse board.
    let weakInterior = worksheet != nil && mask == nil && distinctive.isEmpty
      && board.cells.filter { $0.feature != .floor && $0.feature != .outside }.count * 6 < board.cells.count
    if board.sparseObjects || weakInterior {
      // Broad texture guesses are unreliable when no print style matched.
      // Only replace those guesses if the second pass finds coherent evidence.
      var retry = board
      if worksheet != nil && mask == nil && distinctive.isEmpty && board.manuallyEdited != true {
        for i in retry.cells.indices where retry.cells[i].feature != .outside
          && !retry.cells[i].feature.cornerMarker && prints[i] == nil {
          retry.cells[i].feature = .floor
        }
      }
      if InteriorPrint.recover(&retry, from: self, mask: mask, rules: rules, references: references,
                               worksheet: worksheet) {
        let support = retry.cells.filter { references.contains($0.feature) }.count
        let original = board.cells.filter { references.contains($0.feature) }.count
        if board.sparseObjects || support > original { board = retry }
      }
    }
    CellProfiles.recover(&board, grid: self, mask: mask, rules: rules)
    // Region labels and walls may still be missing at this stage.
    if rules.waterUse == .regionOnly { board.filterScannedWater(rules) }
  }
}

extension MapBoard {
  // Run after partitioning. A named body of water already covers the whole room.
  // Other rooms on the same board can still contain individual water squares.
  var namedWaterCells: Set<Int> {
    var result = Set<Int>()
    for label in labels ?? [] {
      let words = CaseRules.normalized(label.text).split(separator: " ")
      guard let noun = words.last, ["water", "waters", "sea", "ocean", "lake", "river", "pond",
        "canal", "bay", "lagoon"].contains(noun) else { continue }
      let anchor = labelCell(label)
      if !result.contains(anchor) { result.formUnion(room(containing: anchor)) }
    }
    return result
  }

  mutating func filterScannedWater(_ rules: CaseRules, preserving existing: Set<Int> = []) {
    guard manuallyEdited != true, !hasMarks, cells.contains(where: { $0.feature == .water }) else { return }
    let regions = namedWaterCells
    for i in cells.indices where cells[i].feature == .water && !existing.contains(i) {
      if rules.waterUse == .regionOnly || regions.contains(i) { cells[i].feature = .floor }
    }
  }
}

extension Puzzle {
  var referencedObjects: Set<Feature> {
    let text = ([rules] + people.map(\.clue)).joined(separator: " ").lowercased()
    let words = Set(text.split(whereSeparator: { !$0.isLetter }).map(String.init))
    let aliases: [Feature: [String]] = [
      .phoneBooth: ["booth", "booths"], .weaponsRack: ["weapons"], .shelf: ["shelves", "bookshelf", "bookshelves"],
      .shrub: ["bush", "bushes"], .jar: ["vase", "vases"],
      .shell: ["conch", "conches", "seashell", "seashells"], .sabertooth: ["saberteeth"],
      .bus: ["buses"], .boulder: ["rock", "rocks"], .tv: ["television", "televisions"],
      .crate: ["box", "boxes"], .carpet: ["rug", "rugs", "towel", "towels"],
    ]
    let items: [Feature] = [
      .camel, .phoneBooth, .tombstone, .windmill, .cone, .tracks, .ox, .carriage, .buffalo,
      .bus, .carpet, .basket, .plant, .fire, .tv, .computer, .cannon, .cart, .horse, .raft,
      .palm, .yacht, .pillar, .jar, .statue, .obelisk, .boulder, .rubble, .crate, .shelf, .barrel, .sack,
      .shrub, .hunter, .fisher, .gatherer, .toolmaker, .cat, .papyrus,
      .chair, .bed, .bicycle, .lamppost, .flowers, .car, .table, .tree, .chest, .mud, .door, .window, .anubis, .ra, .chicken, .cow, .pig,
      .oilDerrick, .clockTower, .eiffelTower, .roboticArm, .skiRack, .rocket, .dragonCostume, .suitcase, .torpedo, .sarcophagus, .conveyorBelt, .maki, .nigiri, .shrimpRoll, .engine, .lantern, .pumpkin,
      .guitarCase, .babyGorilla, .lighthouseLamp, .projector, .driveInScreen, .zooPenguin,
      .loom, .well, .mineCart, .goldOre, .zebra, .elephant, .camera, .timeMachine, .sphinx,
      .jerrycan, .piano, .sheep, .kangaroo, .penguin, .cooler, .volleyball, .bones, .truck, .transformer, .solarPanel,
      .telescope, .woodpile, .evaporator, .waterTank, .container, .redContainer, .blueContainer, .lion, .sabertooth, .shell, .weaponsRack, .boar, .bear, .coal,
    ]
    return Set(
      items.filter { item in
        words.contains(item.rawValue) || words.contains(item.rawValue + "s")
          || (item == .guitarCase && text.contains("guitar case"))
          || !words.isDisjoint(with: aliases[item] ?? [])
      })
  }
}

// Compare the silhouette with the existing cell descriptor, then check color
// independently. A gray pile of rocks can be nearly as dark as a leafy shrub.
extension GridSample {
  func outdoorObject(
    _ i: Int, rows: Int, cols: Int, original: Feature, foliage: Int,
    dark: Int, white: Int, rules: CaseRules
  ) -> Feature {
    let values = descriptor(i, rows, cols)
    func distance(_ profile: [Int]) -> Int {
      zip(values, profile).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
    }
    var best = 11 * 11 * values.count
    var result: Feature?
    for (kind, profile) in BrightnessProfiles.rows(.outdoor) {
      switch kind {
      case .tree, .shrub: guard foliage >= 45 else { continue }
      case .cow: guard dark >= 60, white >= 45 else { continue }
      case .catapult: guard rules.playable[.catapult] == false, dark >= 270 else { continue }
      default: continue
      }
      let score = distance(profile)
      if score < best {
        best = score
        result = kind
      }
    }
    if let result, rules.blocks(result) { return result }
    // Weak guesses carry less information than the illustration itself.
    if original == .shrub && foliage < 20 || original == .shelf && rules.classes {
      let print = SymbolPrint(self, i, rows: rows, cols: cols)
      if print.match(blocked: true, rules: rules) == original
        || print.match(blocked: true, rules: rules, book: true) == original
      {
        return original
      }
      let confident = BrightnessProfiles.rows(.standard).contains {
        $0.0 == original && distance($0.1) < 8 * 8 * values.count
      }
      if !confident { return .blocked }
    }
    return original
  }
}

// Two 8×8 bit planes describe each illustrated symbol. One records relative
// shading, the other local edges. Position, page title and case number are
// deliberately absent.
struct SymbolPrint {
  let ink: UInt64
  let edge: UInt64
  let mean: Int
  let contrast: Int

  init(
    _ grid: GridSample, _ i: Int, rows: Int, cols: Int, side: Int? = nil, dx: Int = 0, dy: Int = 0
  ) {
    var shades = [Int]()
    for r in 0..<8 {
      for c in 0..<8 {
        var sum = 0
        for v in 0..<3 {
          for u in 0..<3 {
            let across = r * 3 + v + (side == nil ? 0 : 12)
            let along = c * 3 + u
            let x = ((i % cols) * 24 + (side == 1 ? across : along)) * 360 / (cols * 24)
            let y = ((i / cols) * 24 + (side == 1 ? along : across)) * 360 / (rows * 24)
            sum += grid.at(x + dx, y + dy)
          }
        }
        shades.append(sum / 9)
      }
    }
    mean = shades.reduce(0, +) / 64
    let sorted = shades.sorted()
    contrast = sorted[57] - sorted[5]
    var fill: UInt64 = 0
    var outline: UInt64 = 0
    for j in shades.indices {
      if shades[j] < mean { fill |= 1 << j }
      if shades[j] + 10 < max(shades[(j + 1) % 64], shades[(j + 8) % 64]) { outline |= 1 << j }
    }
    ink = fill
    edge = outline
  }

  var encoded: String { String(format: "%016llx%016llx%02x%02x", ink, edge, mean, contrast) }

  private init?(_ code: Substring) {
    guard code.count == 36, let ink = UInt64(code.prefix(16), radix: 16),
      let edge = UInt64(code.dropFirst(16).prefix(16), radix: 16),
      let mean = Int(code.suffix(4).prefix(2), radix: 16),
      let contrast = Int(code.suffix(2), radix: 16)
    else { return nil }
    self.ink = ink
    self.edge = edge
    self.mean = mean
    self.contrast = contrast
  }

  static let samples = readSamples("ObjectAndEdgePatterns")
  static let bookSamples = readSamples("SupplementalObjectPatterns")
  static func patternFile(_ patterns: [String: Set<String>], supplemental: Bool) -> String {
    let description = supplemental
      ? "Supplemental object patterns for alternate illustration styles"
      : "Primary object patterns and boundary samples for doors and windows"
    let header = [
      "# SPDX-License-Identifier: Apache-2.0",
      "",
      "# Casebook | " + description,
      "# Derived from private calibration samples. See docs/Development.md.",
      "# Each row contains a Feature name followed by one or more 36-digit hex patterns.",
      "# Hex digits per field: ink mask (16), edge mask (16), mean (2), contrast (2).",
      "# Both 8 x 8 masks can be rendered as coarse images of a patch. Bit 0 is top left.",
      "# A # starts a comment anywhere on a line.",
      "",
    ]
    let rows = patterns.keys.sorted().map { ([$0] + patterns[$0]!.sorted()).joined(separator: " ") }
    return (header + rows).joined(separator: "\n") + "\n"
  }
  static func readSamples(_ resource: String) -> [Feature: [SymbolPrint]] {
    parsePatterns(recognitionAid(resource))
  }
  static func parsePatterns(_ data: String) -> [Feature: [SymbolPrint]] {
    var result = [Feature: [SymbolPrint]]()
    for row in data.split(separator: "\n") {
      let fields = row.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
      guard let name = fields.first, let kind = Feature(rawValue: String(name)) else { continue }
      result[kind] = fields.dropFirst().compactMap(SymbolPrint.init)
    }
    return result
  }

  func distance(_ other: SymbolPrint) -> Int {
    (ink ^ other.ink).nonzeroBitCount + (edge ^ other.edge).nonzeroBitCount
      + abs(mean - other.mean) / 4 + abs(contrast - other.contrast) / 4
  }

  func match(blocked: Bool?, rules: CaseRules, limit: Int = 15, book: Bool = false) -> Feature? {
    var best = 27
    var next = 27
    var result: Feature?
    for (kind, variants) in (book ? Self.bookSamples : Self.samples) where !kind.edge {
      if let blocked, rules.blocks(kind) != blocked { continue }
      if kind.cornerMarker && !rules.glyphs.contains(kind) && !rules.tasks.contains(kind)
        && !(book && Feature.tasks.contains(kind) && !rules.tasks.isEmpty)
      {
        continue
      }
      var cost = 27
      for sample in variants { cost = min(cost, distance(sample)) }
      if cost < best {
        next = best
        best = cost
        result = kind
      } else {
        next = min(next, cost)
      }
    }
    guard let result, best + 3 <= next else { return nil }
    // A pale empty tile against a heavy wall can resemble part of a bed.
    // Require closer agreement for icons that would change a playable cell.
    let threshold = result == .bed ? 12 : result.solid ? limit : min(18, limit)
    return best <= threshold ? result : nil
  }
}

extension GridSample {
  // Older worksheets contain walls but omit the openings. Read those
  // narrowly from the illustration, only along known room boundaries.
  func readOpenings(_ board: inout MapBoard, references: Set<Feature>) {
    let kinds = references.intersection([.door, .window])
    guard !kinds.isEmpty else { return }
    let tracing = board.recoveredObjects == true && kinds.contains(.door)
      && board.referenceCorners != nil && min(board.rows, board.cols) >= 9
    let lattice = tracing ? InteriorLattice(self, rows: board.rows, cols: board.cols) : nil
    for i in board.cells.indices {
      for side in [1, 2] where board.cells[i].edges[side] == .wall {
        let shape = SymbolPrint(self, i, rows: board.rows, cols: board.cols, side: side)
        let scores = kinds.compactMap { kind -> (Feature, Int)? in
          guard let score = SymbolPrint.samples[kind]?.map({ shape.distance($0) }).min(),
            score <= 18
          else { return nil }
          return (kind, score)
        }
        if scores.count == 1 { board.paint(scores[0].0, i, side) }
        else if scores.isEmpty, let lattice, framedDoor(i, side, lattice) {
          board.paint(.door, i, side)
        }
      }
    }
  }

  // A printed door has two thin dark outlines enclosing a grey panel.
  // Average along the ruling to suppress dots, nearby furniture and text.
  private func framedDoor(_ i: Int, _ side: Int, _ lattice: InteriorLattice) -> Bool {
    let upright = side == 1
    let row = i / lattice.cols, col = i % lattice.cols
    let edge = upright ? lattice.vertical[col + 1][row] : lattice.horizontal[row + 1][col]
    let (x, y) = lattice.center(i)
    let along = upright ? y : x
    let unit = 360.0 / Double(upright ? lattice.cols : lattice.rows)
    let half = 90 / (upright ? lattice.rows : lattice.cols)
    guard along >= half && along + half <= 360 else { return false }
    let profile = (-16...16).map { k -> Int in
      let pos = edge + Int((Double(k) * unit / 30).rounded())
      var sum = 0
      for q in along-half...along+half { sum += upright ? at(pos, q) : at(q, pos) }
      return sum / (2 * half + 1)
    }
    for j in 12...20 {
      let panel = profile[j-1...j+1]
      guard panel.max()! - panel.min()! < 28 else { continue }
      let fill = (profile[j-1] + profile[j] + profile[j+1]) / 3
      let rim = max(profile[j-4...j-2].min()!, profile[j+2...j+4].min()!)
      let paper = min(profile[j-8...j-6].max()!, profile[j+6...j+8].max()!)
      if fill > rim + 14 && paper > fill + 35 && fill < 165 { return true }
    }
    return false
  }
}

extension GridSample {
  // Measure a small mark in the upper-left of a worksheet cell. The print
  // may shift relative to the nominal grid, so search nearby centers. A
  // line or a wall lacks the lighter paper surrounding a closed mark.
  func cornerStamp(_ i: Int, rows: Int, cols: Int, square: Bool) -> (strength: Int, hollow: Bool) {
    let w = 360.0 / Double(cols), h = 360.0 / Double(rows)
    let left = Double(i % cols) * w, top = Double(i / cols) * h
    let directions = [(1,0),(-1,0),(0,1),(0,-1),(1,1),(1,-1),(-1,1),(-1,-1)]
    var best = (strength: 0, hollow: false)
    for y in Int(top + h * 0.05)...Int(top + h * 0.40) {
      for x in Int(left + w * 0.05)...Int(left + w * 0.40) {
        var scores = [Int](), ink = 0, paper = 0
        for (u, v) in directions.prefix(square ? 4 : 8) {
          let scale = u * v == 0 ? 1.0 : 0.76
          func sample(_ radius: Double, _ shift: Double = 0) -> Int {
            at(x + Int((w * (radius * scale * Double(u) + shift * Double(v))).rounded()),
               y + Int((h * (radius * scale * Double(v) + shift * Double(u))).rounded()))
          }
          if square {
            // Each side must be a straight stroke with a light interior.
            var side = -255
            for radius in [0.078, 0.095, 0.11] {
              var total = 0
              for shift in [-0.055, 0, 0.055] {
                let outside = max(sample(0.145, shift), sample(0.16, shift))
                total += min(80, min(outside, sample(0.025, shift)) - sample(radius, shift))
              }
              side = max(side, total / 3)
            }
            scores.append(side)
          } else {
            let edge = min(sample(0.075), sample(0.098), sample(0.115))
            let outer = max(sample(0.143), sample(0.16))
            scores.append(min(75, outer - edge))
            ink += edge
            paper += outer
          }
        }
        if square {
          let score = scores.reduce(0,+) / 4 + min(0, scores.min()! - 12)
          if score > best.strength { best = (score, true) }
        } else {
          scores.sort()
          let score = scores[1...6].reduce(0,+) / 6 + min(0, scores[1] - 10) + min(0, scores[0] / 2)
          if score > best.strength {
            let center = (2 * at(x,y) + at(x-1,y) + at(x+1,y) + at(x,y-1) + at(x,y+1)) / 6
            best = (score, 2 * (center * 8 - ink) > paper - ink)
          }
        }
      }
    }
    return best
  }
}

// A second look for furniture on sparse illustrations. Shadows, tight page
// folds and curved grid lines can shift the print well off the cell center.
enum InteriorPrint {
  // Straight walls and rug borders resemble tables more than other objects.
  static let minimum: [Feature: Float] = [
    .plant: 0.52, .chair: 0.55, .tv: 0.49, .shelf: 0.54, .table: 0.75
  ]
  private static let weights: [(Feature, [Float])] = {
    let data = recognitionAid("InteriorPatterns")
    return data.split(separator: "\n").compactMap { row in
      let fields = row.prefix { $0 != "#" }.split(separator: " ")
      guard fields.count == 289, let kind = Feature(rawValue: String(fields[0])),
        minimum[kind] != nil else { return nil }
      let values = fields.dropFirst().compactMap { Float($0) }.map { $0 / (32 * 288) }
      return values.count == 288 ? (kind, values) : nil
    }
  }()

  static func offsets(_ size: Double) -> [Int] {
    (0..<36).map { Int((((Double($0) + 0.5) / 36 - 0.5) * size * 0.82).rounded()) }
  }

  // Two normalized 12x12 channels. A contrast floor prevents nearly blank
  // paper from receiving high scores after normalization.
  static func describe(_ grid: GridSample, _ x: Int, _ y: Int, _ xs: [Int], _ ys: [Int]) -> [Float] {
    var vector = [Float](repeating: 0, count: 288)
    for i in 0..<144 {
      var low = 255, high = 0, sum = 0
      for v in 0..<3 {
        for u in 0..<3 {
          let pixel = grid.at(x + xs[i % 12 * 3 + u], y + ys[i / 12 * 3 + v])
          low = min(low, pixel)
          high = max(high, pixel)
          sum += pixel
        }
      }
      vector[i] = Float(sum) / 9
      vector[i + 144] = Float(min(high - low, 100))
    }
    for start in [0, 144] {
      let range = start..<(start + 144)
      let mean = vector[range].reduce(0,+) / 144
      var energy: Float = 0
      for j in range {
        vector[j] -= mean
        energy += vector[j] * vector[j]
      }
      let scale = max(start == 0 ? 15 : 22, sqrt(energy / 144))
      for j in range { vector[j] /= scale }
    }
    return vector
  }

  static func recover(_ board: inout MapBoard, from grid: GridSample, mask: [Bool]?,
                      rules: CaseRules, references: Set<Feature>, worksheet: GridSample?) -> Bool {
    guard board.sparseObjects, board.manuallyEdited != true, !board.hasMarks,
      !weights.isEmpty else { return false }
    let w = 360.0 / Double(board.cols), h = 360.0 / Double(board.rows)
    let xs = offsets(w), ys = offsets(h)
    let lattice = worksheet != nil && mask == nil ? InteriorLattice(grid, rows: board.rows, cols: board.cols) : nil
    let outdoor = !references.isDisjoint(with: CorrectionPattern.outdoor)
    var proposals = [(Int, Feature)]()
    for i in board.cells.indices {
      if Task.isCancelled { return false }
      let cell = board.cells[i]
      guard (cell.feature == .floor || cell.feature == .blocked), cell.marker == nil else { continue }
      let models = weights.filter { kind, _ in
        if let mask { return mask[i] == rules.blocks(kind) }
        if (worksheet == nil || kind == .tv) && !references.contains(kind) { return false }
        return cell.feature != .blocked || rules.blocks(kind)
      }
      if models.isEmpty { continue }
      var scores = [Float](repeating: 0, count: models.count)
      let center = outdoor ? lattice?.center(i) : nil
      let x = center.map { Double($0.0) } ?? (Double(i % board.cols) + 0.5) * w
      let y = center.map { Double($0.1) } ?? (Double(i / board.cols) + 0.5) * h
      for dy in -8...8 {
        for dx in -6...6 {
          let vector = describe(grid, Int((x + Double(dx) * w / 20).rounded()),
                                Int((y + Double(dy) * h / 20).rounded()), xs, ys)
          for j in models.indices {
            let model = models[j].1
            var score: Float = 0
            for k in vector.indices { score += vector[k] * model[k] }
            scores[j] = max(scores[j], score)
          }
        }
      }
      let matches = models.indices.filter { scores[$0] >= minimum[models[$0].0]! }
      if matches.count == 1 { proposals.append((i, models[matches[0]].0)) }
    }
    // Require independent support for this drawing style before applying
    // any prediction. Never fill up to an expected number of obstacles.
    let kinds = Set(proposals.map { $0.1 })
    let supported = proposals.count >= 3 && (kinds.count >= 2 || !references.isDisjoint(with: kinds))
    guard supported || (outdoor && lattice != nil) else { return false }
    var candidate = board
    if supported {
      for (i, kind) in proposals { candidate.cells[i].feature = kind }
    }
    if let worksheet, let lattice, !CorrectionPattern.all.isEmpty {
      var topology = candidate
      if topology.partitioned != true { worksheet.partition(&topology) }
      let candidates = CorrectionPattern.matches(topology, grid: grid, lattice: lattice,
        rules: rules, references: references)
      let corroborated = candidates.filter { references.contains($0.1) }
      guard supported || (corroborated.count >= 4 && Set(corroborated.map { $0.1 }).count >= 2)
      else { return false }
      for (ids, kind, _) in candidates {
        for i in ids { candidate.cells[i].paintObject(kind) }
      }
      // The frame can cover part of a cell beyond the original crop.
      // Retain calibrated matches and only re-check unnamed squares in the
      // same geometry shown by the overlay. Never replace an occupancy mask.
      if let pixels = grid.originalPixels, let warp = BoardAlignment(pixels, topology) {
        let aligned = warp.sample(pixels)
        let matches = CorrectionPattern.matches(topology, grid: aligned,
          lattice: InteriorLattice(aligned, rows: board.rows, cols: board.cols),
          rules: rules, references: references)
        for (ids, kind, score) in matches where ids.allSatisfy({ candidate.cells[$0].feature == .floor }) {
          // A column of tiled floor, or a rug, can resemble a tall table.
          // Require a stronger match for this shape and for isolated tables.
          let horizontal = ids.count > 1 && ids[1] == ids[0] + 1
          if kind == .table && score < (horizontal ? 0.72 : 0.80) { continue }
          if !CorrectionPattern.outdoor.contains(kind) && score < 0.62 { continue }
          for i in ids { candidate.cells[i].feature = kind }
        }
      }
    } else if !supported { return false }
    candidate.recoveredObjects = true
    board = candidate
    return true
  }
}

// Trace printed rulings locally. A book fold can move a row by half a square
// near the spine while leaving the opposite edge almost straight.
struct InteriorLattice {
  let rows, cols: Int
  let horizontal, vertical: [[Int]]

  init(_ grid: GridSample, rows: Int, cols: Int) {
    self.rows = rows
    self.cols = cols
    func trace(_ count: Int, across: Int, upright: Bool) -> [[Int]] {
      let step = 360.0 / Double(count), pitch = 360.0 / Double(across)
      let radius = Int(step * 0.56)
      let shifts = Array(-radius...radius)
      let slope = max(2, Int(step * 0.19))
      var lines = Array(repeating: Array(repeating: 0, count: across), count: count + 1)
      for segment in 0..<across {
        let center = Int((Double(segment) + 0.5) * pitch)
        let span = Int(pitch * 0.43)
        var costs = shifts.map { _ in 0 }
        var parents = [[Int]]()
        // Fit all parallel lines together so adjacent rows cannot collapse
        // onto a single heavy wall near the middle of their search ranges.
        for line in 0...count {
          let expected = Int((Double(line) * step).rounded())
          var next = costs, parent = costs
          for j in shifts.indices {
            let p = expected + shifts[j]
            var evidence = 0
            if (2...358).contains(p) {
              for q in (center - span)...(center + span) {
                func sample(_ n: Int) -> Int { upright ? grid.at(n, q) : grid.at(q, n) }
                let ink = (sample(p - 4) + sample(p + 4)) / 2 - sample(p)
                evidence += min(55, max(0, ink - 8))
              }
            }
            var best = j
            for k in max(0, j - slope)...min(costs.count - 1, j + slope)
              where costs[k] - abs(k - j) * 60 > costs[best] - abs(best - j) * 60 {
              best = k
            }
            let previous = segment > 0 ? lines[line][segment - 1] : expected
            next[j] = costs[best] - abs(best - j) * 60 + evidence
              - 4 * abs(shifts[j]) - 15 * abs(p - previous)
            parent[j] = best
          }
          costs = next
          parents.append(parent)
        }
        var j = costs.indices.max { costs[$0] < costs[$1] }!
        for line in (0...count).reversed() {
          lines[line][segment] = Int((Double(line) * step).rounded()) + shifts[j]
          j = parents[line][j]
        }
      }
      return lines
    }
    horizontal = trace(rows, across: cols, upright: false)
    vertical = trace(cols, across: rows, upright: true)
  }

  func center(_ i: Int, width: Int = 1, height: Int = 1) -> (Int, Int) {
    let r = i / cols, c = i % cols
    func midpoint(_ lines: [[Int]], _ start: Int, _ size: Int, _ cross: Int, _ span: Int,
                  _ count: Int) -> Int {
      let pitch = 360.0 / Double(count)
      let nominal = (Double(start) + Double(size) / 2) * pitch
      var offsets = [Double]()
      for line in start...(start + size) where line > 0 && line < count {
        for segment in cross..<(cross + span) {
          offsets.append(Double(lines[line][segment]) - Double(line) * pitch)
        }
      }
      if offsets.isEmpty { return Int(nominal.rounded()) }
      offsets.sort()
      let middle = (offsets[(offsets.count - 1) / 2] + offsets[offsets.count / 2]) / 2
      return Int((nominal + middle).rounded())
    }
    return (midpoint(vertical, c, width, r, height, cols),
            midpoint(horizontal, r, height, c, width, rows))
  }
}

// Use the same sampling window and topology checks in training and scanning.
struct InteriorPatch: Hashable {
  let width, height: Int
  func indices(_ start: Int, in board: MapBoard) -> [Int]? {
    let cols = board.cols
    guard start % cols + width <= cols, start / cols + height <= board.rows else { return nil }
    var result = [Int]()
    for r in 0..<height {
      for c in 0..<width {
        let i = start + r * cols + c
        let cell = board.cells[i]
        guard cell.feature != .outside, cell.area == board.cells[start].area,
          c == 0 || (!cell.dividesRoom(3) && !board.cells[i-1].dividesRoom(1)),
          r == 0 || (!cell.dividesRoom(0) && !board.cells[i-cols].dividesRoom(2))
        else { return nil }
        result.append(i)
      }
    }
    return result
  }

  func offsets(_ board: MapBoard) -> ([Int], [Int]) {
    // Include outer trim on spans. Keep single-cell samples clear of walls.
    let scale = width * height > 1 ? 0.99 / 0.82 : 1
    return (InteriorPrint.offsets(360 * Double(width) / Double(board.cols) * scale),
            InteriorPrint.offsets(360 * Double(height) / Double(board.rows) * scale))
  }
}

struct CorrectionPattern {
  static let outdoor: Set<Feature> = [.shrub, .cow, .pig, .horse, .mud]
  let kind: Feature
  let patch: InteriorPatch
  let vector: [Float]

  static let all = parse(recognitionAid("CorrectionPatterns"))

  static func parse(_ text: String) -> [Self] {
    return text.split(separator: "\n").compactMap { line in
      let fields = line.prefix { $0 != "#" }.split(separator: " ")
      guard fields.count == 292, let kind = Feature(rawValue: String(fields[0])),
        let w = Int(fields[1]), let h = Int(fields[2]), (1...3).contains(w), (1...3).contains(h),
        let count = Int(fields[3]), count >= 2 else { return nil }
      let values = fields.dropFirst(4).compactMap { Float($0) }.map { $0 / (32 * 288) }
      guard values.count == 288 else { return nil }
      return Self(kind: kind, patch: InteriorPatch(width: w, height: h), vector: values)
    }
  }

  static func matches(_ board: MapBoard, grid: GridSample, lattice: InteriorLattice,
                      rules: CaseRules, references: Set<Feature>,
                      patterns: [Self] = all) -> [([Int], Feature, Float)] {
    var results = [([Int], Feature, Float)]()
    let applicable = patterns.filter { !$0.kind.edge &&
      (!outdoor.contains($0.kind) || references.contains($0.kind)) }
    let groups = Dictionary(grouping: applicable, by: \.patch)
    for (patch, models) in groups {
      let (xs, ys) = patch.offsets(board)
      let span = patch.width * patch.height > 1
      for i in board.cells.indices {
        if Task.isCancelled { return [] }
        guard let ids = patch.indices(i, in: board) else { continue }
        let covered = ids.filter { board.cells[$0].feature != .floor && board.cells[$0].feature != .blocked }
        let valid = models.filter { model in
          // Allow one foreground object on a well-supported carpet span.
          if !covered.isEmpty {
            guard model.kind == .carpet, references.contains(.carpet), covered.count == 1,
              ids.count >= 4, !board.cells[covered[0]].hasCarpet else { return false }
          }
          if ids.contains(where: { board.cells[$0].corner != nil }) { return false }
          if model.kind == .tv && !references.contains(.tv) { return false }
          let blocked = rules.blocks(model.kind)
          return ids.allSatisfy { j in
            return blocked || board.cells[j].feature != .blocked
          }
        }
        guard !valid.isEmpty else { continue }
        let (x, y) = lattice.center(i, width: patch.width, height: patch.height)
        var scores = [Float](repeating: 0, count: valid.count)
        var centers = Array(repeating: (x, y), count: valid.count)
        let radius = span ? 4 : 3
        for dy in -radius...radius {
          for dx in -radius...radius {
            let sample = InteriorPrint.describe(grid, x + dx * 18 / board.cols, y + dy * 18 / board.rows, xs, ys)
            for j in valid.indices {
              let vector = valid[j].vector
              var score: Float = 0
              for k in sample.indices { score += sample[k] * vector[k] }
              if score > scores[j] {
                scores[j] = score
                centers[j] = (x + dx * 18 / board.cols, y + dy * 18 / board.rows)
              }
            }
          }
        }
        for j in valid.indices {
          let kind = valid[j].kind
          let threshold: Float
          switch kind {
          case .cow, .shrub, .horse, .pig, .mud: threshold = 0.58
          case .carpet:
            guard span, scores[j] >= 0.64 else { continue }
            // Empty floor framed by grid lines also resembles a rug.
            // Reject visible grid lines through the middle of the fabric.
            let (cx, cy) = centers[j]
            let rx = patch.width * 100 / board.cols, ry = patch.height * 100 / board.rows
            var edges = 0
            for v in (cy-ry)...(cy+ry) {
              for u in (cx-rx)...(cx+rx) {
                if abs(grid.at(u+1, v) - grid.at(u-1, v)) > 24
                  || abs(grid.at(u, v+1) - grid.at(u, v-1)) > 24 { edges += 1 }
              }
            }
            guard edges * 100 < (2 * rx + 1) * (2 * ry + 1) else { continue }
            threshold = covered.isEmpty ? 0.64 : 0.78
          case .bed:
            guard ids.count == 2 else { continue }
            threshold = 0.65
          case .table: threshold = span ? 0.69 : 0.73
          default: threshold = max(0.58, InteriorPrint.minimum[kind] ?? 1)
          }
          if scores[j] >= threshold { results.append((ids, kind, scores[j])) }
        }
      }
    }
    // Ambiguous overlapping spans are safer left for review.
    let votes = Dictionary(grouping: results.flatMap { $0.0 }, by: { $0 })
    return results.filter { match in match.0.allSatisfy { votes[$0]?.count == 1 } }
  }
}

// Compare the same 12×12 channels at nearby centers to tolerate page curvature.
// Only fill unknown cells. An explicit worksheet decision takes precedence.
enum CellProfiles {
  struct Profile {
    let kind: Feature
    let minimum: Float
    let vector: [Float]
  }

  private static let data = recognitionAid("CellProfiles")
  static let profiles = parse(data)
  static let roomProfiles = parse(data, room: true)
  private static let shadedProfiles = parse(data.split(separator: "\n")
    .filter { $0.hasPrefix("shaded ") }.map { String($0.dropFirst(7)) }.joined(separator: "\n"))

  // Only classify silhouettes on squares independently confirmed as shaded.
  static func shadedObject(_ grid: GridSample, _ i: Int, rows: Int, cols: Int) -> Feature? {
    let xs = InteriorPrint.offsets(360 / Double(cols)), ys = InteriorPrint.offsets(360 / Double(rows))
    let x = Int(((Double(i % cols) + 0.5) * 360 / Double(cols)).rounded())
    let y = Int(((Double(i / cols) + 0.5) * 360 / Double(rows)).rounded())
    var match: Feature?
    for dx in stride(from: -4, through: 4, by: 2) {
      for dy in stride(from: -4, through: 4, by: 2) {
        let sample = InteriorPrint.describe(grid, x + dx, y + dy, xs, ys)
        for profile in shadedProfiles {
          var score: Float = 0
          vDSP_dotpr(sample, 1, profile.vector, 1, &score, 288)
          if score >= profile.minimum {
            if let prior = match, prior != profile.kind { return nil }
            match = profile.kind
          }
        }
      }
    }
    return match
  }
  private static let weights = (0..<288).flatMap { j in profiles.map { $0.vector[j] } }

  static let legendProfiles = parse(data, group: "legend")
  static let heraldicProfiles = parse(data, group: "heraldic")

  static func parse(_ text: String, room: Bool = false, group: String? = nil) -> [Profile] {
    text.split(separator: "\n").compactMap { row in
      var fields = row.prefix { $0 != "#" }.split(separator: " ")
      if let tag = room ? "room" : group {
        guard fields.first == Substring(tag) else { return nil }
        fields.removeFirst()
      }
      guard fields.count == 291, let kind = Feature(rawValue: String(fields[0])),
        !kind.edge, !kind.cornerMarker, let count = Int(fields[1]), count >= (room || group != nil ? 2 : 3),
        let percent = Int(fields[2]), (1...100).contains(percent) else { return nil }
      let vector = fields.dropFirst(3).compactMap { Int($0) }.map { Float($0) / (32 * 288) }
      guard vector.count == 288 else { return nil }
      return Profile(kind: kind, minimum: Float(percent) / 100, vector: vector)
    }
  }

  static func recover(_ board: inout MapBoard, grid: GridSample, mask: [Bool]?, rules: CaseRules) {
    guard !profiles.isEmpty, board.manuallyEdited != true, !board.hasMarks else { return }
    let lattice = InteriorLattice(grid, rows: board.rows, cols: board.cols)
    let xs = InteriorPrint.offsets(360 / Double(board.cols))
    let ys = InteriorPrint.offsets(360 / Double(board.rows))
    let count = profiles.count
    var scores = [Float](repeating: 0, count: count * 25)
    var samples = [Float]()
    samples.reserveCapacity(25 * 288)
    for i in board.cells.indices {
      if Task.isCancelled { return }
      let cell = board.cells[i]
      guard cell.feature == .floor || cell.feature == .blocked, cell.corner == nil else { continue }
      let (x, y) = lattice.center(i)
      samples.removeAll(keepingCapacity: true)
      for dy in -2...2 {
        for dx in -2...2 {
          samples += InteriorPrint.describe(grid, x + dx * 18 / board.cols,
                                            y + dy * 18 / board.rows, xs, ys)
        }
      }
      vDSP_mmul(samples, 1, weights, 1, &scores, 1, 25, vDSP_Length(count), 288)
      var match: Feature?
      for j in scores.indices {
        let profile = profiles[j % count]
        guard scores[j] >= profile.minimum else { continue }
        if let mask, rules.blocks(profile.kind) != mask[i] { continue }
        if cell.feature == .blocked && !rules.blocks(profile.kind) { continue }
        if let prior = match, prior != profile.kind {
          match = nil
          break
        }
        match = profile.kind
      }
      if let match { board.cells[i].feature = match }
    }
  }
}

extension GridSample {
  // Small illustrated rooms use larger furniture than the standard cell
  // profiles. Match beds as a unit after partitioning so a wall splits a span.
  func refineFurniture(_ board: inout MapBoard, worksheet: GridSample?, rules: CaseRules) {
    if refineLegend(&board, worksheet: worksheet, rules: rules) { return }
    let n = board.cols
    guard n == board.rows, (5...8).contains(n), board.capacity == nil,
      board.manuallyEdited != true, !board.hasMarks,
      !board.cells.contains(where: { $0.feature == .outside }) else { return }
    let mask = worksheet?.occupancyMask(n, n)
    var matches = [(score: Float, kind: Feature, cells: [Int])]()
    func offsets(_ span: Int) -> [Int] {
      InteriorPrint.offsets(360 * Double(span) / Double(n) * (span == 1 ? 0.85 : 0.98) / 0.82)
    }
    func center(_ index: Int, _ span: Int) -> Int {
      Int(((Double(index) + Double(span) / 2) * 360 / Double(n)).rounded(.toNearestOrEven))
    }
    for (w, h) in [(1, 1), (2, 1), (1, 2)] {
      let profiles = CellProfiles.roomProfiles.filter { ($0.kind == .bed) == (w * h == 2) }
      guard !profiles.isEmpty else { continue }
      let weights = (0..<288).flatMap { j -> [Float] in
        let k = h == 1 ? j : j / 144 * 144 + j % 12 * 12 + j % 144 / 12
        return profiles.map { $0.vector[k] }
      }
      let xs = offsets(w), ys = offsets(h)
      let patch = InteriorPatch(width: w, height: h)
      var scores = [Float](repeating: 0, count: 49 * profiles.count)
      var samples = [Float]()
      samples.reserveCapacity(49 * 288)
      for i in board.cells.indices {
        if Task.isCancelled { return }
        guard let cells = patch.indices(i, in: board),
          cells.allSatisfy({ board.cells[$0].corner == nil }) else { continue }
        let x = center(i % n, w), y = center(i / n, h)
        samples.removeAll(keepingCapacity: true)
        for dy in -3...3 {
          for dx in -3...3 {
            samples += InteriorPrint.describe(self, x + dx * 15 / n, y + dy * 15 / n, xs, ys)
          }
        }
        vDSP_mmul(samples, 1, weights, 1, &scores, 1, 49, vDSP_Length(profiles.count), 288)
        guard let j = scores.indices.max(by: { scores[$0] < scores[$1] }) else { continue }
        let profile = profiles[j % profiles.count]
        // A partial bed from the symbol pass corroborates a weaker pair.
        let partial = profile.kind == .bed && cells.contains { board.cells[$0].feature == .bed }
        guard scores[j] >= profile.minimum - (partial ? 0.07 : 0) else { continue }
        if let mask, cells.contains(where: { mask[$0] != rules.blocks(profile.kind) }) { continue }
        matches.append((scores[j], profile.kind, cells))
      }
    }
    var used = Set<Int>()
    let accepted = matches.sorted { $0.score > $1.score }.filter { match in
      guard used.isDisjoint(with: match.cells) else { return false }
      used.formUnion(match.cells)
      return true
    }
    guard accepted.count >= 2 else { return }
    for match in accepted {
      for i in match.cells { board.cells[i].feature = match.kind }
    }
    // Room captions near the bottom of a cell can resemble table legs.
    // Preserve spans and require unmarked paper across the upper interior.
    guard mask == nil else { return }
    let pairedBed = accepted.contains { $0.kind == .bed }
    func hasInk(_ i: Int) -> Bool {
      let row = i / n, col = i % n
      for y in 5...22 {
        for x in 5...34 {
          if at(((40 * col + x) * 9 + n / 2) / n,
                ((40 * row + y) * 9 + n / 2) / n) < 135 { return true }
        }
      }
      return false
    }
    for i in board.cells.indices where !used.contains(i) && board.cells[i].corner == nil {
      let kind = board.cells[i].feature
      guard kind == .table || (kind == .bed && pairedBed), !hasInk(i) else { continue }
      let row = i / n, col = i % n
      if col > 0 && board.cells[i - 1].feature == kind && !board.cells[i].dividesRoom(3) { continue }
      if col + 1 < n && board.cells[i + 1].feature == kind && !board.cells[i].dividesRoom(1) { continue }
      if row > 0 && board.cells[i - n].feature == kind && !board.cells[i].dividesRoom(0)
        && hasInk(i - n) { continue }
      if row + 1 < n && board.cells[i + n].feature == kind && !board.cells[i].dividesRoom(2)
        && hasInk(i + n) { continue }
      board.cells[i].feature = .floor
    }
  }
}

extension GridSample {
  // Match wide silhouettes before individual cells. A legend word alone
  // never creates a feature without visual support from the illustration.
  private func refineLegend(_ board: inout MapBoard, worksheet: GridSample?, rules: CaseRules) -> Bool {
    let references = board.checkedObjects ?? []
    let distinctive: Set<Feature> = [.tracks, .carriage, .ox, .buffalo]
    let heraldic = (rules.classes && board.cols <= 9 && board.rows >= board.cols)
      || (worksheet == nil && board.cols == board.rows && references.isSuperset(of: [.chair, .crate, .shelf]))
    guard heraldic || !references.isDisjoint(with: distinctive), !board.hasMarks,
      board.manuallyEdited != true else { return false }
    let family = heraldic ? CellProfiles.heraldicProfiles : CellProfiles.legendProfiles
    let cols = board.cols, rows = board.rows
    let ys = InteriorPrint.offsets(360 / Double(rows))
    var hits = [Int: Feature]()
    for width in [2, 1] {
      let profiles = family.filter {
        ($0.kind == .carriage) == (width == 2)
          && (!distinctive.contains($0.kind) || references.contains($0.kind))
      }
      if profiles.isEmpty { continue }
      let xs = InteriorPrint.offsets(360 * Double(width) / Double(cols))
      for i in board.cells.indices where hits[i] == nil && board.cells[i].feature != .outside {
        if width == 2 && (i % cols + 1 == cols || board.cells[i].dividesRoom(1)
          || board.cells[i+1].feature == .outside || board.cells[i+1].dividesRoom(3)) { continue }
        let x = Int(((Double(i % cols) + Double(width) / 2) * 360 / Double(cols)).rounded())
        let y = Int(((Double(i / cols) + 0.5) * 360 / Double(rows)).rounded())
        var matches = Set<Feature>()
        for dx in stride(from: -4, through: 4, by: 2) {
          for dy in stride(from: -4, through: 4, by: 2) {
            let sample = InteriorPrint.describe(self, x + dx, y + dy, xs, ys)
            for profile in profiles {
              var score: Float = 0
              vDSP_dotpr(sample, 1, profile.vector, 1, &score, 288)
              if score >= profile.minimum { matches.insert(profile.kind) }
            }
          }
        }
        if matches.count == 1, let kind = matches.first {
          for j in i..<(i + width) { hits[j] = kind }
        }
      }
    }
    if heraldic {
      guard hits.count >= 5, Set(hits.values).count >= 3, rules.classes || hits.values.contains(.rubble),
        !references.isDisjoint(with: hits.values) else { return false }
      for (i, kind) in hits { board.cells[i].paintObject(kind) }
      board.recoveredObjects = true
      return true
    }
    guard let worksheet, hits.values.filter({ distinctive.contains($0) }).count >= 2 else { return false }
    board.recoveredObjects = true
    // Compare against nearby paper under the same lighting. Discard the
    // brightest reading per column so glare cannot turn a floor into a wall.
    let shades = worksheet.brightness(rows, cols)
    let paper = (0..<cols).map { col in
      (0..<rows).map { shades[$0 * cols + col] }.sorted()[max(0, rows - 2)]
    }
    let shaded = shades.indices.map { paper[$0 % cols] - shades[$0] >= 18 }
    let solid = hits.filter { rules.blocks($0.value) }
    if solid.count >= 4 && solid.keys.filter({ shaded[$0] }).count * 4 >= solid.count * 3 {
      for i in board.cells.indices where hits[i] == nil && board.cells[i].feature != .outside {
        let feature = board.cells[i].feature
        if shaded[i] && feature == .floor { board.cells[i].feature = .blocked }
        if !shaded[i] && rules.blocks(feature) { board.cells[i].feature = .floor }
      }
    }
    for (i, kind) in hits { board.cells[i].feature = kind }
    return true
  }
}

// The two ends of a vehicle have similar colors. Compare a full span with
// its reflected profile, preserving contrasts across the cell boundaries.
private enum DirectionProfile {
  static let patterns: [String: [Double]] = {
    var out = [String: [Double]]()
    for line in recognitionAid("DirectionProfiles").split(separator: "\n") where !line.hasPrefix("#") {
      let fields = line.split(whereSeparator: \.isWhitespace)
      guard let key = fields.first, fields.count == 11,
        fields.dropFirst().allSatisfy({ $0.count == 20 }) else { continue }
      let values = fields.dropFirst().joined().compactMap(\.wholeNumberValue).map { Double($0) }
      guard values.count == 200 else { continue }
      let mean = values.reduce(0, +) / 200
      let centered = values.map { $0 - mean }
      let length = sqrt(centered.reduce(0) { $0 + $1 * $1 })
      if length > 0 { out[String(key)] = centered.map { $0 / length } }
    }
    return out
  }()

  struct Match {
    let cells: [Int]
    let kind: Feature
    let direction: ObjectDirection
    let score: Double
    let gap: Double
  }
}

extension GridSample {
  // Pool nine samples per bin. Shift the sampling window slightly to absorb
  // page curvature and imperfect grid estimates. The ends share one scale.
  private func facing(_ indices: [Int], vertical: Bool, board: MapBoard, kind: Feature,
                      names: [String]) -> DirectionProfile.Match? {
    let filters = names.compactMap { DirectionProfile.patterns[$0] }
    guard let start = indices.first, !filters.isEmpty else { return nil }
    let row = start / board.cols, col = start % board.cols
    let long = vertical ? row : col, short = vertical ? col : row
    let u = 360 / Double(vertical ? board.rows : board.cols)
    let v = 360 / Double(vertical ? board.cols : board.rows)
    let extent = Double(indices.count)
    var forward = 0.0, reverse = 0.0
    var tile = [Double](repeating: 0, count: 200)
    let offsets = (kind == .boat && extent > 3) || (kind == .car && !vertical
      && indices.allSatisfy { board.cells[$0].feature == .car }) ? -6...6 : -2...2
    for dx in offsets {
      let xs = (0..<60).map { x in
        Int(((Double(long) + extent * (Double(x) + 0.5) / 60 + Double(dx) * 0.065) * u).rounded())
      }
      for dy in offsets {
        let ys = (0..<30).map { y in
          Int(((Double(short) + (Double(y) + 0.5) / 30 + Double(dy) * 0.065) * v).rounded())
        }
        var total = 0.0, squares = 0.0
        for k in tile.indices {
          var sum = 0
          for i in 0..<3 {
            let y = ys[k / 20 * 3 + i]
            for j in 0..<3 {
              let x = xs[k % 20 * 3 + j]
              sum += vertical ? at(y, x) : at(x, y)
            }
          }
          let value = Double(sum) / 9
          total += value
          squares += value * value
          tile[k] = value
        }
        let length = sqrt(max(20000, squares - total * total / 200))
        for filter in filters {
          var a = 0.0, b = 0.0
          for k in tile.indices {
            a += tile[k] * filter[k]
            b += tile[k] * filter[k + 19 - 2 * (k % 20)]
          }
          forward = max(forward, a / length)
          reverse = max(reverse, b / length)
        }
      }
    }
    let positive: ObjectDirection = vertical ? .south : .east
    return .init(cells: indices, kind: kind, direction: forward > reverse ? positive : positive.reversed,
                 score: max(forward, reverse), gap: abs(forward - reverse))
  }

  func inferDirections(_ board: inout MapBoard, text: String) {
    guard board.manuallyEdited != true, !board.hasMarks, board.rows > 0, board.cols > 0,
      board.rows * board.cols == board.cells.count, !Task.isCancelled else { return }
    let words = CaseRules.normalized(text)
    let truck = words.contains("truck") && words.contains("front")
    let jet = words.contains("jet") && words.contains("front square")
    let dragon = words.contains("dragon boat")
    let parade = words.contains("rear half") && words.contains("float")
    var candidates = [DirectionProfile.Match]()
    for vertical in [false, true] {
      let side = vertical ? 2 : 1
      for i in board.cells.indices {
        guard let j = board.neighbor(i, side), !board.cells[i].dividesRoom(side),
          !board.cells[j].dividesRoom((side + 2) % 4) else { continue }
        let pair = [i, j]
        let features = pair.map { board.cells[$0].feature }
        func propose(_ kind: Feature, _ span: [Int], _ names: [String], _ minimum: Double) {
          guard span.allSatisfy({ board.cells[$0].orientation == nil && board.cells[$0].marker == nil }),
            let hit = facing(span, vertical: vertical, board: board, kind: kind, names: names),
            hit.score >= minimum else { return }
          candidates.append(hit)
        }
        if features.allSatisfy({ $0 == .car || $0 == .floor || (truck && $0 == .blocked) }),
          features.contains(.car) || (truck && features.allSatisfy { $0 == .blocked }) {
          let profiles = truck ? [vertical ? "truckV" : "truckH"]
            : vertical ? ["carV", "carVDark"] : ["carH", "carHDark", "carHBlue"]
          let minimum = features.allSatisfy { $0 == .car } ? (vertical ? 0.75 : 0.4)
            : (truck ? (vertical ? 0.80 : 0.59) : 0.86)
          propose(.car, pair, profiles, minimum)
        }
        if features.allSatisfy({ $0 == .bed || $0 == .floor }),
          features.contains(.bed) {
          propose(.bed, pair, ["bed"], features.allSatisfy { $0 == .bed } ? 0.68 : 0.91)
        }
        if vertical && features.allSatisfy({ $0 == .boat }) {
          propose(.boat, pair, ["boatV"], 0.7)
        }
        if let k = board.neighbor(j, side), !board.cells[j].dividesRoom(side),
          !board.cells[k].dividesRoom((side + 2) % 4) {
          let triple = features + [board.cells[k].feature]
          if triple.allSatisfy({ $0 == .bus }) { propose(.bus, [i,j,k], ["bus"], 0.5) }
          if jet && triple[1] == .blocked && triple.filter({ $0 == .blocked }).count == 2
            && triple.allSatisfy({ [.blocked, .floor, .car, .jet].contains($0) }) {
            propose(.jet, [i,j,k], ["jet"], 0.55)
          }
        }
      }
    }
    // Strong matches resolve the axis first, including touching vertical
    // vehicles which a left-to-right run would otherwise pair across lanes.
    var used = Set<Int>()
    var accepted = [DirectionProfile.Match]()
    for hit in candidates.sorted(by: { $0.score > $1.score }) {
      let span = hit.cells
      guard used.isDisjoint(with: span), let first = span.first else { continue }
      var direction = hit.direction
      if hit.kind == .car || hit.kind == .bus {
        let room = board.room(containing: first)
        let road = (board.labels ?? []).first { room.contains(board.labelCell($0)) }
        let heading = road.flatMap { label in
          ObjectDirection.allCases.first { label.text.lowercased().contains($0.rawValue + "bound") }
        }
        if let heading, heading.vertical == direction.vertical { direction = heading }
        else if hit.score < 0.49 || hit.gap < 0.025 {
          let peers = accepted.filter {
            $0.kind == hit.kind && $0.direction.vertical == direction.vertical && room.contains($0.cells[0])
          }
          guard let peer = peers.first,
            peers.allSatisfy({ $0.direction == peer.direction }) else { continue }
          direction = peer.direction
        }
      } else if hit.gap < 0.06 { continue }
      if hit.kind == .jet {
        let nose = (direction == .west || direction == .north) ? first : span[2]
        guard board.cells[nose].feature != .blocked else { continue }
        board.cells[nose].feature = .jet
      } else {
        for k in span where board.cells[k].feature != hit.kind { board.cells[k].feature = hit.kind }
      }
      for k in span { board.cells[k].orientation = direction }
      if hit.gap >= 0.025 && hit.score >= 0.49 && direction == hit.direction { accepted.append(hit) }
      used.formUnion(span)
    }
    if parade { inferFloatDirections(&board) }
    if dragon { inferLongBoats(&board) }
  }
}

extension GridSample {
  // A shaded 2×2 front immediately to the right of four open deck positions
  // matches the supported rear-deck layout. Leave other layouts untouched.
  private func inferFloatDirections(_ board: inout MapBoard) {
    guard board.rows >= 2 && board.cols >= 4 else { return }
    for start in board.cells.indices where start % board.cols <= board.cols - 4 && start / board.cols < board.rows - 1 {
      let block = (0..<8).map { start + ($0 / 4) * board.cols + $0 % 4 }
      guard block.enumerated().allSatisfy({ offset, i in
        let cell = board.cells[i]
        return cell.orientation == nil && cell.marker == nil
          && (offset % 4 < 2 ? [.floor, .carriage].contains(cell.feature) : cell.feature == .blocked)
          && (offset % 4 == 3 || !cell.dividesRoom(1)) && (offset >= 4 || !cell.dividesRoom(2))
      }) else { continue }
      for (offset, i) in block.enumerated() {
        if offset % 4 < 2 { board.cells[i].feature = .carriage }
        board.cells[i].orientation = .east
      }
    }
  }

  private func inferLongBoats(_ board: inout MapBoard) {
    for i in board.cells.indices where board.cells[i].feature == .boat {
      if let prev = board.neighbor(i, 3), board.cells[prev].feature == .boat { continue }
      var span = [i]
      while let j = span.last, let next = board.neighbor(j, 1),
        !board.cells[j].dividesRoom(1), board.cells[next].feature == .boat { span.append(next) }
      guard span.count >= 5, span.allSatisfy({ board.cells[$0].orientation == nil }),
        let hit = facing(span, vertical: false, board: board, kind: .boat, names: ["boatLong"]),
        hit.score > 0.4, hit.gap > 0.05 else { continue }
      for k in span { board.cells[k].orientation = hit.direction }
    }
  }
}
