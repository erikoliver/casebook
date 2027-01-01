// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension Puzzle {
  var readyToCheck: Bool {
    let confirmed = placed
    if let pool = suspectPool {
      return confirmed.count == pool.count && pool.required.isSubset(of: confirmed)
        && people.allSatisfy { person in
          if pool.required.contains(person.key) { return true }
          return person.presenceNote.map { $0 == confirmed.contains(person.key) } ?? true
        }
    }
    return !people.isEmpty && !boards.isEmpty && people.allSatisfy { confirmed.contains($0.key) }
  }
}

// Evaluate only complete statements. Unknown wording must never count as a match.
struct SolutionReport {
  static let outlawWarning = "Outlaw restrictions not checked"
  static let dockWarning = "Dock identities not checked"
  static let portraitWarning = "Check the gamer tags against the portraits manually."
  static let rankWarning = "Check the player count and ranking rules."
  static let sushiWarning = "Check the plate types, conveyor belt and chef assignments."

  // Imported photos may not have a sample key. Recognize the rules as well.
  private static func specialWarning(_ game: Puzzle, plates: PlateRules?, ranks: RankedTables?) -> String? {
    let rules = CaseRules.normalized(game.rules)
    if PortraitReview.isMatching(game), GamerPortraits(game) == nil {
      return portraitWarning
    }
    if rules.contains("mahjong") && rules.contains("rank") && ranks == nil {
      return rankWarning
    }
    if (game.sampleKey == "book3-66" || (rules.contains("conveyor belt") && rules.contains("plate"))) && plates == nil {
      return sushiWarning
    }
    return nil
  }

  // Use explicit subject pronouns or unambiguous room and position possessives on the card.
  private static func subjectPronoun(_ person: Person) -> String? { person.cluePronoun }
  // Complete placement and the victim's sole companion are checked globally.
  // Strip only the narrative lead-in. Keep any extra constraint for evaluation.
  private static func victimCondition(_ text: String) -> String? {
    var condition = text
    if let square = condition.wholeMatch(of: #/(?:found )?(?:in |on )?(?:the )?(?:last|final|only) (?:remaining )?(?:square|cell|space)(?: left)?(?: (?:and )?(.+))?/#) {
      guard let extra = square.1 else { return "alone with the murderer" }
      condition = String(extra)
    }
    if condition.wholeMatch(of: #/(?:found )?(?:all )?alone with (?:the|his|her|their) (?:murderer|killer)/#) != nil {
      return "alone with the murderer"
    }
    return condition == text ? nil : condition
  }

  var singleWarning: String? {
    guard conflicts.isEmpty, review.count == 1, let warning = review.first,
      [Self.outlawWarning, Self.dockWarning, Self.rankWarning, Self.sushiWarning, Self.portraitWarning].contains(warning)
    else { return nil }
    return warning
  }

  // Check all restrictions against the same set of outlaws. Stop at a
  // second assignment. Notes made by the player are never evidence.
  private struct OutlawQuota: Hashable {
    let keys: Set<String>
    let limit: ClosedRange<Int>
  }
  private static func outlawAssignments(_ count: Int, eligible: Set<String>, required: Set<String>,
                                         quotas: Set<OutlawQuota>) -> Int? {
    if !required.isSubset(of: eligible) || required.count > count || eligible.count < count { return 0 }
    let choices = eligible.subtracting(required).sorted()
    var found = 0, budget = 10000
    func visit(_ index: Int, _ chosen: Set<String>) {
      guard found < 2, budget > 0 else { return }
      budget -= 1
      let needed = count - chosen.count
      guard needed >= 0, choices.count - index >= needed else { return }
      for quota in quotas {
        let used = quota.keys.intersection(chosen).count
        if used > quota.limit.upperBound || used + needed < quota.limit.lowerBound { return }
      }
      if needed == 0 { found += 1; return }
      visit(index + 1, chosen.union([choices[index]]))
      visit(index + 1, chosen)
    }
    visit(0, required)
    return budget == 0 ? nil : found
  }

  enum Terrain: Hashable {
    case water, ship, dock, island, land
    var atSea: Bool { self == .water || self == .ship }

    init?(_ label: String) {
      let words = Set(CaseRules.normalized(label).split(separator: " "))
      if words.contains("dock") { self = .dock }
      else if words.contains("island") { self = .island }
      else if !words.isDisjoint(with: ["water", "sea", "ocean"]) { self = .water }
      else if AreaLabel.isShipName(label) { self = .ship }
      else if !words.isDisjoint(with: ["land", "beach", "shore", "farm", "house", "market", "town", "garden", "tavern", "shack", "woods", "volcano"]) { self = .land }
      else { return nil }
    }
  }

  private(set) var conflicts = [String]()
  private(set) var review = [String]()
  private(set) var checked = 0
  private(set) var confirmed = [String]()
  var headline: String {
    if requiresPortraits { return conflicts.isEmpty ? "Review the portraits" : "Check your placements" }
    if let suspect { return isFamily ? "\(suspect) is the perpetrator." : "\(suspect) is the murderer." }
    if !conflicts.isEmpty { return "Check your placements" }
    return "Review needed"
  }
  private var isFamily = false
  private var requiresPortraits = false
  private(set) var suspect: String?
  var passes: Bool { conflicts.isEmpty && review.isEmpty }
  private struct Spot {
    let board, index: Int
  }

  private static let seats = CaseRules.seats

  private static func teamRange(_ line: String) -> (Int, Int, String)? {
    guard let m = line.wholeMatch(of: #/every suspect in columns (\d+) to (\d+) was on team (\w+)(?: as a fan mascot or player)?/#),
      let start = Int(m.1), let end = Int(m.2) else { return nil }
    return (start, end, String(m.3))
  }

  static func columnTeams(_ game: Puzzle) -> [String]? {
    guard game.boards.count == 1, game.rules.localizedCaseInsensitiveContains("on Team ") else { return nil }
    var result = Array(repeating: "", count: game.boards[0].cols)
    for sentence in game.rules.split(whereSeparator: { ".!?\n".contains($0) }) {
      guard let (start, end, team) = teamRange(CaseRules.normalized(String(sentence))) else { continue }
      guard start > 0, start <= end, end <= result.count else { return nil }
      for c in (start - 1)..<end {
        guard result[c].isEmpty else { return nil }
        result[c] = team
      }
    }
    return result.contains("") || Set(result).count != 2 ? nil : result
  }

  // Each call site below has one literal expression. Share its compiled
  // regex across standalone checks and background solves. The pool is
  // bounded by the number of literals and never stores puzzle data.
  private final class Patterns: @unchecked Sendable {
    static let shared = Patterns()
    private let lock = NSLock()
    private var compiled = [Site: Any]()

    func pattern<T>(at site: Site, build: () -> Regex<T>) -> Regex<T> {
      lock.lock()
      defer { lock.unlock() }
      if let regex = compiled[site] as? Regex<T> { return regex }
      let regex = build()
      compiled[site] = regex
      return regex
    }
  }

  private struct Site: Hashable {
    let line, column: Int
  }

  // Owned by one serial search (or one standalone check). Parse a given
  // phrase once, including failed alternatives. Only the parsing is shared.
  // Positions, room membership and other facts must be checked every time.
  final class Grammar {
    var ranks: RankedTables?
    fileprivate var rules: CaseRules?
    var portraits: PortraitReview?
    fileprivate var clauses = [String: String]()
    private struct Key: Hashable {
      let site: Site
      let text: String
    }
    private var hits = [Key: Any]()
    private var misses = Set<Key>()

    fileprivate func match<T>(_ text: String, _ pattern: @autoclosure () -> Regex<T>,
      line: Int = #line, column: Int = #column) -> Regex<T>.Match? {
      let site = Site(line: line, column: column)
      let key = Key(site: site, text: text)
      if misses.contains(key) { return nil }
      if let cached = hits[key] as? Regex<T>.Match { return cached }
      let regex = Patterns.shared.pattern(at: site, build: pattern)
      if let match = text.wholeMatch(of: regex) {
        hits[key] = match
        return match
      }
      misses.insert(key)
      return nil
    }
  }

  init(_ original: Puzzle, stopOnConflict: Bool = false, grammar: Grammar = Grammar()) {
    var game = original
    game.boards = original.boards.indices.map { original.displayBoard($0).forPlay }
    guard game.readyToCheck else {
      review.append("Place every person before checking.")
      return
    }
    let gamers = GamerPortraits(game)
    if let gamers {
      guard Set(game.portraitLetters.values) == Set(gamers.traits.keys),
        Set(game.portraitLetters.keys) == Set(game.people.map(\.key)) else {
        review.append("Match each gamer tag to a portrait first.")
        return
      }
      game.rules = gamers.remainingRules
    }
    if let variants = PuzzleVariants(game), case .echo = variants {
      // Validate the full repeated clue against the same placement.
      var uncertain = false
      for i in 0..<variants.count {
        let report = SolutionReport(variants.applying(i, to: game), stopOnConflict: stopOnConflict)
        if report.passes { self = report; return }
        if report.conflicts.isEmpty { uncertain = true }
      }
      if uncertain { review.append("Check the clue the parrot repeats.") }
      else { conflicts.append("No repeated clue fits these placements.") }
      return
    }
    if game.suspectPool != nil {
      let confirmed = game.placed
      game.people.removeAll { !confirmed.contains($0.key) }
    }
    // A validated prototype diagram is data. Its dots are empty cells, not sentence breaks.
    if let options = RoomPrototypes(original) {
      if original.prototypeChoice == nil { review.append("Choose a layout for the \(options.name).") }
      game.rules = options.remainingRules(game.rules)
    }
    let rules = grammar.rules ?? game.interpretation
    let portraits = grammar.portraits ?? PortraitReview(game)
    grammar.portraits = portraits
    requiresPortraits = gamers == nil && portraits.reminder != nil
    if rules.tasks.isEmpty { grammar.rules = rules }
    var spots = [String: Spot]()
    for (b, map) in game.boards.enumerated() {
      let title = game.boards.count == 1 ? "Grid" : "Grid \(b + 1)"
      var rows = Set<Int>(), columns = Set<Int>()
      for (i, cell) in map.cells.enumerated() {
        guard let key = cell.placed else { continue }
        let row = i / map.cols + 1, col = i % map.cols + 1
        guard game.people.contains(where: { $0.key == key }) else {
          conflicts.append("\(title) R\(row)C\(col) still has a reservation or unknown mark.")
          continue
        }
        if spots[key] != nil { conflicts.append("\(key) is placed more than once.") }
        spots[key] = Spot(board: b, index: i)
        if !rows.insert(row).inserted { conflicts.append("\(title) row \(row) has multiple people.") }
        if !columns.insert(col).inserted { conflicts.append("\(title) column \(col) has multiple people.") }
      }
      if map.uncertain == true { review.append("Confirm the dimensions of \(title.lowercased()).") }
    }
    guard spots.count == game.people.count else {
      conflicts.append("Each person needs a unique letter and square.")
      return
    }
    conflicts += rules.conflicts(in: game)
    let ranks = grammar.ranks ?? RankedTables(game)
    if let ranks {
      var positions = game.people.map { [spots[$0.key]!.index] }
      var notes = [Int:Int]()
      for (k,p) in game.people.enumerated() { notes[k] = p.rankNote }
      if !ranks.restrict(&positions, notes: notes) { conflicts.append("Check the players, ranks and table positions.") }
      checked += 1
    }
    for text in portraits.rules.keys.sorted() {
      let line = portraits.rules[text] ?? text
      if let valid = portraits.evaluate(text, in: game) {
        checked += 1
        if !valid { conflicts.append(line) }
      } else {
        requiresPortraits = true
        review.append("Check the portraits for “\(line)”.")
      }
    }
    if stopOnConflict && !conflicts.isEmpty { return }
    let spans = game.boards.map { $0.objectSpans(parade: game.paradeFloats) }
    // Missing direction is an unanswered question, never evidence for either seat.
    func seat(_ spot: Spot, in kinds: [Feature], front: Bool) -> Bool? {
      let board = game.boards[spot.board]
      guard kinds.contains(board.cells[spot.index].feature) else { return false }
      guard let span = spans[spot.board].first(where: { $0.cells.contains(spot.index) }),
        let nose = span.front(on: board) else { return nil }
      return spot.index == (front ? nose : (nose == span.cells.first ? span.cells.last : span.cells.first))
    }
    var quotas = Set<OutlawQuota>()
    var separateCars = false, separateAreas = false, paired = false, mustHaveCompany = false
    var involved = Set<String>()
    var uncertainCandidates = Set<String>()
    var uncheckedOutlaws = false
    func mentionsOutlaws(_ text: String) -> Bool {
      CaseRules.normalized(text).split(separator: " ").contains { $0 == "outlaw" || $0 == "outlaws" }
    }
    // A role has to fit every reference to it, including clues on other cards.
    let candidates = Set(game.people.filter { $0.mysteryHeading != nil }.map(\.key))
    let roles = Set(rules.mysteryRoles.map { "the " + CaseRules.normalized($0) })
    let matchRoles = !roles.isEmpty && roles.count == candidates.count && game.boards.count == 1
    var domains = Dictionary(uniqueKeysWithValues: roles.map { ($0, candidates) })
    let genres = rules.taskNames.mapValues(CaseRules.normalized)
    let reading = !genres.isEmpty && game.rules.localizedCaseInsensitiveContains("novel reader")
    let teams = Self.columnTeams(game)
    let outdoors = Self.outdoorRooms(game)
    let ships = rules.ships || game.rules.localizedCaseInsensitiveContains("identify the caves") ? RegionChecks(original, spots) : nil
    if let warning = ships?.warning { review.append(warning) }
    if let conflict = ships?.conflict { conflicts.append(conflict) }
    let groups = Self.namedGroups(game)
    let legend = ClueObjects.objectLegend(original)
    let race = RaceOrder(game)
    let paint = game.boards.first.map { game.factoryColors(on: $0) } ?? [:]
    // Only a card's opening subject describes the token itself. A later "it"
    // can refer to an object that a person just mentioned.
    let objectKeys = Set(game.people.filter { card in
      let clue = CaseRules.normalized(card.clue)
      return clue.hasPrefix("it was ") || clue.hasPrefix("it is ")
    }.map(\.key))
    let objects = game.people.filter { objectKeys.contains($0.key) }
    let dragonBoats = game.rules.localizedCaseInsensitiveContains("dragon boat seats")
    let boatSizes = Set(spans.flatMap { $0 }.filter { $0.kind == .boat }.map { $0.cells.count })
    let cityBoards = game.boards.count > 1 && game.rules.contains("in the same city")
    let pool = original.suspectPool
    let headings = Set(game.people.compactMap { $0.printedRole.map(CaseRules.normalized) })
    let ruleText = CaseRules.normalized(game.rules)
    if let service = rules.plateRules {
      for (key, position) in spots where service.island.contains(position.index) != service.chefs.contains(key) {
        conflicts.append("\(key) · Only the chefs belong on the chefs’ island.")
      }
      checked += 1
    }
    var unnamedDocks = false
    var processedRules = Set<String>()
    for line in rules.unverified + rules.roleClues + rules.other where processedRules.insert(line).inserted {
      let normalized = CaseRules.normalized(line)
      if ranks?.statements.contains(normalized) == true { continue }
      if portraits.rules[normalized] != nil { continue }
      if let cells = rules.universal[normalized] {
        checked += 1
        for person in game.people {
          if let pos = spots[person.key], !cells.contains(pos.index) {
            conflicts.append("\(person.name) · \(line)")
          }
        }
        continue
      }
      if ships?.rules.contains(normalized) == true { continue }
      if outdoors?.lines.contains(normalized) == true { continue }
      if objects.count == 1, let token = objects.first {
        let name = CaseRules.normalized(token.name)
        let short = name.hasPrefix("the ") ? String(name.dropFirst(4)) : name
        if normalized == "just like any character the \(short) occupies its own row and column"
          || normalized == "it s not the murderer" || normalized == "it is not the murderer"
          || normalized == "it s just a \(short)" { continue }
      }
      if !paint.isEmpty, grammar.match(normalized, #/\w+ cars occupy .+|all other cars are \w+/#) != nil { continue }
      if normalized == "blocked squares represent robotic arms",
        game.boards.contains(where: { $0.cells.contains { $0.feature == .blocked } }) { continue }
      if normalized == "no one was directly in the water",
        game.boards.contains(where: { $0.cells.contains { $0.feature == .water } }) {
        checked += 1
        for person in game.people {
          if let pos = spots[person.key], game.boards[pos.board].cells[pos.index].feature == .water {
            conflicts.append("\(person.name) · No one can be directly in the water.")
          }
        }
        continue
      }
      if normalized == "note dragon boat seats do not count as chairs", boatSizes.contains(where: { $0 > 2 }) { continue }
      if matchRoles && rules.roleClues.contains(line) { continue }
      if let list = grammar.match(normalized, #/(.+) are (\w+)s/#), groups[String(list.2)] != nil { continue }
      if cityBoards, let example = grammar.match(normalized,
        #/note if a clue says (\w+) was (?:east|west|north|south) of (\w+) or any other compass direction then (\w+) and (\w+) are in the same city/#),
        example.1 == example.3, example.2 == example.4 { continue }
      if let pool {
        // Ignore the introduction only in a recognized suspect-selection puzzle.
        if grammar.match(normalized, #/too many suspects (?:\w+ ){1,6}the case files and got the suspects mixed up (?:\w+ ){1,6}a different case/#) != nil
          || normalized == "but don t worry you ll sort it out" || normalized == "better start with that" { continue }
        if let m = grammar.match(normalized, #/for everyone from (\w+) to (\w+) you ll have to figure out which (\w+) couldn t possibly have been present/#),
          let count = CaseRules.number(String(m.3)) {
          let optional = original.people.filter { !pool.required.contains($0.key) }
          if let first = optional.first, let last = optional.last,
            CaseRules.normalized(first.name) == m.1, CaseRules.normalized(last.name) == m.2,
            original.people.count - pool.count == count { continue }
        }
      }
      if let race {
        if normalized.hasPrefix("race cars on "), game.boards.contains(where: {
          normalized.hasPrefix("race cars on " + CaseRules.normalized($0.name) + " ") && !game.raceColors(on: $0).isEmpty
        }) { continue }
        if normalized.hasPrefix("truck fronts in race order from first to last are ") { continue }
        if let lead = grammar.match(normalized,
          #/the (\w+) (car|truck) (in the first column of the grid )?nearest the finish line was ahead of the (\w+) (car|truck) and so on/#),
          lead.2 == lead.5, race.colors.first == String(lead.1),
          lead.4 == "next" || race.colors.dropFirst().first == String(lead.4),
          let first = race.order.first,
          lead.3 == nil || first.index % game.boards[first.board].cols == 0 { continue }
        if let m = grammar.match(normalized, #/the finish line crosses column (\d+) between rows (\d+) and (\d+)/#),
          let col = Int(m.1), let row = Int(m.2), let next = Int(m.3), let board = game.boards.first,
          (1...board.cols).contains(col), row > 0, row < board.rows, next == row + 1,
          board.cells[(row-1)*board.cols+col-1].edges[2] == .finishLine || board.cells[row*board.cols+col-1].edges[0] == .finishLine { continue }
      }
      if let note = grammar.match(normalized, #/note (.+) is (?:on|in) (.+)/#),
        let locations = CluePlaces(game.boards).resolve(String(note.1), owner: ""),
        locations.allSatisfy({ CaseRules.normalized(game.boards[$0.board].name) == note.2 }) {
        checked += 1
        continue
      }
      if let valid = Self.mapRule(normalized, game, legend, headings, spots) {
        checked += 1
        if !valid { conflicts.append("Check the rule “\(line)”") }
        continue
      }
      if teams != nil && Self.teamRange(normalized) != nil { continue }
      if normalized == "only the front square of each jet can be occupied",
        game.boards.contains(where: { $0.cells.contains { $0.feature == .jet } }) { continue }
      if normalized == "a car marks the jet front" && original.jetFronts { continue }
      if reading {
        if normalized == "reading" { continue }
        if let intro = grammar.match(normalized, #/(?:by referring to the (\w+) following genres )?figure out who was reading what/#),
          intro.1 == nil || intro.1.flatMap({ CaseRules.number(String($0)) }) == genres.count { continue }
        if let m = grammar.match(normalized, #/there (?:was|were) exactly (\w+) (.+) novel readers?/#),
          let n = CaseRules.number(String(m.1)), genres.values.filter({ $0 == m.2 }).count == 1 {
          let actual = spots.values.filter { pos in
            game.boards[pos.board].cells[pos.index].corner.flatMap { genres[$0] } == String(m.2)
          }.count
          if actual != n { conflicts.append(line) }
          checked += 1
          continue
        }
        if let m = grammar.match(normalized, #/(\w+) of these people were on book squares reading their latest discovery/#),
          let n = CaseRules.number(String(m.1)) {
          let actual = spots.values.filter { pos in
            game.boards[pos.board].cells[pos.index].corner.flatMap { genres[$0] } != nil
          }.count
          if actual != n { conflicts.append(line) }
          checked += 1
          continue
        }
      }
      if normalized == "every driver was sitting in the front of a truck" {
        let drivers = game.people.filter { $0.role.lowercased() == "driver" }
        if !drivers.isEmpty {
          for driver in drivers {
            guard let spot = spots[driver.key], let correct = seat(spot, in: [.car], front: true) else {
              review.append("\(driver.name) · Check truck direction")
              continue
            }
            if !correct { conflicts.append("\(driver.name) must be at the front of a truck.") }
            checked += 1
          }
          continue
        }
      }
      if let seating = grammar.match(normalized,
        #/in the (\w+ area) any people in cars are either all sitting in the (front|back) seat or all sitting in the (front|back) seat/#),
        seating.2 != seating.3, game.boards.count == 1, let board = game.boards.first,
        let label = board.labels?.first(where: { CaseRules.normalized($0.text) == seating.1 }) {
        let room = board.room(containing: board.labelCell(label))
        let positions = spots.values.filter { room.contains($0.index) && board.cells[$0.index].feature == .car }
        let seats = positions.compactMap { seat($0, in: [.car], front: true) }
        if Set(seats).count > 1 { conflicts.append("\(label.text) occupants must all use the same end of their cars.") }
        if seats.count < positions.count { review.append("Check car directions in the \(label.text)") }
        else { checked += 1 }
        continue
      }
      if let empty = CaseRules.emptyCount(normalized), empty.unit == .room,
        !rules.ships, game.boards.count == 1, let board = game.boards.first,
        rules.areaLinks.declaration != nil || (!game.rules.localizedCaseInsensitiveContains("single area") &&
          !game.rules.localizedCaseInsensitiveContains("single room")),
        board.uncertain != true, let labels = board.labels, !labels.isEmpty {
        // A merged or split room can make a headcount misleading. Require one
        // label per connected region and account for every non-outside square.
        var remaining = Set(board.cells.indices.filter { board.cells[$0].feature != .outside })
        var count = 0
        for label in labels {
          let start = board.labelCell(label)
          if rules.areaLinks.repeated.contains(start) { continue }
          guard remaining.contains(start) else { count = -1; break }
          let cells = rules.areaLinks.room(board, start)
          remaining.subtract(cells)
          if !cells.contains(where: { board.cells[$0].placed != nil }) { count += 1 }
        }
        if remaining.isEmpty && count >= 0 {
          checked += 1
          if count != empty.count { conflicts.append("Expected \(empty.count) empty rooms or areas. Found \(count).") }
          continue
        }
      }
      if let valid = Self.globalConstraint(normalized, in: game, spots: spots, grammar: grammar) {
        checked += 1
        if !valid { conflicts.append("Placement conflicts with the rule “\(line)”") }
        continue
      }
      let options = Puzzle.regionOptions(in: line)
      if !options.isEmpty {
        let names = game.boards.flatMap { $0.labels ?? [] }.map { CaseRules.normalized($0.text) }
        if options.allSatisfy({ option in names.filter { $0 == CaseRules.normalized(option) }.count == 1 }) {
          continue
        }
        let assigned = original.boards.flatMap { $0.labels ?? [] }.compactMap(\.assignment)
        if assigned.count == options.count {
          conflicts.append("Check the assigned region names.")
          continue
        }
      }
      if CaseRules.normalized(line).hasPrefix("identify the docks ") {
        unnamedDocks = true
        review.append(Self.dockWarning)
        continue
      }
      if normalized == "no outlaw was alone" { mustHaveCompany = true; continue }
      if ["any suspect could be the outlaw", "the outlaw may or may not be the murderer"].contains(normalized) { continue }
      if mentionsOutlaws(line) { uncheckedOutlaws = true } else { review.append(line) }
    }
    if let expected = game.rosterRange(using: rules), !expected.contains(game.people.count) {
      review.append("Check the roster against the grid dimensions and capacities.")
    }
    var eligible = Set(game.people.filter { $0.victim != true }.map(\.key))
    var required = Set<String>()
    var outlawConditions = [String]()
    for clue in rules.outlawClues {
      let line = CaseRules.normalized(clue)
      switch line {
      case "the outlaw may or may not be the murderer": continue
      case "the outlaws were the only two people on beds":
        let beds = Set(spots.compactMap { game.boards[$0.value.board].cells[$0.value.index].feature == .bed ? $0.key : nil })
        required.formUnion(beds)
        eligible.formIntersection(beds)
        if beds.count != 2 { conflicts.append("Exactly two people must be on beds.") }
        continue
      case "every outlaw was in a different car" where CaseRules.normalized(game.rules).contains("each car is its own grid"):
        separateCars = true; continue
      case "all outlaws were in different areas": separateAreas = true; continue
      case "all outlaws were alone with a non outlaw", "both outlaws were alone with a non outlaw":
        paired = true; separateAreas = true; continue
      default: break
      }
      let prefixes = ["the outlaw was ", "each outlaw was ", "every outlaw was ",
                      "both outlaws were ", "all outlaws were ", "the outlaws were "]
      if let prefix = prefixes.first(where: { line.hasPrefix($0) }) {
        outlawConditions.append(String(line.dropFirst(prefix.count)))
      } else {
        uncheckedOutlaws = true
      }
    }
    // Ship boundaries are already on the map. Disconnected water sections
    // on the same board share an area for company and victim checks.
    let waterAreas = game.boards.map { map -> Set<Int> in
      guard rules.ships else { return [] }
      var water = Set<Int>()
      for label in map.labels ?? [] where CaseRules.normalized(label.text) == "water" {
        water.formUnion(map.room(containing: map.labelCell(label)))
      }
      for i in map.cells.indices where map.cells[i].feature == .water && !water.contains(i) {
        water.formUnion(map.room(containing: i))
      }
      return water.subtracting(ships?.ghost ?? [])
    }
    func area(_ spot: Spot) -> Set<Int> {
      if let deck = ships?.ghost, deck.contains(spot.index) { return deck }
      let water = waterAreas[spot.board]
      return water.contains(spot.index) ? water : rules.areaLinks.room(game.boards[spot.board], spot.index)
    }
    func terrain(_ spot: Spot) -> Terrain? {
      guard rules.ships else { return nil }
      if ships?.decks.values.contains(where: { $0.contains(spot.index) }) == true { return .ship }
      let map = game.boards[spot.board]
      let room = area(spot)
      let labels = (map.labels ?? []).filter { room.contains(map.labelCell($0)) }
      var kinds = Set(labels.compactMap { $0.ship == true ? .ship : Terrain($0.text) })
      if waterAreas[spot.board].contains(spot.index) { kinds.insert(.water) }
      // In the ship rules water and ships exhaust the at-sea category.
      // An unnamed ship still has a known type even before it is identified.
      if kinds.isEmpty, !waterAreas[spot.board].isEmpty, labels.count == 1,
        let label = labels.first, !label.unknown, !label.text.isEmpty { return .land }
      return kinds.count == 1 ? kinds.first : nil
    }
    func location(_ condition: String, at spot: Spot) -> Bool? {
      guard let kind = terrain(spot) else { return nil }
      switch condition {
      case "at sea": return kind.atSea
      case "on land": return !kind.atSea
      case "in the water", "in water": return kind == .water
      case "on a ship", "aboard a ship": return kind == .ship
      case "on an island": return kind == .island
      case "on a dock": return kind == .dock
      default: return nil
      }
    }
    if let empty = rules.emptyArea {
      if let board = game.boards.first, game.boards.count == 1, board.uncertain != true,
        let labels = board.labels, labels.filter({ CaseRules.normalized($0.text) == empty }).count == 1 {
        let regions = labels.map { board.room(containing: board.labelCell($0)) }
        let playable = Set(board.cells.indices.filter { board.cells[$0].feature != .outside })
        if Set(regions.flatMap { $0 }) == playable && Set(regions).count == labels.count {
          checked += 1
          for (region, label) in zip(regions, labels) {
            let occupied = region.contains { board.cells[$0].placed != nil }
            if occupied == (CaseRules.normalized(label.text) == empty) { conflicts.append("Check occupancy of \(label.text).") }
          }
        } else { review.append("Check the only empty area.") }
      } else { review.append("Check the only empty area.") }
    }
    if !rules.ambiguous.isEmpty { review.append("Check conflicting object rules.") }
    if !rules.unknownRoles.isEmpty && !matchRoles { review.append("Match the unidentified roles.") }

    for task in rules.missingTaskCounts {
      review.append("The \(task.noun) count is missing. Check the printed rule.")
    }
    let victims = game.people.filter { $0.victim == true }
    var partner: Person?
    if !rules.culpritClues.isEmpty {
      isFamily = true
      if victims.isEmpty, let rule = rules.culprit {
        let matches = game.people.filter { person in
          guard !objectKeys.contains(person.key), let spot = spots[person.key] else { return false }
          return rule.matches(game.boards[spot.board], spot.index)
        }
        if matches.count == 1 {
          suspect = matches[0].name
          checked += 1
        } else {
          conflicts.append("Exactly one person must match the perpetrator clue. Found \(matches.count).")
        }
      } else {
        review.append("Check the perpetrator rule.")
      }
    } else if victims.count == 1, let victim = victims.first, let spot = spots[victim.key] {
      let room = area(spot)
      let others = game.people.filter { p in
        guard p.key != victim.key, let position = spots[p.key] else { return false }
        return position.board == spot.board && room.contains(position.index)
      }
      if others.count == 1 && objectKeys.contains(others[0].key) {
        conflicts.append("\(others[0].name) cannot be the murderer.")
      } else if others.count == 1 {
        partner = others[0]
        suspect = others[0].name
      } else {
        conflicts.append("\(victim.name) must share an area with exactly one other person. Found \(others.count).")
      }
    } else {
      review.append("The case needs one identified victim to check the murderer.")
    }

    let clueObjects = ClueObjects(game, legend: legend)
    let clueObject = clueObjects.resolve
    let placeNames = CluePlaces(game.boards, excluding: rules.areaLinks.repeated)
    let gridConflicts = !conflicts.isEmpty
    for person in game.people.sorted(by: { $0.key < $1.key }) {
      if stopOnConflict && !conflicts.isEmpty { return }
      guard let spot = spots[person.key] else { continue }
      let map = game.boards[spot.board]
      let i = spot.index
      let row = i / map.cols, col = i % map.cols
      let cell = map.cells[i]
      let tag = person.name
      let prior = (conflicts.count, review.count)
      let appearance = gamers == nil ? portraits.cards[person.key] : nil
      if let appearance {
        for text in appearance.keys.sorted() {
          let line = appearance[text] ?? text
          if let valid = portraits.evaluate(text, in: game, speaker: person.key) {
            checked += 1
            if !valid { conflicts.append("\(tag) · \(line)") }
          } else {
            requiresPortraits = true
            review.append("\(tag) · Check the portraits for “\(line)”.")
          }
        }
      }
      var unresolved = false
      let room = area(spot)
      let companions = spots.values.filter {
        $0.board == spot.board && $0.index != i && room.contains($0.index)
      }
      if rules.classes && ["noble", "villager"].contains(person.role.lowercased())
        && cell.area == nil && !room.contains(where: { map.cells[$0].feature == .crown }) {
        review.append("\(tag) · Confirm the area type.")
      }
      // Role references point to people on task squares, never empty markers or pencil notes.
      func roleHolders(_ name: String) -> [Spot]? {
        guard let task = CaseRules.object(name), Feature.tasks.contains(task) else { return nil }
        return spots.values.filter { game.boards[$0.board].cells[$0.index].corner == task }
      }
      func target(_ name: String) -> Spot? {
        if name == "the murderer" { return partner.flatMap { spots[$0.key] } }
        if name == "the victim" { return victims.count == 1 ? spots[victims[0].key] : nil }
        let matches = game.people.filter { CaseRules.normalized($0.name) == name }
        return matches.count == 1 ? spots[matches[0].key] : nil
      }
      func matches(_ square: Square, _ object: Feature) -> Bool {
        square.matchesObject(object)
      }
      func besideObject(_ position: Spot, _ object: Feature) -> Bool {
        game.boards[position.board].besideObject(object, at: position.index,
          spans: spans[position.board], rules: rules, placed: game.placed)
      }
      var reason = "Unrecognized clue wording"
      func regionLabels(_ name: String) -> [AreaLabel] {
        func canonical(_ text: String) -> String {
          let value = CaseRules.normalized(text)
          return value.hasPrefix("the ") ? String(value.dropFirst(4)) : value
        }
        let key = canonical(name)
        guard !key.isEmpty else { return [] }
        let labels = (map.labels ?? []).filter { !rules.areaLinks.repeated.contains(map.labelCell($0)) }
        let exact = labels.filter { canonical($0.text) == key }
        guard exact.isEmpty else { return exact }
        let alternate = key.hasSuffix(" room") ? String(key.dropLast(" room".count)) : key + " room"
        return labels.filter { canonical($0.text) == alternate }
      }
      func inside(_ places: Set<CluePlaces.Place>, _ position: Spot) -> Bool {
        places.contains { place in
          place.board == position.board && (place.label.map(area(position).contains) ?? true)
        }
      }
      func placeSet(_ phrase: String) -> Set<CluePlaces.Place>? {
        placeNames.resolve(phrase, owner: person.name)
      }
      func locationMatch(_ condition: String, at other: Spot) -> Bool? {
        if let result = location(condition, at: other) { return result }
        guard condition.hasPrefix("on ") || condition.hasPrefix("in ") else { return nil }
        let name = String(condition.dropFirst(3))
        if let places = placeSet(name) { return inside(places, other) }
        let labels = regionLabels(name)
        if let object = CaseRules.object(name) {
          guard labels.isEmpty,
            game.boards.contains(where: { $0.cells.contains { matches($0, object) } })
          else { return nil }
          return matches(game.boards[other.board].cells[other.index], object)
        }
        if labels.count == 1 { return area(other).contains(map.labelCell(labels[0])) }
        if unnamedDocks && name.hasSuffix(" dock") {
          return terrain(other).map { $0 == .dock }
        }
        return nil
      }
      // Read complete alternatives before evaluating the individual prepositions.
      // Only expand an omitted preposition when both sides share a known form.
      func alternative(_ text: String) -> (String, String)? {
        var value = text
        if value.hasPrefix("sitting either ") { value.removeFirst("sitting ".count) }
        if value.hasPrefix("either ") { value.removeFirst("either ".count) }
        guard !value.contains(" and "), !value.contains(" with "),
          !value.hasPrefix("the only "), !value.contains(" of "),
          value.components(separatedBy: " or ").count == 2 else { return nil }
        if let lines = CaseRules.lineAlternatives(value) { return lines }
        guard let choice = grammar.match(value, #/(?:sitting )?(in|on|beside|next to) (?:either )?(.+?) or (.+)/#)
        else { return nil }
        let prefix = String(choice.1) + " "
        let left = String(choice.2), right = String(choice.3)
        if ["in ", "on ", "beside ", "next to "].contains(where: right.hasPrefix) {
          return (prefix + left, right)
        }
        // On a numbered map the second room may abbreviate the first.
        if prefix == "in " || prefix == "on ",
          let numbered = left.wholeMatch(of: #/(.+) (?:[a-z]|[0-9]+)/#),
          right.wholeMatch(of: #/(?:[a-z]|[0-9]+)/#) != nil,
          regionLabels(left).count == 1, regionLabels(String(numbered.1) + " " + right).count == 1 {
          return (prefix + left, prefix + numbered.1 + " " + right)
        }
        return (prefix + left, prefix + right)
      }

      // A witness can have both a description and a position. Keep both
      // predicates attached to the same occupant. Unknown evidence stays nil.
      func witness(_ other: Spot, _ noun: String, _ predicate: String) -> Bool? {
        let board = game.boards[other.board]
        let square = board.cells[other.index]
        guard let who = game.people.first(where: { $0.key == square.placed }) else { return nil }
        if noun == "suspect", who.victim == true { return false }
        let result: Bool?
        if predicate.isEmpty {
          result = true
        } else if let negative = grammar.match(predicate, #/not (.+)/#) {
          result = witness(other, "person", String(negative.1)).map { !$0 }
        } else if let item = grammar.match(predicate, #/(?:beside|next to) (.+?) or (.+)/#) {
          guard let left = witness(other, "person", "beside " + item.1),
            let right = witness(other, "person", "beside " + item.2) else { return nil }
          result = left || right
        } else if let opening = grammar.match(predicate, #/in front of (?:a|the) (door|window)/#) {
          let edge: Feature = opening.1 == "door" ? .door : .window
          guard board.cells.contains(where: { $0.edges.values.contains(edge) }) else { return nil }
          result = square.edges.values.contains(edge)
        } else if predicate == "in a corner" {
          let bounds = area(other)
          func edge(_ side: Int) -> Bool {
            guard let j = board.neighbor(other.index, side) else { return true }
            return !bounds.contains(j) || square.dividesRoom(side)
          }
          result = (edge(0) || edge(2)) && (edge(1) || edge(3))
        } else if let direction = grammar.match(predicate, #/(north|south|east|west) of (?:him|her|them)/#),
          other.board == spot.board {
          let dr = other.index / map.cols - row, dc = other.index % map.cols - col
          result = (direction.1 == "north" && dr < 0) || (direction.1 == "south" && dr > 0)
            || (direction.1 == "east" && dc > 0) || (direction.1 == "west" && dc < 0)
        } else if let item = grammar.match(predicate, #/(?:sitting )?(in|on|beside|next to) (.+)/#),
          let object = CaseRules.object(String(item.2)), regionLabels(String(item.2)).isEmpty,
          game.boards.contains(where: { $0.cells.contains { matches($0, object) } }) {
          result = item.1 == "in" || item.1 == "on" ? matches(square, object) : besideObject(other, object)
        } else if let task = CaseRules.object(predicate), Feature.tasks.contains(task) {
          result = square.corner == task
        } else if other.board == spot.board {
          result = locationMatch(predicate, at: other)
        } else { return nil }
        guard result == true, ["man", "woman", "men", "women"].contains(noun) else { return result }
        guard let pronoun = Self.subjectPronoun(who) else {
          reason = "Check the other person’s pronoun"
          return nil
        }
        return pronoun == (noun.hasPrefix("w") ? "she" : "he")
      }
      func roomStatement(_ text: String) -> Bool? {
        if let all = grammar.match(text, #/everyone (?:there|in (?:his|her|their) (?:room|area)) was (.+?)(?: including (?:himself|herself|themselves))?/#) {
          let results = ([spot] + companions).map { witness($0, "person", String(all.1)) }
          return results.contains(nil) ? nil : !results.contains(false)
        }
        // Normalize either order of the room qualifier.
        let subject: String, condition: String
        if let match = grammar.match(text, #/(?:there (?:was|were) )?(.+?)(?: was| were)? in (?:his|her|their|the) (?:area|room)(?: (?:who )?(?:(?:was|were) )?(.+))?/#) {
          subject = String(match.1)
          condition = match.2.map(String.init) ?? ""
          if condition.isEmpty, let split = grammar.match(subject, #/(.+?) (?:was )?((?:beside|sitting|on|in front of) .+|in a corner)/#) {
            return roomStatement(String(split.1) + " in their room " + split.2)
          }
        } else { return nil }
        if subject == "another man and woman" { return evaluate("with a man and a woman") }
        guard let match = grammar.match(subject, #/(?:(a|another|at least one|exactly \w+|\w+) )?(woman|man|women|men|person|people|suspect|someone else|someone)/#) else { return nil }
        let quantity = String(match.1 ?? "a")
        let any = ["a", "another", "at least one"].contains(quantity)
        let scope = quantity == "another" || match.2 == "someone else" ? companions : [spot] + companions
        let results = scope.map { witness($0, String(match.2), condition) }
        let count = results.filter { $0 == true }.count
        if any && count > 0 { return true }
        guard !results.contains(nil) else { return nil }
        if any { return false }
        guard let word = quantity.split(separator: " ").last, let number = CaseRules.number(String(word)) else { return nil }
        return count == number
      }
      func companionMatches(_ description: String, _ other: Spot) -> Bool? {
        if let named = target(description) {
          return named.board == other.board && named.index == other.index
        }
        if let match = grammar.match(description, #/(?:a |another )?(man|woman|someone else|someone|person|suspect)(?: (?:who was )?(.+))?/#) {
          return witness(other, String(match.1), match.2.map(String.init) ?? "")
        }
        if let role = grammar.match(description, #/(?:a|another) (knight|noble|villager)/#),
          let who = game.people.first(where: { $0.key == map.cells[other.index].placed }),
          !who.role.isEmpty { return who.role.lowercased() == role.1 }
        return nil
      }
      func sharedCompany(_ condition: String) -> Bool? {
        if companions.isEmpty, grammar.match(condition, #/(?:alone )?with (?:a|another) (?:knight|noble|villager)/#) != nil { return false }
        if let pair = grammar.match(condition, #/(alone )?with (.+?) and (.+)/#),
          !condition.contains(" or "), !condition.contains(" and the only ") {
          if companions.count < 2, grammar.match(condition, #/(?:alone )?with a (?:man|woman) and a (?:man|woman)(?: who was .+)?/#) != nil { return false }
          let left = companions.map { companionMatches(String(pair.2), $0) }
          let right = companions.map { companionMatches(String(pair.3), $0) }
          guard left.contains(where: { $0 != nil }), right.contains(where: { $0 != nil }) else { return nil }
          if pair.1 != nil, companions.count != 2 { return false }
          for a in left.indices where left[a] == true {
            if right.indices.contains(where: { $0 != a && right[$0] == true }) { return true }
          }
          return left.contains(nil) || right.contains(nil) ? nil : false
        }
        if let unique = grammar.match(condition, #/(alone )?with the only (person|man|woman) (.+)/#) {
          let matches = spots.values.map { ($0, witness($0, String(unique.2), String(unique.3))) }
          guard !matches.contains(where: { $0.1 == nil }) else { return nil }
          let occupants = matches.filter { $0.1 == true }
          return (unique.1 == nil || companions.count == 1) && occupants.count == 1
            && occupants[0].0.board == spot.board && occupants[0].0.index != i
            && room.contains(occupants[0].0.index)
        }
        if let request = grammar.match(condition, #/(alone )?with (.+)/#), !companions.isEmpty {
          let checks = companions.map { companionMatches(String(request.2), $0) }
          guard checks.contains(where: { $0 != nil }) else { return nil }
          if request.1 != nil, companions.count != 1 { return false }
          return checks.contains(true) ? true : checks.contains(nil) ? nil : false
        }
        return nil
      }
      // Bind every part of a companion description to the same person.
      // An unrecognized modifier leaves the whole description unchecked.
      func company(_ text: String) -> Bool? {
        guard let match = grammar.match(text, #/(alone )?with (?:a |another )?(man|woman|someone else|someone|person|suspect)(?: (?:who was )?(.+))?/#)
        else { return nil }
        let predicate: (Spot) -> Bool
        if let suffix = match.3 {
          if let direction = grammar.match(String(suffix), #/(north|south|east|west) of (?:him|her|them)/#) {
            predicate = { other in
              let dr = other.index / map.cols - row, dc = other.index % map.cols - col
              return (direction.1 == "north" && dr < 0) || (direction.1 == "south" && dr > 0)
                || (direction.1 == "east" && dc > 0) || (direction.1 == "west" && dc < 0)
            }
          } else if let item = grammar.match(String(suffix), #/(?:sitting )?(in|on) (.+)/#),
            let object = CaseRules.object(String(item.2)), regionLabels(String(item.2)).isEmpty,
            map.cells.contains(where: { matches($0, object) }) {
            predicate = { matches(map.cells[$0.index], object) }
          } else if let item = grammar.match(String(suffix), #/(?:beside|next to) (.+)/#),
            let object = CaseRules.object(String(item.1)), map.cells.contains(where: { matches($0, object) }) {
            predicate = { besideObject($0, object) }
          } else { return nil }
        } else { predicate = { _ in true } }
        if match.1 != nil && companions.count != 1 { return false }
        var unknown = false
        for other in companions where predicate(other) {
          guard let otherPerson = game.people.first(where: { $0.key == map.cells[other.index].placed }) else { return nil }
          if match.2 == "suspect", otherPerson.victim == true { continue }
          if match.2 == "woman" || match.2 == "man" {
            guard let pronoun = Self.subjectPronoun(otherPerson) else {
              reason = "Check the other person’s pronoun"
              unknown = true
              continue
            }
            if pronoun != (match.2 == "woman" ? "she" : "he") { continue }
          }
          return true
        }
        return unknown ? nil : false
      }
      func lineEmpty(_ axis: String, _ number: Int) -> Bool {
        let vertical = axis == "column"
        guard (0..<(vertical ? map.cols : map.rows)).contains(number) else { return false }
        return !spots.values.contains {
          $0.board == spot.board && (vertical ? $0.index % map.cols : $0.index / map.cols) == number
        }
      }
      func samePosition(_ other: Spot) -> Bool {
        let width = game.boards[other.board].cols
        return row == other.index / width && col == other.index % width
      }
      func compass(_ direction: String, from index: Int, to end: Int) -> Bool {
        let dr = end / map.cols - index / map.cols, dc = end % map.cols - index % map.cols
        return ClueOffset.compass(direction, rows: dr, columns: dc)
      }
      func otherFloor(_ position: Spot) -> Int? {
        let name = CaseRules.normalized(game.boards[position.board].name)
        return grammar.match(name, CaseRules.floorNumber).flatMap { Int($0.1) }
      }
      // The relative subject must satisfy every modifier at the same square.
      func relativeSubject(_ description: String, at other: Spot) -> Bool? {
        guard let name = map.cells[other.index].placed, let member = game.people.first(where: { $0.key == name })
        else { return nil }
        var detail = description, eligibleSubject = true
        if let named = grammar.match(description, #/(.+?) was (.+)/#) {
          if let known = target(String(named.1)) {
            eligibleSubject = known.board == other.board && known.index == other.index
          } else if !["someone", "a man", "a woman"].contains(named.1) { return nil }
          detail = (named.1 == "a man" || named.1 == "a woman" ? String(named.1) : "someone") + " " + named.2
        }
        if let known = target(detail) { return known.board == other.board && known.index == other.index }
        if let holders = roleHolders(detail) {
          return holders.contains { $0.board == other.board && $0.index == other.index }
        }
        guard let subject = grammar.match(detail, #/(someone|a person|a woman|a man|a male suspect|a female suspect|a noble woman|nobles)(?: (?:who was )?(.+))?/#) else { return nil }
        if subject.1 == "a noble woman" || subject.1 == "nobles" {
          guard !member.role.isEmpty else { return nil }
          if member.role.lowercased() != "noble" { eligibleSubject = false }
        }
        if !["someone", "a person", "nobles"].contains(subject.1) {
          guard let pronoun = Self.subjectPronoun(member) else { return nil }
          if (pronoun == "he") != (subject.1 == "a man" || subject.1 == "a male suspect") { eligibleSubject = false }
          if subject.1.hasSuffix("suspect") && member.victim == true { eligibleSubject = false }
        }
        guard let rest = subject.2 else { return eligibleSubject }
        guard let result = relativeModifier(rest, at: other) else { return nil }
        return eligibleSubject && result
      }
      func relativeModifier(_ rest: Substring, at other: Spot) -> Bool? {
        if rest == "in another room" { return !room.contains(other.index) }
        if rest == "on a glyph square" {
          guard map.cells.contains(where: { $0.corner == .ra || $0.corner == .anubis }) else { return nil }
          let mark = map.cells[other.index].corner
          return mark == .ra || mark == .anubis
        }
        if let object = rest.wholeMatch(of: #/beside (.+)/#),
          let feature = CaseRules.object(String(object.1)), map.cells.contains(where: { matches($0, feature) }) {
          return besideObject(other, feature)
        }
        if rest == "sitting in a chair" { return locationMatch("in a chair", at: other) }
        if let alone = rest.wholeMatch(of: #/alone(?: in (.+))?/#) {
          let space = area(other)
          if let place = alone.1, place != "a room" {
            guard let inside = locationMatch("in " + place, at: other) else { return nil }
            if !inside { return false }
          }
          return !spots.values.contains {
            $0.board == spot.board && $0.index != other.index && space.contains($0.index)
          }
        }
        if let inside = rest.wholeMatch(of: #/inside (.+)/#) { return locationMatch("in " + inside.1, at: other) }
        return locationMatch(String(rest), at: other)
      }
      func relativeStatement(_ text: String) -> Bool? {
        if let neighbors = CaseRules.emptyNeighbor(text, on: map) {
          let targets = neighbors.filter { room.contains($0.key) }
          guard targets.count <= 1 else { return nil }
          guard let target = targets.first?.value else { return false }
          return !spots.values.contains { $0.board == spot.board && area($0).contains(target) }
        }
        if let m = grammar.match(text, #/the (row|column) directly (above|below|east of|west of) (?:him|her) was empty/#) {
          let column = m.1 == "column"
          guard column == m.2.hasSuffix(" of") else { return nil }
          let step = (m.2 == "above" || m.2 == "west of") ? -1 : 1
          return lineEmpty(String(m.1), (column ? col : row) + step)
        }
        if let m = grammar.match(text, #/to (?:his|her) (west|east) the next (\w+) columns were empty/#),
          let n = CaseRules.number(String(m.2)), (1...map.cols).contains(n) {
          return (1...n).allSatisfy { lineEmpty("column", col + (m.1 == "west" ? -$0 : $0)) }
        }
        if grammar.match(text, #/both columns adjacent to (?:him|her) were empty/#) != nil {
          return lineEmpty("column", col - 1) && lineEmpty("column", col + 1)
        }
        if text == "the adjacent column was empty" && map.cols > 1 && (col == 0 || col == map.cols - 1) {
          return lineEmpty("column", col == 0 ? 1 : col - 1)
        }
        if let m = grammar.match(text, #/the (top and bottom|two bottom) rows of (?:his|her) grid were empty/#) {
          return map.rows >= 2 && lineEmpty("row", map.rows - 1)
            && lineEmpty("row", m.1 == "two bottom" ? map.rows - 2 : 0)
        }
        if let m = grammar.match(text, #/(?:the other (row|column)|the one (?:he|she) (?:wasn t|was not) in) was empty/#) {
          let opening = CaseRules.normalized(person.clue)
          let options = ["row", "column"].filter { opening.contains("first or last " + $0) || opening.contains("top or bottom " + $0) }
          guard let axis = m.1.map(String.init) ?? (options.count == 1 ? options.first : nil) else { return nil }
          guard opening.contains("first or last " + axis) || opening.contains("top or bottom " + axis) else { return nil }
          let initial = axis == "row" ? row : col, last = (axis == "row" ? map.rows : map.cols) - 1
          return (initial == 0 || initial == last) && lineEmpty(axis, initial == 0 ? last : 0)
        }
        if let m = grammar.match(text, #/(?:he|she) and (.+) were (?:on|in) different (?:cities|grids) in the same position/#),
          let other = target(String(m.1)) {
          return other.board != spot.board && samePosition(other)
        }
        if grammar.match(text, #/(?:no one was in the same position in the other city|the square at the same position in the other house was not occupied)/#) != nil,
          game.boards.count == 2 {
          return !spots.values.contains { $0.board != spot.board && samePosition($0) }
        }
        if let m = grammar.match(text, CaseRules.relativeFloor),
          let other = target(String(m.2)), let a = otherFloor(spot), let b = otherFloor(other) {
          return m.1 == "higher" ? a > b : a < b
        }
        if let m = grammar.match(text, #/(?:his|her) column was (not )?adjacent to (.+) s column/#),
          let other = target(String(m.2)), spot.board == other.board {
          return (abs(col - other.index % map.cols) == 1) == (m.1 == nil)
        }
        if let m = grammar.match(text, #/in (?:her|his) area someone was ((?:north|south)(?:east|west)?|east|west) of (?:him|her)/#) {
          return companions.contains { compass(String(m.1), from: i, to: $0.index) }
        }
        if let m = grammar.match(text, #/exactly (\w+) people were (north|south|east|west) of (?:him|her)/#),
          let n = CaseRules.number(String(m.1)) {
          return spots.values.filter {
            $0.board == spot.board && compass(String(m.2), from: i, to: $0.index)
          }.count == n
        }
        if let m = grammar.match(text, #/there was (?:at least one )?(.+?) in (?:his|her) (column|row)(?: (but it was in a different room|but not necessarily in the same area|in another room))?/#),
          let object = CaseRules.object(String(m.1)), !Feature.tasks.contains(object),
          map.cells.contains(where: { matches($0, object) }) {
          let different = m.3 == "but it was in a different room" || m.3 == "in another room"
          return map.cells.indices.contains { j in
            matches(map.cells[j], object) && (!different || !room.contains(j))
              && (m.2 == "row" ? j / map.cols == row : j % map.cols == col)
          }
        }
        if let m = grammar.match(text, #/there was (.+?) (?:in (?:his|her) column )?exactly (\w+) rows? (north|south) of (?:him|her)(?: and in the same column)?/#),
          text.contains("column"), let n = CaseRules.number(String(m.2)), n > 0, n < map.rows,
          let object = CaseRules.object(String(m.1)), map.cells.contains(where: { matches($0, object) }) {
          let j = i + (m.3 == "north" ? -n : n) * map.cols
          return map.cells.indices.contains(j) && matches(map.cells[j], object)
        }
        func check(_ displacement: String, _ description: String) -> Bool? {
          guard let offset = ClueOffset(displacement) else { return nil }
          let candidates = spots.values.filter {
            $0.board == spot.board && offset.matches($0.index / map.cols - row, $0.index % map.cols - col)
          }
          guard let other = candidates.first else {
            // A missing person contradicts only a phrase we could verify.
            if target(description) != nil || roleHolders(description) != nil { return false }
            if let subject = grammar.match(description, #/(someone|a person|a woman|a man|a male suspect|a female suspect|a noble woman|nobles)(?: (?:was )?(.+))?/#) {
              guard let modifier = subject.2 else { return false }
              return relativeModifier(modifier, at: spot).map { _ in false }
            }
            return nil
          }
          guard candidates.count == 1 else { return nil }
          return relativeSubject(description, at: other)
        }
        guard text.contains(" row") || text.contains(" column") else { return nil }
        let line = text.replacingOccurrences(of: #"\b(rows?) above "#, with: "$1 north of ", options: .regularExpression)
          .replacingOccurrences(of: #"\b(rows?) below "#, with: "$1 south of ", options: .regularExpression)
        if let m = grammar.match(line, CaseRules.pairedRows) {
          guard let a = check(String(m.2), String(m.1)), let b = check(String(m.3), String(m.1)) else { return nil }
          return a && b
        }
        if let m = grammar.match(line, #/((?:exactly )?\w+ (?:rows?|columns?) \w+) of (?:him|her) (?:(?:there was|was) )?(.+)/#) {
          return check(String(m.1), String(m.2))
        }
        if let m = grammar.match(line, #/someone ((?:exactly )?\w+ (?:rows?|columns?) \w+) of (?:him|her) was (.+)/#) {
          return check(String(m.1), "someone " + m.2)
        }
        if let m = grammar.match(line, ClueOffset.locatedPerson) {
          return check(String(m.4), "a \(m.1) \(m.2) \(m.3)")
        }
        if let m = grammar.match(line, #/(?:there was )?(.+?) (?:in the square located )?((?:exactly )?\w+ (?:rows?|columns?) \w+(?: and \w+ (?:rows?|columns?) \w+)?) of (?:him|her)(?: who was (.+))?/#) {
          let name = m.1.hasSuffix(" was") ? String(m.1.dropLast(4)) : String(m.1)
          // Preserve the existing pronoun link to a subsequent sentence.
          if (name == "a woman" || name == "a man") && m.3 == nil && m.2.contains("one row") && !m.2.contains(" and ") { return nil }
          return check(String(m.2), name + (m.3.map { " " + $0 } ?? ""))
        }
        return nil
      }
      func evaluate(_ condition: String) -> Bool? {
        if let service = rules.plateRules {
          if condition == "beside a plate" { return !service.plates[i].isEmpty }
          if condition == "beside a plate and sitting at a table" {
            return !service.plates[i].isEmpty && cell.feature == .chair && !service.tables[i].isEmpty
          }
          if condition == "the only customer beside this type of sushi" {
            guard !service.chefs.contains(person.key) else { return false }
            return service.plates[i].contains { type in
              !spots.contains { key, other in
                key != person.key && !service.chefs.contains(key) && service.plates[other.index].contains(type)
              }
            }
          }
        }
        if let m = grammar.match(condition, #/(?:in|on) (.+) in its (top|bottom) row/#),
          let places = placeSet(String(m.1)) {
          return inside(places, spot) && (m.2 == "top" ? room.min() : room.max()).map { $0 / map.cols == row } == true
        }
        if game.boards.count > 1,
          let m = grammar.match(condition, #/in the (top|bottom) (left|right) corner of (.+)/#),
          let places = placeSet(String(m.3)) {
          let columns = room.map { $0 % map.cols }
          return inside(places, spot) && (m.1 == "top" ? room.min() : room.max()).map { $0 / map.cols == row } == true
            && (m.2 == "left" ? columns.min() : columns.max()) == col
        }
        if let m = grammar.match(condition, #/in a corner of the grid in (.+)/#),
          let places = placeSet(String(m.1)), places.allSatisfy({ $0.label == nil }) {
          return inside(places, spot) && (row == 0 || row == map.rows - 1) && (col == 0 || col == map.cols - 1)
        }
        if let outdoors, condition == "inside" || condition == "outside" {
          return outdoors.cells.contains(i) == (condition == "outside")
        }
        if let m = grammar.match(condition, #/higher on the mountain than every other (man|woman)/#) {
          return evaluate("north of every other " + m.1)
        }
        if let ships, !ships.decks.isEmpty {
          if condition.hasPrefix("on "), let deck = ships.decks[String(condition.dropFirst(3))] {
            return deck.contains(i)
          }
          if condition.hasPrefix("beside "), let deck = ships.decks[String(condition.dropFirst(7))] {
            return !deck.contains(i) && (0..<4).contains { map.neighbor(i,$0).map(deck.contains) == true }
          }
          if let m = grammar.match(condition, #/south of someone who was on (.+)/#), let deck = ships.decks[String(m.1)] {
            return deck.contains { map.cells[$0].placed != nil && $0 / map.cols < row }
          }
        }
        if condition == "sitting" || condition == "standing" {
          guard game.boards.contains(where: { $0.cells.contains { Self.seats.contains($0.feature) } }) else { return nil }
          if cell.feature == .bed { return nil }
          return Self.seats.contains(cell.feature) == (condition == "sitting")
        }
        if condition.hasPrefix("standing on ") {
          return evaluate(String(condition.dropFirst("standing ".count)))
        }
        if condition == "in the last remaining position", person.victim == true {
          return partner != nil
        }
        if let position = grammar.match(condition, CaseRules.objectSide),
          let item = clueObject(String(position.1)),
          map.cells.contains(where: { matches($0, item) }) {
          return map.isBeside(item, at: i, from: String(position.2), spans: spans[spot.board])
        }
        if let parts = grammar.match(condition, #/(.+?) (?:and )?(?:was )?(sitting in a chair|beside (?:a |an |the ).+)/#),
          parts.1.hasPrefix("sitting in ") || parts.1.hasPrefix("at ") || parts.1.hasPrefix("beside "),
          !condition.contains(" with "), !condition.contains(" or "),
          let a = evaluate(String(parts.1)), let b = evaluate(String(parts.2)) {
          return a && b
        }
        if let both = grammar.match(condition, #/(.+?) and not ((?:sitting |beside |in |on ).+)/#),
          !condition.contains(" or "), let a = evaluate(String(both.1)), let b = evaluate(String(both.2)) {
          return a && !b
        }
        if let combo = grammar.match(condition, #/((?:sitting in|beside|inside|on) .+?) (in|on) (.+)/#),
          !condition.contains(" with "), !condition.contains(" or "),
          let regions = placeSet(String(combo.3)), let first = evaluate(String(combo.1)) {
          return first && inside(regions, spot)
        }
        if let with = grammar.match(condition, #/((?:alone )?with .+?) (in|on) (.+)/#),
          !with.1.contains("who "), let places = placeSet(String(with.3)),
          let first = evaluate(String(with.1)) {
          return first && inside(places, spot)
        }
        if let named = grammar.match(condition, #/(?:in|on|at) (.+?) (alone )?with (.+)/#),
          let places = placeSet(String(named.1)), let others = evaluate((named.2 == nil ? "with " : "alone with ") + named.3) {
          return inside(places, spot) && others
        }
        if let corner = grammar.match(condition, #/in a corner of (.+)/#),
          let places = placeSet(String(corner.1)), let atCorner = evaluate("in a corner") {
          return atCorner && inside(places, spot)
        }
        if let only = grammar.match(condition, #/the only person (?:sitting )?(?:on|in) (.+?) in (any|either) (.+)/#),
          let feature = clueObject(String(only.1)), let places = placeSet(String(only.2) + " " + only.3),
          game.boards.contains(where: { $0.cells.contains { matches($0, feature) } }) {
          let occupants = spots.filter { _, p in
            inside(places, p) && matches(game.boards[p.board].cells[p.index], feature)
          }
          return occupants.count == 1 && occupants[person.key] != nil
        }
        if let query = grammar.match(condition, #/(the only (?:person|woman|man) )?(?:in|on|at) (.+)/#),
          !["on a ship", "on an island", "on a dock", "on land", "in water", "in the water", "at sea"].contains(condition),
          let places = placeSet(String(query.2)),
          clueObject(String(query.2)).map({ f in !game.boards.contains { $0.cells.contains { matches($0, f) } } }) ?? true {
          guard inside(places, spot) else { return false }
          guard let restrict = query.1 else { return true }
          for other in game.people where other.key != person.key {
            guard let position = spots[other.key], inside(places, position) else { continue }
            if restrict == "the only person " { return false }
            guard let pronoun = Self.subjectPronoun(other) else { return nil }
            if pronoun == (restrict == "the only woman " ? "she" : "he") { return false }
          }
          return true
        }
        if let m = grammar.match(condition, #/in the same (position|column) as (.+?)(?: on another (floor|train car))?/#),
          let other = target(String(m.2)) {
          if m.3 != nil && other.board == spot.board { return false }
          if m.1 == "column" {
            guard m.3 != nil else { return other.board == spot.board ? col == other.index % map.cols : nil }
            return col == other.index % game.boards[other.board].cols
          }
          return samePosition(other)
        }
        if let m = grammar.match(condition, CaseRules.alignedFloor),
          let other = target(String(m.2)), let a = otherFloor(spot), let b = otherFloor(other) {
          return samePosition(other) && (m.1 == "lower" ? a < b : a > b)
        }
        if let names = CaseRules.sharedGridNames(condition, in: game) {
          let others = names.compactMap(target)
          guard others.count == names.count else { return nil }
          return others.allSatisfy { $0.board == spot.board }
        }
        if let m = grammar.match(condition, #/in (?:the )?(.+) of (?:his|her|their) (?:grid|floor|car|train car)/#),
          m.1.wholeMatch(of: #/(?:\w+(?: or \w+)? (?:row|column)|(?:top|bottom) (?:left|right) corner|center square)/#) != nil {
          return evaluate("in the " + m.1)
        }
        if let m = grammar.match(condition, #/in the (top|bottom) (left|right) corner/#) {
          return row == (m.1 == "top" ? 0 : map.rows-1) && col == (m.2 == "left" ? 0 : map.cols-1)
        }
        if condition == "in the center square" {
          return 2 * row + 1 == map.rows && 2 * col + 1 == map.cols
        }
        if grammar.match(condition, #/in the center square of (?:his|her) (?:room|area)/#) != nil {
          let columns = room.map { $0 % map.cols }
          guard let first = room.min(), let last = room.max(), let left = columns.min(),
            let right = columns.max(), room.count == (last / map.cols - first / map.cols + 1) * (right - left + 1)
          else { return nil }
          return 2 * row == first / map.cols + last / map.cols && 2 * col == left + right
        }
        if let m = grammar.match(condition, #/in its (top|bottom) row/#) {
          return evaluate("in the \(m.1) row of their area")
        }
        if condition == "in the northmost row" { return row == 0 }
        if condition == "in the southmost row" { return row == map.rows - 1 }
        if let m = grammar.match(condition, #/in the (top|bottom) row of the (.+ car)/#),
          game.boards.contains(where: { CaseRules.normalized($0.name) == m.2 }) {
          return CaseRules.normalized(map.name) == m.2 && row == (m.1 == "top" ? 0 : map.rows - 1)
        }
        if let m = grammar.match(condition, #/(?:exactly )?(\w+) (rows?|columns?) (north|south|west|east) of an empty (row|column)/#),
          m.2.hasPrefix(m.4), let offset = ClueOffset("\(m.1) \(m.2) \(m.3)") {
          guard abs(offset.rows ?? 0) <= map.rows, abs(offset.columns ?? 0) <= map.cols else { return nil }
          return m.4 == "row" ? lineEmpty("row", row - (offset.rows ?? 0))
            : lineEmpty("column", col - (offset.columns ?? 0))
        }
        if condition == "adjacent to both empty columns" {
          return lineEmpty("column", col-1) && lineEmpty("column", col+1)
            && (0..<map.cols).filter({ lineEmpty("column", $0) }).count == 2
        }
        if let m = grammar.match(condition, #/(more than|at least|exactly) (\w+) (rows?|columns?) away from (.+)/#),
          let n = CaseRules.number(String(m.2)), let other = target(String(m.4)), other.board == spot.board {
          let distance = m.3.hasPrefix("row") ? abs(row - other.index / map.cols) : abs(col - other.index % map.cols)
          return m.1 == "more than" ? distance > n : m.1 == "at least" ? distance >= n : distance == n
        }
        if let m = grammar.match(condition, #/in the same diagonal(?: line)? as either (.+) or (.+)/#),
          let a = evaluate("in the same diagonal as " + m.1), let b = evaluate("in the same diagonal as " + m.2) {
          return a != b
        }
        if let m = grammar.match(condition, #/beside (.+?) directly (north|south|west|east|north or south|east or west) of it/#),
          let item = CaseRules.object(String(m.1)), !item.edge, !Feature.tasks.contains(item),
          map.cells.contains(where: { matches($0, item) }) {
          let span = spans[spot.board].first { $0.cells.contains(i) }
          return ["south", "west", "north", "east"].enumerated().contains { side, direction in
            guard m.2.contains(direction), let j = map.neighbor(i, side),
              !cell.dividesRoom(side), !map.cells[j].dividesRoom((side + 2) % 4),
              span?.cells.contains(j) != true, !(item == .carpet && cell.hasCarpet) else { return false }
            return matches(map.cells[j], item)
          }
        }
        if let m = grammar.match(condition, #/in the same (row|column|row or column) as (.+?)((?: in (?:his|her) room)?)/#),
          (m.1 == "row or column" || !m.3.isEmpty), let object = CaseRules.object(String(m.2)),
          !Feature.tasks.contains(object), map.cells.contains(where: { matches($0, object) }) {
          return map.cells.indices.contains { j in
            matches(map.cells[j], object) && (m.3.isEmpty || room.contains(j))
              && ((m.1.contains("row") && j / map.cols == row) || (m.1.contains("column") && j % map.cols == col))
          }
        }
        if let m = grammar.match(condition, #/in the same (row|column) and in the same room as (.+)/#) {
          return evaluate("in the same \(m.1) as \(m.2) in the same room")
        }
        if let m = grammar.match(condition, #/in the same room as (.+) in the same (row|column)/#) {
          return evaluate("in the same \(m.2) as \(m.1) in the same room")
        }
        if let m = grammar.match(condition, #/at least (\w+) rows? (north|south) of (.+) and in the same column/#),
          let n = CaseRules.number(String(m.1)), n > 0, let item = CaseRules.object(String(m.3)),
          map.cells.contains(where: { matches($0, item) }) {
          return map.cells.indices.contains { j in
            matches(map.cells[j], item) && j % map.cols == col
              && (m.2 == "north" ? j / map.cols - row : row - j / map.cols) >= n
          }
        }
        if let m = grammar.match(condition, #/((?:exactly )?\w+ (?:rows?|columns?) \w+) of (.+?) (?:and )?in (the same|a different|another) (?:area|room)/#),
          let offset = ClueOffset(String(m.1)), let other = target(String(m.2)), other.board == spot.board {
          return room.contains(other.index) == (m.3 == "the same")
            && offset.matches(row - other.index / map.cols, col - other.index % map.cols)
        }
        if let m = grammar.match(condition, #/(.+?) (?:and |who was )?on the same (grid|train car|island)/#),
          let ref = m.1.wholeMatch(of: #/.+? of (.+)/#), let other = target(String(ref.1)) {
          guard other.board == spot.board else { return false }
          if m.2 == "island" {
            guard let isIsland = locationMatch("on an island", at: spot) else { return nil }
            if !isIsland || !room.contains(other.index) { return false }
          }
          return evaluate(String(m.1))
        }
        if let m = grammar.match(condition, #/((?:north|south)(?:east|west)?|east|west) of everyone else in that area/#) {
          return !companions.isEmpty && companions.allSatisfy { compass(String(m.1), from: $0.index, to: i) }
        }
        if let m = grammar.match(condition, #/((?:north|south)(?:east|west)?|east|west) of every (?:other )?(knight|noble|villager|woman|man)(?: and every (?:other )?(noble|knight|villager))?/#) {
          var found = false
          for other in game.people where other.key != person.key {
            guard let p = spots[other.key], p.board == spot.board else { return nil }
            if m.2 == "woman" || m.2 == "man" {
              guard m.3 == nil else { return nil }
              if compass(String(m.1), from: p.index, to: i) { continue }
              guard let pronoun = Self.subjectPronoun(other) else { return nil }
              if (pronoun == "she") == (m.2 == "woman") { return false }
            } else {
              guard !other.role.isEmpty else { return nil }
              let role = other.role.lowercased()
              if role == m.2 || role == (m.3 ?? "") {
                found = true
                if !compass(String(m.1), from: p.index, to: i) { return false }
              }
            }
          }
          return found || m.2 == "woman" || m.2 == "man" ? true : nil
        }
        if condition == "the northernmost person with a task" || condition == "north of everyone else with a task" {
          let workers = spots.values.filter { $0.board == spot.board && map.cells[$0.index].corner.map(Feature.tasks.contains) == true }
          guard !workers.isEmpty else { return nil }
          if condition.hasPrefix("the ") && !workers.contains(where: { $0.index == i }) { return false }
          return workers.allSatisfy { $0.index == i || row < $0.index / map.cols }
        }
        if let m = grammar.match(condition, #/((?:exactly )?\w+ (?:rows?|columns?) \w+|(?:north|south)(?:east|west)?|east|west) of the only person (?:sitting )?((?:in|on) .+)/#) {
          guard game.boards.count == 1 else { return nil }
          let tests = spots.values.map { ($0, locationMatch(String(m.2), at: $0)) }
          guard !tests.contains(where: { $0.1 == nil }) else { return nil }
          let people = tests.filter { $0.1 == true }.map { $0.0 }
          guard let only = people.first, only.board == spot.board else { return false }
          guard people.count == 1 else { return false }
          if let displacement = ClueOffset(String(m.1)) {
            return displacement.matches(row - only.index / map.cols, col - only.index % map.cols)
          }
          guard !m.1.contains(" ") else { return nil }
          return compass(String(m.1), from: only.index, to: i)
        }
        if let only = grammar.match(condition, #/the only (person|woman|man) (.+)/#) {
          let predicate = String(only.2)
          if let place = grammar.match(predicate, #/(?:in|on|at) (.+)/#),
            game.boards.count == 1, regionLabels(String(place.1)).count == 1,
            CaseRules.object(String(place.1)) == nil {
            let label = regionLabels(String(place.1))[0]
            guard room.contains(map.labelCell(label)) else { return false }
            let checks = companions.map { witness($0, String(only.1), "") }
            return checks.contains(true) ? false : checks.contains(nil) ? nil : true
          }
          if let local = grammar.match(predicate, #/(beside .+) in (?:his|her|their) (?:room|area)/#) {
            guard let valid = witness(spot, "person", String(local.1)) else { return nil }
            let checks = companions.map { witness($0, String(only.1), String(local.1)) }
            return checks.contains(nil) ? nil : valid && !checks.contains(true)
          }
          if predicate.hasPrefix("not ") || predicate == "in a corner of any area" {
            let requirement = predicate == "in a corner of any area" ? "in a corner" : predicate
            guard let valid = witness(spot, "person", requirement) else { return nil }
            let checks = spots.filter { $0.key != person.key }.map { witness($0.value, String(only.1), requirement) }
            return checks.contains(nil) ? nil : valid && !checks.contains(true)
          }
        }
        if let pair = grammar.match(condition, #/(alone )?with (.+?) (in|on) (?:the )?(.+)/#),
          regionLabels(String(pair.4)).count == 1, let other = target(String(pair.2)) {
          let label = regionLabels(String(pair.4))[0]
          return room.contains(map.labelCell(label)) && other.board == spot.board
            && other.index != i && room.contains(other.index) && (pair.1 == nil || companions.count == 1)
        }
        if let either = grammar.match(condition, #/with (?:either )?(.+?) or (.+)/#) {
          guard let a = evaluate("with " + either.1), let b = evaluate("with " + either.2) else { return nil }
          return condition.hasPrefix("with either ") ? a != b : a || b
        }
        if let total = grammar.match(condition, CaseRules.glyphCount),
          let n = CaseRules.number(String(total.1)), !rules.glyphs.isEmpty {
          let marked = spots.values.filter { position in
            let feature = game.boards[position.board].cells[position.index].corner
            return feature == .anubis || feature == .ra
          }
          return marked.count == n && (cell.corner == .anubis || cell.corner == .ra)
        }
        if let named = grammar.match(condition, #/at (.+)/#),
          regionLabels(String(named.1)).count == 1 {
          return locationMatch("in " + named.1, at: spot)
        }
        if let pair = alternative(condition) {
          guard let a = evaluate(pair.0), let b = evaluate(pair.1) else { return nil }
          return condition.contains("either ") ? a != b : a || b
        }
        if let both = grammar.match(condition, #/((?:beside |next to |in |on |alone\b|(?:north|south|east|west) of ).*?) and (?:(he|she) was )?((?:alone\b|beside |next to |in front of |on |(?:north|south|east|west) of ).*)/#),
          !condition.contains(" or "), !condition.contains(" with ") {
          if let explicit = both.2, Self.subjectPronoun(person) != String(explicit) { return nil }
          guard let a = evaluate(String(both.1)), let b = evaluate(String(both.3)) else { return nil }
          return a && b
        }
        if let statement = grammar.match(condition, #/(?:on|in) the same diagonal(?: line)? as (.+)/#) {
          guard let other = target(String(statement.1)), other.board == spot.board,
            other.index != i else { return nil }
          return abs(row - other.index / map.cols) == abs(col - other.index % map.cols)
        }
        if let offset = grammar.match(condition, #/(?:exactly )?(\w+ (?:rows?|columns?) (?:north|south|east|west)) and (\w+ (?:rows?|columns?) (?:north|south|east|west)) of (.+)/#),
          let other = target(String(offset.3)), other.board == spot.board,
          offset.1.contains(" row") != offset.2.contains(" row") {
          guard let a = evaluate("\(offset.1) of \(offset.3)"),
            let b = evaluate("\(offset.2) of \(offset.3)") else { return nil }
          return a && b
        }
        if let pair = grammar.match(condition, #/((?:north|south)(?:east|west)?|east|west) of (?:both )?(.+) and (.+)/#),
          let a = target(String(pair.2)), let b = target(String(pair.3)),
          a.board == spot.board, b.board == spot.board {
          guard let first = evaluate("\(pair.1) of \(pair.2)"),
            let second = evaluate("\(pair.1) of \(pair.3)") else { return nil }
          return first && second
        }
        if let named = grammar.match(condition, #/(?:in|on) the same grid as (.+)/#),
          let other = target(String(named.1)) { return other.board == spot.board }
        if condition == "on the border of the grid" {
          return row == 0 || col == 0 || row == map.rows - 1 || col == map.cols - 1
        }
        if condition == "in one of the four corners of the grid" {
          return evaluate("in one of the four corners")
        }
        if let edge = grammar.match(condition, #/in (?:the )?(top|bottom) row of (?:his|her|their) (?:room|area)/#) {
          let limit = edge.1 == "top" ? room.min() : room.max()
          return limit.map { $0 / map.cols == row }
        }
        if let corner = grammar.match(condition, #/in a corner of (.+)/#),
          regionLabels(String(corner.1)).count == 1,
          let inside = locationMatch("in " + corner.1, at: spot) {
          return inside && evaluate("in a corner") == true
        }
        if let object = grammar.match(condition, #/(the only person )?inside (.+)/#),
          clueObject(String(object.2)) != nil {
          return evaluate(String(object.1 ?? "") + "in " + object.2)
        }
        if let glyph = grammar.match(condition, #/(on|beside) a glyph square/#) {
          let marks: Set<Feature> = [.ra, .anubis]
          guard map.cells.contains(where: { $0.corner.map(marks.contains) == true }) else { return nil }
          if glyph.1 == "on" { return cell.corner.map(marks.contains) == true }
          return (0..<4).contains { side in
            guard let j = map.neighbor(i, side), !cell.dividesRoom(side),
              !map.cells[j].dividesRoom((side + 2) % 4) else { return false }
            return map.cells[j].corner.map(marks.contains) == true
          }
        }
        if condition == "beside the border of his area" || condition == "beside the border of her area" {
          return (0..<4).contains { side in
            guard let j = map.neighbor(i, side) else { return true }
            return cell.dividesRoom(side) || !room.contains(j)
          }
        }
        if condition == "beside exactly two of the same object or animal" {
          return map.besideMatchingPair(i)
        }
        if condition == "beside an empty car" {
          let cars = spans[spot.board].filter { $0.kind == .car }
          guard !cars.isEmpty else { return nil }
          return cars.contains { car in
            car.cells.allSatisfy { map.cells[$0].placed == nil } && (0..<4).contains { side in
              guard let j = map.neighbor(i,side) else { return false }
              return car.cells.contains(j) && !cell.dividesRoom(side) && !map.cells[j].dividesRoom((side+2)%4)
            }
          }
        }
        if grammar.match(condition, #/(?:directly )?beside an empty (?:area|room)/#) != nil,
          map.labels?.isEmpty == false {
          return (0..<4).contains { side in
            guard let j = map.neighbor(i,side), !room.contains(j), map.cells[j].feature != .outside else { return false }
            let next = map.room(containing: j)
            return !next.contains { map.cells[$0].placed != nil }
          }
        }
        if let m = grammar.match(condition, #/beside (\w+) s (?:area|room)/#), let other = target(String(m.1)), other.board == spot.board {
          let next = area(other)
          return !next.contains(i) && (0..<4).contains { map.neighbor(i,$0).map(next.contains) == true }
        }
        if let m = grammar.match(condition, #/the only person inside any (.+)/#),
          let places = placeSet("any " + m.1) {
          return inside(places,spot) && spots.values.filter { inside(places,$0) }.count == 1
        }
        if let m = grammar.match(condition, #/beside (?:a|the) (.+)/#), clueObject(String(m.1)) == nil,
          let places = placeSet("a " + m.1) {
          return !inside(places,spot) && (0..<4).contains { side in
            guard let j = map.neighbor(i,side) else { return false }
            return inside(places,Spot(board:spot.board,index:j))
          }
        }
        if condition == "beside any wall" { return evaluate("beside a wall") }
        if let only = grammar.match(condition, #/the only person in front of (?:a|the) (window|door)/#) {
          let opening: Feature = only.1 == "window" ? .window : .door
          guard game.boards.contains(where: { board in board.cells.contains { $0.edges.values.contains(opening) } })
          else { return nil }
          return cell.edges.values.contains(opening) && !spots.contains { key, other in
            key != person.key && game.boards[other.board].cells[other.index].edges.values.contains(opening)
          }
        }
        if let pair = grammar.match(condition, #/(alone )?(?:in|on|at) (.+?) (alone )?with (.+)/#),
          pair.1 == nil || pair.3 == nil {
          let place = String(pair.2)
          let only = pair.1 != nil || pair.3 != nil
          if !["a room", "an area", "the room", "the area"].contains(place) {
            if game.boards.count > 1, let places = placeSet(place), !inside(places, spot) { return false }
            let labels = regionLabels(place)
            guard labels.count == 1 else { reason = "Unclear area"; return nil }
            guard room.contains(map.labelCell(labels[0])) else { return false }
          }
          return evaluate((only ? "alone with " : "with ") + pair.4)
        }
        if ["alone", "alone in the area", "alone in the room"].contains(condition) {
          return companions.isEmpty
        }
        if let alone = grammar.match(condition, #/alone (?:either )?((?:in|on|at) .+)/#),
          !alone.1.contains(" with "), !alone.1.contains(" and ") {
          guard let result = evaluate(String(alone.1)) else { return nil }
          return companions.isEmpty && result
        }
        if let group = grammar.match(condition, #/(alone )?with (?:exactly )?(\w+) (?:other )?(people|suspects|women|men|woman|man)/#),
          let count = CaseRules.number(String(group.2)) {
          if group.1 != nil && companions.count != count { return false }
          if group.3 == "people" { return companions.count == count }
          if group.3 == "suspects" {
            guard victims.count == 1 else { return nil }
            return companions.filter { map.cells[$0.index].placed != victims[0].key }.count == count
          }
          let expected = group.3.hasPrefix("w") ? "she" : "he"
          let known = game.people.compactMap { other -> String? in
            guard let position = spots[other.key], position.board == spot.board,
              position.index != i, room.contains(position.index) else { return nil }
            return Self.subjectPronoun(other)
          }
          let matches = known.filter { $0 == expected }.count
          if matches > count || matches + companions.count - known.count < count { return false }
          guard known.count == companions.count else {
            reason = "An occupant’s clue has no clear pronoun"
            return nil
          }
          return true
        }
        if let pair = grammar.match(condition, #/(alone )?with (.+?) and (.+)/#),
          let first = target(String(pair.2)), let second = target(String(pair.3)),
          first.board != second.board || first.index != second.index {
          return (pair.1 == nil || companions.count == 2) && [first, second].allSatisfy {
            $0.board == spot.board && $0.index != i && room.contains($0.index)
          }
        }
        if condition.hasPrefix("with ") || condition.hasPrefix("alone with ") {
          if let result = sharedCompany(condition) { return result }
          if let result = company(condition) { return result }
        }
        if condition == "on a scooter" {
          guard map.cells.contains(where: { $0.feature == .bicycle }) else { return nil }
          return cell.feature == .bicycle
        }
        // "Alone with X and Y" lists two distinct companions. The unique
        // seated person is identified across the whole puzzle.
        if let pair = grammar.match(condition, #/alone with a (man|woman) and the only (woman|man) sitting in a chair/#),
          pair.1 != pair.2 {
          guard companions.count == 2 else { return false }
          let seatedPronoun = pair.2 == "woman" ? "she" : "he"
          var seated = [String]()
          var others = [String]()
          for other in game.people {
            guard let position = spots[other.key] else { continue }
            let nearby = other.key != person.key && position.board == spot.board && room.contains(position.index)
            let sitting = game.boards[position.board].cells[position.index].feature == .chair
            guard nearby || sitting else { continue }
            guard let pronoun = Self.subjectPronoun(other) else {
              reason = "Check the other person’s pronoun"
              return nil
            }
            if sitting && pronoun == seatedPronoun { seated.append(other.key) }
            if nearby && pronoun == seatedPronoun { others.append(other.key) }
          }
          return seated.count == 1 && seated == others
        }
        if condition == "inside a vehicle" || condition == "in a vehicle" {
          return CaseRules.roadVehicles.contains(cell.feature)
        }
        if let match = grammar.match(condition, CaseRules.vehicleSeat) {
          guard let vehicle = clueObject(String(match.3)) else { return nil }
          let kinds = [vehicle]
          let front = match.2 == "front"
          reason = "Check vehicle direction"
          guard let correct = seat(spot, in: kinds, front: front) else { return nil }
          guard correct, match.1 != nil else { return correct }
          let others = spots.filter { $0.key != person.key }.map { seat($0.value, in: kinds, front: front) }
          if others.contains(true) { return false }
          return others.contains(nil) ? nil : true
        }
        if condition == "in the driver s seat of a car or a bus" {
          reason = "Check vehicle direction"
          return seat(spot, in: [.car, .bus], front: true)
        }
        if !paint.isEmpty, let color = grammar.match(condition, #/(?:in|inside) (?:a|the) (\w+) car/#),
          let expected = RaceColor(rawValue: String(color.1)) {
          return paint[i] == expected
        }
        if dragonBoats {
          if let m = grammar.match(condition, #/on a dragon boat and ((?:north|south)(?:east|west) of .+)/#),
            let aboard = evaluate("on a dragon boat"), let relative = evaluate(String(m.1)) {
            return aboard && relative
          }
          if ["on a dragon boat", "on the rowboat", "on either a dragon boat or the rowboat"].contains(condition) {
            guard boatSizes.contains(2), boatSizes.contains(where: { $0 > 2 }) else { return nil }
            guard cell.feature == .boat else { return false }
            guard let span = spans[spot.board].first(where: { $0.kind == .boat && $0.cells.contains(i) }) else { return nil }
            if condition == "on a dragon boat" { return span.cells.count > 2 }
            if condition == "on the rowboat" { return span.cells.count == 2 }
            return span.cells.count >= 2
          }
        }
        if condition == "on a dragon boat on its westernmost seat" {
          guard cell.feature == .boat else { return false }
          guard let boat = spans[spot.board].first(where: { $0.cells.contains(i) }) else {
            reason = "Check boat length"
            return nil
          }
          return boat.cells.count > 2 && boat.cells.allSatisfy { $0 % map.cols >= col }
        }
        if let glyph = grammar.match(condition, #/on (?:a|the) glyph of (anubis|ra)/#) {
          return cell.corner == (glyph.1 == "ra" ? .ra : .anubis)
        }
        if let same = grammar.match(condition, #/in the same square as (.+)/#),
          let item = clueObject(String(same.1)), map.cells.contains(where: { matches($0, item) }) {
          return matches(cell, item)
        }
        if let named = grammar.match(condition, #/beside (.+?) (?:on|in) (?:the )?(.+)/#),
          let item = clueObject(String(named.1)), let places = placeSet(String(named.2)), !places.isEmpty,
          map.cells.contains(where: { matches($0, item) }) {
          return inside(places, spot) && besideObject(spot, item)
        }
        if let match = BoundaryClue(condition) { return match.matches(map, at: i, room: room) }
        if let named = grammar.match(condition, #/in (.+?) (?:and )?((?:beside|next to) .+)/#) {
          let labels = regionLabels(String(named.1))
          guard labels.count == 1 else { reason = "Unclear area"; return nil }
          guard room.contains(map.labelCell(labels[0])) else { return false }
          return evaluate(String(named.2))
        }
        if let shared = grammar.match(condition, #/(?:sitting )?(?:in|on) (.+?) and so was a (woman|man) in (?:another|a different) (?:room|area)/#),
          let item = CaseRules.object(String(shared.1)) {
          guard map.cells.contains(where: { matches($0, item) }) else {
            reason = "No \(item.noun) was recognized on this grid."
            return nil
          }
          guard matches(cell, item) else { return false }
          let expected = shared.2 == "woman" ? "she" : "he"
          var unknown = false
          for other in game.people {
            guard let position = spots[other.key], position.board == spot.board,
              !room.contains(position.index), matches(map.cells[position.index], item) else { continue }
            guard let pronoun = Self.subjectPronoun(other) else { unknown = true; continue }
            if pronoun == expected { return true }
          }
          if unknown { reason = "Another occupant’s clue has no clear pronoun"; return nil }
          return false
        }
        if let list = grammar.match(condition, #/(beside|next to) any (.+ or .+)/#) {
          // Apply the sentence's negation to the whole list. A known match
          // settles the result even if another object needs review.
          var unknown = false
          for item in list.2.components(separatedBy: " or ") {
            let match = evaluate(String(list.1) + " " + item)
            if match == true { return true }
            if match == nil { unknown = true }
          }
          return unknown ? nil : false
        }
        if let axis = grammar.match(condition, #/(in (?:the )?\w+ (?:row|column)) of (?:his|her|their|the) grid/#) {
          return evaluate(String(axis.1))
        }
        if let named = grammar.match(condition, #/(.+) in (?:the )?(.+)/#),
          regionLabels(String(named.2)).count == 1,
          let match = locationMatch("in " + named.2, at: spot),
          let predicate = evaluate(String(named.1)) {
          return match && predicate
        }
        if let companion = grammar.match(condition, #/with someone (?:sitting )?(?:in|on) (.+)/#),
          let item = CaseRules.object(String(companion.1)) {
          guard map.cells.contains(where: { matches($0, item) }) else { return nil }
          return companions.contains { matches(map.cells[$0.index], item) }
        }
        if condition != "in a corner", let generic = grammar.match(condition, #/in (?:a|an) (.+)/#),
          CaseRules.object(String(generic.1)) == nil {
          let suffix = String(generic.1)
          let labels = (map.labels ?? []).filter {
            let name = CaseRules.normalized($0.text)
            return name == suffix || name.hasSuffix(" " + suffix)
          }
          if !labels.isEmpty { return labels.contains { room.contains(map.labelCell($0)) } }
        }
        if let pair = grammar.match(condition, #/either (.+?) or (.+)/#) {
          guard let a = evaluate(String(pair.1)), let b = evaluate(String(pair.2)) else { return nil }
          return a != b
        }
        if let edge = grammar.match(condition, #/in (?:the )?(top|bottom) row of (.+)/#) {
          let place = String(edge.2)
          let bounds: Set<Int>
          if ["a ship", "an island", "a dock"].contains(place) {
            guard let belongs = location("on " + place, at: spot) else {
              reason = "Check the area type"
              return nil
            }
            guard belongs else { return false }
            bounds = room
          } else {
            let labels = regionLabels(place)
            guard labels.count == 1 else { reason = "Unclear area"; return nil }
            bounds = area(Spot(board: spot.board, index: map.labelCell(labels[0])))
          }
          guard bounds.contains(i) else { return false }
          let limit = edge.1 == "top" ? bounds.min() : bounds.max()
          return limit.map { $0 / map.cols == row }
        }
        if rules.ships && ["at sea", "on land", "in the water", "in water", "on a ship",
                            "aboard a ship", "on an island", "on a dock"].contains(condition) {
          reason = "Check the area type"
          return location(condition, at: spot)
        }
        if condition == "alone on a ship", let onShip = location("on a ship", at: spot) {
          return onShip && companions.isEmpty
        }
        if let match = grammar.match(condition, #/(?:exactly )?(\w+) (rows?|columns?) (north|south|east|west) of (.+)/#),
          let distance = CaseRules.number(String(match.1)), distance > 0 {
          let vertical = match.3 == "north" || match.3 == "south"
          guard vertical == match.2.hasPrefix("row") else { return nil }
          let delta = (match.3 == "south" || match.3 == "east") ? distance : -distance
          func offsetMatches(_ other: Spot) -> Bool {
            other.board == spot.board && (vertical ? row - other.index / map.cols : col - other.index % map.cols) == delta
          }
          let reference = String(match.4)
          if let m = reference.wholeMatch(of: #/the person (?:at|in) (.+)/#), let places = placeSet(String(m.1)) {
            let occupants = spots.values.filter { inside(places,$0) }
            return occupants.count == 1 && offsetMatches(occupants[0])
          }
          if reference.hasPrefix("someone ") {
            let place = String(reference.dropFirst("someone ".count))
            let candidates = spots.values.filter(offsetMatches)
            guard !candidates.isEmpty else { return false }
            let results = candidates.map { locationMatch(place, at: $0) }
            if results.contains(true) { return true }
            if results.contains(nil) { reason = "Check the other person’s area"; return nil }
            return false
          }
          if let holders = roleHolders(reference) { return holders.contains(where: offsetMatches) }
          guard let other = target(reference), other.board == spot.board else { return nil }
          return offsetMatches(other)
        }
        if let task = CaseRules.object(condition), Feature.tasks.contains(task) {
          return cell.corner == task
        }
        if person.victim == true && condition == "alone with the murderer" {
          return partner != nil
        }
        for prefix in ["in the same area as ", "in the same room as ", "alone with ", "with "]
          where condition.hasPrefix(prefix)
        {
          let name = String(condition.dropFirst(prefix.count))
          let exclusive = prefix == "alone with "
          if ["someone", "someone else", "another person"].contains(name) {
            return exclusive ? companions.count == 1 : !companions.isEmpty
          }
          if let holders = roleHolders(name) {
            return (!exclusive || companions.count == 1) && holders.contains {
              $0.board == spot.board && $0.index != i && room.contains($0.index)
            }
          }
          guard let other = target(name) else { return nil }
          return other.board == spot.board && other.index != i && room.contains(other.index)
            && (!exclusive || companions.count == 1)
        }
        if condition == "in one of the four corners"
          || grammar.match(condition, #/in a corner of (?:the|his|her|their) grid/#) != nil {
          return (row == 0 || row == map.rows - 1) && (col == 0 || col == map.cols - 1)
        }
        if condition == "in a corner"
          || grammar.match(condition, #/in a corner of (?:the|his|her|their) (?:area|room)/#) != nil {
          func boundary(_ side: Int) -> Bool {
            guard let j = map.neighbor(i, side) else { return true }
            return !room.contains(j) || cell.dividesRoom(side)
          }
          return (boundary(0) || boundary(2)) && (boundary(1) || boundary(3))
        }
        // Apply both parts to the same object, even when several objects match.
        if let relation = grammar.match(condition, #/(?:(?:to the )?((?:north|south)(?:east|west)?|east|west) of|in the same (row|column) as) (.+?)(?: (?:and )?in (the same|another|a different) (?:room|area))?/#) {
          let name = String(relation.3)
          func fits(_ index: Int) -> Bool {
            if let qualifier = relation.4, room.contains(index) != (qualifier == "the same") {
              return false
            }
            let dr = row - index / map.cols, dc = col - index % map.cols
            if let axis = relation.2 { return axis == "row" ? dr == 0 : dc == 0 }
            guard let direction = relation.1 else { return false }
            return (!direction.contains("north") || dr < 0) && (!direction.contains("south") || dr > 0)
              && (!direction.contains("east") || dc > 0) && (!direction.contains("west") || dc < 0)
          }
          if let seated = grammar.match(name, #/someone (?:sitting )?(?:in|on) (.+)/#),
            let item = CaseRules.object(String(seated.1)) {
            return spots.values.contains {
              $0.board == spot.board && $0.index != i && fits($0.index) && matches(map.cells[$0.index], item)
            }
          }
          if name.hasPrefix("both "), let holders = roleHolders(String(name.dropFirst(5))) {
            return holders.count == 2 && holders.allSatisfy { $0.board == spot.board && fits($0.index) }
          }
          if let holders = roleHolders(name) {
            return holders.contains { $0.board == spot.board && $0.index != i && fits($0.index) }
          }
          if let other = target(name) {
            guard other.board == spot.board else {
              reason = "Direction spans different grids"
              return nil
            }
            return fits(other.index)
          }
          if let side = map.sideOfDivider(condition) { return side.contains(i) }
          guard let object = CaseRules.object(name) else {
            reason = "Unclear person or object"
            return nil
          }
          let indices = map.cells.indices.filter { matches(map.cells[$0], object) }
          guard !indices.isEmpty else {
            reason = "No \(object.noun) was recognized on this grid."
            return nil
          }
          return indices.contains(where: fits)
        }
        if condition.hasPrefix("in ") {
          let location = String(condition.dropFirst(condition.hasPrefix("in the ") ? 7 : 3))
          for (axis, position, size) in [("row", row, map.rows), ("column", col, map.cols)] {
            let number: String
            if location.hasPrefix(axis + " ") {
              number = String(location.dropFirst(axis.count + 1))
            } else if location.hasSuffix(" " + axis) {
              number = String(location.dropLast(axis.count + 1))
            } else { continue }
            if number == (axis == "row" ? "top" : "leftmost") { return position == 0 }
            if number == (axis == "row" ? "bottom" : "rightmost") { return position == size - 1 }
            guard let n = number == "last" ? size : (CaseRules.ordinals[number] ?? CaseRules.number(number))
            else { continue }
            guard n > 0 && n <= size else {
              reason = "Check the \(axis) number against the grid size"
              return nil
            }
            return position + 1 == n
          }
        }
        let only = condition.firstMatch(of: #/^the only (person|woman|man) /#)
        let exclusive = only != nil
        var relation = only.map { String(condition[$0.range.upperBound...]) } ?? condition
        if relation.hasPrefix("sitting on ") || relation.hasPrefix("sitting in ") {
          relation.removeFirst("sitting ".count)
        }
        for prefix in ["beside ", "next to ", "on ", "in "] where relation.hasPrefix(prefix) {
          let noun = String(relation.dropFirst(prefix.count))
          let beside = prefix == "beside " || prefix == "next to "
          let opening = noun.replacingOccurrences(of: #"^(the|a) "#, with: "", options: .regularExpression)
          let object: Feature
          if beside && ["door", "window"].contains(opening) {
            object = opening == "door" ? .door : .window
          } else if let item = clueObject(noun) {
            guard beside || regionLabels(noun).isEmpty else { return nil }
            object = item
          } else {
            if !exclusive && !beside, let match = locationMatch(relation, at: spot) { return match }
            reason = beside ? "Unclear object" : "Unclear location"
            return nil
          }
          let crossing = object == .cat && beside && rules.cats
          guard crossing || game.boards.contains(where: { board in
            board.cells.contains { object.edge ? $0.edges.values.contains(object) : matches($0, object) }
          }) else {
            reason = "No \(object.noun) was recognized on the maps."
            return nil
          }
          func qualifies(_ position: Spot) -> Bool {
            let board = game.boards[position.board]
            let square = board.cells[position.index]
            if object.edge { return square.edges.values.contains(object) }
            return beside ? besideObject(position, object) : matches(square, object)
          }
          guard qualifies(spot) else { return false }
          if let group = only?.1, group != "person" {
            let target = group == "woman" ? "she" : "he"
            var uncertain = false
            for other in game.people where other.key != person.key {
              guard let position = spots[other.key], qualifies(position) else { continue }
              guard let pronoun = Self.subjectPronoun(other) else { uncertain = true; continue }
              if pronoun == target { return false }
            }
            if uncertain { reason = "Check the other person’s pronoun"; return nil }
            return true
          }
          return !exclusive || !spots.contains { $0.key != person.key && qualifies($0.value) }
        }
        if exclusive { return nil }
        // A location can follow the verb directly, without a preposition.
        let labels = regionLabels(condition)
        if labels.count == 1 { return room.contains(map.labelCell(labels[0])) }
        if !labels.isEmpty { reason = "Unclear location" }
        return nil
      }

      let neighbors = Set(companions.compactMap { map.cells[$0.index].placed })
      let occupants = neighbors.union([person.key])
      func outlawClue(_ text: String) -> Bool? {
        if let match = grammar.match(text, #/(not |alone )?with (?:an|the) outlaw(?: who was (.+))?/#) {
          if match.1 == "alone " && companions.count != 1 { return false }
          var candidates = neighbors
          if let property = match.2 {
            for key in neighbors {
              guard let other = spots[key], let valid = witness(other, "person", String(property)) else { return nil }
              if !valid { candidates.remove(key) }
            }
          }
          if match.1 == "not " { eligible.subtract(candidates); return true }
          guard !candidates.isEmpty else { return false }
          quotas.insert(OutlawQuota(keys: candidates, limit: 1...candidates.count))
          return true
        }
        if let local = grammar.match(text, #/there was an outlaw (beside .+) in (?:his|her) area/#) {
          return outlawClue("with an outlaw who was " + local.1)
        }
        if let scoped = grammar.match(text, #/((?:in|on|at) .+?) (with (?:an|the) outlaw.*)/#) {
          guard let valid = evaluate(String(scoped.1)) else { return nil }
          return valid ? outlawClue(String(scoped.2)) : false
        }
        if grammar.match(text, #/(?:there were no outlaws|the outlaw was not) in (?:his|her) (?:room|area)/#) != nil {
          eligible.subtract(occupants)
          return true
        }
        if text == "exactly one outlaw was beside it",
          let span = spans[spot.board].first(where: { $0.cells.contains(i) }) {
          let candidates = neighbors.filter { key in
            guard let other = spots[key], besideObject(other, span.kind) else { return false }
            return (0..<4).contains { side in
              guard let j = map.neighbor(other.index, side) else { return false }
              return span.cells.contains(j) && !map.cells[other.index].dividesRoom(side)
            }
          }
          quotas.insert(OutlawQuota(keys: candidates, limit: 1...1))
          return !candidates.isEmpty
        }
        if let compound = grammar.match(text, #/(.+?) and ((?:north|south|west|east) of .+outlaws?)/#) {
          let first = String(compound.1)
          guard let valid = mentionsOutlaws(first) ? outlawClue(first) : evaluate(first) else { return nil }
          return valid ? outlawClue(String(compound.2)) : false
        }
        if let reverse = grammar.match(text, #/(there was an outlaw|all outlaws were) (.*?)(north|south|east|west) of (?:him|her)/#) {
          let opposite = switch reverse.3 {
          case "north": "south"
          case "south": "north"
          case "east": "west"
          default: "east"
          }
          return outlawClue(String(reverse.2) + opposite + " of "
            + (reverse.1 == "all outlaws were" ? "all outlaws" : "an outlaw"))
        }
        if let match = grammar.match(text, #/(?:(?:exactly )?(\w+) (rows?|columns?) )?(north|south|east|west) of (?:exactly )?(an|the|a woman|all|\w+) outlaws?(?: (?:who was )?(.+))?/#) {
          let vertical = match.3 == "north" || match.3 == "south"
          if let axis = match.2, axis.hasPrefix("row") != vertical { return nil }
          let distance = match.1.flatMap { CaseRules.number(String($0)) }
          if match.1 != nil && distance == nil { return nil }
          guard game.boards.count == 1 || match.5 == "in her car" || match.5 == "in his car" else { return nil }
          var candidates = Set<String>()
          for other in game.people where other.key != person.key && other.victim != true {
            guard let at = spots[other.key], at.board == spot.board else { continue }
            let delta = vertical ? at.index / map.cols - row : at.index % map.cols - col
            let offset = match.3 == "north" || match.3 == "west" ? delta : -delta
            guard offset > 0, distance == nil || offset == distance else { continue }
            if match.4 == "a woman" {
              guard let pronoun = Self.subjectPronoun(other) else { return nil }
              if pronoun != "she" { continue }
            }
            if let extra = match.5 {
              switch extra {
              case "in her area", "in his area": if !room.contains(at.index) { continue }
              case "in another area": if room.contains(at.index) { continue }
              case "in her car", "in his car": guard separateCars else { return nil }
              default:
                guard let valid = witness(at, "person", String(extra)) else { return nil }
                if !valid { continue }
              }
            }
            candidates.insert(other.key)
          }
          if match.4 == "all" { eligible.formIntersection(candidates); return true }
          if let count = CaseRules.number(String(match.4)) {
            quotas.insert(OutlawQuota(keys: candidates, limit: count...count))
            return candidates.count >= count
          }
          guard ["an", "the", "a woman"].contains(match.4) else { return nil }
          guard !candidates.isEmpty else { return false }
          quotas.insert(OutlawQuota(keys: candidates, limit: 1...candidates.count))
          return true
        }
        return nil
      }

      if separateCars {
        let keys = Set(spots.filter { $0.value.board == spot.board }.keys)
        quotas.insert(OutlawQuota(keys: keys, limit: 0...1))
      }
      if separateAreas { quotas.insert(OutlawQuota(keys: occupants, limit: 0...1)) }
      if (paired && neighbors.count != 1) || (mustHaveCompany && neighbors.isEmpty) { eligible.remove(person.key) }
      if eligible.contains(person.key) {
        for condition in outlawConditions {
          let verdict: Bool?
          if let cells = rules.outlawLocations[condition] {
            verdict = cells.contains(spot.index)
          } else if condition == "a man" || condition == "a woman" {
            verdict = Self.subjectPronoun(person).map { $0 == (condition == "a man" ? "he" : "she") }
          } else {
            verdict = evaluate(condition)
          }
          guard let result = verdict else {
            uncertainCandidates.insert(person.key)
            continue
          }
          if !result { eligible.remove(person.key) }
        }
      }
      if matchRoles && candidates.contains(person.key) {
        for rule in rules.roleClues {
          let parts = CaseRules.normalized(rule).components(separatedBy: " was ")
          guard parts.count == 2, roles.contains(parts[0]) else { review.append(rule); continue }
          let predicate = parts[1]
          let fits: Bool?
          if let offset = grammar.match(predicate, #/exactly (\w+) (rows?|columns?) (north|south|east|west) of (.+)/#),
            let distance = CaseRules.number(String(offset.1)), let object = clueObject(String(offset.4)),
            map.cells.contains(where: { matches($0, object) }) {
            let vertical = offset.3 == "north" || offset.3 == "south"
            let delta = offset.3 == "north" || offset.3 == "west" ? -distance : distance
            fits = vertical != offset.2.hasPrefix("row") ? nil : map.cells.indices.contains {
              matches(map.cells[$0], object) && (vertical ? row - $0 / map.cols : col - $0 % map.cols) == delta
            }
          } else if ["in ", "on ", "beside "].contains(where: predicate.hasPrefix) {
            fits = evaluate(predicate)
          } else { fits = nil }
          if fits == false { domains[parts[0]]?.remove(person.key) }
          if fits == nil { review.append(rule) }
        }
      }
      func extraStatement(_ text: String) -> Bool? {
        if let m = grammar.match(text, CaseRules.someoneElseWas) {
          let predicate = String(m.1)
          guard let included = witness(spot, "person", predicate) else { return nil }
          if included { return false }
          let others = spots.filter { $0.key != person.key }.map { witness($0.value, "person", predicate) }
          return others.contains(true) ? true : others.contains(nil) ? nil : false
        }
        if !rules.ships, let m = grammar.match(text, CaseRules.adjacentOccupancy) {
          let edge = map.adjacentRooms(to: room, toward: String(m.1))
          guard let start = edge.first else { return false }
          let other = map.room(containing: start)
          guard other.isSuperset(of: edge) else { return nil }
          return other.contains { map.cells[$0].placed != nil } == (m.2 == "occupied")
        }
        if let m = grammar.match(text, CaseRules.namedPair), let named = target(String(m.1)) {
          guard companions.count == 2, named.board == spot.board, room.contains(named.index), named.index != i,
            let other = companions.first(where: { $0.index != named.index }),
            let member = game.people.first(where: { $0.key == map.cells[other.index].placed }) else { return false }
          guard let gender = member.cluePronoun else { return nil }
          return gender == (m.2 == "woman" ? "she" : "he") &&
            ClueOffset.compass(String(m.3), rows: other.index / map.cols - row, columns: other.index % map.cols - col)
        }
        if let m = grammar.match(text, CaseRules.roomLineCompanion), let item = clueObject(String(m.4)), !item.edge {
          let targets = map.cells.indices.filter { map.cells[$0].matchesObject(item) }
          guard !targets.isEmpty else { return nil }
          let eligible = companions.filter { pos in
            targets.contains { m.3 == "row" ? $0 / map.cols == pos.index / map.cols : $0 % map.cols == pos.index % map.cols }
          }
          let results = eligible.map { witness($0, String(m.2), "") }
          return results.contains(true) ? true : results.contains(nil) ? nil : false
        }
        if let m = grammar.match(text, CaseRules.sharedOpening) {
          let edge: Feature = m.1 == "window" ? .window : .door
          guard map.cells.contains(where: { $0.edges.values.contains(edge) }) else { return nil }
          guard cell.edges.values.contains(edge) else { return false }
          let others = spots.values.filter { $0.board == spot.board && $0.index != i && map.cells[$0.index].edges.values.contains(edge) }
          let results = others.map { witness($0, String(m.2), "") }
          return results.contains(true) ? true : results.contains(nil) ? nil : false
        }
        if let m = grammar.match(text, CaseRules.sharedObject), let item = clueObject(String(m.3)), !item.edge,
          map.cells.contains(where: { $0.matchesObject(item) }) {
          guard cell.matchesObject(item) else { return false }
          let others = spots.values.filter { $0.board == spot.board && $0.index != i && map.cells[$0.index].matchesObject(item) }
          let results = others.map { witness($0, String(m.2), "") }
          return results.contains(true) ? true : results.contains(nil) ? nil : false
        }
        if let clue = CaseRules.OpeningCompanion(text),
          map.cells.contains(where: { $0.edges.values.contains(clue.opening) }) {
          var unknown = false
          for other in companions where map.cells[other.index].edges.values.contains(clue.opening) {
            guard let member = game.people.first(where: { $0.key == map.cells[other.index].placed }),
              member.victim != true else { continue }
            guard let gender = member.cluePronoun else { unknown = true; continue }
            if gender == clue.gender { return true }
          }
          return unknown ? nil : false
        }
        if !rules.ships, let border = placeNames.besideRegion(text, owner: person.name, board: map, boardIndex: spot.board) {
          return border.contains(i)
        }
        if let rows = rules.otherRows[person.key]?[text] {
          return rows.contains(row) && !spots.values.contains { other in
            let otherRow = other.index / map.cols
            return otherRow != row && rows.contains(otherRow)
          }
        }
        if let m = grammar.match(text, CaseRules.namedAreas), let other = target(String(m.1)),
          other.board == spot.board, let a = map.roomName(at: i), let b = map.roomName(at: other.index),
          !CaseRules.normalized(a).isEmpty, !CaseRules.normalized(b).isEmpty {
          return !room.contains(other.index) && CaseRules.normalized(a) == CaseRules.normalized(b)
        }
        if let m = grammar.match(text, CaseRules.taskPartner), let task = CaseRules.object(String(m.2)),
          Feature.tasks.contains(task), rules.tasks.contains(task) {
          guard companions.count == 1, let other = companions.first else { return false }
          return witness(other, String(m.1), String(m.2))
        }
        if text == "the other bed was in an empty row", cell.feature == .bed {
          let beds = spans[spot.board].filter { $0.kind == .bed }
          guard beds.count == 2, beds.flatMap(\.cells).count == map.cells.filter({ $0.feature == .bed }).count,
            let other = beds.first(where: { !$0.cells.contains(i) }),
            let start = other.cells.first, other.cells.allSatisfy({ $0 / map.cols == start / map.cols }) else { return nil }
          return !spots.values.contains { $0.board == spot.board && $0.index / map.cols == start / map.cols }
        }
        if let service = rules.plateRules {
          if let m = grammar.match(text, #/the sushi type was the same as (.+) s plate/#),
            let other = target(String(m.1)) {
            return !service.plates[i].isDisjoint(with: service.plates[other.index])
          }
          if let m = grammar.match(text, #/a (man|woman) was beside the same table/#),
            CaseRules.normalized(person.clue).contains("sitting at a table") {
            let others = game.people.filter { p in
              guard p.key != person.key, let other = spots[p.key] else { return false }
              return !service.tables[i].isDisjoint(with: service.tables[other.index])
            }
            if others.contains(where: { $0.cluePronoun == (m.1 == "man" ? "he" : "she") }) { return true }
            return others.contains(where: { $0.cluePronoun == nil }) ? nil : false
          }
        }
        if let m = grammar.match(text, #/(?:exactly )?(\w+) (?:person was|people were) in ((?:his|her|their) .+)/#),
          let count = CaseRules.number(String(m.1)), let places = placeSet(String(m.2)) {
          return spots.values.filter { inside(places, $0) }.count == count
        }
        if let m = grammar.match(text, #/another (man|woman|person) was (beside .+) in (?:his|her) (?:area|room)/#) {
          return company("with another \(m.1) who was \(m.2)")
        }
        if let m = grammar.match(text, #/the (.+) was a (man|woman)/#),
          let holders = roleHolders(String(m.1)), holders.count == 1, let holder = holders.first,
          let key = game.boards[holder.board].cells[holder.index].placed,
          let member = game.people.first(where: { $0.key == key }) {
          return Self.subjectPronoun(member).map { $0 == (m.2 == "man" ? "he" : "she") }
        }
        if let outdoors, let m = grammar.match(text, #/(?:he|she) and (\w+) were neither both inside nor both outside/#),
          let other = target(String(m.1)) {
          return outdoors.cells.contains(i) != outdoors.cells.contains(other.index)
        }
        if let m = grammar.match(text, #/(?:he|she) and (\w+) were both in (.+) but not the same one/#),
          let other = target(String(m.1)), let places = placeSet(String(m.2)) {
          return inside(places,spot) && inside(places,other) && (other.board != spot.board || !room.contains(other.index))
        }
        if let m = grammar.match(text, #/someone else was beside (.+)/#), let item = clueObject(String(m.1)),
          map.cells.contains(where: { matches($0,item) }) {
          return spots.values.contains { $0.board == spot.board && $0.index != i && besideObject($0,item) }
        }
        if let m = grammar.match(text, #/no one was beside (.+) in (?:his|her) (?:area|room)/#),
          let item = clueObject(String(m.1)), room.contains(where: { matches(map.cells[$0],item) }) {
          return !besideObject(spot,item) && !companions.contains { besideObject($0,item) }
        }
        if text == "someone there had a task",
          let m = CaseRules.normalized(person.clue).wholeMatch(of: #/(?:he|she) was in (.+) someone there had a task/#),
          let places = placeSet(String(m.1)), inside(places,spot) {
          return room.contains { map.cells[$0].placed != nil && map.cells[$0].corner.map(Feature.tasks.contains) == true }
        }
        if let m = grammar.match(text, #/the (?:area|room) directly (north|east|south|west) of (?:him|her) was empty/#),
          let side = ["north","east","south","west"].firstIndex(of: String(m.1)) {
          var next = i
          while let j = map.neighbor(next,side), map.cells[j].feature != .outside {
            if !room.contains(j) { return map.room(containing:j).allSatisfy { map.cells[$0].placed == nil } }
            next = j
          }
          return false
        }
        if let ships {
          if !ships.caves.isEmpty, let clue = CaseRules.CaveClue(text), let region = ships.caves[clue.name] {
            return clue.matches(i, region, map)
          }
          if text == "it was occupied", let m = CaseRules.normalized(person.clue).firstMatch(of: #/beside (.+) it was occupied$/#),
            let deck = ships.decks[String(m.1)] { return deck.contains { map.cells[$0].placed != nil } }
          if let m = grammar.match(text, #/(?:he|she) was south of someone who was on (.+)/#),
            let deck = ships.decks[String(m.1)] {
            return deck.contains { map.cells[$0].placed != nil && $0 / map.cols < row }
          }
        }
        if let m = grammar.match(text, #/the (room|area|region) on the other side was the (.+)/#),
          CaseRules.normalized(person.clue).contains("beside a wall the \(m.1) on the other side"),
          let places = placeSet(String(m.2)) {
          return (0..<4).contains { side in
            guard let j = map.neighbor(i,side), cell.edges[side] == .wall || map.cells[j].edges[(side+2)%4] == .wall else { return false }
            return inside(places,Spot(board: spot.board,index:j))
          }
        }
        if text == "both were in a car", companions.count == 1,
          CaseRules.normalized(person.clue).contains("alone with") {
          return cell.feature == .car && companions.allSatisfy { map.cells[$0.index].feature == .car }
        }
        if text == "he was not beside it" || text == "she was not beside it",
          let m = CaseRules.normalized(person.clue).wholeMatch(of: #/there was a (.+) in (?:his|her) row (?:he|she) was not beside it/#),
          let kind = clueObject(String(m.1)) {
          let indices = map.cells.indices.filter { $0 / map.cols == row && matches(map.cells[$0],kind) }
          guard indices.count == 1 else { return nil }
          return !(0..<4).contains { side in map.neighbor(i,side) == indices.first && !cell.dividesRoom(side) }
        }
        if let m = grammar.match(text, #/there was another (\w+) in (?:his|her) (?:area|room)/#), headings.contains(String(m.1)) {
          return game.people.contains { other in
            other.printedRole.map(CaseRules.normalized) == String(m.1) && companions.contains { map.cells[$0.index].placed == other.key }
          }
        }
        if let m = grammar.match(text, #/(?:he|she) was the only (\w+) who was not beside (.+)/#),
          let members = groups[String(m.1)], let object = clueObject(String(m.2)),
          map.cells.contains(where: { matches($0, object) }) {
          return members.contains(person.key) && members.allSatisfy { key in
            guard let pos = spots[key] else { return false }
            return besideObject(pos, object) == (key != person.key)
          }
        }
        if let m = grammar.match(text, #/all (\w+)s were ((?:north|south)(?:east|west)) of (?:him|her)/#),
          let members = groups[String(m.1)], game.boards.count == 1 {
          return members.allSatisfy { key in
            guard let pos = spots[key] else { return false }
            let dr = pos.index / map.cols - row, dc = pos.index % map.cols - col
            return (m.2.hasPrefix("north") ? dr < 0 : dr > 0) && (m.2.hasSuffix("east") ? dc > 0 : dc < 0)
          }
        }
        if let m = grammar.match(text, #/(\w+) columns? (east|west) of (?:him|her) there was a (man|woman) in another (?:room|area)/#),
          let distance = CaseRules.number(String(m.1)) {
          let c = col + (m.2 == "east" ? distance : -distance)
          guard let pos = spots.values.first(where: { $0.board == spot.board && $0.index % map.cols == c }),
            !room.contains(pos.index), let other = game.people.first(where: { $0.key == map.cells[pos.index].placed }) else { return false }
          return Self.subjectPronoun(other).map { $0 == (m.3 == "man" ? "he" : "she") }
        }
        if let m = grammar.match(text, #/(?:he|she) was exactly (\w+) rows? (north|south) of (\w+) and (?:he|she) was (east|west) of (?:him|her)/#),
          let distance = CaseRules.number(String(m.1)), let other = target(String(m.3)), other.board == spot.board {
          return row - other.index / map.cols == (m.2 == "north" ? -distance : distance)
            && (m.4 == "east" ? col > other.index % map.cols : col < other.index % map.cols)
        }
        if let m = grammar.match(text, CaseRules.betweenObjects),
          let left = clueObject(String(m.1)), let right = clueObject(String(m.2)),
          map.cells.contains(where: { matches($0,left) }), map.cells.contains(where: { matches($0,right) }) {
          return col > 0 && col+1 < map.cols && matches(map.cells[i-1],left) && matches(map.cells[i+1],right)
        }
        if let m = grammar.match(text, #/there was (?:a|an) (.+) in (?:his|her) (row|column)( in another (?:area|room))?/#) {
          let line = map.cells.indices.filter { m.2 == "row" ? $0 / map.cols == row : $0 % map.cols == col }
          if let item = clueObject(String(m.1)), map.cells.contains(where: { matches($0,item) }) {
            return line.contains { matches(map.cells[$0],item) && (m.3 == nil || !room.contains($0)) }
          }
          if let areas = placeSet("a " + m.1) {
            return line.contains { inside(areas, Spot(board: spot.board, index: $0)) && (m.3 == nil || !room.contains($0)) }
          }
        }
        if let m = grammar.match(text, #/(?:he|she) was the only person beside (.+) in (?:his|her) (?:area|room)/#),
          let item = clueObject(String(m.1)), map.cells.contains(where: { matches($0,item) }) {
          return besideObject(spot, item) && !companions.contains { besideObject($0,item) }
        }
        if let m = grammar.match(text, #/(?:he|she) was the only (\w+) in a (.+) s column/#),
          let object = clueObject(String(m.2)), game.boards.count == 1, CaseRules.normalized(person.role) == m.1 {
          let columns = Set(map.cells.indices.filter { matches(map.cells[$0],object) }.map { $0 % map.cols })
          guard !columns.isEmpty, game.people.allSatisfy({ !$0.role.isEmpty }) else { return nil }
          return game.people.filter { CaseRules.normalized($0.role) == m.1 }.allSatisfy { member in
            guard let pos = spots[member.key] else { return false }
            return columns.contains(pos.index % map.cols) == (member.key == person.key)
          }
        }
        if let m = grammar.match(text, #/(?:he|she) was the (westernmost|easternmost) (woman|man)/#), game.boards.count == 1 {
          let pronoun = m.2 == "woman" ? "she" : "he"
          guard Self.subjectPronoun(person) == pronoun else { return nil }
          for member in game.people where member.key != person.key {
            guard let j = spots[member.key]?.index else { return nil }
            if m.1 == "westernmost" ? j % map.cols < col : j % map.cols > col {
              guard let gender = Self.subjectPronoun(member) else { return nil }
              if gender == pronoun { return false }
            }
          }
          return true
        }
        if cityBoards {
          if let m = grammar.match(text, #/(?:he|she) and (\w+) were in the same city/#), let other = target(String(m.1)) {
            return other.board == spot.board
          }
          if let m = grammar.match(text, #/at most (\w+) people were sitting in chairs in (?:his|her) city/#),
            let limit = CaseRules.number(String(m.1)), map.cells.contains(where: { $0.feature == .chair }) {
            return map.cells.filter { $0.feature == .chair && $0.placed != nil }.count <= limit
          }
        }
        if let race, let rank = race.rank(spot.board,i), person.role.lowercased() == "driver" {
          if let m = grammar.match(text, #/(?:he|she) was ahead of (\w+) and behind (\w+)/#),
            let trailing = target(String(m.1)), let leading = target(String(m.2)),
            let last = race.rank(trailing.board,trailing.index), let first = race.rank(leading.board,leading.index) {
            return first < rank && rank < last
          }
          if let m = grammar.match(text, #/(?:he|she) was ahead of (\w+)/#), let other = target(String(m.1)),
            let second = race.rank(other.board,other.index) { return rank < second }
          if let m = grammar.match(text, #/of the (\w+) drivers (?:he|she) was last/#), let n = CaseRules.number(String(m.1)) {
            let drivers = game.people.filter { $0.role.lowercased() == "driver" }
            guard drivers.count == n else { return nil }
            return drivers.allSatisfy { driver in
              guard let pos = spots[driver.key], let other = race.rank(pos.board,pos.index) else { return false }
              return other <= rank
            }
          }
        }
        return nil
      }
      var sawClue = false
      let body = String(person.clue.dropFirst(person.mysteryHeading?.count ?? 0))
      if body.localizedCaseInsensitiveContains("on it"), grammar.match(CaseRules.normalized(body), CaseRules.unusedCarpet) != nil {
        let carpets = map.carpetGroups(in: room)
        checked += 1
        if !carpets.contains(where: { patch in
          !spots.values.contains { $0.board == spot.board && patch.contains($0.index) }
        }) { conflicts.append(person.name + " · Check for an empty carpet in this area") }
        continue
      }
      // Keep the named cave and its occupancy together for the assignment check.
      let clauses = grammar.clauses[person.key] ?? (ships?.caves.isEmpty == false ? body : CaseRules.expanded(body))
        .replacingOccurrences(of: #",\s+((?:north|south)(?:east|west)?|east|west) of everyone else in that area"#,
          with: ". " + person.name + " was $1 of everyone else in that area", options: [.regularExpression, .caseInsensitive])
        .replacingOccurrences(of: #"\bSt\. "#, with: "St ", options: [.regularExpression, .caseInsensitive])
        .replacingOccurrences(
          of: #"(in (?:his|her|their) (?:room|area)),\s+(in the same (?:row|column)\b)"#,
          with: "$1 $2", options: [.regularExpression, .caseInsensitive])
        .replacingOccurrences(of: "in a car or a bus, in the driver's seat", with: "in the driver's seat of a car or a bus", options: .caseInsensitive)
        .replacingOccurrences(of: "on a dragon boat, on its westernmost seat", with: "on a dragon boat on its westernmost seat", options: .caseInsensitive)
        .replacingOccurrences(
        of: #";(?!\s*the other was )"#, with: ".", options: [.regularExpression, .caseInsensitive]
      ).replacingOccurrences(
        of: #",\s+(?!(?:in (?:another|the same|a different) (?:room|area)|in the same (?:position|column)(?!\s+as\b)|on (?:another (?:train car|floor)|the same grid)|in its (?:top|bottom) row)\b)(?=(?:beside|next to|on|in|at|with) )"#, with: ". " + person.name + " was ",
        options: [.regularExpression, .caseInsensitive])
      grammar.clauses[person.key] = clauses
      var previousSubject: String?
      var previousPosition: Spot?
      for sentence in clauses.split(whereSeparator: { ".!?\n".contains($0) }) {
        var text = CaseRules.normalized(String(sentence))
        if ranks?.statements.contains(text) == true { sawClue = true; continue }
        if appearance?[text] != nil {
          sawClue = true
          continue
        }
        if text.contains("beside any ") || text.contains("next to any ")
          || (text.contains(" or ") && (text.contains("not beside ") || text.contains("not next to "))
            && !text.contains(" and ") && !text.contains(" nor ")) {
          // Preserve list boundaries before normalization removes commas.
          text = CaseRules.normalized(String(sentence).replacingOccurrences(
            of: #",\s*(?:or\s+)?"#, with: " or ", options: [.regularExpression, .caseInsensitive]))
        }
        if !sawClue && text == "high priest", person.printedRole != nil { continue }
        if rules.restrictedOccupants[cell.feature] == person.key {
          if text == "like any suspect no other character was in his row or column" ||
            text == "like any suspect no other character was in her row or column" { continue }
          if text.hasPrefix("one of the "), CaseRules.object(String(text.dropFirst(11))) == cell.feature {
            sawClue = true
            checked += 1
            continue
          }
        }
        if !sawClue && headings.contains(text) && person.printedRole.map(CaseRules.normalized) == text,
          ruleText.contains("every \(text) was ") || ruleText.contains("no \(text)s were ") { continue }
        if !sawClue && matchRoles, let heading = person.printedRole,
          text == CaseRules.normalized(heading), person.mysteryHeading == nil { continue }
        if !sawClue && !person.role.isEmpty && text == CaseRules.normalized(person.role) { continue }
        if text.components(separatedBy: " or ").count > 2, !text.contains(" any ") {
          text = text.replacingOccurrences(of: "not beside ", with: "not beside any ")
            .replacingOccurrences(of: "not next to ", with: "not next to any ")
        }
        if text.isEmpty || (text == "the victim" && person.victim == true) { continue }
        sawClue = true
        let detail = "\(tag) · "
        reason = "Unrecognized clue wording"
        if let gamers {
          if let fits = gamers.matches(text, letter: original.playKey(person.key)) {
            checked += 1
            if !fits { conflicts.append(detail + "Check portrait " + original.playKey(person.key) + ".") }
            continue
          }
          if let link = GamerPortraits.relation(text) {
            checked += 1
            let found = spots.contains { key, other in
              guard key != person.key, other.board == spot.board, let letter = game.portraitLetters[key],
                gamers.traits[letter]?.contains(link.item) == true else { return false }
              return link.fits(map, i, other.index, room.contains(other.index))
            }
            if !found { conflicts.append(detail + "Check the person wearing " + link.item + ".") }
            continue
          }
          text = GamerPortraits.location(text, on: map)
        }
        if let relation = rules.relations[person.key]?[text],
          let a = spots[game.people[relation.first].key], let b = spots[game.people[relation.second].key] {
          checked += 1
          if !relation.accepts(a.index, b.index, columns: map.cols) {
            conflicts.append(detail + "Check the two positions against this clue.")
          }
          continue
        }
        if let extreme = rules.extremes[text] {
          checked += 1
          if (extreme.standing && Self.seats.contains(cell.feature)) ||
            !companions.allSatisfy({ extreme.beyond(i, $0.index, columns: map.cols) }) {
            conflicts.append(detail + "Check the other positions in this room.")
          }
          continue
        }
        if let rule = rules.roomExclusions[person.key]?[text] {
          let occupants = [i] + companions.map(\.index)
          if rule.condition == "sitting" && occupants.contains(where: { map.cells[$0].feature == .bed }) {
            review.append(detail + "Check whether the person on the bed was sitting.")
          } else {
            checked += 1
            if occupants.contains(where: rule.cells.contains) {
              conflicts.append(detail + "Nobody in this area can be \(rule.condition).")
            }
          }
          continue
        }
        if let rule = rules.everyoneElse[person.key]?[text] {
          checked += 1
          for other in game.people where other.key != person.key {
            if let pos = spots[other.key], !rule.cells.contains(pos.index) {
              conflicts.append(detail + "\(other.name) must be \(rule.condition).")
            }
          }
          continue
        }
        if text == "he was beside at least one animal horse pig or cow" || text == "she was beside at least one animal horse pig or cow" {
          checked += 1
          if ![Feature.horse, .pig, .cow].contains(where: { besideObject(spot,$0) }) { conflicts.append(detail + "Check nearby animals") }
          continue
        }
        if let valid = extraStatement(text) {
          checked += 1
          if !valid { conflicts.append(detail + "Check this clue: " + sentence.trimmingCharacters(in: .whitespaces)) }
          continue
        }
        if let m = grammar.match(text, #/(?:a|an) (.+) was in (?:his|her) column somewhere/#),
          let object = clueObject(String(m.1)), map.cells.contains(where: { matches($0, object) }) {
          checked += 1
          if !map.cells.indices.contains(where: { $0 % map.cols == col && matches(map.cells[$0], object) }) {
            conflicts.append(detail + "Check the object in this column")
          }
          continue
        }
        if let m = grammar.match(text, #/all other columns with (?:a|an) (.+) were empty/#),
          let object = clueObject(String(m.1)), map.cells.contains(where: { matches($0, object) }) {
          let occupied = Set(spots.values.filter { $0.board == spot.board && $0.index != i }.map { $0.index % map.cols })
          checked += 1
          if map.cells.indices.contains(where: { occupied.contains($0 % map.cols) && matches(map.cells[$0], object) }) {
            conflicts.append(detail + "Check the other columns containing this object")
          }
          continue
        }
        if matchRoles {
          // Narrow the referenced occupation before enforcing one person per role.
          if let m = grammar.match(text, #/(?:he|she) was (with|(?:sitting in a chair )?(?:east|west|north|south) of|sitting \w+ columns? (?:west|east) of) (the .+)/#),
            let group = domains[String(m.2)] {
            let relation = String(m.1)
            if relation.hasPrefix("sitting in a chair ") && cell.feature != .chair {
              conflicts.append(detail + "Must be in a chair")
            }
            let distance = relation.hasPrefix("sitting ") && !relation.contains("chair")
              ? CaseRules.number(String(relation.split(separator: " ")[1])) : nil
            if relation.contains("column") && distance == nil { review.append(detail + reason); continue }
            domains[String(m.2)] = group.filter { key in
              guard let j = spots[key]?.index, j != i else { return false }
              if relation == "with" { return room.contains(j) }
              let delta = relation.contains("north") || relation.contains("south") ? row - j / map.cols : col - j % map.cols
              let signed = relation.contains("west") || relation.contains("north") ? -delta : delta
              return distance.map { signed == $0 } ?? (signed > 0)
            }
            checked += 1
            continue
          }
          if let m = grammar.match(text, #/(the .+) was sitting in a chair exactly (\w+) rows? (north|south) of (?:her|him)/#),
            let distance = CaseRules.number(String(m.2)), let group = domains[String(m.1)] {
            domains[String(m.1)] = group.filter { key in
              guard let j = spots[key]?.index else { return false }
              return map.cells[j].feature == .chair && j / map.cols - row == (m.3 == "north" ? -distance : distance)
            }
            checked += 1
            continue
          }
        }
        if reading {
          if let m = grammar.match(text, #/(?:he|she) was reading a(?: (.+))? novel/#),
             m.1.map({ genres.values.contains(String($0)) }) ?? true {
            let genre = cell.corner.flatMap { genres[$0] }
            if genre == nil || (m.1 != nil && genre != m.1.map(String.init)) { conflicts.append(detail + "Check the book square or genre") }
            checked += 1
            continue
          }
          if let m = grammar.match(text, #/(?:he|she) was exactly (\w+) rows? (north|south) of a (woman|man) reading a (.+) novel/#),
            let distance = CaseRules.number(String(m.1)), genres.values.contains(String(m.4)) {
            let otherRow = row + (m.2 == "north" ? distance : -distance)
            let readers = game.people.filter { other in
              guard let pos = spots[other.key], pos.board == spot.board, pos.index / map.cols == otherRow else { return false }
              return map.cells[pos.index].corner.flatMap { genres[$0] } == String(m.4)
            }
            if readers.contains(where: { Self.subjectPronoun($0) == nil }) { review.append(detail + "Check the reader"); continue }
            if !readers.contains(where: { Self.subjectPronoun($0) == (m.3 == "woman" ? "she" : "he") }) {
              conflicts.append(detail + "Check the other reader’s position and genre")
            }
            checked += 1
            continue
          }
        }
        if let teams {
          let team = teams[col]
          var valid: Bool?
          if let m = grammar.match(text, #/the (\w+) mascot/#), teams.contains(String(m.1)) {
            valid = team == m.1
          } else if let m = grammar.match(text, #/(?:he|she) and (\w+) were on the same team/#), let other = target(String(m.1)) {
            valid = team == teams[other.index % map.cols]
          } else if text == "they were on opposing teams", companions.count == 1,
            let other = companions.first, let name = game.people.first(where: { spots[$0.key]?.index == other.index })?.name,
            CaseRules.normalized(person.clue).contains("alone with " + CaseRules.normalized(name) + " ") {
            valid = team != teams[other.index % map.cols]
          } else if text == "those women were on opposing teams",
            CaseRules.normalized(person.clue).contains("alone with two women"), companions.count == 2 {
            valid = Set(companions.map { teams[$0.index % map.cols] }).count == 2
          } else if text == "he was sitting in a chair in one of the team benches" || text == "she was sitting in a chair in one of the team benches" {
            let labels = (map.labels ?? []).filter { CaseRules.normalized($0.text).hasSuffix(" team bench") }
            if !labels.isEmpty { valid = cell.feature == .chair && labels.contains { room.contains(map.labelCell($0)) } }
          }
          if let valid {
            checked += 1
            if !valid { conflicts.append(detail + "Check team or seating") }
            continue
          }
        }
        if text == "he had no task" || text == "she had no task", !rules.tasks.isEmpty {
          checked += 1
          if cell.corner.map(Feature.tasks.contains) == true { conflicts.append(detail + "Must be off task squares") }
          continue
        }
        if previousSubject == nil, let result = relativeStatement(text) {
          checked += 1
          if !result { conflicts.append(detail + "Check the relative positions") }
          continue
        }
        // A pronoun can refer to someone introduced in the previous sentence.
        let antecedent = previousSubject
        let reference = previousPosition
        previousPosition = nil
        previousSubject = CaseRules.witnessSubject(text)
        if let antecedent, text.hasPrefix(antecedent + " was ") {
          if let reference, let matches = location(String(text.dropFirst(antecedent.count + 5)), at: reference) {
            checked += 1
            if !matches { conflicts.append(detail + "The other person’s location conflicts with the clue") }
            continue
          }
          review.append(detail + "Check the previous sentence’s subject")
          continue
        }
        if let antecedent, text.hasPrefix(antecedent + " "),
          let rule = ObjectConstraint.personal(text, objects: clueObjects, boards: game.boards, rules: rules) {
          guard let reference, !rule.exclusive else {
            review.append(detail + "Check the previous sentence’s subject")
            continue
          }
          checked += 1
          if !rule.allows(reference.index, on: game.boards[reference.board], spans: spans[reference.board], rules: rules) {
            conflicts.append(detail + "The other person’s location conflicts with the clue")
          }
          continue
        }
        if let relative = grammar.match(text, #/there was a (woman|man) (?:exactly )?one row (north|south) of (?:him|her)/#) {
          let targetRow = row + (relative.2 == "north" ? -1 : 1)
          let candidates = game.people.filter {
            guard let other = spots[$0.key] else { return false }
            return other.board == spot.board && other.index / map.cols == targetRow
          }
          guard candidates.count == 1, let other = candidates.first else {
            conflicts.append(detail + "Expected one person in the indicated row")
            continue
          }
          previousPosition = spots[other.key]
          guard let pronoun = Self.subjectPronoun(other) else {
            review.append(detail + "Check the other person’s pronoun")
            continue
          }
          if pronoun != previousSubject { conflicts.append(detail + "The person in the indicated row conflicts with the clue") }
          checked += 1
          continue
        }
        if let pair = grammar.match(text, #/(?:he|she) and (the only person .+) were in the same (?:area|room)/#) {
          text = "with " + pair.1
          guard let result = sharedCompany(text) else { review.append(detail + reason); continue }
          checked += 1
          if !result { conflicts.append(detail + "Check the other occupant") }
          continue
        }
        if let total = grammar.match(text, CaseRules.totalExceptSpeaker),
          let n = CaseRules.number(String(total.1)) {
          let checks = spots.values.map { witness($0, "person", String(total.2)) }
          guard !checks.contains(nil), let included = witness(spot, "person", String(total.2)) else {
            review.append(detail + reason); continue
          }
          checked += 1
          if included || checks.filter({ $0 == true }).count != n { conflicts.append(detail + "Check the total and the speaker’s position") }
          continue
        }
        if let pair = grammar.match(text, #/(?:they were both|both were) (beside .+)/#),
          CaseRules.normalized(body).contains(" with someone " + text),
          let first = witness(spot, "person", String(pair.1)) {
          let matches = companions.map { witness($0, "person", String(pair.1)) }
          if !first || !matches.contains(true) && !matches.contains(nil) {
            conflicts.append(detail + "Check both people beside the object")
          } else if !matches.contains(true) { review.append(detail + reason); continue }
          checked += 1
          continue
        }
        if let pair = grammar.match(text, #/(?:they were both|both were) (.+)/#),
          CaseRules.normalized(body).hasPrefix("he was alone with ") || CaseRules.normalized(body).hasPrefix("she was alone with ") {
          guard let companion = companions.first, companions.count == 1,
            let a = witness(spot, "person", String(pair.1)), let b = witness(companion, "person", String(pair.1))
          else { review.append(detail + reason); continue }
          checked += 1
          if !a || !b { conflicts.append(detail + "Both occupants must match") }
          continue
        }
        if let same = grammar.match(text, #/someone else was beside the same (.+)/#),
          let object = CaseRules.object(String(same.1)), map.cells.contains(where: { matches($0, object) }) {
          func neighborsOfObject(_ position: Spot) -> Set<Int> {
            guard position.board == spot.board else { return [] }
            return Set((0..<4).compactMap { side -> Int? in
              guard let j = map.neighbor(position.index, side), !map.cells[position.index].dividesRoom(side),
                !map.cells[j].dividesRoom((side + 2) % 4), matches(map.cells[j], object) else { return nil }
              let span = spans[spot.board].first { $0.cells.contains(j) }
              if span?.cells.contains(position.index) == true { return nil }
              return span?.cells.first ?? j
            })
          }
          let adjacent = neighborsOfObject(spot)
          checked += 1
          if !companions.contains(where: { !neighborsOfObject($0).isDisjoint(with: adjacent) }) {
            conflicts.append(detail + "Another person must be beside the same object")
          }
          continue
        }
        if let someone = grammar.match(text, #/someone was (in|on) (.+)/#), game.boards.count == 1,
          let labels = map.labels, regionLabels(String(someone.2)).count == 1,
          let label = labels.first(where: { CaseRules.normalized($0.text) == someone.2 }) {
          checked += 1
          let cells = map.room(containing: map.labelCell(label))
          if !spots.values.contains(where: { cells.contains($0.index) }) {
            conflicts.append(detail + "Expected someone in the named area")
          }
          continue
        }
        if !mentionsOutlaws(text), let result = roomStatement(text) {
          checked += 1
          if !result { conflicts.append(detail + "Check who shares this area") }
          continue
        }
        if let absence = grammar.match(text, #/there (?:was|were) no (man|men|woman|women) in (?:his|her|their) (?:area|room)/#) {
          let excluded = absence.1.hasPrefix("w") ? "she" : "he"
          let occupants = game.people.filter {
            guard let position = spots[$0.key] else { return false }
            return position.board == spot.board && room.contains(position.index)
          }
          let pronouns = occupants.compactMap(Self.subjectPronoun)
          if pronouns.contains(excluded) {
            conflicts.append(detail + "Placement conflicts with the area’s occupants")
          } else if pronouns.count != occupants.count {
            let unknown = occupants.filter { Self.subjectPronoun($0) == nil }.map(\.name)
            review.append(detail + "Check the gender of " + unknown.joined(separator: ", ") + ".")
            continue
          }
          checked += 1
          continue
        }
        if let offset = grammar.match(text, #/exactly (\w+) (rows?|columns?) (north|south|east|west) of (?:him|her) someone was (?:inside|in|on) (.+)/#),
          let distance = CaseRules.number(String(offset.1)), let item = clueObject(String(offset.4)),
          map.cells.contains(where: { matches($0, item) }) {
          let vertical = offset.3 == "north" || offset.3 == "south"
          guard vertical == offset.2.hasPrefix("row") else { review.append(detail + reason); continue }
          let delta = offset.3 == "north" || offset.3 == "west" ? -distance : distance
          checked += 1
          if !spots.values.contains(where: { other in
            other.board == spot.board && matches(map.cells[other.index], item) &&
              (vertical ? other.index / map.cols - row : other.index % map.cols - col) == delta
          }) { conflicts.append(detail + "Check the distance to the occupied object.") }
          continue
        }
        if let pair = grammar.match(text, #/(?:he|she) and (.+) were (?:either )?both (at sea|on land) or both (at sea|on land)/#),
          pair.2 != pair.3, let other = target(String(pair.1)),
          let a = terrain(spot), let b = terrain(other) {
          checked += 1
          if a.atSea != b.atSea { conflicts.append(detail + "Both must be at sea or both on land.") }
          continue
        }
        if let pair = grammar.match(text, CaseRules.oppositeTerrain),
          pair.2 != pair.3 {
          guard let other = target(String(pair.1)), let a = terrain(spot), let b = terrain(other) else {
            review.append(detail + "Check land and sea areas")
            continue
          }
          checked += 1
          if a.atSea == b.atSea { conflicts.append(detail + "One must be on land and the other at sea") }
          continue
        }
        let subjects = ["he", "she", "they", CaseRules.normalized(person.name)]
        if subjects.contains(where: { text == $0 + " had a task" }) {
          checked += 1
          if cell.corner.map(Feature.tasks.contains) != true {
            conflicts.append(detail + "Must be on a task square")
          }
          continue
        }
        if text.contains("must be ") || text.contains("cannot be ") || text.contains("must not be "),
          let rule = ObjectConstraint.personal(text, objects: clueObjects, boards: game.boards, rules: rules) {
          checked += 1
          for (key, position) in spots where key == person.key || rule.exclusive {
            let matches = rule.allows(position.index, on: game.boards[position.board],
              spans: spans[position.board], rules: rules)
            if matches != (key == person.key) {
              conflicts.append(detail + String(sentence).trimmingCharacters(in: .whitespaces))
              break
            }
          }
          continue
        }
        var prefixes = ["he was ", "she was ", "he is ", "she is ", CaseRules.normalized(person.name) + " was "]
        if objectKeys.contains(person.key) { prefixes += ["it was ", "it is "] }
        if person.victim == true {
          prefixes += ["was ", "the victim was ", "the victim he was ", "the victim she was "]
        }
        // Express a clue about another person relative to the card owner.
        if let inRoom = grammar.match(text, #/there was (no )?(.+?) in (?:his|her|their) (?:room|area)(?: in the same (row|column))?/#),
          let object = CaseRules.object(String(inRoom.2)),
          !Feature.tasks.contains(object), map.cells.contains(where: { matches($0, object) }) {
          let found = room.contains { index in
            guard matches(map.cells[index], object) else { return false }
            guard let axis = inRoom.3 else { return true }
            return axis == "row" ? index / map.cols == row : index % map.cols == col
          }
          checked += 1
          if found == (inRoom.1 == "no ") { conflicts.append(detail + "Check the object in this room") }
          continue
        }
        if let absent = grammar.match(text, #/there (?:was|were) no (.+?) in (?:his|her|their) (column|row)(?: in the same (?:room|area) or not)?/#),
          CaseRules.object(String(absent.1)) != nil {
          text = "not in the same \(absent.2) as \(absent.1)"
        } else if let seated = grammar.match(text, #/someone else was sitting (in|on) (.+) in (?:his|her|their) (?:room|area)/#),
          CaseRules.object(String(seated.2)) != nil {
          text = "with someone sitting \(seated.1) \(seated.2)"
        } else if let match = grammar.match(text, #/there was (.+) on (?:his|her|their) square/#),
          CaseRules.object(String(match.1)) != nil {
          text = "on " + match.1
        } else if let aligned = grammar.match(text, #/(?:there was (.+?)|(.+?) was) in (?:his|her|their) (column|row)((?: (?:and )?in (?:the same|another|a different) (?:room|area))?)/#),
          let noun = aligned.1 ?? aligned.2, CaseRules.object(String(noun)) != nil {
          text = "in the same \(aligned.3) as \(noun)\(aligned.4)"
        } else if let reverse = grammar.match(text, ClueOffset.relativeOccupant) {
          let opposite = switch reverse.3 {
          case "north": "south"
          case "south": "north"
          case "east": "west"
          default: "east"
          }
          text = "\(reverse.2) \(opposite) of someone \(reverse.1)"
        } else if let prefix = prefixes.first(where: { text.hasPrefix($0) }) {
          text.removeFirst(prefix.count)
          if person.victim == true { text = Self.victimCondition(text) ?? text }
        } else if person.victim == true, let condition = Self.victimCondition(text) {
          text = condition
        } else if text.hasPrefix("beside ") || text.hasPrefix("in the ") || text.hasPrefix("alone with ") {
          // Some cards omit the subject and verb.
        } else if !text.hasPrefix("the only person ") && !mentionsOutlaws(text)
          && !Feature.tasks.contains(where: { CaseRules.object(text) == $0 }) {
          review.append(detail + reason)
          continue
        }
        if text == "not an outlaw" || text == "not the outlaw" {
          eligible.remove(person.key)
          checked += 1
          continue
        }
        if text == "an outlaw" || text == "the outlaw" {
          involved.insert(person.name)
          required.insert(person.key)
          checked += 1
          continue
        }
        if mentionsOutlaws(text) {
          involved.insert(person.name)
          guard let valid = outlawClue(text) else {
            uncheckedOutlaws = true
            unresolved = true
            continue
          }
          checked += 1
          if !valid { conflicts.append(detail + "Placement conflicts with the outlaw clue") }
          continue
        }
        let negative = text.hasPrefix("not ")
        if negative {
          text.removeFirst(4)
          if text.contains(" and ") {
            review.append(detail + "Check which parts of the clue are negated")
            continue
          }
        }
        guard let result = evaluate(text) else { review.append(detail + reason); continue }
        checked += 1
        if result == negative { conflicts.append(detail + "Placement conflicts with the clue") }
      }
      if !sawClue && (person.victim != true || CaseRules.normalized(person.clue) != "the victim") { review.append("\(tag) · No readable clue.") }
      if !gridConflicts && !unresolved && prior == (conflicts.count, review.count) {
        confirmed.append(person.name)
      }
    }
    if matchRoles {
      // A unique perfect matching always has a forced pair. A stalled reduction
      // needs review, even if each role separately has a plausible holder.
      while let forced = domains.first(where: { $0.value.count == 1 }) {
        domains.removeValue(forKey: forced.key)
        for role in domains.keys { domains[role]?.subtract(forced.value) }
      }
      if domains.values.contains(where: \.isEmpty) { conflicts.append("The roles cannot be assigned to distinct people.") }
      else if !domains.isEmpty { review.append("Match the unidentified roles.") }
      else { checked += roles.count }
    }
    if !required.isSubset(of: eligible) {
      conflicts.append("A named outlaw violates the outlaw rules.")
    }
    if let count = rules.outlawCount {
      let assignments = Self.outlawAssignments(count, eligible: eligible, required: required, quotas: quotas)
      if assignments == 0 {
        conflicts.append("The placements don’t allow \(count) outlaw\(count == 1 ? "" : "s").")
        confirmed.removeAll { involved.contains($0) }
      } else if assignments != 1 { uncheckedOutlaws = true }
      else if !uncertainCandidates.isEmpty {
        // Unknown evidence cannot affect the result if that candidate
        // cannot belong to the only assignment satisfying the other clues.
        let known = eligible.subtracting(uncertainCandidates)
        if Self.outlawAssignments(count, eligible: known, required: required, quotas: quotas) != 1 {
          uncheckedOutlaws = true
        }
      }
    } else if !involved.isEmpty || !rules.outlawClues.isEmpty || !required.isEmpty {
      uncheckedOutlaws = true
    }
    if uncheckedOutlaws {
      review.append(Self.outlawWarning)
      confirmed.removeAll { involved.contains($0) }
    }
    var seen = Set<String>()
    review = review.filter { seen.insert($0).inserted }
    conflicts = conflicts.filter { seen.insert($0).inserted }
    // Summarize only after evaluating every supported clue. Preserve conflicts
    // and keep the report in review even when all ordinary checks succeed.
    if let warning = Self.specialWarning(original, plates: rules.plateRules, ranks: ranks) { review = [warning] }
  }
}


private extension SolutionReport {
  // A nil verdict is deliberate. The checker must not turn an unlabeled
  // room, an unrecognized object or an unidentified person into a zero count.
  // Infer the missing part of the map from the proposed placements. A partial
  // assignment is never enough to validate a reference to a named ship.
  private struct RegionChecks {
    // Each clue applies to the same region wherever its name occurs.
    var caves = [String: Set<Int>]()
    var decks = [String: Set<Int>]()
    var ghost: Set<Int>?
    var rules = Set<String>()
    var conflict: String?
    var warning: String?

    init(_ game: Puzzle, _ spots: [String: Spot]) {
      guard game.boards.count == 1, let map = game.boards.first, map.uncertain != true,
        let labels = map.labels else { return }
      let normalize = CaseRules.normalized
      let occupied = Set(spots.values.map(\.index))
      let clauses = game.rules.split(whereSeparator: { ".!?\n".contains($0) }).map { normalize(String($0)) }
      if let list = game.rules.firstMatch(of: #/(?i)identify the (ships|caves):\s*([^.\n]+)/#) {
        let cave = list.1.lowercased() == "caves"
        let names = list.2.split(separator: ",").map { normalize(String($0)) }
        let ships = labels.filter { $0.unknown }
        guard names.count == ships.count, names.count >= 2, Set(names).count == names.count else { return }
        let regions = ships.map { map.room(containing: map.labelCell($0)) }
        guard Set(regions).count == ships.count else { return }
        var domains = [String: Set<Int>]()
        for name in names {
          domains[name] = Set(ships.indices.filter { slot in
            if let entered = ships[slot].assignment, normalize(entered) != name { return false }
            let deck = regions[slot]
            for p in game.people {
              guard let i = spots[p.key]?.index else { return false }
              for sentence in p.clue.split(separator: ".") {
                let line = normalize(String(sentence))
                if cave {
                  if let clue = CaseRules.CaveClue(line), clue.name == name, !clue.matches(i, deck, map) { return false }
                  continue
                }
                if ["he was on " + name, "she was on " + name].contains(line), !deck.contains(i) { return false }
                if ["he was in the water beside " + name, "she was in the water beside " + name].contains(line) {
                  guard !deck.contains(i), (0..<4).contains(where: { map.neighbor(i,$0).map(deck.contains) == true }) else { return false }
                  if normalize(p.clue).contains("beside " + name + " it was occupied"), deck.isDisjoint(with: occupied) { return false }
                }
                if ["he was south of someone who was on " + name, "she was south of someone who was on " + name].contains(line),
                  !deck.contains(where: { occupied.contains($0) && $0 / map.cols < i / map.cols }) { return false }
              }
            }
            return true
          })
        }
        rules.insert(normalize(String(list.0)))
        while let forced = domains.first(where: { $0.value.count == 1 }), let slot = forced.value.first {
          if cave { caves[forced.key] = regions[slot] }
          else { decks[forced.key] = regions[slot] }
          domains.removeValue(forKey: forced.key)
          for name in domains.keys { domains[name]?.remove(slot) }
        }
        if domains.values.contains(where: \.isEmpty) { conflict = cave ? "No cave assignment fits these placements." : "No ship assignment fits these placements." }
        else if !domains.isEmpty { warning = cave ? "Check the cave names." : "Check the ship identities." }
        return
      }

      guard let shape = Frigate(game) else { return }
      for line in clauses {
        // Frigate.origins enforces the fixed footprint and clear water.
        // Only skip narrative on a board with a parsed frigate size.
        if line.wholeMatch(of: #/the ghost frigate (?:\w+ ){1,8}a ship (?:\w+ ){1,6}vanished into thin air/#) != nil
          || line == "it counts as an area like a normal ship"
          || line.wholeMatch(of: #/(?:find its exact position )?it was entirely on water (?:it )?cannot overlap the boulders and (?:it )?cannot be rotated/#) != nil
          || line == "to solve this case you ll need to find the exact location of this \(shape.width) \(shape.height) frigate" {
          rules.insert(line)
        }
      }
      guard let start = game.frigateOrigin else {
        warning = "Place the Ghost Frigate."
        return
      }
      guard shape.origins.contains(start) else {
        conflict = "Place the frigate entirely on clear water."
        return
      }
      let deck = shape.deck(start)
      ghost = deck
      decks["the ghost frigate"] = deck
    }
  }

}

extension SolutionReport {
  static func outdoorRooms(_ game: Puzzle) -> (lines: Set<String>, cells: Set<Int>)? {
    guard game.boards.count == 1, let map = game.boards.first, let labels = map.labels else { return nil }
    let lines = game.rules.lowercased().split(whereSeparator: { ".!?\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }
    let declarations = lines.filter { $0.hasSuffix(" are outside") || $0.hasSuffix(" is outside") }
    guard declarations.count == 1, let line = declarations.first, lines.contains("the other rooms are inside") else { return nil }
    let list = line.dropLast(line.hasSuffix(" are outside") ? " are outside".count : " is outside".count)
    var names = list.replacingOccurrences(of: " and ", with: ",").split(separator: ",").map {
      CaseRules.normalized(String($0)).replacingOccurrences(of: "^the ", with: "", options: .regularExpression)
    }
    var remaining = Set(map.cells.indices.filter { map.cells[$0].feature != .outside })
    var outside = Set<Int>()
    for label in labels {
      let room = map.room(containing: map.labelCell(label))
      guard room.isSubset(of: remaining) else { return nil }
      remaining.subtract(room)
      if let index = names.firstIndex(where: { $0 == CaseRules.normalized(label.text) }) {
        names.remove(at: index)
        outside.formUnion(room)
      }
    }
    guard remaining.isEmpty, names.isEmpty, !outside.isEmpty else { return nil }
    return ([CaseRules.normalized(line), "the other rooms are inside"], outside)
  }

  static func namedGroups(_ game: Puzzle) -> [String: Set<String>] {
    var result = [String: Set<String>]()
    var seen = Set<String>()
    for sentence in game.rules.split(whereSeparator: { ".!?\n".contains($0) }) {
      let line = CaseRules.normalized(String(sentence))
      guard let m = line.wholeMatch(of: #/(.+) are (\w+)s/#) else { continue }
      let name = String(m.2)
      guard seen.insert(name).inserted else { result[name] = nil; continue }
      let names = m.1.split(separator: " ").filter { $0 != "and" }
      let keys = names.compactMap { word -> String? in
        let matches = game.people.filter { CaseRules.normalized($0.name) == word }
        return matches.count == 1 ? matches[0].key : nil
      }
      if !names.isEmpty && Set(keys).count == names.count { result[name] = Set(keys) }
    }
    return result
  }

  private static func mapRule(_ line: String, _ game: Puzzle, _ legend: [String: Feature],
                              _ headings: Set<String>, _ spots: [String: Spot]) -> Bool? {
    guard game.boards.count == 1, let board = game.boards.first, board.uncertain != true else { return nil }
    let cells = board.cells
    if let groups = board.neighborRequirements(line) {
      return groups.allSatisfy { group in group.contains { cells[$0].placed != nil } }
    }
    switch line {
    case "no human was on the border of the grid" where headings.contains("gorilla"):
      return game.people.filter { $0.printedRole.map(CaseRules.normalized) != "gorilla" }.allSatisfy { person in
        guard let i = spots[person.key]?.index else { return false }
        return (0..<4).allSatisfy { board.neighbor(i,$0) != nil }
      }
    case "weapon racks represent ski racks":
      return cells.contains { $0.feature == .weaponsRack } ? true : nil
    case "blocked squares represent pumpkins", "bushes and pumpkins cannot be occupied":
      guard legend["pumpkin"] == .blocked, cells.contains(where: { $0.feature == .blocked }),
        cells.contains(where: { $0.feature == .shrub }) else { return nil }
      return !cells.contains { ($0.feature == .blocked || $0.feature == .shrub) && $0.placed != nil }
    case "baby gorilla cannot be occupied":
      guard cells.contains(where: { $0.feature == .animal }) else { return nil }
      return !cells.contains { $0.feature == .animal && $0.placed != nil }
    case "mule can be occupied":
      return cells.contains { $0.feature == .carriage } ? true : nil
    case "one mule occupies both empty columns":
      let empty = Set(0..<board.cols).subtracting(spots.values.map { $0.index % board.cols })
      let mules = board.objectSpans.filter { $0.kind == .carriage && !$0.vertical }
      guard !mules.isEmpty else { return nil }
      return empty.count == 2 && mules.contains { Set($0.cells.map { $0 % board.cols }) == empty }
    default: return nil
    }
  }

  private static func globalConstraint(_ line: String, in game: Puzzle, spots: [String: Spot], grammar: Grammar) -> Bool? {
    let boards = game.boards
    guard !boards.isEmpty, boards.allSatisfy({ $0.uncertain != true }) else { return nil }
    let normalize = CaseRules.normalized
    let count = CaseRules.number
    func axis(_ board: MapBoard, _ i: Int, _ rows: Bool) -> Int {
      rows ? i / board.cols : i % board.cols
    }
    func occupied(_ board: MapBoard, _ rows: Bool) -> Set<Int> {
      Set(board.cells.indices.compactMap { i in
        board.cells[i].placed == nil ? nil : axis(board, i, rows)
      })
    }
    if let m = grammar.match(line, #/(each grid has|this grid has|there is|there are|there was|there were) (\w+) empty (rows?|columns?)( on each (?:grid|train car))?/#),
      let n = count(String(m.2)), boards.count == 1 || m.1 == "each grid has" || m.4 != nil {
      let rows = m.3.hasPrefix("row")
      return boards.allSatisfy { board in
        (rows ? board.rows : board.cols) - occupied(board, rows).count == n
      }
    }
    if let m = grammar.match(line, #/this grid has (\w+) rows and (\w+) columns which means (\w+) (rows?|columns?) will be empty/#),
      boards.count == 1, let rows = count(String(m.1)), let cols = count(String(m.2)),
      let empty = count(String(m.3)) {
      let board = boards[0], vertical = m.4.hasPrefix("row")
      return board.rows == rows && board.cols == cols
        && (vertical ? rows : cols) - occupied(board, vertical).count == empty
    }
    if let m = grammar.match(line, #/empty grids these (\w+) characters must fit across (\w+) grids/#),
      let total = count(String(m.1)), let grids = count(String(m.2)) {
      return spots.count == total && boards.count == grids
    }
    if let m = grammar.match(line, #/no two people were in adjacent (rows|columns)/#) {
      return boards.allSatisfy { board in
        let positions = occupied(board, m.1 == "rows")
        return positions.allSatisfy { !positions.contains($0 + 1) }
      }
    }
    if let m = grammar.match(line, #/each (\w+) is its own grid/#) {
      guard boards.count > 1, boards.allSatisfy({ normalize($0.name).split(separator: " ").contains(m.1) })
      else { return nil }
      return Set(boards.map { normalize($0.name) }).count == boards.count
    }
    if let m = grammar.match(line, #/(\w+) people ride in each (\w+) except the (.+) which has (\w+)/#),
      let n = count(String(m.1)), let exception = count(String(m.4)),
      boards.filter({ normalize($0.name) == m.3 }).count == 1,
      boards.allSatisfy({ normalize($0.name).split(separator: " ").contains(m.2) }) {
      return boards.allSatisfy { board in
        board.cells.filter { $0.placed != nil }.count == (normalize(board.name) == m.3 ? exception : n)
      }
    }
    func people(_ list: String) -> [Person]? {
      // This form lists individual first names separated by commas and "and".
      let names = list.split(separator: " ").filter { $0 != "and" }
      let result = names.compactMap { name -> Person? in
        let matches = game.people.filter { normalize($0.name) == name }
        return matches.count == 1 ? matches.first : nil
      }
      guard !names.isEmpty, result.count == names.count, Set(result.map(\.key)).count == names.count
      else { return nil }
      return result
    }
    if let m = grammar.match(line, #/there were more (men|women) in (.+) than in (.+)/#),
      boards.count > 1, m.2 != m.3 {
      let expected = m.1 == "women" ? "she" : "he"
      var difference = 0
      for name in [m.2, m.3] {
        let matches = boards.indices.filter { normalize(boards[$0].name) == name }
        guard matches.count == 1, let index = matches.first else { return nil }
        for person in game.people where spots[person.key]?.board == index {
          guard let pronoun = subjectPronoun(person) else { return nil }
          if pronoun == expected { difference += name == m.2 ? 1 : -1 }
        }
      }
      return difference > 0
    }
    if let m = grammar.match(line, CaseRules.victimArea) {
      let labels = boards.enumerated().flatMap { b, board in
        (board.labels ?? []).filter { normalize($0.text) == m.1 || normalize($0.text) == m.1 + " area" }
          .map { (b, board.room(containing: board.labelCell($0))) }
      }
      let victims = game.people.filter { $0.victim == true }
      guard victims.count == 1, let victim = victims.first, let position = spots[victim.key],
        labels.count == 1, let (b, region) = labels.first else { return nil }
      return position.board == b && region.contains(position.index)
        && region.filter { boards[b].cells[$0].placed != nil }.count == 2
    }
    guard boards.count == 1 else { return nil }
    let board = boards[0], cells = board.cells
    let placed = cells.indices.filter { cells[$0].placed != nil }
    let roster = Dictionary(uniqueKeysWithValues: game.people.map { ($0.key, $0) })
    func pronoun(_ i: Int) -> String? {
      guard let key = cells[i].placed, let person = roster[key] else { return nil }
      return subjectPronoun(person)
    }
    if let m = grammar.match(line, CaseRules.alternatingLines),
      m.1 == m.2 {
      var groups = [Int: String]()
      for i in placed {
        guard let group = pronoun(i) else { return nil }
        let coordinate = axis(board, i, m.1 == "rows")
        if groups[coordinate - 1] == group || groups[coordinate + 1] == group { return false }
        groups[coordinate] = group
      }
      return true
    }
    if let m = grammar.match(line, #/each empty (row|column) contains (.+)/#),
      let kind = CaseRules.object(String(m.2)) {
      let rows = m.1 == "row"
      let matches = cells.indices.filter { cells[$0].feature == kind }
      guard !matches.isEmpty else { return nil }
      let lines = occupied(board, rows)
      return lines.union(matches.map { axis(board, $0, rows) }).count == (rows ? board.rows : board.cols)
    }
    if let m = grammar.match(line, CaseRules.emptyObjects),
      let n = count(String(m.1)), let kind = CaseRules.object(String(m.2)) {
      let rows = m.3 == "row"
      let matches = cells.indices.filter { cells[$0].feature == kind }
      guard !matches.isEmpty else { return nil }
      let lines = occupied(board, rows)
      let empty = matches.map { axis(board, $0, rows) }.filter { !lines.contains($0) }
      // If each object has its own line, the wording is distributive.
      // Otherwise grouping on more than one line may need review.
      if Set(empty).count > 1 && Set(matches.map { axis(board, $0, rows) }).count != matches.count { return nil }
      return empty.count == n
    }
    func contains(_ i: Int, _ feature: Feature) -> Bool {
      feature == .carpet ? cells[i].hasCarpet : cells[i].feature == feature
    }
    func beside(_ i: Int, _ object: Int) -> Bool {
      (0..<4).contains { side in
        board.neighbor(i, side) == object && !cells[i].dividesRoom(side)
          && !cells[object].dividesRoom((side + 2) % 4)
      }
    }
    if let groups = board.typeNeighborRequirements(line) {
      return groups.allSatisfy { !$0.isDisjoint(with: placed) }
    }
    if line == "for example at least one cow had someone beside it and so on",
      game.rules.localizedCaseInsensitiveContains("beside each type of object and animal") { return true }
    if let m = grammar.match(line, #/(?:someone|at least one person) was (?:in|on) (.+)/#),
      let kind = CaseRules.object(String(m.1)), cells.indices.contains(where: { contains($0, kind) }) {
      return placed.contains { contains($0, kind) }
    }
    if let m = grammar.match(line, #/all the (\w+) but (\w+) were occupied/#),
      let kind = CaseRules.object(String(m.1)), let n = count(String(m.2)) {
      let all = Set(cells.indices.filter { cells[$0].feature == kind })
      let groups = board.objectSpans.filter { $0.kind == kind }
      guard !groups.isEmpty, Set(groups.flatMap(\.cells)) == all else { return nil }
      return groups.filter { group in group.cells.allSatisfy { cells[$0].placed == nil } }.count == n
    }
    if let m = grammar.match(line, #/(?:there was exactly (\w+) person|no (women|men|woman|man)) (?:was |were )?(?:beside|next to) (.+)/#),
      let kind = CaseRules.object(String(m.3)) {
      let objects = cells.indices.filter { cells[$0].feature == kind }
      guard !objects.isEmpty, !placed.contains(where: { contains($0, kind) }) else { return nil }
      let neighbors = placed.filter { i in objects.contains { beside(i, $0) } }
      if let group = m.2 {
        let excluded = group.hasPrefix("w") ? "she" : "he"
        let genders = neighbors.compactMap(pronoun)
        guard genders.count == neighbors.count else { return nil }
        return !genders.contains(excluded)
      }
      guard let word = m.1, let n = count(String(word)) else { return nil }
      return neighbors.count == n
    }
    // In paired rules count people per object, rather than the union of
    // neighbors. The same person may stand beside more than one object.
    if let m = grammar.match(line, #/(\w+) (\w+) each had exactly (\w+) (?:person|people) beside them/#),
      let kind = CaseRules.object(String(m.2)), let n = count(String(m.1)), let per = count(String(m.3)) {
      let objects = cells.indices.filter { cells[$0].feature == kind }
      guard !objects.isEmpty, !placed.contains(where: { contains($0, kind) }),
        !board.objectSpans.contains(where: { $0.kind == kind }) else { return nil }
      return objects.filter { j in placed.filter { beside($0, j) }.count == per }.count == n
    }
    if let m = grammar.match(line, #/no one was beside the other (\w+) (\w+)/#),
      let kind = CaseRules.object(String(m.2)), let n = count(String(m.1)),
      game.rules.components(separatedBy: ".").contains(where: { clause in
        let text = normalize(clause)
        return text.contains(" \(m.2) each had exactly ") && text.hasSuffix(" beside them")
      }) {
      let objects = cells.indices.filter { cells[$0].feature == kind }
      guard !objects.isEmpty, !placed.contains(where: { contains($0, kind) }),
        !board.objectSpans.contains(where: { $0.kind == kind }) else { return nil }
      return objects.filter { j in !placed.contains { beside($0, j) } }.count == n
    }
    if let m = grammar.match(line, #/the (\w+) squares sharing an edge with the (.+) count as beside it/#),
      let n = count(String(m.1)), let kind = CaseRules.object(String(m.2)) {
      let objects = cells.indices.filter { cells[$0].feature == kind }
      guard !objects.isEmpty, board.objectSpans.contains(where: { Set($0.cells) == Set(objects) }) else { return nil }
      let neighbors = cells.indices.filter { i in
        cells[i].feature != .outside && !objects.contains(i) && objects.contains { beside(i, $0) }
      }
      return neighbors.count == n
    }
    if let m = grammar.match(line, #/no (\w+)s were on a glyph square/#) {
      let members = game.people.filter { normalize($0.role) == m.1 || normalize($0.printedRole ?? "") == m.1 }
      guard !members.isEmpty, cells.contains(where: { $0.corner == .ra || $0.corner == .anubis }) else { return nil }
      return members.allSatisfy { p in
        guard let spot = spots[p.key] else { return false }
        return cells[spot.index].corner != .ra && cells[spot.index].corner != .anubis
      }
    }
    if let m = grammar.match(line, #/every (\w+) was on the border of the grid/#) {
      let members = game.people.filter { normalize($0.role) == m.1 || normalize($0.printedRole ?? "") == m.1 }
      guard !members.isEmpty else { return nil }
      return members.allSatisfy { p in
        guard let i = spots[p.key]?.index else { return false }
        return (0..<4).contains { board.neighbor(i, $0) == nil }
      }
    }
    if let m = grammar.match(line, #/(.+) were in different (?:rooms|areas)/#),
      let group = people(String(m.1)), group.count > 1 {
      let anchors = group.compactMap { p in spots[p.key].flatMap { board.room(containing: $0.index).min() } }
      return Set(anchors).count == group.count
    }
    if let m = grammar.match(line, #/each (\w+) was in a different (?:room|area)/#),
      game.people.allSatisfy({ !$0.role.isEmpty }) {
      let group = game.people.filter { normalize($0.role) == m.1 }
      guard !group.isEmpty else { return nil }
      let anchors = group.compactMap { p in spots[p.key].flatMap { board.room(containing: $0.index).min() } }
      return Set(anchors).count == group.count
    }

    if let m = grammar.match(line, #/(?:let s see )?there were exactly (\w+) suspects on the crime scene plus the victim/#),
      let n = count(String(m.1)) {
      return game.people.filter { $0.victim == true }.count == 1
        && game.people.filter { $0.victim != true }.count == n
    }
    if let m = grammar.match(line, #/we know (.+) were (?:truly )?there/#),
      let group = people(String(m.1)) {
      return group.allSatisfy { spots[$0.key] != nil }
    }
    if let m = grammar.match(line, #/remember (\w+) isn t a suspect/#),
      let group = people(String(m.1)), let person = group.first {
      return person.victim == true
    }
    if let m = grammar.match(line, #/(\w+) people were at sea and (\w+) people were on land/#),
      let sea = count(String(m.1)), let land = count(String(m.2)), game.interpretation.ships {
      var atSea = 0
      for i in placed {
        guard let name = board.roomName(at: i), let kind = Terrain(name) else { return nil }
        if kind.atSea { atSea += 1 }
      }
      return atSea == sea && placed.count - atSea == land
    }
    if let m = grammar.match(line, #/the front seat of each (car|truck|bus) is on the (left|right) and the back seat is on the (left|right)/#),
      m.2 != m.3 {
      guard let feature = ClueObjects(game).resolve(String(m.1)) else { return nil }
      let vehicles = board.objectSpans.filter { $0.kind == feature }
      guard !vehicles.isEmpty, Set(vehicles.flatMap(\.cells)) == Set(cells.indices.filter { contains($0, feature) })
      else { return nil }
      for vehicle in vehicles {
        guard !vehicle.vertical, let front = vehicle.front(on: board) else { return nil }
        if front != (m.2 == "left" ? vehicle.cells.first : vehicle.cells.last) { return false }
      }
      return true
    }
    if grammar.match(line, #/only the rear half of each float can be occupied/#) != nil,
      game.paradeFloats {
      let floats = board.objectSpans(parade: true).filter { $0.kind == .carriage }
      guard !floats.isEmpty, floats.allSatisfy({ $0.cells.count == 8 }),
        Set(cells.indices.filter { contains($0, .carriage) }).isSubset(of: Set(floats.flatMap(\.cells))) else { return nil }
      return floats.allSatisfy { float in
        float.cells.allSatisfy { cells[$0].placed == nil || cells[$0].feature == .carriage }
      }
    }
    // A role restriction needs a complete list of identified members.
    if let m = grammar.match(line, #/no (\w+)s were in (.+) or in (.+)/#),
      let first = CaseRules.object(String(m.2)), let second = CaseRules.object(String(m.3)),
      cells.indices.contains(where: { contains($0, first) }),
      cells.indices.contains(where: { contains($0, second) }) {
      let groups = game.rules.split(whereSeparator: { ".!?\n".contains($0) }).compactMap { part -> [Person]? in
        guard let names = normalize(String(part)).wholeMatch(of: #/(.+) are (\w+)s/#), names.2 == m.1
        else { return nil }
        return people(String(names.1))
      }
      guard groups.count == 1, let members = groups.first else { return nil }
      return members.allSatisfy { person in
        guard let i = spots[person.key]?.index else { return false }
        return !contains(i, first) && !contains(i, second)
      }
    }
    // A generic occupancy prohibition requires identifiable map symbols.
    // Do not infer a missing object just because a map has blocked tiles.
    if let m = grammar.match(line, #/(.+?) cannot be occupied/#) {
      let nouns = m.1.components(separatedBy: " and ")
      let features = nouns.compactMap { name -> Feature? in
        if let item = CaseRules.object(name) { return item }
        if name == "water lilies" { return .lilyPad }
        return nil
      }
      guard features.count == nouns.count, features.allSatisfy({ item in cells.contains { $0.feature == item } })
      else { return nil }
      return placed.allSatisfy { !features.contains(cells[$0].feature) }
    }
    // Named-region quantifiers require a complete, unambiguous partition.
    // Exclude external squares and reject displaced or duplicate labels.
    guard let labels = board.labels, !labels.isEmpty else { return nil }
    var regions = [String: Set<Int>]()
    var remaining = Set(cells.indices.filter { cells[$0].feature != .outside })
    for label in labels {
      let name = normalize(label.text)
      let index = board.labelCell(label)
      guard !name.isEmpty, regions[name] == nil, remaining.contains(index) else { return nil }
      let region = board.room(containing: index)
      regions[name] = region
      remaining.subtract(region)
    }

    func selected(_ name: String) -> [Set<Int>] { CaseRules.selectedRooms(name, in: regions) }
    func occupants(_ region: Set<Int>) -> [Int] { placed.filter(region.contains) }
    if let m = grammar.match(line, CaseRules.emptyBesideRegion) {
      let rows = m.1 == "row"
      let group = selected(String(m.3))
      guard remaining.isDisjoint(with: placed), !group.isEmpty, rows == (m.2 == "above" || m.2 == "below") else { return nil }
      let lines = occupied(board, rows)
      return group.flatMap(occupants).allSatisfy { i in
        let next = axis(board, i, rows) + (m.2 == "above" || m.2 == "left of" ? -1 : 1)
        return (0..<(rows ? board.rows : board.cols)).contains(next) && !lines.contains(next)
      }
    }
    guard remaining.isEmpty else { return nil }
    if let m = grammar.match(line, #/there were (\w+) people west of the (.+) and (\w+) people east of the (.+)/#),
      m.2 == m.4, let west = count(String(m.1)), let east = count(String(m.3)),
      let divider = regions[String(m.2)] {
      // A meandering boundary is not a fixed column. Require one contiguous
      // crossing per row and compare each person with their local crossing.
      var left = 0, right = 0
      for i in placed {
        let band = divider.filter { $0 / board.cols == i / board.cols }
        guard let lo = band.min(), let hi = band.max(), hi - lo + 1 == band.count else { return nil }
        if i < lo { left += 1 }
        if i > hi { right += 1 }
      }
      return left == west && right == east
    }
    if let m = grammar.match(line, #/there (?:was|were) exactly (\w+) empty (.+)/#),
      let n = count(String(m.1)) {
      let group = selected(String(m.2))
      guard !group.isEmpty else { return nil }
      return group.filter { occupants($0).isEmpty }.count == n
    }
    if let m = grammar.match(line, #/there (?:was|were) exactly (\w+) (?:person|people) in (?:the )?(.+)/#),
      let n = count(String(m.1)) {
      let group = selected(String(m.2))
      guard !group.isEmpty else { return nil }
      return group.flatMap(occupants).count == n
    }
    if let m = grammar.match(line, #/there was exactly (\w+) (?:person|people) (?:in|on) (.+) in each (?:room|area)/#),
      let n = count(String(m.1)), let kind = CaseRules.object(String(m.2)),
      cells.indices.contains(where: { contains($0, kind) }) {
      return regions.values.allSatisfy { region in occupants(region).filter { contains($0, kind) }.count == n }
    }
    if let m = grammar.match(line, #/there was a different number of people in each (.+)/#) {
      let group = selected(String(m.1))
      guard group.count >= 2 else { return nil }
      return Set(group.map { occupants($0).count }).count == group.count
    }
    if let m = grammar.match(line, #/every (\w+) had a unique number of people(?: 0 is possible)?/#) {
      let group = selected(String(m.1))
      guard group.count >= 2 else { return nil }
      return Set(group.map { occupants($0).count }).count == group.count
    }
    if let m = grammar.match(line, #/(even|odd) numbered (\w+)s have an? (even|odd) number of occupants(?: this includes zero occupants)?/#) {
      var seen = false
      for (name, indices) in regions {
        let parts = name.split(separator: " ")
        guard parts.first == m.2 else { continue }
        guard parts.count == 2, let number = Int(parts[1]) else { return nil }
        guard number.isMultiple(of: 2) == (m.1 == "even") else { continue }
        seen = true
        if occupants(indices).count.isMultiple(of: 2) != (m.3 == "even") { return false }
      }
      return seen ? true : nil
    }
    if let m = grammar.match(line, CaseRules.areaGender),
      let indices = regions[String(m.3)] {
      let expected = m.2.hasPrefix("w") ? "she" : "he"
      for i in occupants(indices) {
        guard let gender = pronoun(i) else { return nil }
        if (gender == expected) != (m.1 == "only") { return false }
      }
      return true
    }
    if let m = grammar.match(line, #/no one was (?:in|on) the (.+)/#), let indices = regions[String(m.1)] {
      return occupants(indices).isEmpty
    }
    if let m = grammar.match(line, CaseRules.ownRegions),
      let group = people(String(m.1)), group.count > 1 {
      for p in group {
        let prefix = normalize(p.name) + " s "
        let matches = regions.filter { $0.key.hasPrefix(prefix) && (!m.2.hasPrefix("unit") || $0.key == prefix + "unit") }
        guard !matches.isEmpty, let spot = spots[p.key] else { return nil }
        if !matches.values.contains(where: { $0.contains(spot.index) }) { return false }
      }
      return true
    }
    if let m = grammar.match(line, #/only (\w+)s could be in (\w+)s/#) {
      let group = selected(String(m.2))
      guard !group.isEmpty, game.people.allSatisfy({ !$0.role.isEmpty }),
        game.people.contains(where: { normalize($0.role) == m.1 }) else { return nil }
      return group.flatMap(occupants).allSatisfy { i in
        guard let key = cells[i].placed, let person = roster[key] else { return false }
        return normalize(person.role) == m.1
      }
    }
    if let m = grammar.match(line, #/each (\w+) had at least one (\w+) in it/#) {
      let group = selected(String(m.1))
      guard !group.isEmpty, game.people.allSatisfy({ !$0.role.isEmpty }),
        game.people.contains(where: { normalize($0.role) == m.2 }) else { return nil }
      return group.allSatisfy { region in
        occupants(region).contains { i in
          guard let key = cells[i].placed, let person = roster[key] else { return false }
          return normalize(person.role) == m.2
        }
      }
    }
    return nil
  }
}
