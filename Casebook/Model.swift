// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import Foundation

let symbols = ["▲", "●", "■", "★"]
enum MarkerGender: String, Codable, CaseIterable {
  case male = "M", female = "F"
}
let exclusionTool = "×"
let nobodyElseTool = "⊘"
let keys = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init)
// A second quick release replaces the first tap's mark in the same undo step.
struct GridTap {
  let boardID: UUID
  let cell: Int
  let tool: String
  let time: ContinuousClock.Instant

  func exclusion(after first: GridTap?, on board: Int, current: Puzzle, previous: Puzzle?) -> Puzzle? {
    guard let first, first.boardID == boardID, first.cell == cell, first.tool == tool,
      time >= first.time, time - first.time <= .milliseconds(900),
      tool != "Erase", tool != exclusionTool, tool != nobodyElseTool, var result = previous,
      result.boards.indices.contains(board), result.boards[board].id == boardID,
      result.boards[board].cells.indices.contains(cell) else { return nil }
    // Never replay an old snapshot over a different edit or a synced change.
    var expected = result
    expected.mark(tool, board, cell)
    guard current == expected else { return nil }
    result.mark(exclusionTool, board, cell)
    return result
  }
}

enum Feature: String, Codable, CaseIterable {
  case oilDerrick, clockTower, eiffelTower, roboticArm, skiRack, rocket, dragonCostume, suitcase, torpedo, sarcophagus, engine, lantern, pumpkin
  case guitarCase, babyGorilla, lighthouseLamp, projector, driveInScreen, zooPenguin
  case loom, well, mineCart, goldOre, zebra, elephant, camera, timeMachine, sphinx, towel
  case sheep, kangaroo, penguin, cooler, volleyball, bones, truck, transformer, solarPanel
  case telescope, woodpile, evaporator, waterTank, container, redContainer, blueContainer
  case locker, punchingBag, confetti, gasPump
  case tank, wineSpill, grass, monkey, iceHole, tomatoSplatter, crumbs, path, oilSlick, framedPainting, flowers, lilyPad, bonsai, teddyBear, present, easel, animal
  case piano, lion, sabertooth, shell, weaponsRack, camel, phoneBooth, tombstone, windmill, cone
  case dynamite, rope, hammock, pig, boar, crocodile, boat, mammoth, bear, lava, block, register
  case rubble, safe, coal, shark, cactus, trashcan, flag, golfCart, tee, sand, mud
  case grain, chicken, cow, jerrycan, papyrus, catapult, maki, nigiri, shrimpRoll, conveyorBelt, tracks, carriage, buffalo, ox, waterwheel
  case bus, carpet, basket, plant, fire, tv, computer, cannon, cart, horse, raft, blood, palm, yacht, pillar,
    jar, treasure, floor, statue, obelisk, boulder, crate, shelf, barrel, sack, shrub, blocked,
    outside, chair, bed, bicycle, lamppost, car, jet, table, tree, water, house, chest, cat, ship, hunter, fisher,
    toolmaker, gatherer, wolfTamer, anubis, ra, crown,
    door, window, wall, finishLine
  var legacyObject: Feature? {
    switch self {
    case .skiRack: .weaponsRack
    case .oilDerrick, .clockTower, .eiffelTower, .roboticArm, .rocket, .sarcophagus, .conveyorBelt: .blocked
    case .dragonCostume: .hammock
    case .suitcase: .chest
    case .torpedo: .cannon
    case .engine, .pumpkin: .blocked
    case .lantern: .lamppost
    case .babyGorilla, .zooPenguin, .zebra: .animal
    case .guitarCase, .lighthouseLamp, .projector, .driveInScreen: .blocked
    case .elephant: .mammoth
    case .mineCart: .cart
    case .towel: .floor
    case .loom, .well, .goldOre, .camera, .timeMachine, .sphinx: .blocked
    case .sabertooth: .lion
    case .penguin, .sheep, .kangaroo: .animal
    case .truck: .car
    case .volleyball: .floor
    case .shell, .cooler, .bones, .transformer, .solarPanel, .telescope, .woodpile,
      .evaporator, .waterTank, .container, .redContainer, .blueContainer: .blocked
    default: nil
    }
  }
  var icon: String {
    switch self {
    case .iceHole: return "circle.dashed.inset.filled"
    case .monkey: return "🐒"
    case .grass: return "leaf.fill"
    case .tank: return "cylinder.fill"
    case .wineSpill: return "wineglass.fill"
    case .camel: return "🐪"
    case .ox: return "🐂"
    case .buffalo: return "🦬"
    case .maki, .nigiri, .shrimpRoll: return "fork.knife"
    case .conveyorBelt, .tracks: return "road.lanes"
    case .carriage: return "cart.fill"
    case .waterwheel: return "gearshape.fill"
    case .phoneBooth: return "phone.fill"
    case .tombstone: return "🪦"
    case .windmill: return "wind"
    case .cone: return "exclamationmark.triangle.fill"
    case .grain: return "🌾"
    case .tomatoSplatter: return "🍅"
    case .confetti: return "party.popper.fill"
    case .crumbs: return "ellipsis"
    case .path: return "road.lanes"
    case .oilSlick: return "drop.degreesign.fill"
    case .framedPainting: return "🖼️"
    case .flowers: return "🌺"
    case .lilyPad: return "🪷"
    case .bonsai: return "🪴"
    case .teddyBear: return "🧸"
    case .present: return "🎁"
    case .easel: return "easel.fill"
    case .loom, .towel: return "square.grid.3x3.fill"
    case .well, .sphinx: return "building.columns.fill"
    case .roboticArm: return "gearshape.fill"
    case .skiRack: return "figure.skiing.downhill"
    case .oilDerrick: return "building.2.fill"
    case .babyGorilla, .zooPenguin: return "pawprint.fill"
    case .guitarCase: return "guitars"
    case .lighthouseLamp: return "lightbulb.fill"
    case .projector: return "video.fill"
    case .driveInScreen: return "rectangle.fill"
    case .clockTower: return "clock.fill"
    case .eiffelTower: return "building.columns.fill"
    case .rocket: return "airplane"
    case .dragonCostume: return "theatermasks.fill"
    case .suitcase: return "suitcase.fill"
    case .sarcophagus: return "rectangle.fill"
    case .torpedo: return "arrow.up"
    case .engine: return "gearshape.fill"
    case .lantern: return "lightbulb.fill"
    case .pumpkin: return "leaf.fill"
    case .mineCart: return "cart.fill"
    case .goldOre: return "diamond.fill"
    case .camera: return "video.fill"
    case .timeMachine: return "clock.fill"
    case .zebra, .elephant, .sheep, .kangaroo, .penguin: return "pawprint.fill"
    case .truck: return "truck.box.fill"
    case .volleyball: return "volleyball.fill"
    case .telescope: return "antenna.radiowaves.left.and.right"
    case .solarPanel, .transformer: return "bolt.fill"
    case .waterTank, .cooler, .container, .redContainer, .blueContainer, .bones, .evaporator, .woodpile: return "shippingbox.fill"
    case .animal: return "pawprint.fill"
    case .piano: return "🎹"
    case .sabertooth: return "🐅"
    case .shell: return "🐚"
    case .lion: return "🦁"
    case .weaponsRack: return "wrench.and.screwdriver.fill"
    case .dynamite: return "🧨"
    case .rope: return "lasso"
    case .hammock: return "bed.double"
    case .pig: return "🐖"
    case .boar: return "🐗"
    case .crocodile: return "🐊"
    case .boat: return "sailboat"
    case .mammoth: return "🦣"
    case .bear: return "🐻"
    case .lava: return "flame"
    case .block: return "cube.fill"
    case .register: return "dollarsign.square.fill"
    case .safe: return "lock.square.fill"
    case .coal: return "mountain.2.fill"
    case .shark: return "🦈"
    case .cactus: return "🌵"
    case .trashcan: return "trash.fill"
    case .flag: return "flag.fill"
    case .golfCart: return "car.side.fill"
    case .tee: return "figure.golf"
    case .sand: return "circle.dotted"
    case .rubble: return "🧱"
    case .mud: return "humidity.fill"
    case .catapult: return "scope"
    case .chicken: return "bird.fill"
    case .cow: return "🐄"
    case .papyrus: return "doc.on.doc.fill"
    case .jerrycan, .gasPump: return "fuelpump.fill"
    case .bus: return "bus.fill"
    case .carpet: return "rectangle.dashed"
    case .basket: return "basket.fill"
    case .plant: return "leaf.fill"
    case .fire: return "flame.fill"
    case .tv: return "tv.fill"
    case .computer: return "desktopcomputer"
    case .cannon: return "scope"
    case .cart: return "cart.fill"
    case .horse: return "figure.equestrian.sports"
    case .raft: return "square.stack.3d.down.right.fill"
    case .blood: return "drop.fill"
    case .palm: return "tree.fill"
    case .yacht: return "sailboat.fill"
    case .pillar: return "building.fill"
    case .jar: return "mug.fill"
    case .treasure: return "archivebox.fill"
    case .statue: return "person.bust.fill"
    case .obelisk: return "building.columns.fill"
    case .boulder: return "mountain.2.fill"
    case .crate: return "shippingbox.fill"
    case .shelf: return "books.vertical.fill"
    case .barrel: return "cylinder.fill"
    case .sack: return "bag.fill"
    case .shrub: return "leaf.fill"
    case .floor: return "square"
    case .locker: return "lock.rectangle.fill"
    case .punchingBag: return "figure.boxing"
    case .blocked: return "square.fill"
    case .outside: return "minus.square"
    case .chair: return "chair.fill"
    case .bicycle: return "bicycle"
    case .lamppost: return "lamp.floor.fill"
    case .bed: return "bed.double.fill"
    case .car: return "car.fill"
    case .jet: return "airplane"
    case .table: return "table.furniture.fill"
    case .tree: return "tree.fill"
    case .water: return "water.waves"
    case .house: return "house.fill"
    case .chest: return "shippingbox.fill"
    case .cat: return "cat.fill"
    case .ship: return "ferry.fill"
    case .hunter: return "figure.archery"
    case .fisher: return "fish.fill"
    case .gatherer: return "basket.fill"
    case .wolfTamer: return "pawprint.fill"
    case .toolmaker: return "hammer.fill"
    case .anubis: return "🐺"
    case .ra: return "🦅"
    case .crown: return "crown.fill"
    case .door: return "door.left.hand.open"
    case .window: return "window.vertical.open"
    case .finishLine: return "flag.checkered"
    case .wall: return "line.diagonal"
    }
  }
  var solid: Bool {
    [
      .oilDerrick, .clockTower, .eiffelTower, .roboticArm, .skiRack, .rocket, .suitcase, .torpedo, .sarcophagus, .conveyorBelt, .engine, .lantern, .pumpkin,
      .guitarCase, .babyGorilla, .lighthouseLamp, .projector, .driveInScreen, .zooPenguin,
      .loom, .well, .goldOre, .zebra, .elephant, .camera, .timeMachine, .sphinx,
      .sheep, .kangaroo, .cooler, .bones, .transformer, .solarPanel, .telescope, .woodpile,
      .evaporator, .waterTank, .container, .redContainer, .blueContainer,
      .tank, .iceHole, .flowers, .lilyPad, .bonsai, .teddyBear, .present, .easel, .animal,
      .tombstone, .windmill, .cone, .piano, .lion, .sabertooth, .shell, .weaponsRack, .dynamite, .rope, .pig, .boar, .crocodile, .mammoth, .bear, .lava, .block,
      .register, .buffalo, .ox, .waterwheel,
      .grain, .rubble, .safe, .coal, .shark, .cactus, .trashcan, .chicken, .cow, .jerrycan, .basket, .plant, .fire,
      .tv, .computer, .cannon, .palm, .pillar, .jar, .treasure,
      .statue, .obelisk, .papyrus, .catapult, .lamppost,
      .boulder, .crate, .shelf, .barrel, .sack, .shrub, .locker, .punchingBag, .gasPump, .blocked, .outside, .table, .tree, .chest,
    ].contains(self)
  }
  var edge: Bool { [.wall, .door, .window, .finishLine].contains(self) }
  var cornerMarker: Bool {
    [.maki, .nigiri, .shrimpRoll, .anubis, .ra, .hunter, .fisher, .toolmaker, .gatherer, .wolfTamer, .crown].contains(self)
  }
}
// A missing note means undecided. No role is an explicit deduction.
enum TaskNote: String, Codable, CaseIterable {
  case anyRole, hunter, gatherer, fisher, wolfTamer, toolmaker, noRole
  var feature: Feature? { Feature(rawValue: rawValue) }
}

enum GlyphNote: String, Codable {
  case anubis, ra, neither
  var title: String {
    switch self {
    case .anubis: "Anubis"
    case .ra: "Ra"
    case .neither: "No glyph"
    }
  }
}

struct Person: Equatable, Codable, Identifiable {
  // The case file describes the puzzle. SolveProgress stores the player's marks.
  private enum CodingKeys: String, CodingKey { case id, key, name, clue, role, victim, portraitTraits }
  // Missing entries have not been checked against the printed portrait.
  var portraitTraits: [String: Bool]?
  var id = UUID()
  var key: String
  var name: String
  var clue: String
  var role = ""
  var struck = false
  var taskNote: TaskNote?
  var rankNote: Int?
  var mysteryRoleNote: String?
  var presenceNote: Bool?
  var outlawNote: Bool?
  var glyphNote: GlyphNote?
  var printedGlyph: GlyphNote? {
    for sentence in clue.split(whereSeparator: { ".!?;\n".contains($0) }) {
      let text = CaseRules.normalized(String(sentence))
      if let match = text.wholeMatch(of: #/(?:he|she) (?:was|is) on (?:a|the) glyph of (anubis|ra)/#) {
        return GlyphNote(rawValue: String(match.1))
      }
    }
    return nil
  }
  var nextGlyphNote: GlyphNote? {
    switch glyphNote {
    case nil: .anubis
    case .anubis: .ra
    case .ra: .neither
    case .neither: nil
    }
  }
  var outlawMark: Bool? { victim == true ? false : outlawNote }

  mutating func cycleOutlawNote() {
    guard victim != true else { return }
    outlawNote = Self.nextMark(outlawNote)
  }

  static func nextMark(_ mark: Bool?) -> Bool? {
    switch mark {
    case nil: true
    case true: false
    case false: nil
    }
  }

  var victim: Bool?
  // The V marker is a hint. Printed names can legitimately start with W.
  var shouldRereadName: Bool {
    victim == true && key == "V" && name.count >= 3 && !name.uppercased().hasPrefix("V")
  }

  func matchesVictimReading(_ candidate: String) -> Bool {
    let word = candidate.lowercased()
    let tail = name.lowercased().dropFirst()
    return shouldRereadName && word.hasPrefix("v") && word.allSatisfy(\.isLetter)
      && (word.dropFirst() == tail || word.dropFirst(2) == tail)
  }

  var clueIssue: String? {
    let text = CaseRules.normalized(clue)
    guard let last = text.split(separator: " ").last else { return "Missing clue" }
    if ["beside", "with", "the", "on", "of", "in"].contains(last) {
      return "May be cut off after “\(last)”"
    }
    return nil
  }

  var mysteryHeading: String? {
    guard victim != true, let match = clue.range(
      of: #"(?i)^\(?role unknown\.?\)?(?=\s|$)"#, options: .regularExpression)
    else { return nil }
    return String(clue[match])
  }

  var printedRole: String? {
    if let mysteryHeading { return mysteryHeading }
    guard role.isEmpty, victim != true, let end = clue.firstIndex(of: ".") else { return nil }
    let heading = clue[..<end]
    if heading.lowercased() == "high priest" { return String(clue[...end]) }
    let words = heading.split(separator: " ")
    guard (1...3).contains(words.count), words.allSatisfy({ $0.first?.isUppercase == true }),
      clue.count > heading.count + 4, words.first == "The" || words.count == 1
    else { return nil }
    return String(clue[...end])
  }
}
enum AreaKind: String, Codable {
  case noble, common
}
enum ObjectDirection: String, Codable, CaseIterable {
  case north, east, south, west
  var vertical: Bool { self == .north || self == .south }
  var reversed: Self {
    switch self {
    case .north: .south
    case .south: .north
    case .east: .west
    case .west: .east
    }
  }
}

struct Square: Equatable, Codable {
  // Older builds reject a whole library if a single feature is unknown.
  // Keep a blocked fallback in player saves. Review files use native names.
  fileprivate static let compatibleSave = CodingUserInfoKey(rawValue: "compatibleSave")!
  private struct Record: Codable {
    let area: AreaKind?
    let feature: Feature
    let obstacle: Feature?
    let objectKind: String?
    let plateKind: String?
    let gasPump: Bool?
    let confetti: Bool?
    let marker: Feature?
    let carpetUnderneath: Bool?
    let edges: [Int: Feature]
    let orientation: ObjectDirection?
  }
  init(from decoder: Decoder) throws {
    let record = try Record(from: decoder)
    area = record.area
    printedFeature = record.feature == .blocked ? record.obstacle ?? .blocked : record.feature
    if record.feature == .blocked && record.gasPump == true { printedFeature = .gasPump }
    if record.feature == .crumbs && record.confetti == true { printedFeature = .confetti }
    if let kind = record.objectKind.flatMap(Feature.init(rawValue:)), kind.legacyObject == record.feature {
      printedFeature = kind
    }
    marker = record.marker
    if let plate = record.plateKind.flatMap(Feature.init(rawValue:)), plate.isSushi {
      marker = plate
    }
    carpetUnderneath = record.carpetUnderneath
    edges = record.edges
    orientation = record.orientation
  }
  func encode(to encoder: Encoder) throws {
    let fallback = encoder.userInfo[Self.compatibleSave] != nil
      && (printedFeature == .locker || printedFeature == .punchingBag)
    // Older players can still occupy the square using the original crumbs representation.
    let paper = encoder.userInfo[Self.compatibleSave] != nil && printedFeature == .confetti
    let pump = encoder.userInfo[Self.compatibleSave] != nil && printedFeature == .gasPump
    let compatible = encoder.userInfo[Self.compatibleSave] != nil
    let legacy = compatible ? printedFeature.legacyObject : nil
    let plate = compatible && marker?.isSushi == true ? marker : nil
    let base: Feature = fallback || pump ? .blocked : (paper ? .crumbs : legacy ?? printedFeature)
    try Record(area: area, feature: base,
      obstacle: fallback ? printedFeature : nil, objectKind: legacy != nil ? printedFeature.rawValue : nil,
      plateKind: plate?.rawValue, gasPump: pump ? true : nil, confetti: paper ? true : nil,
      marker: plate == nil ? marker : nil, carpetUnderneath: carpetUnderneath,
      edges: edges, orientation: orientation).encode(to: encoder)
  }
  var orientation: ObjectDirection?
  var area: AreaKind?
  private var printedFeature: Feature
  // A chosen room layout is a solving note. Only the original object is encoded.
  var frigateStart = false
  var prototypeFeature: Feature?
  var feature: Feature {
    get { prototypeFeature ?? printedFeature }
    set {
      if printedFeature != newValue { orientation = nil }
      printedFeature = newValue
      prototypeFeature = nil
    }
  }
  init(feature: Feature = .floor, marker: Feature? = nil, placed: String? = nil, excluded: Bool = false) {
    printedFeature = feature
    self.marker = marker
    self.placed = placed
    self.excluded = excluded
  }
  var marker: Feature?
  // Keep standalone carpets compatible with single-feature boards.
  var carpetUnderneath: Bool?
  var hasCarpet: Bool {
    get { feature == .carpet || feature == .towel || (carpetUnderneath == true && feature != .outside) }
    set {
      if feature == .towel {
        if !newValue { feature = .floor }
        carpetUnderneath = nil
      } else if feature == .floor || feature == .carpet {
        feature = newValue ? .carpet : .floor
        carpetUnderneath = nil
      } else {
        carpetUnderneath = newValue && feature != .outside ? true : nil
      }
    }
  }

  mutating func paintObject(_ item: Feature) {
    if item == .grass && feature != .outside && feature != .floor && feature != .grass && marker == nil && !feature.cornerMarker {
      marker = .grass
      return
    }
    if item == .outside || item == .floor || item == .grass {
      if marker == .grass { marker = nil }
    } else if feature == .grass && marker == nil && !item.cornerMarker {
      marker = .grass
    }
    if item == .carpet {
      hasCarpet = true
    } else {
      let retain = hasCarpet && item != .floor && item != .outside
      feature = item
      carpetUnderneath = retain ? true : nil
    }
  }

  // Pre-layered saves used the main feature for a lone corner symbol.
  var corner: Feature? { marker ?? (feature.cornerMarker ? feature : nil) }
  var edges = [Int: Feature]()  // top, right, bottom, left
  func dividesRoom(_ side: Int) -> Bool {
    guard let edge = edges[side] else { return false }
    return edge != .finishLine
  }
  var notes = [String]()
  var placed: String?
  var excluded = false
  // nil means no slash. An empty slash binds to the first person added.
  var onlyPerson: String?
  var hasPlayMarks: Bool { placed != nil || !notes.isEmpty || excluded || onlyPerson != nil }
  func allowsPerson(_ key: String) -> Bool {
    guard let onlyPerson, !onlyPerson.isEmpty else { return true }
    return key == onlyPerson
  }
  var restrictionLabel: String {
    guard let onlyPerson else { return "" }
    if onlyPerson.isEmpty { return "Nobody else" }
    return "Only \(onlyPerson)" + (onlyPersonConflict ? ", conflicting mark" : "")
  }
  var onlyPersonConflict: Bool {
    guard let onlyPerson, !onlyPerson.isEmpty else { return false }
    if let placed, !symbols.contains(placed) { return placed != onlyPerson }
    return notes.contains { !symbols.contains($0) && $0 != onlyPerson }
  }
  mutating func erase() {
    onlyPerson = nil
    placed = nil
    notes = []
    excluded = false
  }
}
struct MapBoard: Equatable, Codable, Identifiable {
  var id = UUID()
  var name: String
  var rows: Int
  var cols: Int
  var cells: [Square]
  var page: Int?
  var corners = [CGPoint]()
  var referenceCorners: [CGPoint]?
  var labels: [AreaLabel]?
  var uncertain: Bool?
  var partitioned: Bool?
  var manuallyEdited: Bool?
  var capacity: Int?
  var checkedObjects: Set<Feature>?
  var checkedMarkers: Bool?
  var recoveredObjects: Bool?
  var cats: [Int]?  // Interior intersections, indexed by the cell to the lower right.
  init(_ name: String, _ rows: Int = 5, _ cols: Int = 5) {
    self.name = name
    self.rows = rows
    self.cols = cols
    cells = Array(repeating: Square(), count: rows * cols)
  }
  // A review signal only. Sparse layouts can be intentional.
  var sparseObjects: Bool {
    var inside = 0, found = 0
    for cell in cells where cell.feature != .outside {
      inside += 1
      if cell.feature != .floor || cell.marker != nil { found += 1 }
    }
    // After a retry leave a wider review margin for objects the model
    // cannot yet identify, such as a rug spanning several cells.
    return inside >= 36 && found * (recoveredObjects == true ? 5 : 8) < inside
  }

  var objectsConfirmed: Bool?
  var needsObjectReview: Bool { objectsConfirmed != true && page != nil && corners.count == 4 && sparseObjects }

  var hasMarks: Bool {
    labels?.contains { $0.assignment != nil } == true || cells.contains { $0.frigateStart || $0.prototypeFeature != nil || $0.hasPlayMarks }
  }
  mutating func clearMarks() {
    for i in (labels ?? []).indices { labels?[i].assignment = nil }
    for i in cells.indices { cells[i].erase(); cells[i].frigateStart = false; cells[i].prototypeFeature = nil }
  }
  func excludes(_ i: Int) -> Bool {
    return cells.indices.contains { j in
      i != j && cells[j].placed != nil && (i / cols == j / cols || i % cols == j % cols)
    }
  }
  func neighbor(_ i: Int, _ side: Int) -> Int? {
    switch side {
    case 0: return i >= cols ? i - cols : nil
    case 1: return i % cols < cols - 1 ? i + 1 : nil
    case 2: return i + cols < cells.count ? i + cols : nil
    default: return i % cols > 0 ? i - 1 : nil
    }
  }

  func exposed(_ i: Int, _ side: Int) -> Bool {
    cells[i].feature != .outside && neighbor(i, side).map { cells[$0].feature == .outside } != false
  }

  // Derive the perimeter after clipping and opening detection, even on stepped boards.
  mutating func closePerimeter() {
    for i in cells.indices where cells[i].feature != .outside {
      for side in 0..<4 where exposed(i, side) {
        let j = neighbor(i, side)
        let opposite = (side + 2) % 4
        let kind = cells[i].edges[side] ?? j.flatMap { cells[$0].edges[opposite] } ?? .wall
        cells[i].edges[side] = kind
        if let j { cells[j].edges[opposite] = kind }
      }
    }
  }

  mutating func paint(_ f: Feature, _ i: Int, _ edge: Int) {
    if f.edge {
      let value: Feature? = cells[i].edges[edge] == f ? nil : f
      cells[i].edges[edge] = value
      if let j = neighbor(i, edge) {
        cells[j].edges[(edge + 2) % 4] = value
      }
    } else {
      cells[i].paintObject(f)
      if f.solid { cells[i].erase() }
    }
  }
}
struct Page: Equatable, Codable, Identifiable {
  var id = UUID()
  var file: String
  var text: String
}
// These are hints about the player's notes, never deductions from the clues.
struct PencilHints {
  var last = Set<String>()
  var exhausted = Set<String>()
  private var letters: [String: String]?
  func label(_ key: String) -> String {
    guard let letters, !symbols.contains(key) else { return key }
    return letters[key] ?? "?"
  }
  private(set) var markerGenders = [String: MarkerGender]()
  private var peopleGenders = [String: MarkerGender]()

  func genderConflicts(in cell: Square, used: Set<String>) -> Set<String> {
    guard !markerGenders.isEmpty, !cell.excluded else { return [] }
    let notes = cell.notes.filter { !used.contains($0) }
    let expected: MarkerGender
    if let key = cell.placed, let reserved = markerGenders[key] {
      expected = reserved
    } else {
      // Two differently labeled alternatives don't establish a gender.
      let labels = Set(notes.compactMap { markerGenders[$0] })
      guard labels.count == 1, let label = labels.first else { return [] }
      expected = label
    }
    let keys = cell.placed.map { symbols.contains($0) ? notes : [$0] } ?? notes
    return Set(keys.filter { key in peopleGenders[key].map { $0 != expected } == true })
  }
  private(set) var finalSquare: (board: UUID, index: Int, key: String)?

  func isFinalSquare(on board: UUID, at index: Int) -> Bool {
    finalSquare?.board == board && finalSquare?.index == index
  }

  init() {}

  init(_ game: Puzzle, rules: CaseRules) {
    letters = game.requiresPortraitMatching ? game.portraitLetters : nil
    markerGenders = game.markerGenders
    if !markerGenders.isEmpty {
      for person in game.people {
        switch person.cluePronoun {
        case "he": peopleGenders[person.key] = .male
        case "she": peopleGenders[person.key] = .female
        default: break
        }
      }
    }
    let pending = Set(game.people.filter { !game.markedAbsent($0) }.map(\.key)).subtracting(game.placed)
    let pendingMarkers = Set(symbols).subtracting(game.placements)
    var marked = [String: Int]()
    var open = [String: Int]()
    let remaining = pending.count == 1 ? pending.first : nil
    var choices = 0
    for board in game.boards {
      var rows = Set<Int>(), columns = Set<Int>()
      var occupants = 0
      for (i, cell) in board.cells.enumerated() where cell.placed != nil {
        if let key = cell.placed, !symbols.contains(key) { occupants += 1 }
        rows.insert(i / board.cols)
        columns.insert(i % board.cols)
      }
      let hasSpace = occupants < (board.capacity ?? Int.max)
      for (i, cell) in board.cells.enumerated() where remaining != nil || !cell.notes.isEmpty {
        // A shape reserves this square for a person whose identity is still open.
        let reserved = cell.placed.map(symbols.contains) == true
        let available = hasSpace && !cell.excluded && !rules.blocks(cell.feature)
          && (reserved || (cell.placed == nil && !rows.contains(i / board.cols)
            && !columns.contains(i % board.cols)))
        if available, let remaining, cell.allowsPerson(remaining) {
          choices += 1
          finalSquare = choices == 1 ? (board.id, i, remaining) : nil
        }
        for key in cell.notes where pending.contains(key) || pendingMarkers.contains(key) {
          marked[key, default: 0] += 1
          if available && (pendingMarkers.contains(key) ? !reserved : cell.allowsPerson(key)) {
            open[key, default: 0] += 1
          }
        }
      }
    }
    // One tentative note isn't enough evidence to warn about lost options.
    for (key, count) in marked where count >= 2 {
      if open[key] == nil && pending.contains(key) { exhausted.insert(key) }
      else if open[key] == 1 { last.insert(key) }
    }
  }
}

struct TrialInk {
  let original: Square
  let wasDim: Bool

  func newNote(_ key: String) -> Bool {
    !symbols.contains(key) && !original.notes.contains(key)
  }

  func newCross(manual: Bool) -> Bool {
    !original.excluded && (manual || !wasDim)
  }
}

struct Puzzle: Equatable, Codable, Identifiable {
  private enum CodingKeys: String, CodingKey {
    case mapRevision, sourceTitle, sampleNumber, sampleKey, id, title, grouping, people, rules, rulesEdited, boards, pages
  }
  // Keep the stored roster and saved grid marks stable when a portrait changes.
  var portraitLetters = [String: String]()
  var requiresPortraitMatching: Bool {
    rules.localizedCaseInsensitiveContains("gamer tag") && rules.localizedCaseInsensitiveContains("portrait")
  }
  var portraitKeys: [String] { requiresPortraitMatching ? Array(keys.prefix(people.count)) : [] }
  func clueName(_ person: Person) -> String {
    guard let tags = person.portraitTraits, !requiresPortraitMatching else { return person.name }
    let traits = tags.compactMap { $0.value ? $0.key : nil }.sorted()
    return traits.isEmpty ? person.name : person.name + " (" + traits.joined(separator: ", ") + ")"
  }
  func playKey(_ key: String) -> String {
    requiresPortraitMatching ? portraitLetters[key] ?? "" : key
  }
  mutating func matchPortrait(_ letter: String, to key: String?) {
    guard portraitKeys.contains(letter), key == nil || people.contains(where: { $0.key == key }) else { return }
    let old = portraitLetters.first { $0.value == letter }?.key
    let previous = key.flatMap { portraitLetters[$0] }
    if let old { portraitLetters[old] = previous }
    if let key { portraitLetters[key] = letter }
  }
  var trial: Trial?
  // Keep the symbol itself as the stable key for notes and reservations.
  var markerGenders = [String: MarkerGender]()

  mutating func startTrial(previous: Puzzle?) {
    guard trial == nil else { return }
    acceptPendingRole(since: previous)
    trial = try? Trial(self)
  }

  func canUndo(_ history: [Puzzle]) -> Bool {
    guard let last = history.last else { return false }
    return (last.trial != nil) == (trial != nil)
  }

  mutating func finishTrial(commit: Bool, history: inout [Puzzle]) {
    guard let trial, let original = try? trial.restoring(self) else { return }
    if commit { acceptPendingRole(since: history.last) }
    while history.last?.trial != nil { history.removeLast() }
    self.trial = nil
    if commit {
      if original != self { history.append(original) }
    } else {
      self = original
    }
  }

  var mapRevision: Int?
  var sourceTitle: String?
  var sampleNumber: Int?
  var sampleKey: String?
  var id = UUID()
  var title = "New case"
  // A missing group can be inferred. An empty one is deliberately ungrouped.
  var grouping: String?
  var groupName: String { grouping?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }

  mutating func editDetails(title newTitle: String, group: String) {
    let name = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    if !name.isEmpty && name != displayTitle {
      if sourceTitle == nil { sourceTitle = title }
      title = name
    }
    grouping = group.trimmingCharacters(in: .whitespacesAndNewlines)
  }
  var people = [Person]()
  var rules = ""
  var rulesEdited: Bool?
  var boards = [MapBoard]()
  var pages = [Page]()

  static func regionOptions(in text: String) -> [String] {
    guard let match = text.firstMatch(of: #/(?i)identify the (?:docks|islands|ships|caves)\s*[:(]\s*([^)\n.]+)/#) else { return [] }
    return match.1.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }

  var regionChoices: [String] {
    var names = Self.regionOptions(in: rules)
    let count = boards.reduce(0) { $0 + ($1.labels ?? []).filter(\.unknown).count }
    if names.count < count {
      for person in people {
        for match in person.clue.matches(of: #/\b(?:on|in) (?:the )?([A-Z][\p{L}'’-]*(?: [A-Z][\p{L}'’-]*)* (?:Island|Dock))\b/#) {
          let name = String(match.1)
          if !names.contains(name) { names.append(name) }
        }
      }
    }
    return names
  }

  func saveData() throws -> Data {
    let encoder = JSONEncoder()
    encoder.userInfo[Square.compatibleSave] = true
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(self)
  }
  var placements: Set<String> { Set(boards.flatMap { $0.cells.compactMap(\.placed) }) }
  var placed: Set<String> { placements.subtracting(symbols) }
  // Only enable selection when the rule explicitly limits the suspect pool.
  // Extra OCR cards alone are still a reason to review the import.
  var suspectPool: (count: Int, required: Set<String>)? {
    guard rules.localizedCaseInsensitiveContains("suspects") else { return nil }
    let text = CaseRules.normalized(rules)
    guard let match = text.firstMatch(of: #/\bexactly (\w+) suspects\b/#),
      let suspects = CaseRules.number(String(match.1)), suspects > 0,
      text.contains("plus the victim"), suspects < people.count - 1,
      let victim = people.first(where: { $0.victim == true })
    else { return nil }
    var required: Set<String> = [victim.key]
    if let known = text.firstMatch(of: #/\bwe know (.+?) were (?:truly )?there\b/#) {
      let names = " " + known.1 + " "
      for person in people where names.contains(" " + CaseRules.normalized(person.name) + " ") {
        required.insert(person.key)
      }
    }
    return (suspects + 1, required)
  }
  var placementTarget: Int { suspectPool?.count ?? people.count }
  func presenceMark(_ person: Person) -> (mark: Bool?, fixed: Bool) {
    guard let pool = suspectPool else { return (nil, true) }
    if pool.required.contains(person.key) || placed.contains(person.key) { return (true, true) }
    return (person.presenceNote, false)
  }
  mutating func cyclePresenceNote(_ index: Int) {
    let state = presenceMark(people[index])
    if !state.fixed { people[index].presenceNote = Person.nextMark(state.mark) }
  }
  func markedAbsent(_ person: Person) -> Bool {
    guard person.presenceNote == false, let pool = suspectPool else { return false }
    return !pool.required.contains(person.key)
  }
  // A narrow pair of leading letters can merge in a small nameplate.
  // Require a second, explicit identification and a matching card suffix.
  mutating func crossCheckVictimName() {
    guard let i = people.firstIndex(where: { $0.victim == true && $0.key == "V" }),
      people.filter({ $0.victim == true }).count == 1 else { return }
    let current = people[i].name
    guard people[i].shouldRereadName else { return }
    var readings = Set<String>()
    for page in pages {
      let lines = page.text.components(separatedBy: .newlines)
      guard zip(lines, lines.dropFirst()).contains(where: {
        $0.0.caseInsensitiveCompare(current) == .orderedSame
          && CaseRules.normalized($0.1).hasPrefix("the victim")
      }) else { continue }
      for line in lines.prefix(5) {
        let words = line.split(separator: " ")
        guard words.count >= 4, words[0] == "If", words[2] == "were",
          words[3].trimmingCharacters(in: .punctuationCharacters) == "alive",
          people[i].matchesVictimReading(String(words[1])) else { continue }
        readings.insert(String(words[1]))
      }
    }
    if readings.count == 1, let name = readings.first, !people.contains(where: { $0.name == name }) {
      people[i].name = name
    }
  }
  mutating func add(_ person: Person) {
    guard let free = keys.first(where: { k in !people.contains { $0.key == k } }) else { return }
    var p = person
    if !keys.contains(p.key) || people.contains(where: { $0.key == p.key }) { p.key = free }
    people.append(p)
  }
  mutating func mark(_ tool: String, _ b: Int, _ i: Int, commit: Bool = false, exclusive: Bool = false) {
    var c = boards[b].cells[i]
    if requiresPortraitMatching && people.contains(where: { $0.key == tool }) && portraitLetters[tool] == nil { return }
    if let person = people.first(where: { $0.key == tool }), markedAbsent(person),
      c.placed != tool && (commit || !c.notes.contains(tool)) { return }
    let rules = interpretation
    guard tool == "Erase" || !rules.blocks(c.feature) else { return }
    if people.contains(where: { $0.key == tool }), c.placed != tool, !c.notes.contains(tool),
      !rules.permits(tool, on: c.feature) { return }
    if tool == "Erase" {
      c.erase()
    } else if tool == nobodyElseTool {
      if c.onlyPerson != nil {
        c.onlyPerson = nil
      } else if !boards[b].excludes(i) && !c.excluded {
        let visible = c.notes.first { !symbols.contains($0) && !placements.contains($0) }
        c.onlyPerson = c.placed.flatMap { symbols.contains($0) ? nil : $0 } ?? visible ?? ""
      }
    } else if exclusive && c.placed == tool {
      c.onlyPerson = tool
    } else if commit && c.placed == tool {
      c.placed = nil
    } else if (c.placed == nil || (commit && symbols.contains(c.placed ?? "") && tool != exclusionTool))
      && !boards[b].excludes(i) {
      if tool == exclusionTool {
        c.excluded.toggle()
      } else if !placements.contains(tool)
        && (symbols.contains(tool) || people.contains(where: { $0.key == tool }))
      {
        c.excluded = false
        if !symbols.contains(tool) && (c.onlyPerson == "" || (exclusive && c.onlyPerson == nil)) {
          c.onlyPerson = tool
        }
        if commit {
          // Retain a labeled reservation as a note underneath the person.
          // It can then warn about a mismatch and reappear on unplacement.
          if let old = c.placed, markerGenders[old] != nil, !symbols.contains(tool),
            !c.notes.contains(old) { c.notes.append(old) }
          c.placed = tool
        } else if exclusive {
          if !c.notes.contains(tool) { c.notes.append(tool) }
        } else if c.notes.contains(tool) {
          c.notes.removeAll { $0 == tool }
        } else {
          c.notes.append(tool)
        }
      }
    }
    boards[b].cells[i] = c
  }
  // A conflicting role can be reviewed only on the placement's own undo step.
  func pendingRoleChange(since previous: Puzzle?, rules: CaseRules) -> String? {
    guard !rules.taskMismatches.isEmpty, let previous, previous.id == id else { return nil }
    let prior = previous.placed
    return people.first {
      rules.taskMismatches[$0.key] != nil && rules.assignments[$0.key] == nil && !prior.contains($0.key)
    }?.key
  }

  mutating func acceptPendingRole(since previous: Puzzle?) {
    guard people.contains(where: { $0.taskNote != nil }) else { return }
    let rules = interpretation
    guard let key = pendingRoleChange(since: previous, rules: rules),
      let index = people.firstIndex(where: { $0.key == key }) else { return }
    people[index].taskNote = rules.placedTasks[key] ?? .noRole
  }

  var isLegacyDemo: Bool {
    pages.isEmpty && ["The winter garden", "Demo · The winter garden"].contains(title)
      && boards.count == 1 && boards.first?.name == "Conservatory"
  }
}

struct AreaLabel: Equatable, Codable {
  private enum CodingKeys: String, CodingKey { case text, x, y, crown, manuallyNamed, line, ship }
  static func isShipName(_ name: String) -> Bool {
    let words = Set(CaseRules.normalized(name).split(separator: " "))
    return words.isDisjoint(with: ["dock", "island", "water"])
      && !words.isDisjoint(with: ["ship", "sloop", "frigate", "galleon", "schooner", "brig"])
  }

  var text: String
  var x: Double
  var y: Double
  var crown: Bool?
  var manuallyNamed: Bool?
  var ship: Bool?
  var assignment: String?
  var unknown: Bool { text.contains("?") }
  // The label belongs to the square at x,y. A manual line controls its display.
  var line: Int?
}

extension MapBoard {
  var forPlay: MapBoard {
    guard labels?.contains(where: { $0.assignment != nil }) == true else { return self }
    var copy = self
    for (i, label) in (labels ?? []).enumerated() where label.unknown {
      if let name = label.assignment { copy.labels?[i].text = name }
    }
    return copy
  }

  // The walls define the deck, including squares occupied by cargo and furniture.
  var shipDecks: [CGRect] {
    let names = labels ?? []
    var decks = [CGRect]()
    for label in names where label.ship == true || AreaLabel.isShipName(label.text) {
      let region = room(containing: labelCell(label))
      guard region.count > 1, let start = region.min(), let end = region.max(),
        names.filter({ region.contains(labelCell($0)) }).count == 1 else { continue }
      let x = start % cols, y = start / cols
      let width = end % cols - x + 1, height = end / cols - y + 1
      guard width * height == region.count,
        region.allSatisfy({ (0..<width).contains($0 % cols - x) }) else { continue }
      decks.append(CGRect(x: x, y: y, width: width, height: height))
    }
    return decks
  }

  // A room can acquire new squares when a wall moves or an outside cell
  // is restored. An OCR label can also fall just across a boundary, so
  // never spread a crown across a room with conflicting labels.
  mutating func reconcileCrownedRooms() {
    guard let names = labels, names.contains(where: { $0.crown == true }) else { return }
    var visited = Set<Int>()
    for name in names where name.crown == true {
      let anchor = labelCell(name)
      guard !visited.contains(anchor), cells[anchor].feature != .outside else { continue }
      let room = room(containing: anchor)
      visited.formUnion(room)
      if names.contains(where: { $0.crown != true && room.contains(labelCell($0)) }) { continue }
      for i in room { cells[i].area = .noble }
    }
  }

  mutating func setRegionType(_ kind: AreaKind, at cell: Int) {
    guard cells.indices.contains(cell), cells[cell].feature != .outside else { return }
    let region = room(containing: cell)
    for i in region {
      cells[i].area = kind
      if cells[i].feature == .crown { cells[i].feature = .floor }
      if cells[i].marker == .crown { cells[i].marker = nil }
    }
    if var names = labels {
      for i in names.indices where region.contains(labelCell(names[i])) {
        names[i].crown = kind == .noble
      }
      labels = names
    }
  }

  mutating func addRegionName(_ text: String, at cell: Int, line: Int? = nil) {
    guard cells.indices.contains(cell), cells[cell].feature != .outside else { return }
    let x = (Double(cell % cols) + 0.5) / Double(cols)
    let y = (Double(cell / cols) + 0.5) / Double(rows)
    if labels == nil { labels = [] }
    labels?.append(AreaLabel(text: text, x: x, y: y, manuallyNamed: true,
      line: line ?? (cell / cols + 1)))
  }

  mutating func moveRegionName(_ index: Int, to cell: Int, line: Int) {
    guard cells.indices.contains(cell), cells[cell].feature != .outside,
      labels?.indices.contains(index) == true else { return }
    labels?[index].x = (Double(cell % cols) + 0.5) / Double(cols)
    labels?[index].y = (Double(cell / cols) + 0.5) / Double(rows)
    labels?[index].line = line
  }

  func labelCell(_ label: AreaLabel) -> Int {
    let x = min(cols - 1, max(0, Int(label.x * Double(cols))))
    let y = min(rows - 1, max(0, Int(label.y * Double(rows))))
    return y * cols + x
  }

  func isNobleLabel(_ label: AreaLabel) -> Bool {
    label.crown == true || cells[labelCell(label)].area == .noble
  }
}

// Fit the largest common square, allowing each board its own footprint.
extension MapBoard {
  // The tower base occupies three rows. The spire is decorative.
  static let towerRise: CGFloat = 4.75
  var artworkHeadroom: CGFloat {
    guard cols > 0 else { return 0 }
    return cells.indices.reduce(CGFloat.zero) { result, index in
      max(result, Self.rise(for: cells[index].feature) - CGFloat(index / cols))
    }
  }
  static func rise(for kind: Feature) -> CGFloat {
    kind == .clockTower ? 4 : kind == .eiffelTower ? towerRise : 0
  }
}

struct BoardLayout {
  let step: CGFloat
  let gutter: CGFloat
  let heading: CGFloat
  private let frames: [CGRect]

  init(boards: [MapBoard], size: CGSize, compact: Bool = false) {
    let gap: CGFloat = 10
    let axis: CGFloat = compact || boards.count > 1 ? 19 : 29
    let title: CGFloat = boards.count > 1 ? 17 : 0
    gutter = axis
    heading = title
    let heights = boards.map { CGFloat($0.rows) + $0.artworkHeadroom }
    let widths = boards.map { CGFloat($0.cols) }
    let footers: [CGFloat] = boards.map { $0.labels?.isEmpty == false ? 10 : 0 }
    var best: CGFloat = 0
    var lines = [Range<Int>]()
    for count in 1...max(1, boards.count) {
      let rows = stride(from: 0, to: boards.count, by: count).map { $0..<min($0 + count, boards.count) }
      guard !rows.isEmpty else { break }
      var available = size.height - gap * CGFloat(rows.count - 1)
      var units: CGFloat = 0
      var fit = CGFloat.infinity
      for row in rows {
        let space = size.width - axis * CGFloat(row.count) - gap * CGFloat(row.count - 1)
        fit = min(fit, space / max(1, widths[row].reduce(0, +)))
        available -= title + axis + (footers[row].max() ?? 0)
        units += heights[row].max() ?? 0
      }
      fit = min(fit, available / max(1, units))
      if lines.isEmpty || fit > best {
        best = fit
        lines = rows
      }
    }
    let side = max(1, best)
    step = side
    var result = [CGRect]()
    var y: CGFloat = 0
    for row in lines {
      let width = widths[row].reduce(0, +) * side + axis * CGFloat(row.count) + gap * CGFloat(row.count - 1)
      var x = (size.width - width) / 2
      var bottom = y
      for i in row {
        let frame = CGRect(x: x, y: y, width: widths[i] * side + axis,
                           height: heights[i] * side + axis + title + footers[i])
        result.append(frame)
        x = frame.maxX + gap
        bottom = max(bottom, frame.maxY)
      }
      y = bottom + gap
    }
    let offset = (size.height - y + gap) / 2
    frames = result.map { $0.offsetBy(dx: 0, dy: offset) }
  }

  func frame(_ index: Int) -> CGRect { frames[index] }
}

extension MapBoard {
  // Straight artwork runs left to right. The turn connects left to bottom.
  func trackTile(at i: Int) -> (curved: Bool, turns: Int) {
    let sides = (0..<4).filter { side in
      guard let j = neighbor(i, side), cells[j].feature == cells[i].feature else { return false }
      return !cells[i].dividesRoom(side) && !cells[j].dividesRoom((side + 2) % 4)
    }
    switch sides {
    case [2, 3]: return (true, 0)
    case [0, 3]: return (true, 1)
    case [0, 1]: return (true, 2)
    case [1, 2]: return (true, 3)
    case [0], [2], [0, 2]: return (false, 1)
    default: return (false, 0)
    }
  }
}

struct ObjectSpan {
  var paradeIndex: Int = 0
  let kind: Feature
  let cells: [Int]
  let vertical: Bool

  func front(on map: MapBoard) -> Int? {
    guard let first = cells.first, let direction = map.cells[first].orientation,
      direction.vertical == vertical, cells.allSatisfy({ map.cells[$0].orientation == direction })
    else { return nil }
    return direction == .north || direction == .west ? first : cells.last
  }
}

extension MapBoard {
  // Prefer complete runs along a row over merging vehicles parked side by side.
  // A single racing car still uses the ordinary single-cell symbol.
  var objectSpans: [ObjectSpan] { objectSpans(parade: false) }

  func objectSpans(parade: Bool) -> [ObjectSpan] {
    var used = Set<Int>()
    var result = [ObjectSpan]()
    for i in cells.indices where [.rocket, .clockTower, .eiffelTower, .sphinx, .driveInScreen].contains(cells[i].feature) {
      let kind = cells[i].feature
      let width = kind == .driveInScreen ? 1 : kind == .eiffelTower ? 4 : 2
      let height = kind == .sphinx ? 4 : 3
      guard i % cols + width <= cols, i / cols + height <= rows else { continue }
      // The two spaces under the arch remain independent playable squares.
      var block = [Int]()
      for y in 0..<height {
        for x in 0..<width where kind != .eiffelTower || y < 2 || x == 0 || x == width-1 {
          block.append(i + y * cols + x)
        }
      }
      guard block.allSatisfy({ !used.contains($0) && cells[$0].feature == kind }),
        Set(block).isSubset(of: room(containing: i)) else { continue }
      used.formUnion(block)
      result.append(ObjectSpan(kind: kind, cells: block, vertical: true))
    }
    // The rear deck has four places. Keep every cell's original hit target.
    if parade && rows >= 2 && cols >= 4 {
      for i in cells.indices where i % cols <= cols - 4 && i / cols < rows - 1 {
        let block = (0..<8).map { i + ($0 / 4) * cols + $0 % 4 }
        guard block.enumerated().allSatisfy({ offset, j in
          !used.contains(j) && cells[j].feature == (offset % 4 < 2 ? .carriage : .blocked)
            && (offset % 4 == 3 || (!cells[j].dividesRoom(1) && !cells[j+1].dividesRoom(3)))
            && (offset >= 4 || (!cells[j].dividesRoom(2) && !cells[j+cols].dividesRoom(0)))
        }) else { continue }
        used.formUnion(block)
        result.append(ObjectSpan(paradeIndex: result.count, kind: .carriage, cells: block, vertical: false))
      }
    }
    // Mammoths and windmills occupy complete 2×2 blocks. Leave partial groups visible while editing.
    for i in cells.indices where [.mammoth, .windmill, .telescope, .well, .elephant, .oilDerrick].contains(cells[i].feature) && !used.contains(i) {
      let kind = cells[i].feature
      guard let right = neighbor(i, 1), let below = neighbor(i, 2),
        let diagonal = neighbor(below, 1) else { continue }
      let block = [i, right, below, diagonal]
      guard block.allSatisfy({ cells[$0].feature == kind && cells[$0].area == cells[i].area
        && !used.contains($0) }),
        [i, below].allSatisfy({ !cells[$0].dividesRoom(1) && !cells[$0 + 1].dividesRoom(3) }),
        [i, right].allSatisfy({ !cells[$0].dividesRoom(2) && !cells[$0 + cols].dividesRoom(0) })
      else { continue }
      used.formUnion(block)
      result.append(ObjectSpan(kind: kind, cells: block, vertical: false))
    }
    for vertical in [false, true] {
      let stride = vertical ? cols : 1
      let edge = vertical ? 2 : 1
      for start in cells.indices where !used.contains(start) {
        let f = cells[start].feature
        let direction = cells[start].orientation
        guard [.car, .yacht, .bus, .bed, .hammock, .carriage, .waterwheel, .truck, .evaporator, .torpedo, .sarcophagus, .dragonCostume, .container, .redContainer, .blueContainer].contains(f)
          || (f == .boat && direction != nil) else { continue }
        if let direction, direction.vertical != vertical { continue }
        var length = f == .bus ? 3 : 2
        if f == .boat {
          while start + length * stride < cells.count {
            let next = start + length * stride
            guard (vertical || next / cols == start / cols), cells[next].feature == .boat,
              cells[next].orientation == direction, cells[next].area == cells[start].area,
              !cells[next-stride].dividesRoom(edge), !cells[next].dividesRoom((edge+2)%4)
            else { break }
            length += 1
          }
        }
        let span = (0..<length).map { start + $0 * stride }
        guard
          span.allSatisfy({ i in
            cells.indices.contains(i) && cells[i].feature == f && !used.contains(i)
              && cells[i].orientation == direction
              && (vertical || i / cols == start / cols)
              && cells[i].area == cells[start].area
              && (i == start || (!cells[i - stride].dividesRoom(edge)
                && !cells[i].dividesRoom((edge + 2) % 4)))
          })
        else { continue }
        used.formUnion(span)
        result.append(ObjectSpan(kind: f, cells: span, vertical: vertical))
      }
    }
    return result
  }
}

// Keep OCR coordinates for room identification. Only the drawn label moves.
struct RoomTagLayout {
  struct Tag: Identifiable {
    let id: Int
    let label: AreaLabel
    let noble: Bool
    let frame: CGRect
  }
  struct Clearance {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
  }
  let fontSize: CGFloat
  var tags = [Tag]()
  var insets: [Clearance]

  init(_ map: MapBoard, step: CGFloat, showLabels: Bool = true) {
    fontSize = min(12, max(7, step * 0.19))
    insets = Array(repeating: Clearance(), count: map.cells.count)
    guard showLabels, let labels = map.labels, !labels.isEmpty else { return }
    let width = step * CGFloat(map.cols)
    let height = min(step * 0.48, ceil(fontSize * 1.3) + 2)
    var occupied = [Int: [ClosedRange<CGFloat>]]()
    for i in map.cats ?? [] {
      let x = CGFloat(i % map.cols) * step
      occupied[i / map.cols, default: []].append((x - step * 0.26)...(x + step * 0.26))
    }
    for (i, cell) in map.cells.enumerated() {
      for side in [0, 2] where cell.edges[side] == .door || cell.edges[side] == .window || cell.edges[side] == .finishLine {
        let x = CGFloat(i % map.cols) * step
        occupied[i / map.cols + side / 2, default: []].append((x + 0.2 * step)...(x + 0.8 * step))
      }
    }
    // Reserve space for explicit placements before fitting automatic labels.
    let order = labels.indices.filter { labels[$0].line != nil }
      + labels.indices.filter { labels[$0].line == nil }
    for id in order {
      let label = labels[id]
      let noble = map.isNobleLabel(label)
      let desired = min(
        width, CGFloat(label.text.count) * fontSize * 0.73 + 8 + (noble ? fontSize * 1.5 : 0))
      let x = label.x * width
      let y = label.line.map { CGFloat($0) * step } ?? label.y * CGFloat(map.rows) * step
      let room = map.room(containing: map.labelCell(label))
      var best: (score: CGFloat, rect: CGRect, line: Int)?
      // Try the nearest point on each horizontal boundary of this room.
      // A name may extend past the ends of a short wall, as in the photo.
      for i in room.sorted() {
        let left = CGFloat(i % map.cols) * step
        for side in [0, 2] {
          let other = i + (side == 0 ? -map.cols : map.cols)
          let line = i / map.cols + side / 2
          guard line == label.line ||
            !room.contains(other) || map.cells[i].edges[side] == .wall
              || map.cells[i].area != map.cells[other].area
          else { continue }
          let cy = CGFloat(line) * step
          let obstacles = occupied[line, default: []].sorted { $0.lowerBound < $1.lowerBound }
          var start: CGFloat = 0
          for gap in obstacles + [width...width] {
            let end = gap.lowerBound
            let w = min(desired, end - start)
            let lo = max(left, start + w / 2)
            let hi = min(left + step, end - w / 2)
            if w >= desired * 0.5 && lo <= hi {
              let cx = min(hi, max(lo, x))
              let penalty = label.line != nil && label.line != line ? width * 4 : 0
              let score = penalty + abs(cy - y) * 2 + abs(cx - x) + (desired - w)
              if score < best?.score ?? .infinity {
                best = (
                  score, CGRect(x: cx - w / 2, y: cy - height / 2, width: w, height: height), line
                )
              }
            }
            start = max(start, gap.upperBound)
          }
        }
      }
      guard let placement = best else { continue }
      let rect = placement.rect
      tags.append(Tag(id: id, label: label, noble: noble, frame: rect))
      occupied[placement.line, default: []].append((rect.minX - 3)...(rect.maxX + 3))
      let pad = min(step * 0.25, height / 2 + 2)
      for col in 0..<map.cols
      where CGFloat(col) * step < rect.maxX && CGFloat(col + 1) * step > rect.minX {
        let below = placement.line * map.cols + col
        if placement.line > 0 { insets[below - map.cols].bottom = pad }
        if placement.line < map.rows { insets[below].top = pad }
      }
    }
  }
}

// Hold only the compressed page and its recognition results until grouping
// is settled. Cancelling the review sheet must leave the library untouched.
struct ImportPage {
  let photo: Data
  let page: Page
  let title: String
  let people: [Person]
  let boards: [MapBoard]
  let rules: String

  func add(to game: inout Puzzle) {
    if game.title == "New case" && !title.isEmpty { game.title = title }
    if !boards.isEmpty && game.boards.count == 1 && game.boards[0].corners.isEmpty
      && !game.boards[0].hasMarks && !game.pages.isEmpty
    {
      game.boards = []
    }
    for var board in boards {
      board.page = game.pages.count
      if board.name.hasPrefix("Grid ") { board.name = "Grid \(game.boards.count + 1)" }
      game.boards.append(board)
    }
    game.pages.append(page)
    for person in people
    where !game.people.contains(where: {
      $0.name.caseInsensitiveCompare(person.name) == .orderedSame
    }) {
      game.add(person)
    }
    var seen = Set(game.rules.split(separator: "\n"))
    for rule in rules.split(separator: "\n") where seen.insert(rule).inserted {
      game.rules += (game.rules.isEmpty ? "" : "\n") + String(rule)
    }
  }
}

struct ImportPlan: Identifiable {
  let id = UUID()
  let pages: [ImportPage]
  var groups: [Int]
  var needsReview = false

  init(_ pages: [ImportPage]) {
    self.pages = pages
    groups = Array(pages.indices)
    guard pages.count > 1 else { return }
    let titles = pages.map { CaseRules.normalized($0.title) }
    let names = pages.map { Set($0.people.map { CaseRules.normalized($0.name) }) }
    // Page numbers can be clearer than the grid pitch before the roster
    // is known. Only use consecutive numbers for complementary page types.
    let folios = pages.map { page in
      page.page.text.split(separator: "\n").compactMap { line -> Int? in
        guard let value = Int(line), (10...999).contains(value) else { return nil }
        return value
      }
    }
    let clues = pages.indices.filter { pages[$0].boards.isEmpty && names[$0].count >= 2 }
    let maps = pages.indices.filter { !pages[$0].boards.isEmpty && names[$0].isEmpty }
    func compatible(_ clue: Int, _ map: Int) -> Bool {
      if !titles[clue].isEmpty && !titles[map].isEmpty { return titles[clue] == titles[map] }
      if let end = folios[clue].max(), let start = folios[map].min() {
        if end + 1 == start { return true }
        if folios[clue].count == 2 && folios[map].count == 2 { return false }
      }
      if pages.count == 2 { return true }
      let boards = pages[map].boards
      let combined = Puzzle(rules: pages[clue].rules + "\n" + pages[map].rules, boards: boards)
      return combined.rosterRange?.contains(names[clue].count) == true
    }
    var partner = [Int: Int]()
    for map in maps {
      let possible = clues.filter { compatible($0, map) }
      guard possible.count == 1, let clue = possible.first,
        maps.filter({ compatible(clue, $0) }).count == 1
      else { continue }
      partner[map] = clue
    }
    // Use the clue page as the identity for both halves, even when the
    // map was selected first. Preserve actual photo order when assembling.
    let identity = pages.indices.map { partner[$0] ?? $0 }
    for index in pages.indices.dropFirst() {
      let i = identity[index]
      var matches = Set<Int>()
      var uncertain = Set<Int>()
      for previous in 0..<index {
        let j = identity[previous]
        let group = groups[previous]
        if i == j {
          matches.insert(group)
          continue
        }
        let bothTitled = !titles[i].isEmpty && !titles[j].isEmpty
        let shared = names[i].intersection(names[j]).count
        let smaller = min(names[i].count, names[j].count)
        let similar = shared >= 2 && shared * 2 > smaller
        if bothTitled {
          if titles[i] == titles[j] {
            if smaller >= 3 && shared == 0 {
              uncertain.insert(group)
            } else {
              matches.insert(group)
            }
          } else if similar {
            uncertain.insert(group)
          }
        } else if similar {
          matches.insert(group)
        } else if smaller < 2 || shared > 0 {
          uncertain.insert(group)
        }
      }
      if matches.count == 1, let first = matches.first {
        groups[index] = first
      } else if !matches.isEmpty || !uncertain.isEmpty {
        needsReview = true
      }
    }
  }

  var cases: [[ImportPage]] {
    var order = [Int]()
    for group in groups where !order.contains(group) { order.append(group) }
    return order.map { group in pages.indices.filter { groups[$0] == group }.map { pages[$0] } }
  }
}

extension Puzzle {
  var isEmptyCase: Bool { pages.isEmpty && boards.isEmpty && people.isEmpty }

  var displayTitle: String {
    if sourceTitle != nil && sourceTitle != title { return title }
    if title.lowercased().hasPrefix("prelude:") {
      return "0.2 · Prelude · " + title.dropFirst(8).trimmingCharacters(in: .whitespaces)
    }
    let words = title.split(separator: " ", maxSplits: 1)
    guard words.count == 2, words[0].last == ".", Int(words[0].dropLast()) != nil else {
      return title
    }
    let name = String(words[1])
    let printed =
      name == name.uppercased()
      ? name.capitalized.replacingOccurrences(of: "'S ", with: "'s ")
      : name
    return "\(words[0].dropLast()) · \(printed)"
  }

  // One distinct row and column per occupant. A rectangular grid
  // cannot accommodate more people than its shorter dimension.
  var rosterRange: ClosedRange<Int>? {
    guard !boards.isEmpty else { return nil }
    return rosterRange(using: interpretation)
  }

  func rosterRange(using parsed: CaseRules) -> ClosedRange<Int>? {
    guard !boards.isEmpty else { return nil }
    let capacities = boards.map { $0.capacity ?? min($0.rows, $0.cols) }.sorted()
    let total = capacities.reduce(0, +)
    if let empty = parsed.emptyGrids, (0...capacities.count).contains(empty) {
      let filled = capacities.count - empty
      return capacities.prefix(filled).reduce(0, +)...capacities.suffix(filled).reduce(0, +)
    }
    if parsed.emptyOrFull { return 0...total }
    let lines = rules.components(separatedBy: .newlines).map(CaseRules.normalized)
    if boards.count == 1, let board = boards.first, board.capacity == nil {
      for line in lines {
        let words = line.split(separator: " ")
        guard let i = words.firstIndex(of: "empty"), i > 0, i + 1 < words.count,
          let n = CaseRules.number(String(words[i - 1]))
        else { continue }
        let axis = words[i + 1]
        if ["row", "rows", "column", "columns"].contains(axis) {
          let count = (axis.hasPrefix("row") ? board.rows : board.cols) - n
          if (0...total).contains(count) { return count...count }
        }
      }
    }
    if lines.contains(where: { line in
      [
        "empty row", "empty column", "empty grid", "rows are empty", "columns are empty",
        "grids are empty",
      ].contains(where: line.contains)
    }) {
      return 0...total
    }
    return total...total
  }

  // Structural checks only. An intact roster cannot certify every OCR clue.
  var importWarning: String? {
    if boards.isEmpty { return "No grid found" }
    if people.isEmpty { return "No people found" }
    if let range = rosterRange, !range.contains(placementTarget) {
      let expected =
        range.lowerBound == range.upperBound
        ? "\(range.lowerBound)"
        : placementTarget < range.lowerBound
          ? "at least \(range.lowerBound)" : "at most \(range.upperBound)"
      return "\(placementTarget) people found, expected \(expected)"
    }
    if boards.contains(where: { $0.uncertain == true }) { return "Check grid size" }
    if people.count > 1 && people.filter({ $0.victim == true }).count != (interpretation.culprit == nil ? 1 : 0) {
      return "Check the victim"
    }
    if let missing = interpretation.missingTaskCounts.first {
      return "Check the \(missing.noun) count"
    }
    if let p = people.first(where: { $0.clueIssue != nil }) {
      return "Check \(p.name)’s clue"
    }
    if boards.contains(where: { $0.needsObjectReview }) { return "Check objects" }
    if title == "New case" { return "Title missing" }
    return nil
  }
}

// Edit only printed information. The letter and UUID keep all player marks attached.
struct ClueEdits {
  var portraits = [UUID: [String: Bool]]()
  var names = [UUID: String]()
  var roles = [UUID: String]()
  var clues = [UUID: String]()
  var rules: String?

  var additions = [Person]()

  var count: Int { additions.count + names.count + roles.count + clues.count + portraits.count + (rules == nil ? 0 : 1) }
  var valid: Bool {
    !names.values.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
      && !clues.values.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  }

  func apply(to game: inout Puzzle) {
    for person in additions { game.add(person) }
    for i in game.people.indices {
      let id = game.people[i].id
      if let values = portraits[id] { game.people[i].portraitTraits = values.isEmpty ? nil : values }
      if let name = names[id] { game.people[i].name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
      if let role = roles[id] { game.people[i].role = role }
      if let clue = clues[id] { game.people[i].clue = clue }
    }
    if let rules {
      game.rules = rules.trimmingCharacters(in: .whitespacesAndNewlines)
      game.rulesEdited = true
    }
  }
}
