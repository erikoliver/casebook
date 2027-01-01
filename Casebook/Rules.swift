// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

// Reuse the same compiled expressions across all candidate arrangements.
private enum CluePattern {
  static let taskPrefix = #/^(?:he|she) (?:is|was) /#
  static let objectOffset = #/there (?:was|were) (.+?) (?:exactly )?\w+ (?:rows? (?:north|south)|columns? (?:east|west)) of (him|her)(?: and in the same (?:column|row))?/#
  static let everyoneElse = #/(?:everyone|everybody) else(?: on the plane)? (?:was|is) (.+?)(?: including (.+))?/#
  static let nobodyBeside = #/(?:no one|nobody) (?:was|is) ((?:beside|next to) .+)/#
  static let outlawLocation = #/(?:(?:the|each|every) outlaw was|(?:the|both|all) outlaws were) (.+)/#
  static let otherObject = #/(not )?(beside|next to|on|in|inside|sitting in|sitting on) (.+)/#
  static let roomExclusion = #/(?:no one|nobody|no person) in (?:his|her|their) (?:room|area) (?:was|is) (.+)/#
  static let waterTiles = #/\bwater (?:squares?|tiles?|cells?)\b/#
  static let waterLocation = #/\b(?:in|on|beside|next to|adjacent to) (?:the )?water(?:$| (?:and|or|but|in|on|beside|near|at|with)\b)/#
  static let ordinalLines = #/in (?:either )?(?:the )?(\w+) or (?:in )?(?:the )?(\w+) (row|column)/#
  static let numberedLines = #/in (row|column) (\w+) or (\w+)/#
  static let nobleByEmptyColumn = #/(?:each|every) noble (?:was|is|must be) directly to the left of an empty column/#
  static let outlawCount = #/there (?:s|is|are) exactly (\w+) outlaws?(?: (?:hiding )?among(?:st)? (?:them|the suspects))?/#
  static let culpritClue = #/the (?:culprit|perpetrator|thief|cookie thief) was (.+)/#
  static let standingOn = #/(?:standing )?(?:right )?on (.+)/#
  static let chiefSignature = #/[—–-]\s*Chief\s+\p{L}+/#
  static let prototypeChoice = #/(?i)choose one prototype for (?:the )?([^\n.]+?) using the clues/#
  static let pronoun = #/^(?:in (?:his|her|their) (?:area|room|region) )?(he|she) (?:was|is|had|has|and .+ were) /#
  static let squareOffset = #/there was (?:a woman|a man|someone) in the square (?:located )?\w+ (?:columns?|rows?) (?:west|east|north|south) and \w+ (?:columns?|rows?) (?:west|east|north|south) of (him|her)/#
  static let relativePosition = #/^(?:exactly )?\w+ (?:columns?|rows?) (?:east|west|north|south) of (him|her) there was /#
  static let aboveOrBelow = #/\w+ was (?:exactly )?\w+ rows? (?:above|below) (him|her)/#
  static let groupDirection = #/all \w+ were (?:north|south)(?:east|west) of (him|her)/#
  static let roomOwner = #/(?:there (?:was|were)|everyone|someone|another|a|no one) (?:.+? )?in (his|her) (?:area|room|row|column)(?: .+)?/#
  static let ownPlace = #/(?:one of )?(?:his|her|their) (?:own )?(.+)/#
  static let shortPlace = #/(.+) (?:area|aisle|section)/#
  static let restroom = #/(men|women) (restroom|washroom)/#
  static let placeList = #/(.+?) ((?:(?:[a-z]|\d+) )+)or ([a-z]|\d+)/#
  static let alternatePlace = #/(?:either )?(?:the )?(.+?) or (?:the )?(.+)/#
  static let placeFamily = #/(a|an|either|any|one of the) (?:(two|three|four) )?(.+)/#
  static let legend = #/(.+?) represents? (.+)/#
  static let edgeColumn = #/in (?:its|the room s|the area s) (rightmost|leftmost) column/#
  static let front = #/(?:directly )?(?:in front of|beside|next to) (?:a |the )?(window|door)/#
  static let displacement = #/(?:exactly )?(\w+) (rows?|columns?) (north|south|west|east)/#
}

extension Feature {
  static let tasks: [Feature] = [.hunter, .fisher, .toolmaker, .gatherer, .wolfTamer]
  var noun: String {
    switch self {
    case .finishLine: return "finish line"
    case .punchingBag: return "punching bag"
    case .redContainer: return "red container"
    case .blueContainer: return "blue container"
    case .solarPanel: return "solar panel"
    case .waterTank: return "water tank"
    case .oilDerrick: return "oil derrick"
    case .babyGorilla: return "baby gorilla"
    case .guitarCase: return "guitar case"
    case .lighthouseLamp: return "lighthouse lamp"
    case .driveInScreen: return "drive-in screen"
    case .zooPenguin: return "zoo penguin"
    case .clockTower: return "clock tower"
    case .eiffelTower: return "eiffel tower"
    case .roboticArm: return "robotic arm"
    case .skiRack: return "ski rack"
    case .dragonCostume: return "dragon costume"
    case .shrimpRoll: return "shrimp roll"
    case .conveyorBelt: return "conveyor belt"
    case .mineCart: return "mine cart"
    case .goldOre: return "gold ore"
    case .timeMachine: return "time machine"
    case .gasPump: return "gas pump"
    case .tomatoSplatter: return "tomato splatter"
    case .wineSpill: return "wine spill"
    case .iceHole: return "ice hole"
    case .oilSlick: return "oil slick"
    case .framedPainting: return "framed painting"
    case .lilyPad: return "lily pad"
    case .teddyBear: return "teddy bear"
    case .phoneBooth: return "phone booth"
    case .weaponsRack: return "weapons rack"
    case .trashcan: return "trash can"
    case .register: return "cash register"
    case .golfCart: return "golf cart"
    case .sand: return "sand"
    case .wolfTamer: return "wolf tamer"
    case .tv: return "TV"
    case .treasure: return "treasure chest"
    case .plant: return "potted plant"
    default: return rawValue
    }
  }

  static let vocabulary: [String: Feature] = {
    var names: [String: Feature] = [
      "gondola": .boat, "gondolas": .boat, "big ben": .clockTower, "elizabeth tower": .clockTower, "gorilla": .babyGorilla,
      "sarcophagi": .sarcophagus, "alligator": .crocodile, "alligators": .crocodile,
      "towel": .carpet, "towels": .carpet, "beach towel": .carpet, "beach towels": .carpet,
      "oil pump": .oilDerrick, "oil pumps": .oilDerrick,
      "grass square": .grass, "grass squares": .grass,
      "torpedoes": .torpedo, "paper lantern": .lantern, "paper lanterns": .lantern,
      "submarine engine": .engine, "submarine engines": .engine,
      "movie camera": .camera, "movie cameras": .camera,
      "radio telescope": .telescope, "radio telescopes": .telescope, "bone": .bones,
      "shipping container": .container, "grey container": .container, "gray container": .container,
      "wood pile": .woodpile, "wood piles": .woodpile,
      "conch": .shell, "conches": .shell, "conch shell": .shell, "conch shells": .shell,
      "sea shell": .shell, "sea shells": .shell, "seashell": .shell, "seashells": .shell,
      "saber tooth": .sabertooth, "sabertooth tiger": .sabertooth, "saberteeth": .sabertooth,
      "vase": .jar, "vases": .jar, "garbage bin": .trashcan, "desk": .table, "desks": .table, "flower": .flowers, "painting": .framedPainting,
      "golf tee": .tee, "golf cart": .golfCart, "sand pit": .sand, "water square": .water,
      "water squares": .water, "puddle": .water, "puddles": .water,
      "water puddle": .water, "water puddles": .water,
      "pool of blood": .blood, "pools of blood": .blood,
      "coal pile": .coal, "pile of coal": .coal, "pile of bones": .bones, "piles of bones": .bones, "wild boar": .boar, "wild boars": .boar,
      "papyrus stack": .papyrus, "campfire": .fire, "trash can": .trashcan,
      "bookshelf": .shelf, "bookshelves": .shelf, "shelves": .shelf, "box": .crate,
      "boxes": .crate, "rock": .boulder, "rocks": .boulder, "buses": .bus, "rug": .carpet, "mud puddle": .mud, "mud puddles": .mud,
      "bush": .shrub, "bushes": .shrub, "television": .tv, "storage chest": .chest,
      "seat": .chair, "tool maker": .toolmaker, "tool makers": .toolmaker,
      "fishing": .fisher, "hunting": .hunter, "gathering": .gatherer, "wolf taming": .wolfTamer,
    ]
    for item in allCases where !item.edge && ![.outside, .blocked, .floor, .towel].contains(item) {
      for word in [item.noun.lowercased(), item.rawValue.lowercased()] {
        names[word] = item
        names[word + "s"] = item
      }
    }
    return names
  }()
}

// Derived from the saved text and board on demand, including for older imports.
// Physical occupancy controls interaction. Deductions only produce feedback.
struct CaseRules {
  static let loneNeighbor = #/there was a (woman|man) ((?:exactly )?\w+ (?:rows?|columns?) (?:north|south|east|west)) of (him|her) who was alone in (?:a room|an area)/#
  static func roomLineObject(_ sentence: String) -> (axis: String, object: String)? {
    if let m = sentence.wholeMatch(of: #/(?:he|she) was in the same (row|column) and in the same room as (.+)/#) {
      return (String(m.1), String(m.2))
    }
    if let m = sentence.wholeMatch(of: #/there was (.+?) in (?:his|her|their) (?:room|area) in the same (row|column)/#) {
      return (String(m.2), String(m.1))
    }
    if let m = sentence.wholeMatch(of: #/there was (.+?) in (?:his|her|their) (row|column) (?:and )?in the same (?:room|area)/#) {
      return (String(m.2), String(m.1))
    }
    return nil
  }
  static let objectSide = #/(?:beside|next to) (.+?) (?:directly )?to its (left|right)/#
  static let totalExceptSpeaker = #/in total (\w+) people were (on .+) but (?:he|she) was not one of them/#
  static let namedAreas = #/(?:he|she) was not with (.+?) but their (?:areas|rooms) had the same name/#
  static let taskPartner = #/(?:he|she) was alone with a (man|woman) who was (?:a |an )?(.+)/#
  static let areaGender = #/(only|no) (women|men|woman|man) (?:can be|was|were) in (?:the )?(.+)/#
  static let emptyObjects = #/(\w+) (\w+) were in an empty (row|column)/#
  static let sideOfRegion = #/(west|east) of the (.+)/#
  static let glyphCount = #/one of exactly (\w+) people on a glyph square/#
  static let oppositeTerrain = #/either (?:he|she) or (.+?) was (at sea|on land)(?: the other was (at sea|on land))?/#
  static let seaSplit = #/(\w+) people were at sea and (\w+) people were on land/#
  private(set) var otherRows = [String: [String: Set<Int>]]()
  static let someoneElseWas = #/(?:he|she) was not ((?:on|in|beside|next to) .+) but (?:someone|at least one (?:person|other person)) was/#
  static let onlyCompanion = #/(?:he|she) was alone with the only person (?:sitting )?(?:on|in) (.+)/#
  // Resolve the numbered labels once. Missing numbers are not adjacent.
  static func emptyNeighbor(_ line: String, on board: MapBoard) -> [Int:Int]? {
    guard let m = line.wholeMatch(of: #/the (.+) one number (lower|higher) was empty/#) else { return nil }
    var labels = [Int:Int]()
    for label in board.labels ?? [] {
      guard let name = normalized(label.text).wholeMatch(of: #/(.+) (\d+)/#),
        name.1 == m.1, let n = Int(name.2), n < Int.max else { continue }
      guard labels[n] == nil else { return nil }
      labels[n] = board.labelCell(label)
    }
    guard labels.count > 1, Set(labels.values).count == labels.count else { return nil }
    let delta = m.2 == "lower" ? -1 : 1
    var result = [Int:Int]()
    for (n,i) in labels { result[i] = labels[n + delta] }
    return result
  }

  static let roadVehicles: Set<Feature> = [.car, .bus, .truck, .cart, .carriage]
  static let vehicleSeat = #/(the only person )?(?:sitting )?in the (front|back)(?: seat)? of a (car|truck|bus)/#
  static let namedPair = #/(?:he|she) was alone with (\w+) and a (man|woman) who was (north|south|east|west) of (?:him|her)/#
  static let adjacentOccupancy = #/the (?:room|area) directly (north|east|south|west) of (?:his|hers|theirs) was (occupied|empty)/#
  static let roomLineCompanion = #/in (his|her) (?:room|area) there was a (woman|man) in the same (row|column) as (.+)/#
  static let sharedOpening = #/(?:he|she) was (?:beside|in front of|next to) (?:a|the) (window|door) as was a (woman|man)/#
  static let sharedObject = #/(he|she) and a (woman|man) were each (?:in|on) (.+)/#
  struct OpeningCompanion {
    let owner, gender: String
    let opening: Feature
    init?(_ line: String) {
      guard let m = line.wholeMatch(of: #/in (his|her) (?:room|area) there was a (male|female) suspect (?:beside|in front of|next to) (?:a|the) (window|door)/#) else { return nil }
      owner = m.1 == "her" ? "she" : "he"
      gender = m.2 == "male" ? "he" : "she"
      opening = m.3 == "window" ? .window : .door
    }
  }
  static let pairedRows = #/(?:there was|there were) (a woman|a man|nobles) (one row (?:north|south)) of (?:him|her) and (one row (?:north|south)) of (?:him|her)/#
  var plateRules: PlateRules?
  static let seats: Set<Feature> = [.chair, .horse, .truck, .car, .bus, .boat, .cart, .mineCart, .carriage, .jet]
  struct Others {
    let condition: String
    let cells: Set<Int>
  }
  private(set) var everyoneElse = [String: [String: Others]]()
  private(set) var roomExclusions = [String: [String: Others]]()
  struct RoomExtreme {
    let horizontal, greater, standing: Bool
    func beyond(_ i: Int, _ j: Int, columns: Int) -> Bool {
      let a = horizontal ? i % columns : i / columns
      let b = horizontal ? j % columns : j / columns
      return greater ? a > b : a < b
    }
    init?(_ line: String) {
      let prefix = #/in (?:his|her|their) (?:room|area|region) (.+)/#
      let suffix = #/(.+) in (?:his|her|their) (?:room|area|region)/#
      guard let phrase = line.wholeMatch(of: prefix)?.1 ?? line.wholeMatch(of: suffix)?.1,
        let m = phrase.wholeMatch(of: #/(?:he|she) (?:was|is) (?:the )?(?:person )?(standing )?(?:(?:farthest|furthest) (?:to the )?)?(\w+)(?: person)?/#)
      else { return nil }
      let direction = String(m.2)
      if !direction.hasSuffix("most") && !phrase.contains("farthest ") && !phrase.contains("furthest ") { return nil }
      switch direction {
      case "east", "easternmost", "eastmost", "right", "rightmost": horizontal = true; greater = true
      case "west", "westernmost", "westmost", "left", "leftmost": horizontal = true; greater = false
      case "north", "northernmost", "northmost", "top", "topmost": horizontal = false; greater = false
      case "south", "southernmost", "southmost", "bottom", "bottommost": horizontal = false; greater = true
      default: return nil
      }
      standing = m.1 != nil
    }
  }
  var extremes = [String: RoomExtreme]()
  private(set) var groupExclusions = [String: [String: Set<Int>]]()
  private(set) var universal = [String: Set<Int>]()
  private(set) var outlawLocations = [String: Set<Int>]()

  struct ObjectRelation {
    let first, second: Int
    let cells: Set<Int>
    // A direction means the named person must also be on that side of the speaker.
    let direction: String?
    func accepts(_ a: Int, _ b: Int, columns: Int) -> Bool {
      guard let direction else { return cells.contains(a) != cells.contains(b) }
      return cells.contains(a) && ClueOffset.compass(direction, rows: a / columns - b / columns,
        columns: a % columns - b % columns)
    }
  }
  private(set) var relations = [String: [String: ObjectRelation]]()

  private mutating func readRelation(_ line: String, speaker: Person, game: Puzzle) {
    guard game.boards.count == 1, let map = game.boards.first, map.uncertain != true else { return }
    guard let owner = game.people.firstIndex(where: { $0.key == speaker.key }) else { return }
    func index(_ name: String) -> Int? {
      if name == "he" || name == "she" { return owner }
      let hits = game.people.indices.filter { Self.normalized(game.people[$0].name) == name }
      return hits.count == 1 ? hits.first : nil
    }
    if let m = line.wholeMatch(of: #/either (.+?) or (.+?) was ((?:on|in|beside|sitting in|sitting on) .+)/#),
      let a = index(String(m.1)), let b = index(String(m.2)), a != b,
      let cells = objectCells(String(m.3), game: game, map: map) {
      relations[speaker.key, default: [:]][line] = ObjectRelation(first: a, second: b, cells: cells, direction: nil)
    } else if let m = line.wholeMatch(of: #/(.+?) was ((?:on|in|beside|sitting in|sitting on) .+?) ((?:north|south)(?:east|west)?|east|west) of (?:him|her)/#),
      let a = index(String(m.1)), a != owner,
      let cells = objectCells(String(m.2), game: game, map: map) {
      relations[speaker.key, default: [:]][line] = ObjectRelation(first: a, second: owner, cells: cells, direction: String(m.3))
    }
  }

  private func objectCells(_ condition: String, game: Puzzle, map: MapBoard) -> Set<Int>? {
    if condition == "on a glyph square" {
      return Set(map.cells.indices.filter { map.cells[$0].corner == .anubis || map.cells[$0].corner == .ra })
    }
    if condition.hasPrefix("sitting either ") || condition.hasPrefix("either ") {
      let prefix = condition.hasPrefix("sitting ") ? "sitting either " : "either "
      let alternatives = condition.dropFirst(prefix.count).components(separatedBy: " or ")
      guard alternatives.count > 1 else { return nil }
      var allowed = Set<Int>()
      for phrase in alternatives {
        guard let cells = objectCells(phrase, game: game, map: map) else { return nil }
        allowed.formUnion(cells)
      }
      return allowed
    }
    guard let rule = ObjectConstraint(condition, objects: ClueObjects(game), boards: [map]) else { return nil }
    let spans = rule.beside ? map.objectSpans(parade: game.paradeFloats) : []
    return Set(map.cells.indices.filter { i in
      rule.allows(i, on: map, spans: spans, rules: self)
    })
  }

  // Only whole-board statements qualify. "Everyone else in his room"
  // depends on the speaker's position and must never filter the whole board.
  private mutating func readOthers(_ game: Puzzle, speaker: Person) {
    guard game.boards.count == 1, let map = game.boards.first else { return }
    for part in speaker.clue.split(whereSeparator: { ".!?\n".contains($0) }) {
      let text = Self.normalized(String(part))
      if let m = text.wholeMatch(of: CluePattern.roomExclusion), !ships, map.uncertain != true {
        let condition = String(m.1)
        let forbidden: Set<Int>?
        if condition == "sitting" {
          forbidden = Set(map.cells.indices.filter { Self.seats.contains(map.cells[$0].feature) })
        } else if condition.hasPrefix("not ") {
          forbidden = nil
        } else {
          forbidden = objectCells(condition, game: game, map: map)
        }
        if let forbidden, !forbidden.isEmpty {
          roomExclusions[speaker.key, default: [:]][text] = Others(condition: condition, cells: forbidden)
        }
        continue
      }
      guard let match = text.wholeMatch(of: CluePattern.everyoneElse) else { continue }
      if let name = match.2 {
        guard game.people.contains(where: {
          $0.key != speaker.key && (Self.normalized($0.name) == name || (name == "the victim" && $0.victim == true))
        }) else { continue }
      }
      let condition = String(match.1)
      let cells: Set<Int>
      if condition == "standing" || condition == "sitting" {
        guard map.cells.contains(where: { Self.seats.contains($0.feature) }),
          !map.cells.contains(where: { $0.feature == .bed }) else { continue }
        cells = Set(map.cells.indices.filter { Self.seats.contains(map.cells[$0].feature) == (condition == "sitting") })
      } else if let allowed = objectCells(condition, game: game, map: map) {
        cells = allowed
      } else { continue }
      everyoneElse[speaker.key, default: [:]][text] = Others(condition: condition, cells: cells)
    }
  }
  enum WaterUse { case regionOnly, puddles, terrain }
  private(set) var waterUse: WaterUse = .regionOnly
  var openWater: Bool { waterUse == .terrain }

  // A blue background or a label alone is not evidence of a square-level feature.
  private func waterUse(in game: Puzzle) -> WaterUse {
    var terrain = playable[.water] != nil
    for text in [game.rules] + game.people.map(\.clue) {
      for sentence in text.split(whereSeparator: { ".!?;".contains($0) }) {
        let line = Self.normalized(String(sentence))
        guard line.contains("water") || line.contains("puddle") else { continue }
        let words = line.split(separator: " ")
        for i in words.indices where words[i] == "puddle" || words[i] == "puddles" {
          if i == 0 || !["mud", "muddy", "oil"].contains(words[i - 1]) { return .puddles }
        }
        if line.contains(CluePattern.waterTiles)
          || line.contains(CluePattern.waterLocation) {
          terrain = true
        }
      }
    }
    // Ship rules already group water by area, including disconnected sections.
    return terrain && !ships ? .terrain : .regionOnly
  }
  var playable = [Feature: Bool]()
  var ambiguous = Set<Feature>()
  var totals = [Feature: Int]()
  var tasks = Set<Feature>()
  var taskNames = [Feature: String]()
  private(set) var restrictedOccupants = [Feature: String]()
  func permits(_ key: String, on feature: Feature) -> Bool {
    if let occupant = restrictedOccupants[feature] { return key == occupant }
    return !restrictedOccupants.values.contains(key)
  }
  var assignments = [String: Feature]()
  private(set) var placedTasks = [String: TaskNote]()

  // Manual deductions guide play without changing the solution check.
  private(set) var taskMismatches = [String: TaskNote]()

  func taskMark(for person: Person) -> TaskNote? {
    if let known = assignments[person.key] { return TaskNote(rawValue: known.rawValue) }
    if let placed = placedTasks[person.key] { return placed }
    if let note = person.taskNote, !tasks.isEmpty, note.feature.map(tasks.contains) ?? true {
      return note
    }
    return nil
  }

  func nextTaskMark(for person: Person) -> TaskNote? {
    let current = taskMark(for: person)
    guard assignments[person.key] == nil, placedTasks[person.key] == nil, !tasks.isEmpty else { return current }
    let choices = TaskNote.allCases.filter { $0.feature.map(tasks.contains) ?? true }
    return Self.nextRole(current, in: choices)
  }

  static func nextRole<T: Equatable>(_ current: T?, in choices: [T]) -> T? {
    guard let current, let index = choices.firstIndex(of: current) else { return choices.first }
    return choices.dropFirst(index + 1).first
  }
  var glyphs = Set<Feature>()
  var emptyOrFull = false
  var emptyGrids: Int?
  var emptyColumns: Int?
  var emptyRows: Int?
  struct CaveClue {
    let name: String
    let offset: Int?
    let count: Int?

    init?(_ text: String) {
      if let m = text.wholeMatch(of: #/someone was in the (.+ cave) exactly (\w+) rows? (north|south) of (?:him|her)/#),
        let n = CaseRules.number(String(m.2)), n > 0 && n < 1000 {
        name = String(m.1)
        offset = m.3 == "north" ? -n : n
        count = nil
      } else if let m = text.wholeMatch(of: #/(?:he|she) was alone in the (.+ cave)/#) {
        name = String(m.1)
        offset = nil
        count = 1
      } else if let m = text.wholeMatch(of: #/(?:he|she) was in the (.+ cave) alone with someone/#) {
        name = String(m.1)
        offset = nil
        count = 2
      } else { return nil }
    }

    func matches(_ i: Int, _ region: Set<Int>, _ map: MapBoard) -> Bool {
      let people = region.filter { map.cells[$0].placed != nil }
      if let offset { return people.contains { $0 / map.cols - i / map.cols == offset } }
      return region.contains(i) && people.count == count
    }
  }

  // A crossing may divide a named area visually. Only join pieces when
  // the instructions explicitly name them and the labels agree.
  struct AreaLinks {
    var cells = [Int: Set<Int>]()
    var repeated = Set<Int>()
    var declaration: String?

    init(_ game: Puzzle) {
      guard game.boards.count == 1, let board = game.boards.first,
        let labels = board.labels, board.uncertain != true else { return }
      let lines = game.rules.split(whereSeparator: { ".!?\n".contains($0) })
        .map { CaseRules.normalized(String($0)) }
        .map { $0 == "water is one area" ? "water is a single area" : $0 }
        .filter { $0.contains("single area") || $0.contains("single room") }
      guard lines.count == 1, let line = lines.first,
        let m = line.wholeMatch(of: #/(?:note )?(.+?) (?:are each|is) a single (?:room|area)(?: despite (?:the )?.+ passing over (?:them|it))?/#)
      else { return }
      var linked = [Int: Set<Int>](), duplicates = Set<Int>()
      for name in m.1.components(separatedBy: " and ") {
        let starts = labels.filter { !$0.unknown && CluePlaces.name($0.text) == CluePlaces.name(name) }
          .map(board.labelCell)
        guard starts.count > 1 else { return }
        var union = Set<Int>()
        for start in starts {
          let part = board.room(containing: start)
          guard !union.contains(start), linked[start] == nil,
            labels.filter({ part.contains(board.labelCell($0)) }).count == 1 else { return }
          union.formUnion(part)
        }
        for i in union { linked[i] = union }
        duplicates.formUnion(starts.dropFirst())
      }
      cells = linked
      repeated = duplicates
      declaration = line
    }

    func room(_ map: MapBoard, _ i: Int) -> Set<Int> { cells[i] ?? map.room(containing: i) }
  }
  let areaLinks: AreaLinks
  var emptyRooms: Int?
  var noblesLeftOfEmptyColumn = false
  var capacities = [Int: Int]()
  var cats = false
  var classes = false
  var outlawCount: Int?
  var outlawReminder = false
  var outlawClues = [String]()
  var hasOutlaws: Bool { outlawCount != nil || outlawReminder || !outlawClues.isEmpty }
  var outlawLabel: String? {
    guard hasOutlaws else { return nil }
    guard let count = outlawCount else { return "Check outlaw count" }
    return count == 1 ? "1 outlaw" : "\(count) outlaws"
  }
  var ships = false
  var driverCars = false
  var exclusiveTracks = false
  var exclusiveChair: String?
  var catNeighbors = [String: Bool]()
  var emptyArea: String?
  enum CulpritRule: Hashable {
    case topRow, onObject(Feature)

    func matches(_ map: MapBoard, _ index: Int) -> Bool {
      switch self {
      case .topRow: return index < map.cols
      case .onObject(let item):
        return map.cells[index].feature == item || (item == .carpet && map.cells[index].hasCarpet)
      }
    }
  }
  private var culpritRules = Set<CulpritRule>()
  var culprit: CulpritRule? { culpritRules.count == 1 ? culpritRules.first : nil }
  var culpritClues = [String]()
  var other = [String]()
  var unverified = [String]()
  var unknownRoles = [String]()
  var roleClues = [String]()
  var mysteryRoles = [String]()

  static func number(_ word: String) -> Int? {
    Int(word)
      ?? [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
        "nineteen", "twenty",
      ].firstIndex(of: word)
  }
  static func lineAlternatives(_ value: String) -> (String, String)? {
    if let m = value.wholeMatch(of: CluePattern.ordinalLines) {
      return ("in the \(m.1) \(m.3)", "in the \(m.2) \(m.3)")
    }
    if let m = value.wholeMatch(of: CluePattern.numberedLines) {
      return ("in the \(m.2) \(m.1)", "in the \(m.3) \(m.1)")
    }
    return nil
  }

  static func sharedGridNames(_ condition: String, in game: Puzzle) -> [String]? {
    guard game.boards.count > 1,
      let m = condition.wholeMatch(of: #/(?:in|on) the same (grid|train car|car|house|city|floor) as (.+)/#) else { return nil }
    if m.1 == "car", !normalized(game.rules).contains("each car is its own grid") { return nil }
    if ["house", "city", "floor"].contains(m.1),
      !game.boards.allSatisfy({ normalized($0.name).split(separator: " ").contains(m.1) }) { return nil }
    return String(m.2).components(separatedBy: " and ")
  }

  static func personalSentence(_ part: Substring) -> String {
    let line = normalized(String(part))
    guard part.contains(","), line.contains(" or "), !line.contains(" and "),
      line.contains("not beside ") || line.contains("not next to ") else { return line }
    return normalized(String(part).replacingOccurrences(of: #",\s*(?:or\s+)?"#, with: " or ",
      options: [.regularExpression, .caseInsensitive]))
  }

  // The next pronoun can describe a witness rather than the card owner.
  // Leave that sentence to SolutionReport, which can locate the witness.
  static func ownerSentences(_ clue: String) -> [String] {
    let parts = expanded(clue).replacingOccurrences(of: "St. ", with: "St ").split(separator: ".")
    var witness: String?
    return parts.compactMap { part in
      let line = personalSentence(part)
      defer { witness = witnessSubject(line) }
      if let witness, line.hasPrefix(witness + " ") { return nil }
      return line
    }
  }

  static func witnessSubject(_ text: String) -> String? {
    text.hasPrefix("there was a woman ") ? "she" : text.hasPrefix("there was a man ") ? "he" : nil
  }

  // Expand shared subjects before punctuation is stripped. Leave object lists intact.
  static func selectedRooms<T>(_ name: String, in regions: [String: T]) -> [T] {
    if let exact = regions[name] { return [exact] }
    let key = name.hasSuffix("s") ? String(name.dropLast()) : name
    return regions.compactMap { label, indices in
      if label == key || label.hasSuffix(" " + key) { return indices }
      let parts = label.split(separator: " ")
      guard let part = parts.last, parts.dropLast().joined(separator: " ") == key,
        Int(part) != nil || part.count == 1 else { return nil }
      return indices
    }
  }

  static func expanded(_ clue: String) -> String {
    var resolved = clue.contains(" of him") || clue.contains(" of her") ? clue.replacingOccurrences(
      of: #"\b(he|she) was (alone )?with ([\p{L}’'-]+)\.\s+\1 was ((?:north|south)(?:east|west)?|east|west) of (?:him|her)\b"#,
      with: "$1 was $2with $3. $1 was $4 of $3", options: [.regularExpression, .caseInsensitive]) : clue
    if resolved.localizedCaseInsensitiveContains("inside a") {
      resolved = resolved.replacingOccurrences(of: #"inside a (car|truck|bus), in the (front|back)\b"#,
        with: "in the $2 of a $1", options: [.regularExpression, .caseInsensitive])
    }
    if resolved.localizedCaseInsensitiveContains("but someone else") {
      resolved = resolved.replacingOccurrences(
        of: #"\b(he|she) was not (beside [^,.!?]+?),? but someone else in (?:his|her) (?:area|room) was(?=[.!?]|$)"#,
        with: "$1 was not $2. $1 was with someone who was $2", options: [.regularExpression, .caseInsensitive])
    }
    if resolved.localizedCaseInsensitiveContains(" and ") && resolved.localizedCaseInsensitiveContains("alone") {
      resolved = resolved.replacingOccurrences(
        of: #"\b(he|she) was ((?:beside|on|in) [^,.!?]+?),? and (?:\1 was )?alone(?=[.!?]|$)"#,
        with: "$1 was $2. $1 was alone", options: [.regularExpression, .caseInsensitive])
    }
    if resolved.localizedCaseInsensitiveContains(" was alone and ") {
      resolved = resolved.replacingOccurrences(
        of: #"\b(he|she) was alone and (?:was )?((?:in front of|beside|sitting in|on|in) [^,.!?]+)(?=[.!?]|$)"#,
        with: "$1 was alone. $1 was $2", options: [.regularExpression, .caseInsensitive])
    }
    if resolved.localizedCaseInsensitiveContains(" in one of the ") {
      resolved = resolved.replacingOccurrences(
        of: #"\b(he|she) was alone with ((?:exactly )?\w+ (?:men|women|people)) in one of the ([\p{L} ’'-]+)(?=[.!?]|$)"#,
        with: "$1 was in one of the $3. $1 was alone with $2", options: [.regularExpression, .caseInsensitive])
    }
    // Keep “alone” attached to the companion, not the location.
    if resolved.localizedCaseInsensitiveContains(" alone with someone") {
      resolved = resolved.replacingOccurrences(
        of: #"\b(he|she) was ((?:in|on) (?:a|an|the) [^,.!?]+?) alone with someone(?=[.!?]|$)"#,
        with: "$1 was $2. $1 was alone with someone", options: [.regularExpression, .caseInsensitive])
    }
    if resolved.localizedCaseInsensitiveContains(" alone with a ") {
      resolved = resolved.replacingOccurrences(
        of: #"\b(he|she) was in the ([\p{L} ’'-]+) alone with a (man|woman)(?=[.!?]|$)"#,
        with: "$1 was in the $2. $1 was alone with a $3", options: [.regularExpression, .caseInsensitive])
    }
    if resolved.localizedCaseInsensitiveContains("they were in the same") {
      resolved = resolved.replacingOccurrences(
        of: #"\b(he|she) was ((?:north|south|east|west) of) ([\p{L}’'-]+)\.\s+they were in the same (room|area)(?=[.!?]|$)"#,
        with: "$1 was $2 $3. $1 was in the same $4 as $3", options: [.regularExpression, .caseInsensitive])
    }
    // Keep a follow-up role attached to the companion it describes.
    if resolved.localizedCaseInsensitiveContains(" and a ") {
      resolved = resolved.replacingOccurrences(
        of: #"\bwith a (man|woman) and a (?!\1\b)(man|woman)\.\s+the \2 was "#,
        with: "with a $1 and a $2 who was ", options: [.regularExpression, .caseInsensitive])
        .replacingOccurrences(
          of: #"\bwith a (man|woman) and a (?!\1\b)(man|woman)\.\s+the \1 was "#,
          with: "with a $2 and a $1 who was ", options: [.regularExpression, .caseInsensitive])
    }
    if resolved.localizedCaseInsensitiveContains(" and was ") {
      resolved = resolved.replacingOccurrences(
        of: #"\b(he|she) was ((?:on|in|beside) [^,.!?]+?) and was ((?:directly )?beside an empty (?:room|area))\b"#,
        with: "$1 was $2. $1 was $3", options: [.regularExpression, .caseInsensitive])
    }
    if resolved.localizedCaseInsensitiveContains(" with ") {
      resolved = resolved.replacingOccurrences(
        of: #"\b(he|she) was (alone )?((?:in|on) (?:a|an|the) [^,.!?]+?) with (someone|a man|a woman)(?=[.!?]|$)"#,
        with: "$1 was $3. $1 was $2with $4", options: [.regularExpression, .caseInsensitive])
    }
    guard resolved.contains(",") else { return resolved }
    return resolved.replacingOccurrences(
      of: #"\b(he|she) was ((?:in|on) [^,.!?]+),\s+(?:and )?((?:(?:exactly )?\w+ (?:rows?|columns?) )?(?:north|south|east|west|northwest|northeast|southwest|southeast) of \w+)(?=[.!?]|$)"#,
      with: "$1 was $2. $1 was $3", options: [.regularExpression, .caseInsensitive])
      .replacingOccurrences(
      of: #"\b(he|she) was ((?:north|south|east|west|northwest|northeast|southwest|southeast) of [^,.!?]+),\s*(?:and )?((?:north|south|east|west|northwest|northeast|southwest|southeast) of )"#,
      with: "$1 was $2. $1 was $3", options: [.regularExpression, .caseInsensitive])
      .replacingOccurrences(of: #",\s*nor was (he|she) "#, with: ". $1 was not ",
        options: [.regularExpression, .caseInsensitive])
  }

  static func normalized(_ text: String) -> String {
    // Most printed clues are ASCII. Fold case and collapse separators in
    // one pass, preserving Swift's full character rules for other scripts.
    var bytes = [UInt8]()
    bytes.reserveCapacity(text.utf8.count)
    var space = false
    for byte in text.utf8 {
      switch byte {
      case 65...90, 97...122, 48...57:
        if space { bytes.append(32); space = false }
        bytes.append((65...90).contains(byte) ? byte + 32 : byte)
      case 128...255:
        return text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
      default: space = !bytes.isEmpty
      }
    }
    return String(decoding: bytes, as: UTF8.self)
  }
  enum EmptyUnit { case row, column, room }
  static func emptyCount(_ line: String) -> (unit: EmptyUnit, count: Int)? {
    guard line.contains("empty") else { return nil }
    let amount: String, unit: String
    if let m = line.wholeMatch(of: #/(?:(?:there (?:is|are|was|were|will be)|it has|this grid has) )?(?:exactly )?(\w+) empty (rows?|columns?|rooms?|areas?)/#) {
      amount = String(m.1); unit = String(m.2)
    } else if let m = line.wholeMatch(of: #/(?:which means )?(?:exactly )?(\w+) (rows?|columns?|rooms?|areas?) (?:(?:will be|is|are|was|were) )?empty/#) {
      amount = String(m.1); unit = String(m.2)
    } else { return nil }
    guard let count = amount == "no" ? 0 : number(amount) else { return nil }
    return (unit.hasPrefix("row") ? .row : unit.hasPrefix("column") ? .column : .room, count)
  }
  static func badgeCount(_ line: String) -> Int? {
    let words = line.split(separator: " ")
    guard words.count == 4, words[0] == "there", ["is", "are"].contains(words[1]),
      ["outlaw", "outlaws"].contains(words[3]),
      let n = number(String(words[2])), (1...keys.count).contains(n)
    else { return nil }
    return n
  }
  static func outlawCaption(_ n: Int) -> String {
    n == 1 ? "There is 1 outlaw." : "There are \(n) outlaws."
  }

  // Use the original OCR order: the number inside a sheriff's star can be
  // a separate line that the prose grouping step discarded.
  static let roleCaption =
    "Nobles must be in noble areas. Villagers cannot be in noble areas. Knights may be in any area."
  static let shipCaption = "Each ship is a separate area. Water is one area. Both count as at sea."
  static let glyphCaption = "Anubis requires an occupant to be alone. Ra requires company."

  static func cleanCaptions(_ text: String, pages: [String], people: [Person]) -> String {
    let names = Set(people.map { normalized($0.name) })
    var intros = Set<String>()
    var counts = Set<Int>()
    for page in pages {
      let lines = page.split(separator: "\n").map { String($0) }
      if let title = lines.firstIndex(where: {
        $0.range(of: #"^\d{1,3}\.\s+"#, options: .regularExpression) != nil
      }),
        let first = lines.indices.first(where: {
          $0 > title && names.contains(normalized(lines[$0]))
        }),
        first > title + 1, first - title <= 6
      {
        let intro = lines[(title + 1)..<first]
        intros.insert(normalized(intro.joined(separator: " ")))
        let prose = intro.prefix(while: { $0.count > 3 })
        if !prose.isEmpty { intros.insert(normalized(prose.joined(separator: " "))) }
      }
      let words = normalized(page).split(separator: " ")
      for i in words.indices where words[i] == "there" && i + 3 < words.count {
        if let n = badgeCount(words[i...i + 3].joined(separator: " ")) { counts.insert(n) }
      }
    }
    // Chapter introductions put worked examples and solutions beside the real clues.
    // Keep the actual puzzle captions separate from the introductory examples.
    if pages.count == 1, let page = pages.first, normalized(page).contains("new special rule") {
      if text.contains(roleCaption) { return roleCaption }
      if text.contains(glyphCaption) { return glyphCaption }
      if text.contains("Each puzzle grid includes task squares") {
        let captions = text.split(separator: "\n").filter { raw in
          let line = normalized(String(raw))
          return Feature.tasks.contains { task in
            line.hasSuffix(" " + task.noun) || line.hasSuffix(" " + task.noun + "s")
          } && (line.contains(" person is ") || line.contains(" people are "))
        }
        // Example counts from the introduction are printed before the roster.
        let lines = page.split(separator: "\n")
        if let first = lines.firstIndex(where: { names.contains(normalized(String($0))) }) {
          let body = normalized(lines[first...].joined(separator: " "))
          return captions.filter { body.contains(normalized(String($0))) }.joined(separator: "\n")
        }
      }
    }
    // A separately scanned badge can be absent from the saved page OCR.
    let badges = text.split(separator: "\n").compactMap { badgeCount(normalized(String($0))) }
    if !badges.isEmpty { counts = Set(badges) }
    if counts.isEmpty
      && text.split(separator: "\n").contains(where: {
        normalized(String($0)).hasPrefix("both outlaws ")
      })
    {
      counts.insert(2)
    }
    var result = [String]()
    var seen = Set<String>()
    if counts.count == 1, let n = counts.first { result.append(outlawCaption(n)) }
    for raw in text.split(separator: "\n") {
      let line = normalized(String(raw))
      if raw.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("reminder:") { continue }
      guard !intros.contains(line), !line.isEmpty else { continue }
      if text.contains(glyphCaption)
        && (line.hasPrefix("glyph of ") || line.hasPrefix("glygih of "))
      {
        continue
      }
      if text.contains(roleCaption), line.contains("noble area"), line.contains("any area"),
        line != normalized(roleCaption),
        people.allSatisfy({ ["Knight", "Noble", "Villager"].contains($0.role) })
      {
        continue
      }
      if line.hasPrefix("cannot be occupied ") || line.hasPrefix("can be occupied ") { continue }
      if people.contains(where: { p in
        let card = normalized(p.clue)
        if card.count > 8 && (line == card || line == normalized(p.name) + " " + card) {
          return true
        }
        // A damaged nameplate can leave a second copy of the card in
        // the rule block. Ignore only a complete matching clue suffix.
        let folded = line.folding(options: .diacriticInsensitive, locale: .current)
        return card.count > 20 && folded.hasSuffix(" " + card) && folded.count - card.count <= 12
      }) {
        continue
      }
      // Previous imports appended this pair to every page mentioning outlaws.
      if line == "the victim cannot be an outlaw the murderer may or may not be one" { continue }
      if ["there is outlaw", "there are outlaws", "here are outlaws", "outlaw", "outlaws"].contains(
        line)
      {
        continue
      }
      if counts.count == 1 && (badgeCount(line) != nil || ["there is", "there are"].contains(line))
      {
        continue
      }
      if line
        == "nobles must be in noble areas villagers must be in common areas knights may be in either"
      {
        if seen.insert(normalized(roleCaption)).inserted { result.append(roleCaption) }
        continue
      }
      if seen.insert(line).inserted { result.append(String(raw)) }
    }
    return result.joined(separator: "\n")
  }
  static func object(_ name: String) -> Feature? {
    let name = normalized(name)
    var words = name.split(separator: " ")
    if let first = words.first, ["a", "an", "the", "any", "all", "some"].contains(first) {
      words.removeFirst()
    }
    return Feature.vocabulary[words.joined(separator: " ")]
  }
  mutating func interpret(_ sentence: String) -> Bool {
    // A map can reuse familiar corner symbols with a different printed legend.
    let pair = sentence.components(separatedBy: " = ")
    if pair.count == 2, let task = Self.object(pair[0]), Feature.tasks.contains(task),
      !pair[1].isEmpty, pair[1].count <= 40 {
      taskNames[task] = pair[1]
      return true
    }
    let line = Self.normalized(sentence)
    guard !line.isEmpty else { return true }
    if line.contains("repeated by the parrot") {
      if !other.contains(sentence) { other.insert(sentence, at: 0) }
      return true
    }
    // A caption may introduce the grid fact after a colon.
    let caption = sentence.lastIndex(of: ":").map { Self.normalized(String(sentence[sentence.index(after: $0)...])) }
    if let fact = Self.emptyCount(line) ?? caption.flatMap({ $0.hasPrefix("it has ") ? Self.emptyCount($0) : nil }) {
      switch fact.unit {
      case .column: emptyColumns = fact.count
      case .row: emptyRows = fact.count
      case .room:
        emptyRooms = fact.count
        // Let SolutionReport verify that the labels describe a complete partition.
        return false
      }
      return true
    }
    if line.wholeMatch(of: CluePattern.nobleByEmptyColumn) != nil {
      noblesLeftOfEmptyColumn = true
      classes = true
      return true
    }
    for (suffix, allowed) in [
      (" cannot be occupied", false), (" can t be occupied", false),
      (" may not be occupied", false), (" can be occupied", true), (" may be occupied", true),
    ] where line.hasSuffix(suffix) {
      let list = Self.normalized(sentence.replacingOccurrences(
        of: #",\s*(?:and\s+)?"#, with: " and ", options: [.regularExpression, .caseInsensitive]))
      let names = list.dropLast(suffix.count).components(separatedBy: " and ")
      let objects = names.compactMap(Self.object)
      guard !objects.isEmpty, objects.count == names.count,
        objects.allSatisfy({ !$0.cornerMarker && $0 != .cat })
      else { return false }
      for item in objects {
        if let prior = playable[item], prior != allowed { ambiguous.insert(item) }
        if !ambiguous.contains(item) { playable[item] = allowed } else { playable[item] = nil }
      }
      return true
    }
    if line.contains("empty or full") && line.contains("grid") {
      emptyOrFull = true
      return true
    }
    if line.hasPrefix("the number of") && line.contains("fit in each grid") && !capacities.isEmpty {
      return true
    }
    if line.hasSuffix(" grids are empty") || line.hasSuffix(" grid is empty"),
      let n = Self.number(String(line.split(separator: " ")[0]))
    {
      emptyGrids = n
      return true
    }
    if line.contains("anubis") && line.contains("alone") && !line.contains("not") {
      glyphs.insert(.anubis)
      return true
    }
    if line.hasPrefix("ra requires company")
      || (line.contains("glyph of ra") && line.contains("cannot be alone"))
    {
      glyphs.insert(.ra)
      return true
    }
    if line == "glyph of ra" || line == "glyph of anubis" {
      glyphs.insert(line.hasSuffix("ra") ? .ra : .anubis)
      return true
    }
    if [
      "nobles must be in noble areas", "villagers must be in common areas",
      "knights may be in either", "villagers cannot be in noble areas",
      "knights may be in any area",
    ].contains(line) {
      classes = true
      return true
    }
    if let n = Self.badgeCount(line) {
      outlawCount = n
      return true
    }
    // A count scoped to a room or a row need not be the puzzle total.
    if let match = line.wholeMatch(of: CluePattern.outlawCount),
      let n = Self.number(String(match.1)), (1...keys.count).contains(n)
    {
      if outlawCount == nil { outlawCount = n }
      return true
    }
    if [
      "the murderer may or may not be an outlaw", "the murderer may be an outlaw or not",
      "the murderer may or may not be one", "the victim cannot be an outlaw",
      "the victim is never an outlaw", "an outlaw the murderer may be an outlaw or not",
    ].contains(line) {
      outlawReminder = true
      return true
    }
    if [
      "the outlaw ", "the outlaws ", "all outlaws ", "every outlaw ", "both outlaws ",
      "each outlaw ",
    ]
    .contains(where: { line.hasPrefix($0) }) {
      if line.hasPrefix("both outlaws "), outlawCount == nil { outlawCount = 2 }
      if !outlawClues.contains(sentence) { outlawClues.append(sentence) }
      return true
    }
    if let clue = line.wholeMatch(of: CluePattern.culpritClue) {
      if ["in the top row", "in the first row"].contains(clue.1) {
        culpritRules.insert(.topRow)
      } else if let mark = clue.1.wholeMatch(of: CluePattern.standingOn),
        let item = Self.object(String(mark.1)) {
        culpritRules.insert(.onObject(item))
      } else { return false }
      culpritClues.append(sentence)
      return true
    }
    // A caption for a printed adjacency diagram, not a condition on the people.
    if line.hasPrefix("these squares are beside ") { return true }
    if line.hasPrefix("identify the islands ") {
      other.append(sentence)
      return true
    }
    if ships && ["water is one area", "both count as at sea"].contains(line) { return true }
    if line == "each ship is a separate area" {
      ships = true
      return true
    }
    if line == "every driver was inside a car" || line == "all drivers were in cars" {
      driverCars = true
      return true
    }
    if line == "drivers were the only people on tracks" {
      exclusiveTracks = true
      return true
    }
    if line.hasSuffix(" is the only empty area") {
      emptyArea = String(line.dropLast(" is the only empty area".count))
        .replacingOccurrences(of: "^the ", with: "", options: .regularExpression)
      return true
    }
    if line == "only one person was seated" {
      totals[.chair] = 1
      return true
    }
    var words = line.split(separator: " ").map(String.init)
    while let first = words.first,
      ["there", "was", "were", "is", "are", "exactly", "only"].contains(first)
    { words.removeFirst() }
    if let first = words.first, let n = Self.number(first), words.count > 2,
      ["person", "people"].contains(words[1])
    {
      words.removeFirst(2)
      while let first = words.first,
        ["was", "were", "is", "are", "sitting", "seated", "in", "on", "inside"].contains(first)
      { words.removeFirst() }
      if let item = Self.object(words.joined(separator: " ")) {
        if Feature.tasks.contains(item) { tasks.insert(item) }
        if let previous = totals[item], previous != n {
          ambiguous.insert(item)
          totals[item] = nil
        } else if !ambiguous.contains(item) {
          totals[item] = n
        }
        return true
      }
    }
    if let task = Self.object(line), Feature.tasks.contains(task) {
      tasks.insert(task)
      return true
    }
    return false
  }
  init(_ game: Puzzle) {
    areaLinks = AreaLinks(game)
    plateRules = PlateRules(game)
    for (index, board) in game.boards.enumerated() {
      capacities[index] = board.capacity
      if board.cats?.isEmpty == false { cats = true }
      for cell in board.cells {
        guard let f = cell.corner else { continue }
        if Feature.tasks.contains(f) {
          tasks.insert(f)
          if let key = cell.placed, !symbols.contains(key) {
            placedTasks[key] = TaskNote(rawValue: f.rawValue)
          }
        }
        if [.ra, .anubis].contains(f) { glyphs.insert(f) }
      }
    }
    for person in game.people {
      if ["noble", "knight", "villager"].contains(person.role.lowercased()) { classes = true }
      let clue = Self.normalized(person.clue)
      for sentence in person.clue.split(whereSeparator: { ".!?\n".contains($0) }) {
        let line = Self.normalized(String(sentence))
        if let cat = line.wholeMatch(of: #/(?:he|she) was (not )?beside (?:a|the) cat/#) {
          catNeighbors[person.key] = cat.1 == nil
        }
        if line.hasPrefix("either ") || line.hasSuffix(" of him") || line.hasSuffix(" of her") {
          readRelation(line, speaker: person, game: game)
        }
        if game.boards.count == 1, let board = game.boards.first,
          let m = line.wholeMatch(of: #/the other (.+) was in an empty row/#),
          let item = Self.object(String(m.1)), !item.edge, !Feature.tasks.contains(item),
          person.clue.split(separator: ".").contains(where: { sentence in
            guard let first = Self.normalized(String(sentence)).wholeMatch(of: #/there was (.+) in (?:his|her) row/#)
            else { return false }
            return Self.object(String(first.1)) == item
          }) {
          let cells = board.cells.indices.filter { board.cells[$0].matchesObject(item) }
          let rows = Set(cells.map { $0 / board.cols })
          if cells.count == 2 && rows.count == 2 { otherRows[person.key, default: [:]][line] = rows }
        }
        if let extreme = RoomExtreme(line) { extremes[line] = extreme }
      }
      if clue.wholeMatch(of: #/(?:no one|nobody) had a task in (?:his|her|their) (?:area|room)/#) != nil,
        game.boards.count == 1, let board = game.boards.first, !tasks.isEmpty {
        let cells = Set(board.cells.indices.filter { board.cells[$0].corner.map(Feature.tasks.contains) == true })
        roomExclusions[person.key, default: [:]][clue] = Others(condition: "on a task square", cells: cells)
      }
      if clue.contains("everyone else") || clue.contains("everybody else") ||
        clue.contains("no one in ") || clue.contains("nobody in ") || clue.contains("no person in ") {
        readOthers(game, speaker: person)
      }
      let taskWords = clue.replacing(CluePattern.taskPrefix, with: "")
      if let task = Self.object(person.role) ?? Self.object(taskWords) ?? person.clue.split(separator: ".").first.flatMap({ Self.object(String($0)) }), Feature.tasks.contains(task) {
        assignments[person.key] = task
        tasks.insert(task)
      }
      if ["he was the only person in a chair", "she was the only person in a chair"].contains(clue)
      {
        exclusiveChair = person.key
      }
    }
    unknownRoles = game.people.filter { $0.mysteryHeading != nil }.map(\.name)
    for line in game.rules.split(separator: "\n") {
      if line.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("reminder:") { continue }
      for part in line.split(whereSeparator: { ".!?".contains($0) }) {
        let sentence = part.trimmingCharacters(in: .whitespacesAndNewlines)
        if areaLinks.declaration == Self.normalized(sentence) { continue }
        if plateRules?.coveredRules.contains(Self.normalized(sentence)) == true { continue }
        if sentence.wholeMatch(of: CluePattern.chiefSignature) != nil { continue }
        if !unknownRoles.isEmpty, sentence.hasPrefix("The "),
          let range = sentence.range(of: " was "),
          sentence.dropFirst(4).prefix(while: { $0 != "." }).count > 1,
          sentence[..<range.lowerBound].split(separator: " ").dropFirst().allSatisfy({
            $0.first?.isUppercase == true
          })
        {
          let role = String(sentence[..<range.lowerBound].dropFirst(4))
          if !role.isEmpty && !mysteryRoles.contains(role) { mysteryRoles.append(role) }
          if !roleClues.contains(sentence) { roleClues.append(sentence) }
          continue
        }
        if let match = Self.normalized(sentence).wholeMatch(of: #/(.+) can only be occupied by (.+)/#),
          let item = Self.object(String(match.1)), !item.edge, !item.solid,
          game.boards.contains(where: { $0.cells.contains { $0.feature == item } }) {
          let owners = game.people.filter { Self.normalized($0.name) == match.2 }
          if owners.count == 1, let owner = owners.first, Self.object(owner.role) == item {
            restrictedOccupants[item] = owner.key
            continue
          }
        }
        guard !interpret(sentence) else { continue }
        let normalized = Self.normalized(sentence)
        if normalized == "remember" { continue }
        unverified.append(sentence)
        if game.boards.count == 1, let map = game.boards.first,
          let m = normalized.wholeMatch(of: CluePattern.nobodyBeside),
          let allowed = objectCells("not " + m.1, game: game, map: map) {
          universal[normalized] = allowed
        }
        if let m = normalized.wholeMatch(of: Self.areaGender), game.boards.count == 1,
          let map = game.boards.first, map.uncertain != true, !ships {
          let labels = (map.labels ?? []).filter { Self.normalized($0.text) == m.3 }
          if labels.count == 1, let label = labels.first, !label.unknown {
            let excluded = (m.2.hasPrefix("w") == (m.1 == "only")) ? "he" : "she"
            let restricted = areaLinks.room(map, map.labelCell(label))
            groupExclusions[excluded, default: [:]][normalized] = Set(map.cells.indices).subtracting(restricted)
          }
        }
        if game.boards.count == 1, let map = game.boards.first,
          let m = normalized.wholeMatch(of: #/no (women|men|woman|man) (?:were|was) (?:beside|next to) (.+)/#),
          let kind = Self.object(String(m.2)), kind.solid, map.cells.contains(where: { $0.feature == kind }) {
          let gender = m.1.hasPrefix("w") ? "she" : "he"
          groupExclusions[gender, default: [:]][normalized] = Set(map.cells.indices.filter { i in
            !(0..<4).contains { side in
              guard let j = map.neighbor(i, side) else { return false }
              return map.cells[j].feature == kind && !map.cells[i].dividesRoom(side)
                && !map.cells[j].dividesRoom((side + 2) % 4)
            }
          })
        }
        // Keep prose, section headings and OCR fragments in the source disclosure.
        let words = Set(normalized.split(separator: " "))
        let terms: Set<Substring> = [
          "must", "cannot", "can", "only", "exactly", "each", "empty", "alone", "outlaw", "outlaws",
          "beside", "any", "every", "neither", "either", "ahead", "may", "both", "were",
          "murderer", "employees", "docks", "always", "never", "occupied", "area", "grids",
          "people", "owners", "occupants", "inside", "outside",
        ]
        let looksLikeRule = (!words.isDisjoint(with: terms) || normalized.hasPrefix("no ")
          || normalized.contains("at least") || normalized.contains("at most")) && words.count >= 3
        if (game.rulesEdited == true || looksLikeRule) && !other.contains(sentence)
        {
          other.append(sentence)
        }
      }
    }
    waterUse = waterUse(in: game)
    if game.boards.count == 1, let map = game.boards.first {
      for line in outlawClues {
        guard let m = Self.normalized(line).wholeMatch(of: CluePattern.outlawLocation) else { continue }
        let condition = String(m.1)
        outlawLocations[condition] = objectCells(condition, game: game, map: map)
      }
    }
    // Infer a single outlaw only after checking all explicit badge counts.
    if outlawCount == nil, outlawClues.contains(where: { Self.normalized($0).hasPrefix("the outlaw was ") }) {
      outlawCount = 1
    }
    if !tasks.isEmpty {
      let placed = game.placed
      for person in game.people where placed.contains(person.key) {
        let fixed = assignments[person.key].flatMap { TaskNote(rawValue: $0.rawValue) }
        guard let expected = fixed ?? person.taskNote, expected.feature.map(tasks.contains) ?? true else { continue }
        let actual = placedTasks[person.key]
        let matches = switch expected {
        case .anyRole: actual != nil
        case .noRole: actual == nil
        default: actual == expected
        }
        if !matches { taskMismatches[person.key] = expected }
      }
    }
  }

  func blocks(_ f: Feature) -> Bool {
    if let allowed = playable[f] { return !allowed }
    return f.solid
  }
  var missingTaskCounts: [Feature] {
    Feature.tasks.filter { tasks.contains($0) && totals[$0] == nil }
  }
  var hasDetails: Bool {
    hasOutlaws || !tasks.isEmpty || !roleClues.isEmpty || !clues.isEmpty || !summary.isEmpty
  }

  var clues: [String] {
    var lines = culpritClues + outlawClues + other
    if noblesLeftOfEmptyColumn { lines.insert("Each noble was directly to the left of an empty column", at: 0) }
    if let n = emptyColumns { lines.insert(n == 1 ? "There is one empty column" : "There are \(n) empty columns", at: 0) }
    if let n = emptyRows { lines.insert(n == 1 ? "There is one empty row" : "There are \(n) empty rows", at: 0) }
    if let emptyArea { lines.insert("The \(emptyArea.capitalized) is the only empty area", at: 0) }
    return lines
  }
  var summary: [String] {
    var lines = [String]()
    for f in Feature.allCases {
      if let n = totals[f], !Feature.tasks.contains(f) {
        let count = n == 1 ? "1 person" : "\(n) people"
        lines.append("\(f.noun.capitalized) · Exactly \(count)")
      }
      if ambiguous.contains(f) {
        lines.append("Check the original page for conflicting rules about \(f.noun).")
      }
    }
    if emptyOrFull { lines.append("Each grid must be empty or filled to its marked capacity.") }
    if let n = emptyGrids { lines.append("Empty grids · \(n)") }
    if driverCars { lines.append("Every driver must be in a car.") }
    if exclusiveTracks { lines.append("Only drivers can be on tracks.") }
    return lines
  }
}

// Only confirmed trait values travel with the map. Images stay on the page.
struct PortraitReview {
  enum Trait: String, CaseIterable, Identifiable {
    case glasses, beard, cap
    var id: String { rawValue }
    var question: String {
      switch self {
      case .glasses: "Who wears glasses?"
      case .beard: "Who has a beard?"
      case .cap: "Who wears a cap?"
      }
    }
  }
  enum Scope {
    case allHere, corner, direction(String), offset(Int, Int, String), allIn(String), aloneIn(String)
  }
  struct Condition {
    let trait: Trait
    let scope: Scope
  }
  private static let allHere = #/everyone (?:there|in (?:his|her|their) (?:room|area)) (wore glasses|had a beard|wore a cap)/#
  private static let allIn = #/everyone (?:on|in) (?:the )?(.+) (wore glasses|had a beard|wore a cap)/#
  private static let aloneIn = #/(?:he|she) was in (?:the )?(.+) alone with someone wearing (glasses|a cap)/#
  private static let witness = #/(?:someone|a person) (?:with|wearing) (glasses|a cap|a beard) was in (?:his|her|their) (?:room|area) (north|south|east|west) of (?:him|her|them)/#
  private static let cornerWitness = #/there was (?:someone|a person) (?:with|wearing) (glasses|a cap|a beard) in (?:the|a) corner of (?:his|her|their) (?:room|area)/#
  private static let offset = #/(?:he|she) was (\w+) rows? (north|south) and (\w+) columns? (east|west) of a bearded (man|woman)/#
  static func condition(_ text: String) -> Condition? {
    func trait(_ value: Substring) -> Trait {
      value.hasSuffix("glasses") ? .glasses : value.hasSuffix("beard") ? .beard : .cap
    }
    if let m = text.wholeMatch(of: allHere) { return Condition(trait: trait(m.1), scope: .allHere) }
    if let m = text.wholeMatch(of: allIn) { return Condition(trait: trait(m.2), scope: .allIn(String(m.1))) }
    if let m = text.wholeMatch(of: aloneIn) { return Condition(trait: trait(m.2), scope: .aloneIn(String(m.1))) }
    if let m = text.wholeMatch(of: cornerWitness) {
      return Condition(trait: trait(m.1), scope: .corner)
    }
    if let m = text.wholeMatch(of: witness) {
      return Condition(trait: trait(m.1), scope: .direction(String(m.2)))
    }
    if let m = text.wholeMatch(of: offset), let rows = CaseRules.number(String(m.1)),
      let cols = CaseRules.number(String(m.3)), (1...100).contains(rows), (1...100).contains(cols) {
      return Condition(trait: .beard, scope: .offset(m.2 == "north" ? rows : -rows,
        m.4 == "east" ? -cols : cols, m.5 == "man" ? "he" : "she"))
    }
    return nil
  }
  static func traits(_ text: String) -> [Trait] {
    let found = Set(text.split(whereSeparator: { ".!?;\n".contains($0) }).compactMap {
      condition(CaseRules.normalized(String($0)))?.trait
    })
    return Trait.allCases.filter(found.contains)
  }
  static func isMatching(_ game: Puzzle) -> Bool {
    game.sampleKey == "book3-61" || CaseRules.normalized(game.rules).contains("match each gamer tag to a portrait")
  }
  private(set) var conditions = [String: Condition]()
  private(set) var missing = Set<Trait>()
  func evaluate(_ text: String, in game: Puzzle, speaker: String? = nil) -> Bool? {
    guard let rule = conditions[text], !missing.contains(rule.trait) else { return nil }
    let holders = Set(game.people.filter { $0.portraitTraits?[rule.trait.rawValue] == true }.map(\.key))
    func named(_ name: String) -> (MapBoard, Set<Int>)? {
      let matches = game.boards.flatMap { board in
        (board.labels ?? []).filter { CaseRules.normalized($0.text) == name }
          .map { (board, board.room(containing: board.labelCell($0))) }
      }
      return matches.count == 1 ? matches.first : nil
    }
    if case .allIn(let name) = rule.scope {
      guard let (board, cells) = named(name) else { return nil }
      return cells.compactMap { board.cells[$0].placed }.allSatisfy(holders.contains)
    }
    guard let speaker, let board = game.boards.first(where: { $0.cells.contains { $0.placed == speaker } }),
      let i = board.cells.firstIndex(where: { $0.placed == speaker }) else { return nil }
    let room = board.room(containing: i)
    let occupants = room.compactMap { board.cells[$0].placed }
    switch rule.scope {
    case .allIn: return nil
    case .allHere: return occupants.allSatisfy(holders.contains)
    case .aloneIn(let name):
      guard let (namedBoard, cells) = named(name) else { return nil }
      return cells.contains { namedBoard.cells[$0].placed == speaker } && occupants.count == 2 &&
        occupants.contains { $0 != speaker && holders.contains($0) }
    case .corner, .direction:
      return room.contains { j in
        guard let key = board.cells[j].placed, holders.contains(key) else { return false }
        if case .direction(let dir) = rule.scope { return Self.direction(dir, i, j, board.cols) }
        return Self.corner(board, j, room)
      }
    case .offset(let dr, let dc, let pronoun):
      let r = i / board.cols + dr, c = i % board.cols + dc
      guard (0..<board.rows).contains(r), (0..<board.cols).contains(c),
        let key = board.cells[r * board.cols + c].placed, holders.contains(key),
        let person = game.people.first(where: { $0.key == key }) else { return false }
      return person.cluePronoun.map { $0 == pronoun }
    }
  }
  static func direction(_ dir: String, _ i: Int, _ j: Int, _ cols: Int) -> Bool {
    switch dir {
    case "south": j / cols > i / cols
    case "north": j / cols < i / cols
    case "west": j % cols < i % cols
    default: j % cols > i % cols
    }
  }
  static func corner(_ map: MapBoard, _ i: Int, _ room: Set<Int>) -> Bool {
    func edge(_ side: Int) -> Bool {
      guard let j = map.neighbor(i, side) else { return true }
      return !room.contains(j) || map.cells[i].dividesRoom(side)
    }
    return (edge(0) || edge(2)) && (edge(1) || edge(3))
  }
  private static let facial = #/\b(?:beards?|bearded|beardless|goatee|moustaches?|mustaches?|moustached|mustached|bald|balding|ponytail|braids?|freckles|facial hair)\b/#
  private static let hair = #/\b(?:short|long|dark|light|black|white|red|blond|blonde|brown|grey|gray|curly|straight|colored|purple|blue|green) hair\b/#
  private static let accessory = #/\b(?:with|without|wearing|wears|wore|had|has|have|wear) (?:(?:a|an|the|no|pair of|dark|round|sun|red|blue|green|black|white|yellow|pink|purple|striped|large|small) )*(?:glasses|sunglasses|spectacles|eyeglasses|headphones|necklace|cap|hat|hoodie|shirt|jacket|scarf|earrings?|tie|hair)\b/#
  private(set) var cards = [String: [String: String]]()
  private(set) var rules = [String: String]()
  let reminder: String?

  init(_ game: Puzzle) {
    func matches(_ source: String) -> [String: String] {
      var result = [String: String]()
      for part in source.split(whereSeparator: { ".!?;\n".contains($0) }) {
        let line = part.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = CaseRules.normalized(line)
        if text.contains(Self.facial) || text.contains(Self.hair) || text.contains(Self.accessory) {
          result[text] = line
        }
      }
      return result
    }
    rules = matches(game.rules)
    var names = [String]()
    for person in game.people {
      let lines = matches(person.clue)
      if !lines.isEmpty {
        cards[person.key] = lines
        names.append(person.name)
      }
    }
    let lines = Set(cards.values.flatMap(\.keys)).union(rules.keys)
    if !lines.isEmpty && !Self.isMatching(game) {
      for text in lines {
        guard let condition = Self.condition(text) else { continue }
        conditions[text] = condition
        if game.people.contains(where: { $0.portraitTraits?[condition.trait.rawValue] == nil }) {
          missing.insert(condition.trait)
        }
      }
    }
    if !missing.isEmpty {
      let traits = missing.map { $0.rawValue }.sorted().formatted(.list(type: .and))
      let owner = names.count == 1 ? " for \(names[0])’s clue" : ""
      reminder = "Open Review Clues and fill in the portrait details\(owner) (\(traits))."
    } else if lines.count == conditions.count { reminder = nil }
    else if names.count == 1 && rules.isEmpty {
      reminder = "Check the portraits for \(names[0])’s clue. I can’t verify appearance from the grid."
    } else {
      reminder = "Check appearance clues against the portraits. I can’t verify them from the grid."
    }
  }
}

extension Puzzle {
  var interpretation: CaseRules { CaseRules(self) }
}

extension MapBoard {
  func roomName(at i: Int) -> String? {
    let region = room(containing: i)
    return labels?.first { label in
      let x = min(cols - 1, max(0, Int(label.x * Double(cols))))
      let y = min(rows - 1, max(0, Int(label.y * Double(rows))))
      return region.contains(y * cols + x)
    }?.text.lowercased()
  }
  func room(containing start: Int) -> Set<Int> {
    var seen: Set<Int> = [start]
    var queue = [start]
    while let i = queue.popLast() {
      for side in 0..<4 {
        guard let next = neighbor(i, side), cells[next].feature != .outside,
          !cells[i].dividesRoom(side), !cells[next].dividesRoom((side + 2) % 4),
          seen.insert(next).inserted
        else { continue }
        queue.append(next)
      }
    }
    return seen
  }
  // Treat an unoccupied carpet as one connected patch, even under furniture.
  func carpetGroups(in region: Set<Int>) -> [Set<Int>] {
    var left = region.filter { cells[$0].hasCarpet }
    var groups = [Set<Int>]()
    while let first = left.popFirst() {
      var group: Set<Int> = [first], work = [first]
      while let i = work.popLast() {
        for side in 0..<4 {
          guard let j = neighbor(i, side), !cells[i].dividesRoom(side),
            !cells[j].dividesRoom((side + 2) % 4), left.remove(j) != nil else { continue }
          group.insert(j)
          work.append(j)
        }
      }
      groups.append(group)
    }
    return groups
  }

  func besideCat(_ i: Int) -> Bool {
    (cats ?? []).contains { crossing in
      [crossing, crossing - 1, crossing - cols, crossing - cols - 1].contains(i)
    }
  }
}

extension CaseRules {
  // Only confirmed placements count. A partial grid and a lone Ra occupant
  // can still be completed, so postpone those checks until the roster is full.
  func conflicts(in game: Puzzle, reportPerson: (String) -> Void = { _ in }) -> [String] {
    let placed = game.placed
    guard !placed.isEmpty else { return [] }
    let complete = game.placementTarget == placed.count
    var messages = [String]()
    var counts = [Feature: Int]()
    var empty = 0
    var unusedColumns = 0
    var unusedRows = 0
    for (b, board) in game.boards.enumerated() {
      let occupied = board.cells.indices.filter { board.cells[$0].placed.map(placed.contains) == true }
      unusedRows += board.rows - Set(occupied.map { $0 / board.cols }).count
      let columns = Set(occupied.map { $0 % board.cols })
      unusedColumns += board.cols - columns.count
      if occupied.isEmpty { empty += 1 }
      if let limit = capacities[b],
        occupied.count > limit
          || (complete && emptyOrFull && !occupied.isEmpty && occupied.count != limit)
      {
        messages.append("\(board.name) has \(occupied.count) people. Its capacity is \(limit).")
        occupied.compactMap { board.cells[$0].placed }.forEach(reportPerson)
      }
      for i in occupied {
        let cell = board.cells[i]
        guard let key = cell.placed, let person = game.people.first(where: { $0.key == key }) else {
          continue
        }
        if !permits(key, on: cell.feature) {
          messages.append("\(person.name) is on the wrong type of square.")
          reportPerson(key)
        }
        let before = messages.count
        defer { if messages.count > before { reportPerson(key) } }
        let f = cell.feature
        let name = person.name
        if noblesLeftOfEmptyColumn && person.role.lowercased() == "noble" {
          let right = i % board.cols + 1
          if right == board.cols || columns.contains(right) {
            messages.append("\(name) must be directly to the left of an empty column.")
          }
        }
        if blocks(f) { messages.append("\(name) is on a blocked square.") }
        if let task = assignments[key], cell.corner != task {
          messages.append("\(name) needs a \(taskNames[task] ?? task.noun) square.")
        }
        if let exclusiveChair {
          if key == exclusiveChair && f != .chair { messages.append("\(name) needs a chair.") }
          if key != exclusiveChair && f == .chair { messages.append("\(name) cannot be in a chair.") }
        }
        let driver =
          person.role.lowercased() == "driver" || Self.normalized(person.clue).hasPrefix("driver ")
        if driverCars && driver && f != .car { messages.append("\(name) must be in a car.") }
        if exclusiveTracks || emptyArea != nil || classes {
          if let area = board.roomName(at: i) {
            if exclusiveTracks && area.hasPrefix("track") && !driver {
              messages.append("Only drivers can be on the track.")
            }
            if area == emptyArea { messages.append("\(area.capitalized) must stay empty.") }
          }
          if classes {
            let area = board.cells[i].area
            if person.role.lowercased() == "villager",
              area == .noble
                || (area == nil
                  && board.room(containing: i).contains(where: {
                    board.cells[$0].feature == .crown
                  }))
            {
              messages.append("\(name) cannot be in a noble area.")
            }
            if person.role.lowercased() == "noble", area == .common {
              messages.append("\(name) must be in a noble area.")
            }
          }
        }
        counts[f, default: 0] += 1
        if cell.hasCarpet && f != .carpet { counts[.carpet, default: 0] += 1 }
        if let marker = cell.corner, marker != f { counts[marker, default: 0] += 1 }
        if let f = cell.corner, glyphs.contains(f) {
          let room = board.room(containing: i)
          let company = occupied.contains { $0 != i && room.contains($0) }
          if f == .anubis && company { messages.append("\(name) must be alone in this area.") }
          if f == .ra && !company && complete {
            messages.append("\(name) needs company in this area.")
          }
        }
        if cats, let required = catNeighbors[key], required != board.besideCat(i) {
          messages.append(
            required ? "\(name) must be beside a cat." : "\(name) cannot be beside a cat.")
        }
      }
    }
    if let expected = emptyRows, unusedRows < expected || (complete && unusedRows != expected) {
      messages.append("Expected \(expected) empty rows. Found \(unusedRows).")
      placed.forEach(reportPerson)
    }
    if let expected = emptyColumns, unusedColumns < expected || (complete && unusedColumns != expected) {
      messages.append("Expected \(expected) empty columns. Found \(unusedColumns).")
      placed.forEach(reportPerson)
    }
    if let expected = emptyGrids, empty < expected || (complete && empty != expected) {
      messages.append("Check the number of empty grids. The case calls for \(expected).")
      placed.forEach(reportPerson)
    }
    for f in Feature.allCases {
      guard let target = totals[f] else { continue }
      let n = counts[f, default: 0]
      if n > target || (complete && n != target) {
        messages.append("\(taskNames[f] ?? f.noun.capitalized) · \(n) placed, \(target) required.")
        for board in game.boards {
          for cell in board.cells where cell.feature == f || cell.corner == f || (f == .carpet && cell.hasCarpet) {
            if let key = cell.placed { reportPerson(key) }
          }
        }
      }
    }
    var seen = Set<String>()
    return messages.filter { seen.insert($0).inserted }
  }
}

// Read layout alternatives from the player's case rules. They describe one
// room on the main board, not additional boards that require placements.
// A deck overlays existing squares. Moving it never replaces their contents.
struct Frigate {
  let cols: Int
  let width: Int
  let height: Int
  let origins: [Int]

  init?(_ game: Puzzle) {
    guard game.boards.count == 1, let board = game.boards.first,
      game.rules.localizedCaseInsensitiveContains("ghost frigate"),
      let size = game.rules.firstMatch(of: #/(?i)(\d+)\s*[×x]\s*(\d+) frigate/#),
      let w = Int(size.1), let h = Int(size.2), w > 0, h > 0, w <= board.cols, h <= board.rows,
      board.cells.count == board.rows * board.cols else { return nil }
    cols = board.cols
    width = w
    height = h
    let water = Set((board.labels ?? []).filter { CaseRules.normalized($0.text) == "water" }
      .flatMap { board.room(containing: board.labelCell($0)) })
    origins = board.cells.indices.filter { i in
      guard i % board.cols + w <= board.cols, i / board.cols + h <= board.rows else { return false }
      return (0..<(w*h)).allSatisfy { k in
        let j = i + (k / w) * board.cols + k % w
        return water.contains(j) && [.floor, .water].contains(board.cells[j].feature)
      }
    }
  }

  func deck(_ origin: Int) -> Set<Int> {
    Set((0..<(width*height)).map { origin + ($0 / width) * cols + $0 % width })
  }

  func label(_ i: Int) -> String {
    "R\(i / cols + 1)C\(i % cols + 1) – R\(i / cols + height)C\(i % cols + width)"
  }
}

extension Puzzle {
  var frigateOrigin: Int? { boards.first?.cells.firstIndex(where: \.frigateStart) }

  @discardableResult
  mutating func moveFrigate(to origin: Int?) -> Bool {
    if let origin, Frigate(self)?.origins.contains(origin) != true { return false }
    if let old = frigateOrigin { boards[0].cells[old].frigateStart = false }
    if let origin { boards[0].cells[origin].frigateStart = true }
    return true
  }
}

// A variant changes the printed facts for one search, never the player's marks.
enum PuzzleVariants {
  case room(RoomPrototypes)
  case echo(listener: Int, sources: [Int])

  init?(_ game: Puzzle) {
    if let room = RoomPrototypes(game) { self = .room(room); return }
    guard game.rules.localizedCaseInsensitiveContains("parrot"),
      game.rules.split(separator: "\n").contains(where: { CaseRules.normalized(String($0)).contains("repeated by the parrot") })
      else { return nil }
    let listeners = game.people.indices.filter {
      CaseRules.normalized(game.people[$0].clue).contains("parrot repeats another suspect")
    }
    guard listeners.count == 1, let listener = listeners.first else { return nil }
    let sources = game.people.indices.filter { $0 != listener && game.people[$0].victim != true }
    guard !sources.isEmpty, sources.allSatisfy({ !game.people[$0].clue.isEmpty }) else { return nil }
    self = .echo(listener: listener, sources: sources)
  }

  var count: Int {
    switch self {
    case .room(let options): return options.layouts.count
    case .echo(_, let sources): return sources.count
    }
  }

  var requiresSinglePlacement: Bool {
    if case .echo = self { return true }
    return false
  }

  func applying(_ choice: Int, to game: Puzzle) -> Puzzle {
    var copy = game
    switch self {
    case .room(let options):
      for (i,cell) in options.cells.enumerated() {
        copy.boards[0].cells[cell].feature = options.layouts[choice][i]
      }
      copy.rules = options.remainingRules(game.rules)
    case .echo(let listener, let sources):
      copy.people[listener].clue = game.people[sources[choice]].clue
      copy.rules = game.rules.split(separator: "\n").map { line in
        guard CaseRules.normalized(String(line)).contains("repeated by the parrot") else { return String(line) }
        return line.split(separator: ".", omittingEmptySubsequences: false).filter {
          let text = CaseRules.normalized(String($0))
          return !text.contains("repeated by the parrot") && text != "to solve the case determine which clue it is"
        }.joined(separator: ".")
      }.joined(separator: "\n")
    }
    return copy
  }
}

struct RoomPrototypes {
  func remainingRules(_ rules: String) -> String {
    var result = rules.split(separator: "\n").filter {
      !$0.lowercased().hasPrefix("prototype ")
    }.joined(separator: "\n")
    for instruction in ["Choose one prototype for the \(name) using the clues.",
                        "Read each layout by row, from the top.", "T = TV, C = chair, D = table, . = empty."] {
      result = result.replacingOccurrences(of: instruction, with: "", options: .caseInsensitive)
    }
    return result
  }

  let name: String
  let cells: [Int]
  let layouts: [[Feature]]

  init?(_ puzzle: Puzzle) {
    guard puzzle.boards.count == 1, let board = puzzle.boards.first,
      puzzle.rules.localizedCaseInsensitiveContains("prototype"),
      let match = puzzle.rules.firstMatch(of: CluePattern.prototypeChoice),
      let label = board.labels?.first(where: { CaseRules.normalized($0.text) == CaseRules.normalized(String(match.1)) }),
      board.cols >= 3, board.rows >= 3, board.cells.count == board.rows * board.cols
    else { return nil }
    let region = board.room(containing: board.labelCell(label)).sorted()
    guard region.count == 9, let first = region.first, first % board.cols <= board.cols - 3 else { return nil }
    for (i, cell) in region.enumerated() {
      guard cell == first + i / 3 * board.cols + i % 3 else { return nil }
    }
    let symbols: [Character: Feature] = ["T": .tv, "C": .chair, "D": .table, ".": .floor]
    var options = [[Feature]]()
    for line in puzzle.rules.split(whereSeparator: \.isNewline) {
      guard line.lowercased().hasPrefix("prototype ") else { continue }
      guard let row = line.wholeMatch(of: #/(?i)prototype\s+(\d+)\s+([TCD.]{3}\/[TCD.]{3}\/[TCD.]{3})\s*/#),
        Int(row.1) == options.count + 1 else { return nil }
      options.append(row.2.uppercased().compactMap { symbols[$0] })
    }
    guard (2...4).contains(options.count) else { return nil }
    name = String(match.1)
    cells = region
    layouts = options
  }
}

extension Puzzle {
  var paradeFloats: Bool { rules.localizedCaseInsensitiveContains("rear half of each float") }

  // Older definitions used a playable car for each jet nose.
  var jetFronts: Bool { rules.localizedCaseInsensitiveContains("car marks the jet front") }

  func displayBoard(_ index: Int) -> MapBoard {
    var map = boards[index]
    if jetFronts { map.cells = map.cells.map(displayCell) }
    return map
  }

  func displayCell(_ cell: Square) -> Square {
    guard cell.feature == .car, jetFronts else { return cell }
    var copy = cell
    copy.feature = .jet
    copy.orientation = cell.orientation
    return copy
  }

  var prototypeChoice: Int? {
    guard let options = RoomPrototypes(self) else { return nil }
    let selected = options.cells.compactMap { boards[0].cells[$0].prototypeFeature }
    return options.layouts.firstIndex(of: selected)
  }

  @discardableResult
  mutating func choosePrototype(_ choice: Int?) -> Bool {
    guard let options = RoomPrototypes(self) else { return false }
    if let choice {
      guard options.layouts.indices.contains(choice) else { return false }
      for (i, cell) in options.cells.enumerated() where boards[0].cells[cell].placed != nil {
        if interpretation.blocks(options.layouts[choice][i]) { return false }
      }
    }
    for (i, cell) in options.cells.enumerated() {
      boards[0].cells[cell].prototypeFeature = choice.map { options.layouts[$0][i] }
    }
    return true
  }
}

struct PlayerRanks {
  let count: Int
  var known = [Int: String]()
  var excluded = Set<String>()

  init?(_ puzzle: Puzzle) {
    guard puzzle.rules.localizedCaseInsensitiveContains("rank"),
      let range = puzzle.rules.firstMatch(of: #/(?i)\branks? from 1st to (\d+)(?:nd|rd|th)\b/#),
      let n = Int(range.1), (2...9).contains(n), n <= puzzle.people.count
    else { return nil }
    count = n
    for p in puzzle.people {
      if p.clue.lowercased().hasPrefix("not a player.") { excluded.insert(p.key) }
      if let rank = p.clue.firstMatch(of: #/(?i)^the (\d+)(?:st|nd|rd|th)[- ]rank player\b/#),
        let i = Int(rank.1), (1...n).contains(i) {
        known[i] = p.key
      }
    }
  }

  func accepts(_ p: Person, at rank: Int) -> Bool {
    (1...count).contains(rank) && known[rank] == nil && !known.values.contains(p.key)
      && !excluded.contains(p.key) && (p.rankNote == nil || p.rankNote == rank)
  }
}

extension Square {
  func matchesObject(_ object: Feature) -> Bool {
    func equivalent(_ feature: Feature?) -> Bool {
      if object == .animal, let feature, [.babyGorilla, .zooPenguin, .zebra, .elephant, .sheep, .kangaroo, .penguin, .bear, .boar, .lion, .sabertooth, .cow, .chicken, .shark, .pig, .crocodile, .mammoth, .horse].contains(feature) { return true }
      if object == .container && (feature == .redContainer || feature == .blueContainer) { return true }
      if feature == object || (object == .tree && feature == .palm) { return true }
      return (object == .chest && feature == .treasure) || (object == .treasure && feature == .chest)
    }
    return equivalent(feature) || equivalent(corner) || (object == .carpet && hasCarpet)
  }
}

extension MapBoard {
  // Each target needs its own adjacent occupant. One person may cover
  // two targets, and a wall between adjacent cells breaks adjacency.
  func isBeside(_ object: Feature, at i: Int, from side: String, spans: [ObjectSpan]) -> Bool {
    let edge = side == "left" ? 1 : 3
    guard let j = neighbor(i, edge), !cells[i].dividesRoom(edge),
      !cells[j].dividesRoom((edge + 2) % 4),
      !spans.contains(where: { $0.cells.contains(i) && $0.cells.contains(j) }) else { return false }
    return cells[j].matchesObject(object)
  }

  func adjacentRooms(to room: Set<Int>, toward direction: String) -> Set<Int> {
    guard let side = ["north", "east", "south", "west"].firstIndex(of: direction) else { return [] }
    return Set(room.compactMap { neighbor($0, side) }.filter { !room.contains($0) && cells[$0].feature != .outside })
  }

  // One witness per type. A single square can cover several types.
  func besideMatchingPair(_ i: Int) -> Bool {
    var counts = [Feature: Int]()
    for side in 0..<4 {
      guard let j = neighbor(i, side), !cells[i].dividesRoom(side), !cells[j].dividesRoom((side+2)%4) else { continue }
      let kind = cells[j].feature
      if ![.outside,.floor,.mud,.water,.carpet].contains(kind) { counts[kind,default:0] += 1 }
    }
    return counts.values.contains(2)
  }

  func typeNeighborRequirements(_ line: String) -> [Set<Int>]? {
    guard line == "at least one person was beside each type of object and animal" else { return nil }
    let types = Set(cells.map(\.feature)).subtracting([.outside, .floor, .mud, .water, .carpet])
    guard !types.isEmpty, !types.contains(.blocked) else { return nil }
    return types.map { kind in
      Set(cells.indices.filter { i in
        (0..<4).contains { side in
          guard let j = neighbor(i, side), cells[j].feature == kind else { return false }
          return !cells[i].dividesRoom(side) && !cells[j].dividesRoom((side + 2) % 4)
        }
      })
    }
  }

  func neighborRequirements(_ line: String) -> [Set<Int>]? {
    guard let m = line.wholeMatch(of: #/(?:each|every) (.+) had (?:at least one person|someone) beside it/#),
      let item = CaseRules.object(String(m.1)), item.solid else { return nil }
    let targets = cells.indices.filter { cells[$0].feature == item }
    guard !targets.isEmpty, !objectSpans.contains(where: { $0.kind == item }) else { return nil }
    return targets.map { i in
      Set((0..<4).compactMap { side -> Int? in
        guard let j = neighbor(i, side), !cells[i].dividesRoom(side),
          !cells[j].dividesRoom((side+2)%4) else { return nil }
        return j
      })
    }
  }

  func besideObject(_ object: Feature, at index: Int, spans: [ObjectSpan],
    rules: CaseRules, placed: @autoclosure () -> Set<String>) -> Bool {
    let square = cells[index]
    if object == .cat && rules.cats { return besideCat(index) }
    // Exclude the occupied object, even when another part is a neighbor.
    // Distinct objects of the same kind can still touch.
    let occupied = spans.first {
      $0.cells.contains(index)
    }
    return (0..<4).contains { side in
      guard let j = neighbor(index, side), !square.dividesRoom(side),
        !cells[j].dividesRoom((side + 2) % 4) else { return false }
      if Feature.tasks.contains(object) {
        return cells[j].corner == object && cells[j].placed.map(placed().contains) == true
      }
      if object == .carpet && square.hasCarpet { return false }
      if occupied?.cells.contains(j) == true && cells[j].feature == occupied?.kind {
        return false
      }
      return cells[j].matchesObject(object)
    }
  }
}

extension Person {
  var cluePronoun: String? {
    let pronouns = Set(clue.split(whereSeparator: { ".!?;\n".contains($0) }).compactMap {
      CaseRules.normalized(String($0)).firstMatch(of: CluePattern.pronoun).map { String($0.1) }
    })
    if !pronouns.isEmpty { return pronouns.count == 1 ? pronouns.first : nil }
    // A possessive can identify the speaker on cards written as an
    // observation about their own area, row or column.
    let words = CaseRules.normalized(String(clue.dropFirst(printedRole?.count ?? 0)))
    if let m = words.wholeMatch(of: CaseRules.loneNeighbor) { return m.3 == "her" ? "she" : "he" }
    if let m = words.wholeMatch(of: CaseRules.roomLineCompanion) { return m.1 == "her" ? "she" : "he" }
    if let m = words.wholeMatch(of: CaseRules.sharedObject) { return String(m.1) }
    if let clue = CaseRules.OpeningCompanion(words) { return clue.owner }
    if let m = words.firstMatch(of: #/^either (he|she) or .+? was /#) { return String(m.1) }
    if let m = words.firstMatch(of: #/(?:^| )(his|her) ranking is /#) { return m.1 == "his" ? "he" : "she" }
    if words.hasPrefix("her square was ") { return "she" }
    if words.hasPrefix("his square was ") { return "he" }
    if let m = words.wholeMatch(of: #/someone (?:exactly )?\w+ (?:rows?|columns?) (?:east|west|north|south) of (him|her) was .+/#) {
      return m.1 == "him" ? "he" : "she"
    }
    if let m = words.wholeMatch(of: CluePattern.objectOffset), CaseRules.object(String(m.1)) != nil {
      return m.2 == "him" ? "he" : "she"
    }
    if let m = words.wholeMatch(of: CluePattern.squareOffset) {
      return m.1 == "him" ? "he" : "she"
    }
    if let m = words.wholeMatch(of: #/there was a (?:man|woman) (.+) of (him|her)/#),
      ClueOffset(String(m.1)) != nil {
      return m.2 == "him" ? "he" : "she"
    }
    if let m = words.firstMatch(of: CluePattern.relativePosition) {
      return m.1 == "him" ? "he" : "she"
    }
    if let m = words.wholeMatch(of: #/\w+ was (?:exactly )?\w+ (?:columns? (?:east|west)|rows? (?:north|south)) of (him|her)/#) {
      return m.1 == "him" ? "he" : "she"
    }
    if let m = words.wholeMatch(of: CluePattern.aboveOrBelow) {
      return m.1 == "him" ? "he" : "she"
    }
    if let m = words.wholeMatch(of: CluePattern.groupDirection) {
      return m.1 == "him" ? "he" : "she"
    }
    if let owner = words.wholeMatch(of: CluePattern.roomOwner) {
      return owner.1 == "his" ? "he" : "she"
    }
    return nil
  }
}

extension CaseRules {
  static let ordinals: [String: Int] = {
    let words = [
      "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth",
      "tenth", "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth",
      "seventeenth", "eighteenth", "nineteenth", "twentieth", "twenty first", "twenty second",
      "twenty third", "twenty fourth", "twenty fifth", "twenty sixth",
    ]
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "en_US")
    formatter.numberStyle = .ordinal
    var values = [String: Int]()
    for (index, word) in words.enumerated() {
      let n = index + 1
      values[word] = n
      if let numeric = formatter.string(from: NSNumber(value: n)) { values[numeric] = n }
    }
    return values
  }()
}

// A named place can be a whole board, a room, or a family of rooms.
// Resolve the entire phrase before testing a placement. Missing names are
// unknown, including when another member of an alternative is present.
struct CluePlaces {
  // Read the possessive before name() removes the apostrophe-s token.
  static func ownerGroup(_ text: String) -> (owner: String, plural: Bool)? {
    let normalized = CaseRules.normalized(text)
    guard let m = normalized.wholeMatch(of: #/(?:(?:one|any|either) of )?(.+?) s (rooms?|areas?|regions?)/#)
    else { return nil }
    return (name(String(m.1)), m.2.hasSuffix("s"))
  }
  struct Place: Hashable {
    let board: Int
    let label: Int?
  }
  let names: [Place: String]
  static func name(_ text: String) -> String {
    var s = CaseRules.normalized(text)
    if s.hasPrefix("the ") { s.removeFirst(4) }
    return s.replacingOccurrences(of: " s ", with: " ")
  }

  init(_ boards: [MapBoard], excluding repeated: Set<Int> = []) {
    var index = [Place: String]()
    for (b, map) in boards.enumerated() {
      if boards.count > 1, !(map.labels ?? []).contains(where: { Self.name($0.text) == Self.name(map.name) }) { index[Place(board: b, label: nil)] = Self.name(map.name) }
      for label in map.labels ?? [] {
        let name = Self.name(label.text)
        if !name.isEmpty && !repeated.contains(map.labelCell(label)) { index[Place(board: b, label: map.labelCell(label))] = name }
      }
    }
    names = index
  }

  // A named region across a boundary shares an edge, even across a wall.
  func besideRegion(_ text: String, owner: String, board: MapBoard, boardIndex: Int = 0) -> Set<Int>? {
    guard let m = text.wholeMatch(of: #/(?:(?:his|her) square|he|she) was (?:directly )?(?:beside|next to) (.+?) in (?:another|a different) (?:area|room|region)/#),
      let targets = resolve(String(m.1), owner: owner) else { return nil }
    var inside = Set<Int>()
    for place in targets where place.board == boardIndex {
      guard let cell = place.label else { return nil }
      inside.formUnion(board.room(containing: cell))
    }
    guard !inside.isEmpty else { return nil }
    var border = Set<Int>()
    for i in inside {
      for side in 0..<4 {
        if let j = board.neighbor(i, side), !inside.contains(j), board.cells[j].feature != .outside {
          border.insert(j)
        }
      }
    }
    return border
  }

  func resolve(_ text: String, owner: String) -> Set<Place>? {
    var key = Self.name(text)
    guard !key.isEmpty else { return nil }
    func exact(_ name: String) -> Set<Place>? {
      let matches = names.filter { $0.value == name }
      if matches.count == 1 { return Set(matches.keys) }
      if matches.count > 1, Set(matches.keys.map(\.board)).count == 1,
        matches.keys.contains(where: { $0.label == nil }) {
        return Set(matches.keys.filter { $0.label == nil })
      }
      return nil
    }
    if let found = exact(key) { return found }
    // A plural family may list its qualifiers in parentheses. Resolve
    // both against actual labels, even when they are on different boards.
    if let group = key.wholeMatch(of: #/one of (?:the )?(.+)s (\w+) or (\w+)/#) {
      func member(_ suffix: Substring) -> Set<Place>? {
        exact("\(group.1) \(suffix)") ?? exact("\(suffix) \(group.1)")
      }
      if let first = member(group.2), let second = member(group.3) { return first.union(second) }
    }
    if let group = Self.ownerGroup(text) {
      let found = names.filter { $0.value.hasPrefix(group.owner + " ") }
      guard !found.isEmpty, group.plural || found.count == 1 else { return nil }
      return Set(found.keys)
    }
    if let own = key.wholeMatch(of: CluePattern.ownPlace) {
      let prefix = Self.name(owner) + " "
      if ["rooms", "regions", "areas"].contains(own.1) {
        let found = names.filter { $0.value.hasPrefix(prefix) }
        return found.isEmpty ? nil : Set(found.keys)
      }
      return exact(prefix + own.1)
    }
    if let short = key.wholeMatch(of: CluePattern.shortPlace) {
      if let found = exact(String(short.1)) { return found }
      key = String(short.1)
    }
    if let gender = key.wholeMatch(of: CluePattern.restroom) {
      return exact(String(gender.2) + (gender.1 == "men" ? " m" : " w"))
    }
    if let list = key.wholeMatch(of: CluePattern.placeList) {
      let ids = list.2.split(separator: " ").map(String.init) + [String(list.3)]
      var found = Set<Place>()
      for id in ids {
        guard let item = exact(String(list.1) + " " + id) else { return nil }
        found.formUnion(item)
      }
      return found
    }
    if let alt = key.wholeMatch(of: CluePattern.alternatePlace) {
      let a = String(alt.1), b = String(alt.2)
      guard let second = exact(b) else { return nil }
      if let first = exact(a) { return first.union(second) }
      let possible = b.indices.filter { b[$0] == " " }.compactMap { exact(a + b[$0...]) }
      if possible.count == 1 { return possible[0].union(second) }
      return nil
    }
    guard let family = key.wholeMatch(of: CluePattern.placeFamily) else { return nil }
    var kind = String(family.3)
    if family.1 == "one of the", kind.hasSuffix("s"), !kind.hasSuffix("ss"),
      !names.values.contains(where: { $0 == kind || $0.hasSuffix(" " + kind) }) {
      kind.removeLast()
    }
    if kind.hasSuffix(" area") { kind.removeLast(5) }
    guard !["area","room","grid","person","corner","row","column"].contains(kind) || family.2 != nil else { return nil }
    let found = names.filter { _, name in
      if name == kind || name.hasSuffix(" " + kind) { return true }
      guard name.hasPrefix(kind + " ") else { return false }
      let suffix = name.dropFirst(kind.count + 1)
      return suffix.count == 1 || Int(suffix) != nil || ["north","south","east","west"].contains(suffix)
        || (kind == "fort" && !suffix.contains(" "))
    }
    if let number = family.2, CaseRules.number(String(number)) != found.count { return nil }
    if family.1 == "either" && found.count != 2 { return nil }
    return found.isEmpty ? nil : Set(found.keys)
  }
}

// Keep the objects mentioned in a clue distinct from the squares a person
// may occupy. A shelf can be blocked and still be the object of "beside".
struct ObjectConstraint {
  let items: [Feature]
  let relation, noun: String
  let negative, exclusive: Bool
  var beside: Bool { relation == "beside" || relation == "next to" }
  var phrase: String { "\(relation) \(noun)" }

  init?(_ condition: String, objects: ClueObjects, boards: [MapBoard]) {
    let only = "the only person "
    exclusive = condition.hasPrefix(only)
    let predicate = exclusive ? String(condition.dropFirst(only.count)) : condition
    guard let m = predicate.wholeMatch(of: CluePattern.otherObject),
      !exclusive || m.1 == nil else { return nil }
    relation = String(m.2)
    noun = String(m.3)
    negative = m.1 != nil
    var resolved = [Feature]()
    for word in noun.components(separatedBy: " or ") {
      guard let item = objects.resolve(word), !item.edge, item != .cat, !Feature.tasks.contains(item),
        boards.contains(where: { $0.cells.contains { $0.matchesObject(item) } }) else { return nil }
      resolved.append(item)
    }
    guard !resolved.isEmpty else { return nil }
    items = resolved
  }

  static func personalPredicate(_ line: String) -> String? {
    guard let m = line.wholeMatch(of: #/(?:(?:he|she|they) (was|were|is|must be|cannot be|must not be) |(must be|cannot be|must not be) )(.+)/#)
    else { return nil }
    let verb = m.1 ?? m.2
    let prefix = verb == "cannot be" || verb == "must not be" ? "not " : ""
    return prefix + m.3
  }

  static func personal(_ line: String, objects: ClueObjects, boards: [MapBoard], rules: CaseRules) -> Self? {
    guard let predicate = personalPredicate(line),
      let rule = Self(predicate, objects: objects, boards: boards),
      rules.ambiguous.isDisjoint(with: rule.items),
      rule.beside || rule.negative || rule.items.allSatisfy({ !rules.blocks($0) || $0 == .carpet })
    else { return nil }
    return rule
  }

  func allows(_ i: Int, on map: MapBoard, spans: [ObjectSpan], rules: CaseRules) -> Bool {
    items.contains { item in
      beside ? map.besideObject(item, at: i, spans: spans, rules: rules, placed: [])
        : map.cells[i].matchesObject(item)
    } != negative
  }

  enum Ring: Equatable {
    case required(String), forbidden(String)
    var label: String {
      switch self {
      case .required(let phrase): "Must be \(phrase)"
      case .forbidden(let phrase): "Cannot be \(phrase)"
      }
    }
  }

  struct Mark: Equatable {
    let kind: Feature
    let ring: Ring
  }

  static func rings(_ game: Puzzle, selected: String?, on map: MapBoard, rules: CaseRules) -> [Int: Mark] {
    guard let selected, let person = game.people.first(where: { $0.key == selected }),
      map.uncertain != true, !map.needsObjectReview else { return [:] }
    let objects = ClueObjects(game)
    var result = [Int: Mark]()
    var ambiguous = Set<Int>()
    for line in CaseRules.ownerSentences(person.clue) {
      guard let rule = personal(line, objects: objects, boards: game.boards, rules: rules) else { continue }
      // Each alternative gets the full phrase so the spoken clue keeps its "or".
      let ring = rule.negative ? Ring.forbidden(rule.phrase) : Ring.required(rule.phrase)
      for item in rule.items {
        for i in map.cells.indices where map.cells[i].matchesObject(item) {
          let mark = Mark(kind: item, ring: ring)
          if let other = result[i], other != mark { ambiguous.insert(i) }
          result[i] = mark
        }
      }
    }
    return result.filter { !ambiguous.contains($0.key) }
  }
}

struct ClueObjects {
  private var aliases: [String: Set<Feature>]

  static func objectLegend(_ game: Puzzle) -> [String: Feature] {
    let rules = CaseRules.normalized(game.rules)
    var result = [String: Feature]()
    if !game.boards.contains(where: { $0.cells.contains { $0.feature == .truck } }) { result["truck"] = .car }
    if game.paradeFloats { result["float"] = .carriage }
    if rules.contains("baby gorilla cannot be occupied") { result["baby gorilla"] = .animal }
    if rules.contains("mule can be occupied") { result["mule"] = .carriage }
    if rules.contains("blocked squares represent pumpkins") { result["pumpkin"] = .blocked }
    return result
  }

  init(_ game: Puzzle, legend: [String: Feature]? = nil) {
    let legend = legend ?? Self.objectLegend(game)
    // Local legends can assign a new meaning to an existing symbol.
    aliases = legend.mapValues { Set([$0]) }
    for sentence in game.rules.split(whereSeparator: { ".!?\n".contains($0) }) {
      let line = CaseRules.normalized(String(sentence))
      guard let m = line.wholeMatch(of: CluePattern.legend) else { continue }
      let source = String(m.1)
      let printed: Feature? = ["blocked squares": Feature.blocked, "weapon rack": .weaponsRack, "weapon racks": .weaponsRack][source]
        ?? CaseRules.object(source)
      if let printed {
        let noun = String(m.2)
        aliases[noun, default: []].insert(printed)
        if noun.hasSuffix("s") { aliases[String(noun.dropLast()), default: []].insert(printed) }
      }
    }
  }

  func resolve(_ phrase: String) -> Feature? {
    var noun = CaseRules.normalized(phrase)
    if let prefix = ["a ", "an ", "the ", "some ", "any "].first(where: noun.hasPrefix) {
      noun.removeFirst(prefix.count)
    }
    if let named = aliases[noun] { return named.count == 1 ? named.first : nil }
    if let f = CaseRules.object(phrase) { return f }
    let synonyms: [String: Feature] = [
      "oil puddle": .oilSlick, "water puddle": .water, "bale of hay": .grain,
      "stack of rice": .grain,
      "mud puddle": .mud
    ]
    return synonyms[noun]
  }
}

// A missing opening is unknown on an incomplete scan. Both the checker
// and the hint engine must preserve that distinction.
enum BoundaryClue {
  case wall
  case opening(Feature)
  case column(right: Bool)

  static func openingRings(_ game: Puzzle, selected: String?, on map: MapBoard) -> [Feature: ObjectConstraint.Ring] {
    guard map.uncertain != true, let person = game.people.first(where: { $0.key == selected }) else { return [:] }
    var result = [Feature: ObjectConstraint.Ring]()
    var conflicts = Set<Feature>()
    for line in CaseRules.ownerSentences(person.clue) {
      guard let predicate = ObjectConstraint.personalPredicate(line) else { continue }
      let negative = predicate.hasPrefix("not ")
      let phrase = String(predicate.dropFirst(negative ? 4 : 0))
      guard case let .opening(kind)? = Self(phrase),
        map.cells.contains(where: { $0.edges.values.contains(kind) }) else { continue }
      let ring: ObjectConstraint.Ring = negative ? .forbidden(phrase) : .required(phrase)
      if let previous = result[kind], previous != ring { conflicts.insert(kind) }
      result[kind] = ring
    }
    return result.filter { !conflicts.contains($0.key) }
  }

  init?(_ condition: String) {
    if condition == "beside a wall" || condition == "next to a wall" {
      self = .wall
    } else if let edge = condition.wholeMatch(of: CluePattern.edgeColumn) {
      self = .column(right: edge.1 == "rightmost")
    } else if let front = condition.wholeMatch(of: CluePattern.front) {
      self = .opening(front.1 == "window" ? .window : .door)
    } else { return nil }
  }

  func matches(_ map: MapBoard, at i: Int, room: @autoclosure () -> Set<Int>) -> Bool? {
    switch self {
    case .wall:
      return (0..<4).contains { map.neighbor(i, $0) == nil || map.cells[i].dividesRoom($0) }
    case .opening(let edge):
      guard map.cells.contains(where: { $0.edges.values.contains(edge) }) else { return nil }
      return map.cells[i].edges.values.contains(edge)
    case .column(let right):
      let columns = room().map { $0 % map.cols }
      return i % map.cols == (right ? columns.max() : columns.min())
    }
  }
}

// Offsets constrain only the named axes. "One row north" can be in
// any column, while a second offset fixes the other coordinate too.
extension CaseRules {
  static let floorNumber = #/(\d+)(?:st|nd|rd|th)? floor/#
  static let relativeFloor = #/(?:her|his) floor number was (higher|lower) than (.+) s/#
  static let alignedFloor = #/on a (lower|higher) floor than (.+) in the same position/#
  static let unusedCarpet = #/there was a (?:carpet|rug) in (?:his|her|their) (?:area|room) (?:no one|nobody) was on it/#
  static let betweenObjects = #/there was a (.+) directly to (?:his|her) left and another (.+) directly to (?:his|her) right/#
  static let emptyBesideRegion = #/there was an empty (row|column) directly (above|below|left of|right of) each person (?:in|on) (?:a|an) (.+)/#
  static let alternatingLines = #/no women were in adjacent (columns|rows) and no men were in adjacent (columns|rows)/#
  static let victimArea = #/the murderer and the victim were in (?:the )?(.+) area/#
  static let ownRegions = #/(.+) were (?:each )?(?:in|inside) their (?:(?:respective|own) )?(areas?|apartments?|rooms?|regions?|units?)/#
}

struct ClueOffset {
  static let leadingOccupant = #/((?:exactly )?\w+ (?:rows?|columns?) (?:north|south|east|west)) of (?:him|her) someone was (?:inside|in|on) (.+)/#
  static let relativeOccupant = #/someone was ((?:on|in|at) .+?) ((?:exactly )?\w+ (?:rows?|columns?)) (north|south|east|west) of (?:him|her|them)/#
  static let locatedPerson = #/a (man|woman) was (on|in) (.+?) ((?:exactly )?\w+ (?:rows?|columns?) (?:north|south|east|west)) of (?:him|her)/#
  static func compass(_ direction: String, rows dr: Int, columns dc: Int) -> Bool {
    (!direction.contains("north") || dr < 0) && (!direction.contains("south") || dr > 0)
      && (!direction.contains("east") || dc > 0) && (!direction.contains("west") || dc < 0)
  }

  var rows: Int?
  var columns: Int?

  init?(_ words: String) {
    let parts = words.components(separatedBy: " and ")
    guard parts.count <= 2 else { return nil }
    for part in parts {
      guard let m = part.wholeMatch(of: CluePattern.displacement),
        let count = CaseRules.number(String(m.1)), count > 0 else { return nil }
      let vertical = m.3 == "north" || m.3 == "south"
      guard vertical == m.2.hasPrefix("row") else { return nil }
      if vertical {
        guard rows == nil else { return nil }
        rows = m.3 == "north" ? -count : count
      } else {
        guard columns == nil else { return nil }
        columns = m.3 == "west" ? -count : count
      }
    }
  }

  func matches(_ dr: Int, _ dc: Int) -> Bool {
    (rows == nil || rows == dr) && (columns == nil || columns == dc)
  }
}

extension Feature {
  var isSushi: Bool { self == .maki || self == .nigiri || self == .shrimpRoll }
}

// A plate is a layer on a table or belt. Only a belt plate can be reached
// across the boundary of its area. Table numbers are connected components.
struct PlateRules {
  let chefs: Set<String>
  let island: Set<Int>
  let plates: [Set<Feature>]
  let tables: [Set<Int>]
  let coveredRules: Set<String>

  init?(_ game: Puzzle) {
    guard game.boards.count == 1, let board = game.boards.first,
      board.cells.contains(where: { $0.feature == .conveyorBelt }),
      board.cells.contains(where: { $0.corner?.isSushi == true }) else { return nil }
    let lines = Set(game.rules.split(whereSeparator: { ".!?\n".contains($0) }).map { CaseRules.normalized(String($0)) })
    guard let rule = lines.compactMap({ $0.wholeMatch(of: #/(?:chefs )?(.+) and (.+) were chefs alone together in the (.+)/#) }).first,
      let label = board.labels?.first(where: { CaseRules.normalized($0.text) == rule.3 }),
      lines.contains("everyone else was a customer"),
      lines.contains("anyone who is adjacent to a plate on the belt is considered to be beside that plate"),
      lines.contains("no one was on the conveyor belt") else { return nil }
    let names = Set([String(rule.1), String(rule.2)])
    let members = game.people.filter { names.contains(CaseRules.normalized($0.name)) }
    guard members.count == 2, Set(members.map { CaseRules.normalized($0.name) }) == names else { return nil }
    chefs = Set(members.map(\.key))
    island = board.room(containing: board.labelCell(label))
    coveredRules = [String(rule.0), "everyone else was a customer",
      "conveyor belt the conveyor belt is a special area", "the conveyor belt is a special area",
      "anyone who is adjacent to a plate on the belt is considered to be beside that plate",
      "no one was on the conveyor belt"]
    var tableIDs = [Int:Int]()
    func adjacent(_ i: Int, _ side: Int) -> Int? {
      guard let j = board.neighbor(i,side), !board.cells[i].dividesRoom(side),
        !board.cells[j].dividesRoom((side+2)%4) else { return nil }
      return j
    }
    for i in board.cells.indices where board.cells[i].feature == .table && tableIDs[i] == nil {
      var work = [i]
      tableIDs[i] = i
      while let j = work.popLast() {
        for side in 0..<4 {
          if let n = adjacent(j,side), board.cells[n].feature == .table && tableIDs[n] == nil {
            tableIDs[n] = i
            work.append(n)
          }
        }
      }
    }
    plates = board.cells.indices.map { i in
      Set((0..<4).compactMap { side -> Feature? in
        guard let j = board.neighbor(i,side), let type = board.cells[j].corner, type.isSushi,
          board.cells[j].feature == .conveyorBelt || adjacent(i,side) != nil else { return nil }
        return type
      })
    }
    tables = board.cells.indices.map { i in Set((0..<4).compactMap { adjacent(i,$0).flatMap { tableIDs[$0] } }) }
  }
}

extension MapBoard {
  // Compare with the local crossing of a winding region. A region that
  // doesn't span the board, or forks, is ambiguous.
  func sideOfDivider(_ condition: String) -> Set<Int>? {
    guard let m = condition.wholeMatch(of: CaseRules.sideOfRegion) else { return nil }
    let found = (labels ?? []).filter {
      let name = CaseRules.normalized($0.text)
      return name == m.2 || name == "the " + m.2
    }
    guard found.count == 1, let label = found.first, !label.unknown else { return nil }
    let bands = Dictionary(grouping: room(containing: labelCell(label)), by: { $0 / cols })
    guard bands.count == rows, bands.values.allSatisfy({ $0.max()! - $0.min()! + 1 == $0.count }) else { return nil }
    return Set(cells.indices.filter { i in
      let band = bands[i / cols]!
      return m.1 == "west" ? i < band.min()! : i > band.max()!
    })
  }
}

// Each rank belongs to one person. Keep the possible rank assignments
// separate so two clues about a rank must refer to the same player.
struct RankedTables {
  enum Relation {
    case sameTable, alone(Set<Int>), offset(ClueOffset)
  }
  let count: Int, cols: Int
  let tables: [Set<Int>]
  var statements = Set<String>()
  var required = Set<Int>(), excluded = Set<Int>()
  var fixed = [Int:Int](), locations = [Int:Set<Int>]()
  var relations = [(Int, Int, Relation)]()
  var worse = [(Int, String)]()
  let genders: [String?]
  var seats: Set<Int> { Set(tables.indices.filter { !tables[$0].isEmpty }) }

  init?(_ game: Puzzle) {
    guard game.boards.count == 1, let board = game.boards.first, let ranks = PlayerRanks(game), ranks.count <= 6 else { return nil }
    count = ranks.count
    cols = board.cols
    genders = game.people.map(\.cluePronoun)
    tables = board.cells.indices.map { i in
      Set((0..<4).compactMap { side -> Int? in
        guard let j = board.neighbor(i, side), board.cells[j].feature == .table,
          !board.cells[i].dividesRoom(side), !board.cells[j].dividesRoom((side+2)%4) else { return nil }
        return j
      })
    }
    func room(_ name: Substring) -> Set<Int>? {
      let labels = (board.labels ?? []).filter { CaseRules.normalized($0.text) == name }
      guard labels.count == 1, let label = labels.first else { return nil }
      return board.room(containing: board.labelCell(label))
    }
    func rank(_ s: Substring) -> Int? {
      guard let r = Int(s), (1...ranks.count).contains(r) else { return nil }
      return r
    }
    var all = false, only = false
    for part in game.rules.split(whereSeparator: { ".!?\n".contains($0) }) {
      let line = CaseRules.normalized(String(part))
      if let m = line.wholeMatch(of: #/all (\w+) players were beside a table/#), CaseRules.number(String(m.1)) == count {
        all = true
      } else if line == "no one else was beside a table" { only = true }
      else if let m = line.wholeMatch(of: #/the (\d+)(?:st|nd|rd|th) rank player was in the (.+)/#),
        let r = rank(m.1), let cells = room(m.2) {
        locations[r] = locations[r]?.intersection(cells) ?? cells
      } else if line != "the victim may have been a player" &&
        line.wholeMatch(of: #/find the \w+ (?:\w+ )?players and their ranks from 1st to \d+(?:st|nd|rd|th)/#) == nil { continue }
      statements.insert(line)
    }
    guard all && only else { return nil }
    for (k,p) in game.people.enumerated() {
      for part in p.clue.split(whereSeparator: { ".!?\n".contains($0) }) {
        let line = CaseRules.normalized(String(part))
        if line == "a player" { required.insert(k) }
        else if line == "not a player" { excluded.insert(k) }
        else if let m = line.wholeMatch(of: #/the (\d+)(?:st|nd|rd|th) rank player/#), let r = rank(m.1) {
          guard fixed[r] == nil else { return nil }
          fixed[r] = k
          required.insert(k)
        } else if let m = line.wholeMatch(of: #/(?:she|he) and the (\d+)(?:st|nd|rd|th) rank player were beside the same table/#), let r = rank(m.1) {
          relations.append((k,r,.sameTable))
          required.insert(k)
        } else if let m = line.wholeMatch(of: #/(?:his|her) ranking is worse than every (woman|man) player/#) {
          worse.append((k,m.1 == "woman" ? "she" : "he"))
          required.insert(k)
        } else if let m = line.wholeMatch(of: #/(?:he|she) was in the (.+?)(?: area)? alone with the (\d+)(?:st|nd|rd|th) rank player/#),
          let cells = room(m.1), let r = rank(m.2) {
          relations.append((k,r,.alone(cells)))
        } else if let m = line.wholeMatch(of: #/(?:he|she) was (.+) of the (\d+)(?:st|nd|rd|th) rank player/#),
          let offset = ClueOffset(String(m.1)), let r = rank(m.2) {
          relations.append((k,r,.offset(offset)))
        } else { continue }
        statements.insert(line)
      }
    }
  }

  func restrict(_ domains: inout [[Int]], notes: [Int:Int] = [:]) -> Bool {
    let positions = seats
    var players = domains.map { $0.filter(positions.contains) }
    let others = domains.map { $0.filter { !positions.contains($0) } }
    for k in excluded { players[k] = [] }
    var must = required.union(notes.keys)
    for k in domains.indices where others[k].isEmpty { must.insert(k) }
    guard must.count <= count, players.filter({ !$0.isEmpty }).count >= count else { return false }
    var choices = [[Int]]()
    for r in 1...count {
      let options = domains.indices.filter { k in
        (must.count < count || must.contains(k)) && !players[k].isEmpty && (fixed[r] ?? k) == k && (notes[k] ?? r) == r &&
          (locations[r]?.isDisjoint(with: players[k]) != true)
      }
      if options.isEmpty { return false }
      choices.append(options)
    }
    let order = choices.indices.sorted { choices[$0].count < choices[$1].count }
    var owners = Array(repeating: -1, count: count), used = Set<Int>()
    var supported = domains.map { _ in Set<Int>() }, budget = 4096
    func visit(_ depth: Int) {
      budget -= 1
      guard budget >= 0, must.subtracting(used).count <= count - depth else { return }
      if depth < count {
        let i = order[depth]
        for k in choices[i] where !used.contains(k) {
          owners[i] = k
          used.insert(k)
          visit(depth+1)
          used.remove(k)
          if budget < 0 { return }
        }
        return
      }
      for (k,gender) in worse {
        guard let i = owners.firstIndex(of: k), !owners[i...].contains(where: { genders[$0] == gender }) else { return }
      }
      var cells = domains.indices.map { used.contains($0) ? players[$0] : others[$0] }
      for (r,area) in locations { cells[owners[r-1]].removeAll { !area.contains($0) } }
      for (k,r,relation) in relations {
        let j = owners[r-1]
        guard j != k else { return }
        switch relation {
        case .alone(let area):
          for i in cells.indices { cells[i].removeAll { area.contains($0) != (i == k || i == j) } }
        case .sameTable, .offset:
          func accepts(_ a: Int, _ b: Int) -> Bool {
            guard a / cols != b / cols, a % cols != b % cols else { return false }
            if case .offset(let delta) = relation { return delta.matches(a / cols - b / cols, a % cols - b % cols) }
            return !tables[a].isDisjoint(with: tables[b])
          }
          let lhs = cells[k], rhs = cells[j]
          cells[k] = lhs.filter { a in rhs.contains { accepts(a,$0) } }
          cells[j] = rhs.filter { b in cells[k].contains { accepts($0,b) } }
        }
      }
      guard !cells.contains(where: \.isEmpty) else { return }
      for k in cells.indices { supported[k].formUnion(cells[k]) }
    }
    visit(0)
    if budget < 0 { return true }
    for k in domains.indices { domains[k].removeAll { !supported[k].contains($0) } }
    return !domains.contains(where: \.isEmpty)
  }
}

// Attributes belong to the printed letter. Looking them up through the
// current match keeps changes, trial rollback and old saves consistent.
struct GamerPortraits {
  let traits: [String: Set<String>]
  let remainingRules: String

  init?(_ game: Puzzle) {
    guard game.requiresPortraitMatching else { return nil }
    var entries = [String: Set<String>]()
    var remaining = [String]()
    for line in game.rules.components(separatedBy: .newlines) {
      if let match = line.wholeMatch(of: #/([A-Z])\s*[—–:-]\s*(.+)/#) {
        let key = String(match.1)
        guard entries[key] == nil else { return nil }
        let text = CaseRules.normalized(String(match.2))
        let words = Set(text.split(separator: " ").map(String.init))
        var features = words.intersection(["hoodie", "headphones", "necklace", "glasses", "cap"])
        if !words.isDisjoint(with: ["goatee", "beard", "mustache", "moustache"]) { features.insert("facial hair") }
        if text.contains(#/\b(?:colored|purple|blue|pink|green) hair\b/#) { features.insert("colored hair") }
        entries[key] = features
      } else {
        for clause in line.split(whereSeparator: { ".!?".contains($0) }) {
          let text = CaseRules.normalized(String(clause))
          if !["the gamer s code", "match each gamer tag to a portrait", "which portrait is the victim"].contains(text) {
            remaining.append(String(clause))
          }
        }
      }
    }
    guard !entries.isEmpty, Set(entries.keys) == Set(game.portraitKeys) else { return nil }
    traits = entries
    remainingRules = remaining.joined(separator: ". ")
  }

  struct Relation {
    let item: String
    let fits: (MapBoard, Int, Int, Bool) -> Bool
  }
  static func relation(_ text: String) -> Relation? {
    if let m = text.wholeMatch(of: #/with someone who was wearing (?:a )?(necklace|glasses|cap|hoodie|headphones)( and who was not in a chair)?/#) {
      let standing = m.2 != nil
      return Relation(item: String(m.1)) { map, _, j, together in
        together && (!standing || map.cells[j].feature != .chair)
      }
    }
    if let m = text.wholeMatch(of: #/(\w+ rows? (?:south|north)) (?:and )?(\w+ columns? (?:east|west)) of someone wearing (?:a )?(headphones|necklace|cap|hoodie|glasses)/#),
      let offset = ClueOffset(m.1 + " and " + m.2) {
      return Relation(item: String(m.3)) { map, i, j, _ in
        offset.matches(i / map.cols - j / map.cols, i % map.cols - j % map.cols)
      }
    }
    return nil
  }
  static func location(_ text: String, on map: MapBoard) -> String {
    if text.hasPrefix("in the "), text.hasSuffix(" area"), let labels = map.labels,
      labels.contains(where: { "in the " + CaseRules.normalized($0.text) + " area" == text }) {
      return String(text.dropLast(5))
    }
    return text
  }

  func matches(_ text: String, letter: String) -> Bool? {
    guard let features = traits[letter],
      let m = text.wholeMatch(of: #/(wears|has|has no|isn t wearing|doesn t wear) (?:a )?(hoodie|headphones|necklace|glasses|cap|facial hair|colored hair)/#) else { return nil }
    return features.contains(String(m.2)) == (m.1 == "wears" || m.1 == "has")
  }

  func mismatch(_ person: Person, letter: String) -> Bool {
    person.clue.split(separator: ".").contains { matches(CaseRules.normalized(String($0)), letter: letter) == false }
  }
}
