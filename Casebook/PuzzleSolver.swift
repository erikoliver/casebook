// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension Puzzle {
  var skipAutomaticSolve: Bool {
    if let pool = suspectPool, boards.count != 1 || pool.count > min(boards[0].rows, boards[0].cols) { return true }
    if PortraitReview.isMatching(self) { return GamerPortraits(self) == nil }
    let text = CaseRules.normalized(rules)
    if PuzzleVariants(self) != nil { return false }
    return text.contains("repeated by the parrot") || people.contains {
      CaseRules.normalized($0.clue).contains("parrot repeats another suspect")
    }
  }
}

// Search for counterexamples, never reveal the first completion as a move.
// The cheap pass deliberately admits extra layouts. If that doesn't settle
// anything, retry with the complete solution grammar at each leaf.
struct PuzzleSolver {
  static let layoutLimit = 256
  private let game: Puzzle
  private let map: MapBoard
  private let initial: [[Int]]
  private let pending: [Int]
  private let room: [Int]
  private let company: [CompanyRule]
  private var distinctRooms = [[Int]]()
  private var occupiedRoomCount: Int?
  private let requiredRooms: Set<Int>
  private let victim: Int?
  private let solo: Set<Int>
  private let anubis, ra: Set<Int>
  private let links: [Link]
  private struct Witness {
    let owner: Int
    let eligible, cells: Set<Int>
    let offset: ClueOffset
    var alone = false
  }
  private let witnesses: [Witness]
  // Try the small set of possible name assignments, keeping a square if
  // it works under any assignment. Cave names are never written to the map.
  private var caves: CaveOptions?
  private struct CaveOptions {
    var assignments = [[Set<Int>]]()
    var clues = [(person: Int, name: Int, rule: CaseRules.CaveClue)]()
    let cols: Int

    init?(_ game: Puzzle) {
      guard let list = game.rules.firstMatch(of: #/(?i)identify the caves:\s*([^.\n]+)/#),
        let board = game.boards.first, board.uncertain != true, let labels = board.labels else { return nil }
      let names = list.1.split(separator: ",").map { CaseRules.normalized(String($0)) }
      let slots = labels.filter(\.unknown)
      guard (2...5).contains(names.count), names.count == slots.count, Set(names).count == names.count else { return nil }
      let regions = slots.map { board.room(containing: board.labelCell($0)) }
      guard Set(regions).count == regions.count else { return nil }
      cols = board.cols
      for (k,p) in game.people.enumerated() {
        for part in p.clue.split(separator: ".") {
          if let clue = CaseRules.CaveClue(CaseRules.normalized(String(part))), let n = names.firstIndex(of: clue.name) {
            clues.append((k,n,clue))
          }
        }
      }
      guard !clues.isEmpty else { return nil }
      func assign(_ used: [Int]) {
        if used.count == names.count { assignments.append(used.map { regions[$0] }); return }
        for i in slots.indices where !used.contains(i) {
          if let name = slots[i].assignment, CaseRules.normalized(name) != names[used.count] { continue }
          assign(used + [i])
        }
      }
      assign([])
    }

    func restrict(_ choices: inout [[Int]], solo: Set<Int>) -> Bool {
      var support = Array(repeating: Set<Int>(), count: choices.count)
      assignment: for regions in assignments {
        var options = choices
        for (k,n,clue) in clues where clue.count != nil {
          let cells = regions[n]
          options[k].removeAll { !cells.contains($0) }
          if options[k].isEmpty { continue assignment }
          for j in options.indices where j != k && (clue.count == 1 || solo.contains(j)) {
            options[j].removeAll(where: cells.contains)
          }
        }
        if options.contains(where: \.isEmpty) { continue }
        for (k,n,clue) in clues {
          let cells = regions[n]
          let forced = options.indices.filter { cells.isSuperset(of: options[$0]) }
          if let count = clue.count {
            let possible = options.indices.filter { !cells.isDisjoint(with: options[$0]) }
            if possible.count < count || forced.count > count { continue assignment }
            if possible.count == count {
              for j in possible { options[j].removeAll { !cells.contains($0) } }
            } else if forced.count == count {
              for j in options.indices where !forced.contains(j) { options[j].removeAll(where: cells.contains) }
            }
          } else if let offset = clue.offset {
            let lone = forced.first(where: solo.contains)
            let candidates = options.indices.filter { $0 != k && (lone == nil || lone == $0) }
            let targets = candidates.flatMap { options[$0].filter(cells.contains) }
            func fits(_ a: Int, _ b: Int) -> Bool { b / cols - a / cols == offset && a % cols != b % cols }
            options[k].removeAll { a in !targets.contains { fits(a,$0) } }
            if let lone {
              let origins = options[k]
              options[lone].removeAll { b in !origins.contains { fits($0,b) } }
            }
          }
          if options.contains(where: \.isEmpty) { continue assignment }
        }
        for k in options.indices { support[k].formUnion(options[k]) }
      }
      for k in choices.indices { choices[k].removeAll { !support[k].contains($0) } }
      return !choices.contains(where: \.isEmpty)
    }
  }

  // Keep every reference to an outlaw tied to a possible person and square.
  // Unknown clauses stay with the full checker.
  private var outlaws: OutlawRules?
  private struct OutlawRules {
    let count: Int
    let separate, paired, company: Bool
    var excluded = Set<Int>(), known = Set<Int>(), clear = Set<Int>()
    struct Reference {
      let owner: Int
      let accepts: (Int, Int) -> Bool
    }
    var references = [Reference]()
    let allowed: Set<Int>?

    init?(_ game: Puzzle, rules: CaseRules, areas: [Int]) {
      guard let n = rules.outlawCount, n > 0, !rules.ships else { return nil }
      count = n
      allowed = rules.outlawLocations.values.reduce(nil as Set<Int>?) { $0?.intersection($1) ?? $1 }
      let lines = Set(rules.outlawClues.map(CaseRules.normalized))
      paired = !lines.isDisjoint(with: ["both outlaws were alone with a non outlaw", "all outlaws were alone with a non outlaw"])
      separate = paired || lines.contains("all outlaws were in different areas")
      company = paired || game.rules.split(whereSeparator: { ".!?\n".contains($0) }).contains {
        CaseRules.normalized(String($0)) == "no outlaw was alone"
      }
      let board = game.boards[0], cols = board.cols
      let spans = board.objectSpans(parade: game.paradeFloats)
      for (k,p) in game.people.enumerated() {
        if p.victim == true { excluded.insert(k) }
        for part in p.clue.split(whereSeparator: { ".!?\n".contains($0) }) {
          let line = CaseRules.normalized(String(part))
          switch line {
          case "not an outlaw", "not the outlaw": excluded.insert(k)
          case "an outlaw", "the outlaw": known.insert(k)
          case "there were no outlaws in her area", "there were no outlaws in his area",
               "the outlaw was not in his area", "the outlaw was not in her area": clear.insert(k)
          default: break
          }
          if let m = line.wholeMatch(of: #/(?:he|she) was (north|south|east|west) of (?:an|the) outlaw/#) {
            let direction = String(m.1)
            references.append(Reference(owner: k) { i,j in
              ClueOffset.compass(direction, rows: i / cols - j / cols, columns: i % cols - j % cols)
            })
          }
          if let m = line.wholeMatch(of: #/(?:he|she) was ((?:exactly )?\w+ (?:rows?|columns?) (?:north|south|east|west)) of (?:an|the) outlaw(?: who was (.+))?/#),
            let offset = ClueOffset(String(m.1)) {
            let other = m.2 == "in another area"
            var id: Int?
            if let extra = m.2, let label = extra.wholeMatch(of: #/(?:on|in) the (.+)/#) {
              let matches = (board.labels ?? []).filter { CaseRules.normalized($0.text) == label.1 && !$0.unknown }
              if matches.count == 1 { id = areas[board.labelCell(matches[0])] }
            }
            references.append(Reference(owner: k) { [id] i,j in
              (!other || areas[i] != areas[j]) && (id == nil || areas[j] == id)
                && offset.matches(i / cols - j / cols, i % cols - j % cols)
            })
          }
          let local = line.wholeMatch(of: #/there was an outlaw beside (.+) in (?:his|her) area/#)
          let with = line.wholeMatch(of: #/(?:he|she) was (?:(?:in|on) .+? )?with (?:an|the) outlaw(?: who was beside (.+))?/#)
          if local != nil || with != nil {
            var cells: Set<Int>?
            if let object = local?.1 ?? with?.1, let kind = CaseRules.object(String(object)),
              !kind.edge, kind != .cat, board.cells.contains(where: { $0.matchesObject(kind) }) {
              cells = Set(board.cells.indices.filter { board.besideObject(kind, at: $0, spans: spans, rules: rules, placed: []) })
            }
            references.append(Reference(owner: k) { [cells] i,j in areas[i] == areas[j] && cells?.contains(j) != false })
          }
        }
      }
    }

    func restrict(_ choices: inout [[Int]], room: [Int], cols: Int, solo: Set<Int>) -> Bool {
      let areas = choices.map { Set($0.map { room[$0] }) }
      let fixed = areas.map { $0.count == 1 ? $0.first : nil }
      let forbidden = Set(clear.compactMap { fixed[$0] })
      var possible = choices
      for k in choices.indices {
        if excluded.contains(k) || clear.contains(k) || (company && solo.contains(k)) ||
          (known.count == count && !known.contains(k)) { possible[k] = []; continue }
        let invalid = areas[k].filter { id in
          if forbidden.contains(id) || (separate && known.contains { $0 != k && fixed[$0] == id }) { return true }
          if paired && fixed.indices.filter({ $0 != k && fixed[$0] == id }).count > 1 { return true }
          return company && !areas.indices.contains { $0 != k && !solo.contains($0) && areas[$0].contains(id) }
        }
        possible[k].removeAll { invalid.contains(room[$0]) || allowed?.contains($0) == false }
      }
      var forced = known
      for ref in references {
        let k = ref.owner
        let own = choices[k]
        var witnesses = [Int]()
        var supported = Set<Int>()
        for j in possible.indices where j != k && !possible[j].isEmpty {
          let matches = possible[j].filter { b in
            var found = false
            for a in own where a / cols != b / cols && a % cols != b % cols && ref.accepts(a,b) {
              supported.insert(a)
              found = true
            }
            return found
          }
          if !matches.isEmpty { witnesses.append(j) }
          if count == 1 { possible[j] = matches }
        }
        guard let first = witnesses.first else { return false }
        choices[k].removeAll { !supported.contains($0) }
        if count == 1 { possible[k] = [] }
        if witnesses.count == 1 {
          forced.insert(first)
          possible[first].removeAll { b in !own.contains { a in
            a / cols != b / cols && a % cols != b % cols && ref.accepts(a,b)
          } }
        }
      }
      let candidates = possible.indices.filter { !possible[$0].isEmpty }
      guard candidates.count >= count, forced.count <= count else { return false }
      if separate && Set(possible.joined().map { room[$0] }).count < count { return false }
      if candidates.count == count { forced.formUnion(candidates) }
      for k in forced {
        let cells = Set(possible[k])
        choices[k].removeAll { !cells.contains($0) }
      }
      return !choices.contains(where: \.isEmpty)
    }
  }

  private var coverage = [Set<Int>]()
  private var typeCoverage: TypeCoverage?

  // Each bit means that standing here covers one required type. Search
  // only distinct combinations, ignoring row and column conflicts here.
  // This gives a necessary condition, never a reason to accept a layout.
  struct TypeCoverage {
    let masks: [Int]
    let all: Int

    init?(_ groups: [Set<Int>], cellCount: Int) {
      // Larger sets still get the per-type checks below.
      guard (1...12).contains(groups.count) else { return nil }
      var bits = Array(repeating: 0, count: cellCount)
      for (type, cells) in groups.enumerated() {
        for i in cells { bits[i] |= 1 << type }
      }
      masks = bits
      all = (1 << groups.count) - 1
    }

    func feasible(_ choices: [[Int]]) -> Bool {
      var missing = all
      for cells in choices where cells.count == 1 { missing &= ~masks[cells[0]] }
      if missing == 0 { return true }
      let options = choices.filter { $0.count > 1 }.map { cells in
        Set(cells.map { masks[$0] & missing }).filter { $0 != 0 }
      }.filter { !$0.isEmpty }.sorted { $0.count < $1.count }
      var remaining = Array(repeating: 0, count: options.count + 1)
      for k in options.indices.reversed() { remaining[k] = options[k].reduce(remaining[k+1], |) }
      var failed = Set<Int>()
      func fits(_ k: Int, _ need: Int) -> Bool {
        if need == 0 { return true }
        if remaining[k] & need != need { return false }
        let key = k * (all + 1) + need
        if failed.contains(key) { return false }
        if failed.count >= 1024 { return true } // Defer expensive cases to the main search.
        for option in options[k] where fits(k + 1, need & ~option) { return true }
        failed.insert(key)
        return false
      }
      return fits(0, missing)
    }
  }
  // A required square has to survive both the row and the column of
  // every placement. The placement can itself satisfy the requirement.
  static func preserveRequiredSquare(_ cells: Set<Int>, in choices: inout [[Int]], columns: Int) -> Bool {
    let available = cells.filter { i in choices.contains { $0.contains(i) } }
    guard let first = available.first else { return false }
    // Only cells in the first candidate's row or column could block them all.
    for k in choices.indices {
      choices[k].removeAll { i in
        guard (i / columns == first / columns || i % columns == first % columns),
          !available.contains(i) else { return false }
        return available.allSatisfy { i / columns == $0 / columns || i % columns == $0 % columns }
      }
      if choices[k].isEmpty { return false }
    }
    return true
  }

  private let totals: [(Set<Int>, Int)]
  private var minimums = [MinimumOccupancy]()

  // Only members of the group need these squares. Other people can use
  // them too, provided enough distinct rows and columns remain available.
  struct MinimumOccupancy {
    let count: Int
    let eligible: [Int]
    let cells: Set<Int>

    func restrict(_ domains: inout [[Int]], columns: Int) -> Bool {
      let candidates = eligible.filter { !cells.isDisjoint(with: domains[$0]) }
      guard candidates.count >= count else { return false }
      if candidates.count == count {
        for k in candidates { domains[k].removeAll { !cells.contains($0) } }
      }
      let options = candidates.map { domains[$0].filter(cells.contains) }.sorted { $0.count < $1.count }
      var rows = Set<Int>(), cols = Set<Int>()
      // This is a pruning pass. Leave expensive, inconclusive cases to
      // the deadline-aware search and the final checker.
      var probes = 2048
      func fits(_ start: Int, _ needed: Int) -> Bool {
        if needed == 0 { return true }
        for k in start...(options.count - needed) {
          for cell in options[k] {
            probes -= 1
            if probes < 0 { return true }
            let r = cell / columns, c = cell % columns
            if rows.contains(r) || cols.contains(c) { continue }
            rows.insert(r)
            cols.insert(c)
            if fits(k + 1, needed - 1) { return true }
            rows.remove(r)
            cols.remove(c)
          }
        }
        return false
      }
      return fits(0, count)
    }
  }
  private let deadline: ContinuousClock.Instant
  private var budget: Int
  private var rejected = Set<[Int]>()
  private var checked = Set<[Int]>()
  private var full = false
  private var enumerating = false
  private var layouts = [[Int]]()
  private let frigate: Frigate?
  private var shipOrigins = [Int]()
  private var needsReview = false
  private let grammar = SolutionReport.Grammar()

  init?(_ original: Puzzle, lists: [ClueHint.Options], budget: Int = 40_000, duration: Duration = .milliseconds(500), variant: Bool = false) {
    guard original.boards.count == 1, !original.skipAutomaticSolve, !lists.isEmpty,
      original.people.count == lists.count + original.placed.count,
      Set(original.people.map(\.key)).count == original.people.count else { return nil }
    var puzzle = original
    // Only named placements and the restrictions already applied by options
    // are facts for this search. Never validate pencil marks as occupants.
    var board = original.boards[0]
    for i in board.cells.indices {
      let key = board.cells[i].placed
      board.cells[i].erase()
      if let key, !symbols.contains(key) { board.cells[i].placed = key }
    }
    puzzle.boards[0] = board
    let rules = puzzle.interpretation
    grammar.ranks = RankedTables(puzzle)
    let people = puzzle.people
    var domains = people.map { p in
      lists.first { $0.person.key == p.key }?.choices ?? board.cells.indices.filter { board.cells[$0].placed == p.key }
    }
    guard variant || domains.allSatisfy({ !$0.isEmpty }), board.cells.compactMap(\.placed).count == puzzle.placed.count,
      rules.conflicts(in: puzzle).isEmpty else { return nil }
    self.game = puzzle
    frigate = Frigate(puzzle)
    // Even an interrupted search with no completed layouts can already
    // identify clues whose evidence is missing from the map.
    let portraits = PortraitReview(puzzle)
    grammar.portraits = portraits
    needsReview = portraits.reminder != nil
    self.map = original.boards[0]
    self.budget = budget
    deadline = .now + duration
    var areas = Array(repeating: -1, count: board.cells.count)
    for i in board.cells.indices where areas[i] == -1 {
      for j in rules.areaLinks.room(board, i) { areas[j] = i }
    }
    room = areas
    anubis = Set(board.cells.indices.filter { board.cells[$0].corner == .anubis })
    ra = Set(board.cells.indices.filter { board.cells[$0].corner == .ra })
    for k in people.indices where rules.cats {
      if let required = rules.catNeighbors[people[k].key] {
        domains[k].removeAll { board.besideCat($0) != required }
      }
    }
    caves = CaveOptions(puzzle)
    outlaws = OutlawRules(puzzle, rules: rules, areas: areas)
    let labels = (board.labels ?? []).filter { !rules.areaLinks.repeated.contains(board.labelCell($0)) }
    let ids = Set(labels.map { areas[board.labelCell($0)] })
    if !rules.ships, ids.count == labels.count, people.count < 32 {
      var rooms = [String: Int]()
      for label in labels { rooms[CaseRules.normalized(label.text)] = areas[board.labelCell(label)] }
      if rooms.count == labels.count {
        for sentence in puzzle.rules.split(whereSeparator: { ".!\n".contains($0) }) {
          let line = CaseRules.normalized(String(sentence))
          let name = line.wholeMatch(of: #/there was a different number of people in each (.+)/#)?.1
            ?? line.wholeMatch(of: #/every (\w+) had a unique number of people(?: 0 is possible)?/#)?.1
          if let name {
            let group = CaseRules.selectedRooms(String(name), in: rooms)
            if group.count > 1 { distinctRooms.append(group) }
          }
        }
      }
    }
    if let n = rules.emptyRooms, !rules.ships, board.uncertain != true,
      !puzzle.rules.localizedCaseInsensitiveContains("single area"),
      !puzzle.rules.localizedCaseInsensitiveContains("single room"),
      !labels.isEmpty, labels.count == ids.count,
      Set(board.cells.indices.filter { board.cells[$0].feature != .outside }.map { areas[$0] }) == ids {
      occupiedRoomCount = ids.count - n
    }
    let empty = labels.filter { CaseRules.normalized($0.text) == rules.emptyArea }
    if let label = empty.first, empty.count == 1, ids.count == labels.count,
      board.cells.indices.allSatisfy({ board.cells[$0].feature == .outside || ids.contains(areas[$0]) }) {
      let excluded = areas[board.labelCell(label)]
      requiredRooms = ids.subtracting([excluded])
      for k in domains.indices { domains[k].removeAll { areas[$0] == excluded } }
    } else {
      requiredRooms = ClueHint.requiresEveryRoom(puzzle, rules: rules) ? ids : []
    }
    if rules.classes {
      let crowned = Set(board.cells.indices.filter { board.cells[$0].feature == .crown }.map { areas[$0] })
      for k in people.indices {
        switch people[k].role.lowercased() {
        case "villager":
          domains[k].removeAll { board.cells[$0].area == .noble ||
            (board.cells[$0].area == nil && crowned.contains(areas[$0])) }
        case "noble": domains[k].removeAll { board.cells[$0].area == .common }
        default: break
        }
      }
    }
    let victims = people.indices.filter { people[$0].victim == true }
    // A movable deck changes area boundaries. Fixed ships can use ordinary
    // occupancy checks when all water belongs to one connected region.
    let fixedAreas = !rules.ships || (frigate == nil && !board.cells.contains { $0.feature == .water }
      && labels.filter { CaseRules.normalized($0.text) == "water" }.count <= 1)
    company = fixedAreas ? Self.company(puzzle, rules: rules) : []
    victim = fixedAreas && rules.culpritClues.isEmpty && victims.count == 1 ? victims.first : nil
    solo = !fixedAreas ? [] : Set(people.indices.filter { k in
      CaseRules.expanded(people[k].clue).split(separator: ".").contains {
        let line = CaseRules.normalized(String($0))
        if line == "he was alone on a ship" || line == "she was alone on a ship" { return true }
        if line.wholeMatch(of: #/(?:he|she) was alone in .+/#) != nil && !line.contains(" with ") { return true }
        return (line.hasPrefix("he was alone either in ") || line.hasPrefix("she was alone either in ")) && !line.contains(" with ")
          || line.wholeMatch(of: #/(?:he|she) was alone(?: in (?:the|his|her) (?:room|area))?(?: beside .+)?/#) != nil
      }
    })
    var required = [Witness]()
    var compiled = Self.compile(puzzle, rules: rules, areas: areas, domains: &domains, witnesses: &required)
    witnesses = required
    for (k, person) in people.enumerated() {
      guard let lines = portraits.cards[person.key] else { continue }
      for text in lines.keys {
        guard let condition = portraits.conditions[text], case .allHere = condition.scope else { continue }
        for j in people.indices where j != k && people[j].portraitTraits?[condition.trait.rawValue] == false {
          compiled.append(Link(a: k, b: j, accepts: { [areas] in areas[$0] != areas[$1] }))
        }
      }
    }
    // A relative clue can also fix a global object count. Keep its
    // direction attached to the card owner, whichever person uses the object.
    var objectCounts = [(Set<Int>, Int)]()
    let glyphCells = anubis.union(ra)
    let names = CluePlaces(puzzle.boards)
    for (k, person) in people.enumerated() {
      for part in person.clue.split(separator: ".") {
        let line = CaseRules.normalized(String(part))
        if !glyphCells.isEmpty, let clause = line.wholeMatch(of: #/(?:he|she) was (.+)/#),
          let m = clause.1.wholeMatch(of: CaseRules.glyphCount), let n = CaseRules.number(String(m.1)), n > 0 {
          domains[k].removeAll { !glyphCells.contains($0) }
          objectCounts.append((glyphCells, n))
          minimums.append(MinimumOccupancy(count: n, eligible: Array(people.indices), cells: glyphCells))
        }
        if line == "someone there had a task", !rules.ships,
          let m = CaseRules.normalized(person.clue).wholeMatch(of: #/(?:he|she) was in (.+) someone there had a task/#),
          let places = names.resolve(String(m.1), owner: person.name), places.count == 1,
          let start = places.first?.label {
          let cells = rules.areaLinks.room(board, start).filter { board.cells[$0].corner.map(Feature.tasks.contains) == true }
          if !cells.isEmpty { coverage.append(cells) }
        }
        if let m = line.wholeMatch(of: #/someone else was beside (.+)/#),
          let item = CaseRules.object(String(m.1)), !item.edge, item != .cat, !Feature.tasks.contains(item),
          board.cells.contains(where: { $0.matchesObject(item) }) {
          let spans = board.objectSpans(parade: puzzle.paradeFloats)
          let cells = Set(board.cells.indices.filter { board.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) })
          minimums.append(MinimumOccupancy(count: 1, eligible: people.indices.filter { $0 != k }, cells: cells))
        }
        if !rules.ships, let m = line.wholeMatch(of: #/someone was (?:in|on) (.+)/#) {
          let matches = labels.filter { !$0.unknown && CaseRules.normalized($0.text) == m.1 }
          if matches.count == 1 { coverage.append(rules.areaLinks.room(board, board.labelCell(matches[0]))) }
        }
        if let m = line.wholeMatch(of: CaseRules.someoneElseWas),
          let predicate = m.1.wholeMatch(of: #/(on|in|beside|next to) (.+)/#),
          let item = CaseRules.object(String(predicate.2)), !item.edge, item != .cat,
          names.resolve(String(predicate.2), owner: person.name) == nil,
          board.cells.contains(where: { $0.matchesObject(item) }) {
          let spans = board.objectSpans(parade: puzzle.paradeFloats)
          let cells = Set(board.cells.indices.filter { i in
            predicate.1 == "on" || predicate.1 == "in" ? board.cells[i].matchesObject(item)
              : board.besideObject(item, at: i, spans: spans, rules: rules, placed: [])
          })
          domains[k].removeAll(where: cells.contains)
          coverage.append(cells)
        }
        if let m = line.wholeMatch(of: CaseRules.totalExceptSpeaker),
          let count = CaseRules.number(String(m.1)), let item = CaseRules.object(String(m.2.dropFirst(3))),
          !item.edge, names.resolve(String(m.2.dropFirst(3)), owner: person.name) == nil {
          let cells = Set(board.cells.indices.filter { board.cells[$0].matchesObject(item) })
          if !cells.isEmpty {
            domains[k].removeAll(where: cells.contains)
            objectCounts.append((cells, count))
          }
        }
        if !rules.ships, let m = line.wholeMatch(of: CaseRules.onlyCompanion),
          let item = CaseRules.object(String(m.1)), !item.edge, names.resolve(String(m.1), owner: person.name) == nil {
          let cells = Set(board.cells.indices.filter { board.cells[$0].matchesObject(item) })
          if !cells.isEmpty {
            domains[k].removeAll(where: cells.contains)
            objectCounts.append((cells, 1))
            for j in people.indices where j != k {
              compiled.append(Link(a: k, b: j) { [areas] in (areas[$0] == areas[$1]) == cells.contains($1) })
            }
          }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was ((?:north|south)(?:east|west)?|east|west) of the only person (?:sitting )?(?:on|in) (.+)/#),
          let item = CaseRules.object(String(m.2)), !item.edge, !Feature.tasks.contains(item),
          names.resolve(String(m.2), owner: person.name) == nil {
          let cells = Set(board.cells.indices.filter { board.cells[$0].matchesObject(item) })
          if !cells.isEmpty {
            let width = board.cols, direction = String(m.1)
            func fits(_ i: Int, _ j: Int) -> Bool {
              ClueOffset.compass(direction, rows: i / width - j / width, columns: i % width - j % width)
            }
            objectCounts.append((cells, 1))
            domains[k].removeAll { i in cells.contains(i) || !cells.contains { fits(i, $0) } }
            for j in people.indices where j != k {
              compiled.append(Link(a: k, b: j) { !cells.contains($1) || fits($0, $1) })
            }
          }
        }
        guard let m = line.wholeMatch(of: #/(?:he|she) was ((?:exactly )?\w+ (?:rows?|columns?) (?:north|south|east|west)) of the only person (?:sitting )?(?:on|in) (.+)/#),
          let offset = ClueOffset(String(m.1)), let item = CaseRules.object(String(m.2)),
          !item.edge, !Feature.tasks.contains(item), names.resolve(String(m.2), owner: person.name) == nil else { continue }
        let cells = Set(board.cells.indices.filter { board.cells[$0].matchesObject(item) })
        guard !cells.isEmpty else { continue }
        objectCounts.append((cells, 1))
        let width = board.cols
        func accepts(_ i: Int, _ j: Int) -> Bool {
          offset.matches(i / width - j / width, i % width - j % width)
        }
        domains[k].removeAll { i in cells.contains(i) || !cells.contains { accepts(i, $0) } }
        for j in people.indices where k != j {
          compiled.append(Link(a: k, b: j) { !cells.contains($1) || accepts($0, $1) })
        }
      }
    }
    // The unidentified people must cover all roles. Do not guess which
    // person has which role until the role locations narrow enough.
    if !rules.mysteryRoles.isEmpty, rules.unknownRoles.count == rules.mysteryRoles.count {
      let candidates = people.indices.filter { people[$0].mysteryHeading != nil }
      let objects = ClueObjects(puzzle)
      let spans = board.objectSpans(parade: puzzle.paradeFloats)
      var possible = Set<Int>()
      let clues = rules.roleClues.map(CaseRules.normalized)
      for role in rules.mysteryRoles {
        let prefix = "the " + CaseRules.normalized(role) + " was "
        var cells = Set(board.cells.indices)
        for condition in clues where condition.hasPrefix(prefix) {
          let predicate = String(condition.dropFirst(prefix.count))
          if let m = predicate.wholeMatch(of: #/(exactly \w+ (?:rows?|columns?) (?:north|south|west|east)) of (.+)/#),
            let offset = ClueOffset(String(m.1)), let item = objects.resolve(String(m.2)), !item.edge {
            let targets = board.cells.indices.filter { board.cells[$0].matchesObject(item) }
            if !targets.isEmpty {
              cells = cells.filter { i in targets.contains { j in
                offset.matches(i / board.cols - j / board.cols, i % board.cols - j % board.cols)
              } }
            }
          } else if let m = predicate.wholeMatch(of: #/(beside|on|in) (.+)/#),
            let item = objects.resolve(String(m.2)), !item.edge, item != .cat,
            board.cells.contains(where: { $0.matchesObject(item) }) {
            cells = cells.filter { i in
              m.1 == "beside" ? board.besideObject(item, at: i, spans: spans, rules: rules, placed: [])
                : board.cells[i].matchesObject(item)
            }
          }
        }
        possible.formUnion(cells)
        minimums.append(MinimumOccupancy(count: 1, eligible: candidates, cells: cells))
      }
      for k in candidates { domains[k].removeAll { !possible.contains($0) } }
    }
    links = compiled
    if let count = rules.outlawCount, count > 0, !rules.outlawLocations.isEmpty {
      let cells = rules.outlawLocations.values.reduce(Set(board.cells.indices)) { $0.intersection($1) }
      var eligible = [Int]()
      for k in people.indices where people[k].victim != true {
        let clauses = people[k].clue.split(whereSeparator: { ".!?\n".contains($0) })
          .map { CaseRules.normalized(String($0)) }
        if clauses.contains("not an outlaw") || clauses.contains("not the outlaw") { continue }
        if clauses.contains("an outlaw") || clauses.contains("the outlaw") {
          domains[k].removeAll { !cells.contains($0) }
        }
        eligible.append(k)
      }
      minimums.append(MinimumOccupancy(count: count, eligible: eligible, cells: cells))
    }
    for (k, person) in people.enumerated() {
      for part in person.clue.split(separator: ".") {
        let line = CaseRules.normalized(String(part))
        let cells: Set<Int>, gender: String
        if let m = line.wholeMatch(of: CaseRules.sharedOpening) {
          let edge: Feature = m.1 == "window" ? .window : .door
          cells = Set(board.cells.indices.filter { board.cells[$0].edges.values.contains(edge) })
          gender = m.2 == "woman" ? "she" : "he"
        } else if let m = line.wholeMatch(of: CaseRules.sharedObject),
          let item = CaseRules.object(String(m.3)), !item.edge {
          cells = Set(board.cells.indices.filter { board.cells[$0].matchesObject(item) })
          gender = m.2 == "woman" ? "she" : "he"
        } else { continue }
        guard !cells.isEmpty else { continue }
        let eligible = people.indices.filter { $0 != k && (people[$0].cluePronoun ?? gender) == gender }
        domains[k].removeAll { !cells.contains($0) }
        minimums.append(MinimumOccupancy(count: 1, eligible: eligible, cells: cells))
        // Two occupants need distinct lines. If only two exist, both are reserved.
        for rows in [true, false] {
          func axis(_ i: Int) -> Int { rows ? i / board.cols : i % board.cols }
          let lines = Set(cells.map(axis))
          if lines.count == 2 {
            for j in people.indices where j != k {
              domains[j].removeAll { lines.contains(axis($0)) && (!eligible.contains(j) || !cells.contains($0)) }
            }
          }
        }
      }
    }
    guard variant || domains.allSatisfy({ !$0.isEmpty }) else { return nil }
    self.initial = domains
    self.pending = people.indices.filter { !puzzle.placed.contains(people[$0].key) }
      .sorted { domains[$0].count < domains[$1].count }
    var quotas = rules.totals.map { item, count in
      (Set(board.cells.indices.filter { i in
        let c = board.cells[i]
        return c.feature == item || c.corner == item || (item == .carpet && c.hasCarpet)
      }), count)
    }
    if let ranks = grammar.ranks { quotas.append((ranks.seats, ranks.count)) }
    quotas += objectCounts
    for sentence in puzzle.rules.split(whereSeparator: { ".!?\n".contains($0) }) {
      guard let m = CaseRules.normalized(String(sentence)).wholeMatch(of: CaseRules.emptyObjects),
        let n = CaseRules.number(String(m.1)), let kind = CaseRules.object(String(m.2)) else { continue }
      let rows = m.3 == "row"
      let items = board.cells.indices.filter { board.cells[$0].feature == kind }
      let lines = Set(items.map { rows ? $0 / board.cols : $0 % board.cols })
      // One item per line makes the number of occupied lines exact.
      guard !items.isEmpty, lines.count == items.count, n <= items.count else { continue }
      let cells = Set(board.cells.indices.filter { lines.contains(rows ? $0 / board.cols : $0 % board.cols) })
      quotas.append((cells, items.count - n))
    }
    if fixedAreas, let labels = board.labels {
      for sentence in puzzle.rules.split(whereSeparator: { ".!?\n".contains($0) }) {
        guard let m = CaseRules.normalized(String(sentence)).wholeMatch(of: #/there were (\w+) people west of the (.+) and (\w+) people east of the (.+)/#),
          m.2 == m.4, let west = CaseRules.number(String(m.1)), let east = CaseRules.number(String(m.3)),
          west + east <= people.count else { continue }
        let matches = labels.filter { CaseRules.normalized($0.text) == m.2 }
        guard matches.count == 1, let label = matches.first else { continue }
        let divider = board.room(containing: board.labelCell(label))
        let bands = Dictionary(grouping: divider, by: { $0 / board.cols })
        guard bands.count == board.rows, bands.values.allSatisfy({ $0.max()! - $0.min()! + 1 == $0.count }) else { continue }
        let left = Set(board.cells.indices.filter { $0 < bands[$0 / board.cols]!.min()! })
        let right = Set(board.cells.indices).subtracting(left).subtracting(divider)
        for (cells,n) in [(left,west),(right,east),(divider,people.count-west-east)] {
          quotas.append((cells,n))
          if n > 0 { minimums.append(MinimumOccupancy(count: n, eligible: Array(people.indices), cells: cells)) }
        }
      }
    }
    if rules.ships, fixedAreas, let labels = board.labels {
      var kinds = [Int: Bool]()
      for (id,group) in Dictionary(grouping: labels, by: { areas[board.labelCell($0)] }) {
        if group.count == 1, let label = group.first, let kind = SolutionReport.Terrain(label.text) {
          kinds[id] = kind.atSea
        }
      }
      if domains.joined().allSatisfy({ kinds[areas[$0]] != nil }) {
        for sentence in puzzle.rules.split(whereSeparator: { ".!?\n".contains($0) }) {
          guard let m = CaseRules.normalized(String(sentence)).wholeMatch(of: CaseRules.seaSplit),
            let sea = CaseRules.number(String(m.1)), let land = CaseRules.number(String(m.2)),
            sea + land == people.count else { continue }
          for (side,n) in [(true,sea),(false,land)] {
            let cells = Set(areas.indices.filter { kinds[areas[$0]] == side })
            quotas.append((cells,n))
            if n > 0 { minimums.append(MinimumOccupancy(count: n, eligible: Array(people.indices), cells: cells)) }
          }
        }
      }
    }
    // A line without the specified object cannot be empty.
    for line in puzzle.rules.split(whereSeparator: { ".!?\n".contains($0) }) {
      if let m = CaseRules.normalized(String(line)).wholeMatch(of: #/(?:someone|at least one person) was (?:in|on) (.+)/#),
        let item = CaseRules.object(String(m.1)), !item.edge {
        let cells = Set(board.cells.indices.filter { item == .carpet ? board.cells[$0].hasCarpet : board.cells[$0].feature == item })
        if !cells.isEmpty { coverage.append(cells) }
      }
      if let groups = board.typeNeighborRequirements(CaseRules.normalized(String(line))) {
        coverage += groups
        typeCoverage = TypeCoverage(groups, cellCount: board.cells.count)
      }
      if let groups = board.neighborRequirements(CaseRules.normalized(String(line))) {
        coverage += groups
      }
      guard let m = CaseRules.normalized(String(line)).wholeMatch(of: #/each empty (row|column) contains (.+)/#),
        let item = CaseRules.object(String(m.2)), board.cells.contains(where: { $0.feature == item }) else { continue }
      let rows = m.1 == "row"
      for n in 0..<(rows ? board.rows : board.cols) {
        let cells = Set(board.cells.indices.filter { (rows ? $0 / board.cols : $0 % board.cols) == n })
        if !cells.contains(where: { board.cells[$0].feature == item }) { quotas.append((cells, 1)) }
      }
    }
    totals = quotas
  }

  // Compile once per map. Unknown clauses are left to SolutionReport.
  private struct Link {
    let a, b: Int
    var sharedRoom = false
    let accepts: (Int, Int) -> Bool
  }

  private static func compile(_ game: Puzzle, rules: CaseRules, areas: [Int],
    domains: inout [[Int]], witnesses: inout [Witness]) -> [Link] {
    let map = game.boards[0], cols = map.cols
    let objects = ClueObjects(game), places = CluePlaces(game.boards, excluding: rules.areaLinks.repeated)
    let spans = map.objectSpans(parade: game.paradeFloats)
    let names = game.people.map { CaseRules.normalized($0.name) }
    var result = [Link]()
    var emptyOffsets = [Int: Set<Int>]()
    if game.rules.split(whereSeparator: { ".!?\n".contains($0) }).contains(where: { CaseRules.normalized(String($0)) == "no one was directly in the water" }) {
      for k in domains.indices { domains[k].removeAll { map.cells[$0].feature == .water } }
    }
    let genres = rules.taskNames.mapValues(CaseRules.normalized)
    let boats = spans.filter { $0.kind == .boat }
    let dragon = game.rules.localizedCaseInsensitiveContains("dragon boat seats") &&
      boats.contains { $0.cells.count == 2 } && boats.contains { $0.cells.count > 2 }
    func roomIDs(_ text: String, owner: String) -> Set<Int>? {
      guard !rules.ships, objects.resolve(text) == nil else { return nil }
      let name = text.replacingOccurrences(of: " or in ", with: " or ")
      let alternate = name.hasSuffix(" room") ? String(name.dropLast(5)) : name + " room"
      guard let resolved = places.resolve(name, owner: owner) ?? places.resolve(alternate, owner: owner) else { return nil }
      let ids = Set(resolved.compactMap { $0.label.map { areas[$0] } })
      return ids.isEmpty ? nil : ids
    }
    func target(_ text: Substring) -> Int? {
      let name = String(text)
      guard let j = names.firstIndex(of: name), names.lastIndex(of: name) == j else { return nil }
      return j
    }
    // Only use fixed, labelled regions. Movable decks are checked at the leaf.
    let outdoors = SolutionReport.outdoorRooms(game)?.cells
    let groups = SolutionReport.namedGroups(game)
    let teams = SolutionReport.columnTeams(game)
    let drivers = game.people.indices.filter { game.people[$0].role.lowercased() == "driver" }
    let race = drivers.isEmpty ? nil : RaceOrder(game)
    for part in game.rules.split(whereSeparator: { ".!?\n".contains($0) }) {
      let rule = CaseRules.normalized(String(part))
      if let m = rule.wholeMatch(of: CaseRules.alternatingLines), m.1 == m.2 {
        let rows = m.1 == "rows"
        let genders = game.people.map(\.cluePronoun)
        // A spare line can break the pattern. Only enforce parity on a
        // full axis where every occupant's group is known.
        let full = genders.count == (rows ? map.rows : cols) && !genders.contains(nil)
        func axis(_ i: Int) -> Int { rows ? i / cols : i % cols }
        for k in domains.indices where genders[k] != nil {
          for j in domains.indices where j > k && genders[j] != nil {
            let same = genders[k] == genders[j]
            if full || same {
              result.append(Link(a: k, b: j) { a,b in
                let distance = abs(axis(a) - axis(b))
                return full ? distance.isMultiple(of: 2) == same : distance != 1
              })
            }
          }
        }
      }
      if !rules.ships, let m = rule.wholeMatch(of: CaseRules.emptyBesideRegion), let labels = map.labels {
        let rows = m.1 == "row", delta = m.2 == "above" || m.2 == "left of" ? -1 : 1
        let named = Dictionary(grouping: labels, by: { CaseRules.normalized($0.text) })
        let ids = Set(CaseRules.selectedRooms(String(m.3), in: named).flatMap { $0 }.map { areas[map.labelCell($0)] })
        if !ids.isEmpty, rows == (m.2 == "above" || m.2 == "below"),
          named.values.allSatisfy({ $0.count == 1 && !$0[0].unknown }) {
          let size = rows ? map.rows : cols
          func axis(_ i: Int) -> Int { rows ? i / cols : i % cols }
          for k in domains.indices {
            domains[k].removeAll { ids.contains(areas[$0]) && !(0..<size).contains(axis($0) + delta) }
            for j in domains.indices where j > k {
              result.append(Link(a: k, b: j) { a,b in
                (!ids.contains(areas[a]) || axis(a) + delta != axis(b)) &&
                  (!ids.contains(areas[b]) || axis(b) + delta != axis(a))
              })
            }
          }
        }
      }
      if !rules.ships, let m = rule.wholeMatch(of: CaseRules.ownRegions), let labels = map.labels {
        let listed = m.1.split(separator: " ").filter { $0 != "and" }
        let owners = listed.compactMap(target)
        if owners.count > 1, Set(owners).count == listed.count {
          for j in owners {
            let prefix = names[j] + " s "
            let homes = labels.filter {
              let name = CaseRules.normalized($0.text)
              return !$0.unknown && name.hasPrefix(prefix) && (!m.2.hasPrefix("unit") || name == prefix + "unit")
            }
            let ids = Set(homes.map { areas[map.labelCell($0)] })
            if !ids.isEmpty { domains[j].removeAll { !ids.contains(areas[$0]) } }
          }
        }
      }
      if rule == "every driver was sitting in the front of a truck", let race {
        let fronts = Set(race.order.map(\.index))
        for j in drivers { domains[j].removeAll { !fronts.contains($0) } }
      }
      if let m = rule.wholeMatch(of: #/no (\w+)s were in (.+) or in (.+)/#),
        let group = groups[String(m.1)], let a = CaseRules.object(String(m.2)), let b = CaseRules.object(String(m.3)),
        [a,b].allSatisfy({ item in map.cells.contains { $0.feature == item } }) {
        for j in game.people.indices where group.contains(game.people[j].key) {
          domains[j].removeAll { map.cells[$0].feature == a || map.cells[$0].feature == b }
        }
      }
      if let m = rule.wholeMatch(of: #/each (\w+) was in a different (?:room|area)/#),
        !rules.ships, game.people.allSatisfy({ !$0.role.isEmpty }) {
        let group = game.people.indices.filter { CaseRules.normalized(game.people[$0].role) == m.1 }
        for a in group {
          for b in group where b > a { result.append(Link(a: a, b: b) { areas[$0] != areas[$1] }) }
        }
      }
    }
    var reservedRows = [Set<Int>]()
    var nearEmpty = [(person: Int, delta: Int)]()
    var atSea = [Int: Bool]()
    var shipAreas = Set<Int>()
    if rules.ships, Frigate(game) == nil, let labels = map.labels,
      !map.cells.contains(where: { $0.feature == .water }) {
      let water = labels.contains { CaseRules.normalized($0.text) == "water" }
      for (area, group) in Dictionary(grouping: labels, by: { areas[map.labelCell($0)] }) {
        guard group.count == 1, let label = group.first else { continue }
        if label.ship == true || SolutionReport.Terrain(label.text) == .ship { shipAreas.insert(area) }
        if label.ship == true { atSea[area] = true }
        else if let kind = SolutionReport.Terrain(label.text) { atSea[area] = kind.atSea }
        else if water && !label.unknown && !label.text.isEmpty { atSea[area] = false }
      }
    }
    func fixedLocation(_ phrase: String) -> Set<Int>? {
      if phrase == "on a ship" {
        return Set(areas.indices.filter { shipAreas.contains(areas[$0]) || atSea[areas[$0]] == nil })
      }
      guard let m = phrase.wholeMatch(of: #/(?:in|on|at) the (.+)/#), let labels = map.labels,
        objects.resolve(String(m.1)) == nil else { return nil }
      let named = labels.filter { !$0.unknown && CaseRules.normalized($0.text) == m.1 }
      guard named.count == 1 else { return nil }
      let id = areas[map.labelCell(named[0])]
      return Set(areas.indices.filter { areas[$0] == id })
    }
    for (k,p) in game.people.enumerated() {
      if !shipAreas.isEmpty, let m = CaseRules.normalized(p.clue).firstMatch(of: #/there was a (woman|man) (?:exactly )?one row (north|south) of (?:him|her) (she|he) was on a ship$/#),
        let offset = ClueOffset("one row " + m.2), m.3 == (m.1 == "woman" ? "she" : "he") {
        let eligible = Set(game.people.indices.filter { j in j != k &&
          (game.people[j].cluePronoun == nil || game.people[j].cluePronoun == String(m.3)) })
        let cells = Set(areas.indices.filter { shipAreas.contains(areas[$0]) || atSea[areas[$0]] == nil })
        witnesses.append(Witness(owner: k, eligible: eligible, cells: cells, offset: offset))
      }
      if !rules.ships, CaseRules.normalized(p.clue).wholeMatch(of: CaseRules.unusedCarpet) != nil {
        let patches = Dictionary(grouping: areas.indices, by: { areas[$0] }).mapValues { map.carpetGroups(in: Set($0)) }
        domains[k].removeAll { i in patches[areas[i]]?.contains { !$0.contains(i) } != true }
        for j in game.people.indices where j != k {
          result.append(Link(a: k, b: j) { i,l in
            patches[areas[i]]?.contains { !$0.contains(i) && !$0.contains(l) } == true
          })
        }
      }
      if let service = rules.plateRules {
        domains[k].removeAll { service.island.contains($0) != service.chefs.contains(p.key) }
      }
      if !rules.restrictedOccupants.isEmpty {
        domains[k].removeAll { !rules.permits(p.key, on: map.cells[$0].feature) }
      }
      if let task = rules.assignments[p.key] { domains[k].removeAll { map.cells[$0].corner != task } }
      for line in CaseRules.ownerSentences(p.clue) {
        if let rule = ObjectConstraint.personal(line, objects: objects, boards: game.boards, rules: rules) {
          for j in domains.indices where j == k || rule.exclusive {
            domains[j].removeAll { rule.allows($0, on: map, spans: spans, rules: rules) != (j == k) }
          }
          continue
        }
        if !genres.isEmpty, game.rules.localizedCaseInsensitiveContains("novel reader") {
          func books(_ genre: String?) -> Set<Int> {
            Set(map.cells.indices.filter { i in
              guard let name = map.cells[i].corner.flatMap({ genres[$0] }) else { return false }
              return genre == nil || genre == name
            })
          }
          if let m = line.wholeMatch(of: #/(?:he|she) was reading a(?: (.+))? novel/#) {
            let options = books(m.1.map(String.init))
            if !options.isEmpty { domains[k].removeAll { !options.contains($0) } }
          }
          if let m = line.wholeMatch(of: #/(?:he|she) was exactly (\w+ rows? (?:north|south)) of a (woman|man) reading a (.+) novel/#),
            let offset = ClueOffset(String(m.1)), let row = offset.rows {
            let cells = books(String(m.3)), gender = m.2 == "woman" ? "she" : "he"
            let eligible = Set(game.people.indices.filter { $0 != k && (game.people[$0].cluePronoun ?? gender) == gender })
            if !cells.isEmpty {
              var reverse = offset
              reverse.rows = -row
              witnesses.append(Witness(owner:k, eligible:eligible, cells:cells, offset:reverse))
            }
          }
        }
        if dragon {
          if let m = line.wholeMatch(of: #/(?:he|she) was on a dragon boat and ((?:north|south)(?:east|west)?) of (.+)/#),
            let j = target(m.2), j != k {
            let dir = String(m.1)
            result.append(Link(a: k, b: j) { a,b in
              ClueOffset.compass(dir, rows: a / cols - b / cols, columns: a % cols - b % cols)
            })
          }
          if line.wholeMatch(of: #/(?:he|she) was on a dragon boat(?: and .+)?/#) != nil ||
            line.wholeMatch(of: #/(?:he|she) was on a dragon boat on its westernmost seat/#) != nil {
            let west = line.hasSuffix("on its westernmost seat")
            let seats = Set(boats.filter { $0.cells.count > 2 }.flatMap { boat in
              boat.cells.filter { i in !west || boat.cells.allSatisfy { $0 % cols >= i % cols } }
            })
            domains[k].removeAll { !seats.contains($0) }
          }
          if line.wholeMatch(of: #/(?:he|she) was on either a dragon boat or the rowboat/#) != nil {
            let seats = Set(boats.filter { $0.cells.count >= 2 }.flatMap(\.cells))
            domains[k].removeAll { !seats.contains($0) }
          }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was (?:exactly )?(\w+) columns? (west|east) of an empty column/#),
          let n = CaseRules.number(String(m.1)), n > 0 {
          emptyOffsets[k, default: []].insert(m.2 == "west" ? n : -n)
        }
        if !rules.ships, let m = line.wholeMatch(of: #/(?:he|she) and (.+) were both in (.+) but not the same one/#),
          let j = target(m.1), j != k, let ids = roomIDs(String(m.2), owner: p.name) {
          domains[k].removeAll { !ids.contains(areas[$0]) }
          domains[j].removeAll { !ids.contains(areas[$0]) }
          result.append(Link(a:k, b:j) { areas[$0] != areas[$1] })
        }
        if let m = line.wholeMatch(of: #/(.+) of (?:him|her) there was a person beside (.+)/#),
          let offset = ClueOffset(String(m.1)), let item = CaseRules.object(String(m.2)), item != .cat, !item.edge {
          let cells = Set(map.cells.indices.filter { map.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) })
          if !cells.isEmpty {
            witnesses.append(Witness(owner:k, eligible:Set(game.people.indices).subtracting([k]), cells:cells, offset:offset))
          }
        }
        if !rules.ships, let neighbors = CaseRules.emptyNeighbor(line, on: map) {
          let targets = Dictionary(grouping: neighbors.keys, by: { areas[$0] })
            .mapValues { keys in Set(keys.compactMap { neighbors[$0].map { areas[$0] } }) }
          domains[k].removeAll { targets[areas[$0]] == nil }
          for j in domains.indices where j != k {
            result.append(Link(a: k, b: j) { a,b in targets[areas[a]] != [areas[b]] })
          }
        }
        if !rules.ships, let m = line.wholeMatch(of: #/(?:he|she) was (.+?) of (.+?) (?:and )?in (the same|a different|another) (room|area)/#),
          let j = target(m.2), j != k {
          let same = m.3 == "the same", direction = String(m.1)
          if let offset = ClueOffset(direction) {
            result.append(Link(a: k, b: j, sharedRoom: same) { i,l in
              (areas[i] == areas[l]) == same && offset.matches(i / cols - l / cols, i % cols - l % cols)
            })
          } else if direction.wholeMatch(of: #/(?:north|south)(?:east|west)?|east|west/#) != nil {
            result.append(Link(a: k, b: j, sharedRoom: same) { i,l in
              (areas[i] == areas[l]) == same && ClueOffset.compass(direction, rows: i / cols - l / cols, columns: i % cols - l % cols)
            })
          }
        }
        if line.wholeMatch(of: #/(?:(?:he|she) was adjacent to both empty columns|both columns adjacent to (?:him|her) were empty)/#) != nil {
          emptyOffsets[k, default: []].formUnion([-1, 1])
        }
        if let m = line.wholeMatch(of: #/to (?:his|her) (west|east) the next (\w+) columns were empty/#),
          let n = CaseRules.number(String(m.2)), n > 0, n <= cols {
          emptyOffsets[k, default: []].formUnion((1...n).map { m.1 == "west" ? -$0 : $0 })
        }
        if line == "the adjacent column was empty", cols > 1 {
          for j in domains.indices where j != k {
            result.append(Link(a: k, b: j) { a,b in
              let c = a % cols
              return (c != 0 && c != cols - 1) || abs(c - b % cols) != 1
            })
          }
        }
        if line == "he was inside a vehicle" || line == "she was inside a vehicle" ||
          line == "he was in a vehicle" || line == "she was in a vehicle" {
          domains[k].removeAll { !CaseRules.roadVehicles.contains(map.cells[$0].feature) }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was exactly (\w+) rows? (north|south) of (\w+) and (?:he|she) was (east|west) of (?:him|her)/#),
          let distance = CaseRules.number(String(m.1)), let j = target(m.3), j != k {
          let delta = m.2 == "north" ? -distance : distance, east = m.4 == "east"
          result.append(Link(a: k, b: j) { a,b in
            a / cols - b / cols == delta && (east ? a % cols > b % cols : a % cols < b % cols)
          })
        }
        if let m = line.wholeMatch(of: #/there was (an? .+) in (?:his|her) (row|column)/#),
          let ids = roomIDs(String(m.1), owner: p.name) {
          func axis(_ i: Int) -> Int { m.2 == "row" ? i / cols : i % cols }
          let lines = Set(areas.indices.filter { ids.contains(areas[$0]) }.map(axis))
          domains[k].removeAll { !lines.contains(axis($0)) }
        }
        if let m = line.wholeMatch(of: CaseRules.betweenObjects),
          let left = objects.resolve(String(m.1)), let right = objects.resolve(String(m.2)),
          map.cells.contains(where: { $0.matchesObject(left) }), map.cells.contains(where: { $0.matchesObject(right) }) {
          domains[k].removeAll { i in
            i % cols == 0 || i % cols == cols - 1 || !map.cells[i-1].matchesObject(left) || !map.cells[i+1].matchesObject(right)
          }
        }
        if let race, drivers.contains(k) {
          func ahead(_ a: Int, _ b: Int) {
            result.append(Link(a: a, b: b) { i,j in
              guard let first = race.rank(0,i), let second = race.rank(0,j) else { return true }
              return first < second
            })
          }
          if let m = line.wholeMatch(of: #/(?:he|she) was ahead of (\w+)/#),
            let j = target(m.1), drivers.contains(j), j != k {
            ahead(k,j)
          }
          if let m = line.wholeMatch(of: #/of the (\w+) drivers (?:he|she) was last/#),
            CaseRules.number(String(m.1)) == drivers.count {
            for j in drivers where j != k { ahead(j,k) }
          }
        }
        if let m = line.wholeMatch(of: ClueOffset.leadingOccupant),
          let offset = ClueOffset(String(m.1)), let item = objects.resolve(String(m.2)),
          !item.edge, !Feature.tasks.contains(item), places.resolve(String(m.2), owner: p.name) == nil {
          let cells = Set(map.cells.indices.filter { map.cells[$0].matchesObject(item) })
          if !cells.isEmpty {
            witnesses.append(Witness(owner: k, eligible: Set(game.people.indices).subtracting([k]),
              cells: cells, offset: offset))
          }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was (more than|at least|exactly) (\w+) (rows?|columns?) away from (.+)/#),
          let n = CaseRules.number(String(m.2)), let j = target(m.4), j != k {
          let vertical = m.3.hasPrefix("row"), relation = String(m.1)
          result.append(Link(a: k, b: j) { i,l in
            let d = vertical ? abs(i / cols - l / cols) : abs(i % cols - l % cols)
            return relation == "more than" ? d > n : relation == "at least" ? d >= n : d == n
          })
        }
        if !rules.tasks.isEmpty {
          if let m = line.wholeMatch(of: #/(?:he|she) was ((?:exactly )?\w+ (?:rows?|columns?) (?:north|south|east|west)) of the (.+)/#),
            var offset = ClueOffset(String(m.1)), let task = CaseRules.object(String(m.2)),
            rules.tasks.contains(task), rules.totals[task] == 1 {
            offset.rows = offset.rows.map { -$0 }
            offset.columns = offset.columns.map { -$0 }
            let delta = offset
            let cells = Set(map.cells.indices.filter { map.cells[$0].corner == task })
            domains[k].removeAll(where: cells.contains)
            witnesses.append(Witness(owner: k, eligible: Set(game.people.indices).subtracting([k]), cells: cells, offset: delta))
            for j in game.people.indices where j != k {
              result.append(Link(a: k, b: j) { i,l in
                !cells.contains(l) || delta.matches(l / cols - i / cols, l % cols - i % cols)
              })
            }
          }
          if line.wholeMatch(of: #/(?:he|she) had a task/#) != nil ||
            line.hasSuffix(" was the northernmost person with a task") {
            domains[k].removeAll { map.cells[$0].corner.map(Feature.tasks.contains) != true }
          }
          if let m = line.wholeMatch(of: #/(?:he|she) was either (.+) or (.+)/#),
            let first = CaseRules.object(String(m.1)), let second = CaseRules.object(String(m.2)),
            rules.tasks.contains(first), rules.tasks.contains(second) {
            domains[k].removeAll { map.cells[$0].corner != first && map.cells[$0].corner != second }
          }
          if line.wholeMatch(of: #/(?:he|she) was (?:north of everyone else with a task|the northernmost person with a task)/#) != nil {
            for j in game.people.indices where j != k {
              result.append(Link(a: k, b: j) { i,l in
                i / cols < l / cols || map.cells[l].corner.map(Feature.tasks.contains) != true
              })
            }
          }
          if let m = line.wholeMatch(of: #/(?:he|she) was (north|south|east|west) of (both |the )(.+)/#),
            let task = CaseRules.object(String(m.3)), rules.totals[task] == (m.2 == "both " ? 2 : 1) {
            let direction = String(m.1)
            for j in game.people.indices where j != k {
              result.append(Link(a: k, b: j) { i,l in
                map.cells[l].corner != task || ClueOffset.compass(direction, rows: i / cols - l / cols, columns: i % cols - l % cols)
              })
            }
            domains[k].removeAll { map.cells[$0].corner == task }
          }
        }
        if !rules.ships, line == "no one in his room was sitting" || line == "no one in her room was sitting" {
          let seats = Set(map.cells.indices.filter { CaseRules.seats.contains(map.cells[$0].feature) })
          domains[k].removeAll { seats.contains($0) }
          for j in game.people.indices where j != k {
            result.append(Link(a: k, b: j) { areas[$0] != areas[$1] || !seats.contains($1) })
          }
        }
        if let teams {
          if let m = line.wholeMatch(of: #/the (\w+) mascot/#), teams.contains(String(m.1)) {
            domains[k].removeAll { teams[$0 % cols] != m.1 }
          }
          if let m = line.wholeMatch(of: #/(?:he|she) and (\w+) were on the same team/#), let j = target(m.1), j != k {
            result.append(Link(a: k, b: j) { teams[$0 % cols] == teams[$1 % cols] })
          }
          if line.hasSuffix("was sitting in a chair in one of the team benches") {
            let benches = Set((map.labels ?? []).filter { CaseRules.normalized($0.text).hasSuffix(" team bench") }
              .map { areas[map.labelCell($0)] })
            if !benches.isEmpty { domains[k].removeAll { !benches.contains(areas[$0]) } }
          }
        }
        if !rules.ships, let m = line.wholeMatch(of: CaseRules.adjacentOccupancy) {
          let ids = Set(domains[k].map { areas[$0] })
          for id in ids {
            let border = map.adjacentRooms(to: map.room(containing: id), toward: String(m.1))
            if border.isEmpty { domains[k].removeAll { areas[$0] == id } }
          }
        }
        if !rules.ships, let pair = line.wholeMatch(of: CaseRules.namedPair), let j = target(pair.1), j != k {
          let gender = pair.2 == "woman" ? "she" : "he"
          let direction = String(pair.3)
          result.append(Link(a: k, b: j) { areas[$0] == areas[$1] })
          for l in game.people.indices where l != j && l != k {
            let eligible = (game.people[l].cluePronoun ?? gender) == gender
            result.append(Link(a: k, b: l) { i,s in
              areas[i] != areas[s] || (eligible && ClueOffset.compass(direction, rows: s / cols - i / cols, columns: s % cols - i % cols))
            })
          }
        }
        if !rules.ships, let m = line.wholeMatch(of: #/the (room|area|region) on the other side was the (.+)/#),
          CaseRules.normalized(p.clue).contains("beside a wall the \(m.1) on the other side"),
          let ids = roomIDs(String(m.2), owner: p.name) {
          domains[k].removeAll { i in
            !(0..<4).contains { side in
              guard let j = map.neighbor(i, side), ids.contains(areas[j]) else { return false }
              return map.cells[i].edges[side] == .wall || map.cells[j].edges[(side+2)%4] == .wall
            }
          }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was the only (\w+) who was not beside (.+)/#),
          let members = groups[String(m.1)], members.contains(p.key), let item = objects.resolve(String(m.2)),
          !item.edge, item != .cat, map.cells.contains(where: { $0.matchesObject(item) }) {
          for j in game.people.indices where members.contains(game.people[j].key) {
            domains[j].removeAll { map.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) == (j == k) }
          }
        }
        if let m = line.wholeMatch(of: #/all (\w+)s were ((?:north|south)(?:east|west)) of (?:him|her)/#),
          let members = groups[String(m.1)] {
          let direction = String(m.2)
          for j in game.people.indices where members.contains(game.people[j].key) && j != k {
            result.append(Link(a: j, b: k) { i,l in
              ClueOffset.compass(direction, rows: i / cols - l / cols, columns: i % cols - l % cols)
            })
          }
        }
        if line == "both were in a car", CaseRules.normalized(p.clue).contains("alone with") {
          domains[k].removeAll { map.cells[$0].feature != .car }
        }
        if !rules.ships, let m = line.wholeMatch(of: #/(?:he|she) was alone with (\w+) (?:in|on) (.+)/#),
          let j = target(m.1), j != k, let ids = roomIDs(String(m.2), owner: p.name), ids.count == 1 {
          for l in game.people.indices {
            domains[l].removeAll { ids.contains(areas[$0]) != (l == k || l == j) }
          }
          if let teams, CaseRules.normalized(p.clue).contains("they were on opposing teams") {
            result.append(Link(a: k, b: j) { teams[$0 % cols] != teams[$1 % cols] })
          }
        }
        if let m = line.wholeMatch(of: #/(?:a|an) (.+) was in (?:his|her) column somewhere/#),
          let item = objects.resolve(String(m.1)), !item.edge {
          let columns = Set(map.cells.indices.filter { map.cells[$0].matchesObject(item) }.map { $0 % cols })
          if !columns.isEmpty { domains[k].removeAll { !columns.contains($0 % cols) } }
        }
        if let m = line.wholeMatch(of: #/all other columns with (?:a|an) (.+) were empty/#),
          let item = objects.resolve(String(m.1)), !item.edge {
          let columns = Set(map.cells.indices.filter { map.cells[$0].matchesObject(item) }.map { $0 % cols })
          for j in game.people.indices where j != k { domains[j].removeAll { columns.contains($0 % cols) } }
        }
        if let outdoors, let m = line.wholeMatch(of: #/(?:he|she) and (\w+) were neither both inside nor both outside/#),
          let j = target(m.1), j != k {
          result.append(Link(a: k, b: j) { outdoors.contains($0) != outdoors.contains($1) })
        }
        if !rules.ships, let m = line.wholeMatch(of: #/(.+?)(?: of)? (?:him|her) there was a (male suspect|female suspect|man|woman) (alone )?(?:in|on) (.+)/#),
          let offset = ClueOffset(String(m.1).replacingOccurrences(of: " above", with: " north").replacingOccurrences(of: " below", with: " south")) {
          let gender = m.2 == "man" || m.2 == "male suspect" ? "he" : "she"
          let eligible = Set(game.people.indices.filter { j in
            j != k && (!m.2.hasSuffix("suspect") || game.people[j].victim != true)
              && (game.people[j].cluePronoun ?? gender) == gender
          })
          var cells = Set<Int>()
          if let ids = roomIDs(String(m.4), owner: p.name) {
            cells = Set(areas.indices.filter { ids.contains(areas[$0]) })
          } else if let item = objects.resolve(String(m.4)), !item.edge {
            cells = Set(map.cells.indices.filter { map.cells[$0].matchesObject(item) })
          }
          if !cells.isEmpty { witnesses.append(Witness(owner: k, eligible: eligible, cells: cells, offset: offset, alone: m.3 != nil)) }
        }
        if !rules.ships, let m = line.wholeMatch(of: #/there was (.+) in (?:his|her) (column|row) (?:but it was in a different room|in another room)/#),
          let item = objects.resolve(String(m.1)), !item.edge {
          let targets = map.cells.indices.filter { map.cells[$0].matchesObject(item) }
          if !targets.isEmpty {
            domains[k].removeAll { i in !targets.contains { j in
              areas[i] != areas[j] && (m.2 == "row" ? i / cols == j / cols : i % cols == j % cols)
            } }
          }
        }
        if !rules.ships, line.wholeMatch(of: #/(?:he|she) was in the center square of (?:his|her) (?:room|area)/#) != nil {
          for cells in Dictionary(grouping: map.cells.indices.filter { map.cells[$0].feature != .outside }, by: { areas[$0] }).values {
            guard let first = cells.min(), let last = cells.max(), let left = cells.map({ $0 % cols }).min(),
              let right = cells.map({ $0 % cols }).max(), cells.count == (last / cols - first / cols + 1) * (right - left + 1)
            else { continue }
            domains[k].removeAll { i in areas[i] == areas[first] &&
              (2 * (i / cols) != first / cols + last / cols || 2 * (i % cols) != left + right) }
          }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was alone either in (.+)/#), let ids = roomIDs(String(m.1), owner: p.name) {
          domains[k].removeAll { !ids.contains(areas[$0]) }
        }
        if let m = line.wholeMatch(of: CaseRules.loneNeighbor),
          let offset = ClueOffset(String(m.2)), !rules.ships {
          let gender = m.1 == "woman" ? "she" : "he"
          let eligible = Set(game.people.indices.filter { $0 != k && (game.people[$0].cluePronoun ?? gender) == gender })
          witnesses.append(Witness(owner: k, eligible: eligible, cells: Set(map.cells.indices), offset: offset, alone: true))
        }
        if let pair = line.wholeMatch(of: CaseRules.pairedRows), pair.1 != "nobles" {
          let gender = pair.1 == "a woman" ? "she" : "he"
          let eligible = Set(game.people.indices.filter { $0 != k && (game.people[$0].cluePronoun ?? gender) == gender })
          for direction in [pair.2, pair.3] {
            if let offset = ClueOffset(String(direction)) {
              witnesses.append(Witness(owner: k, eligible: eligible, cells: Set(areas.indices), offset: offset))
            }
          }
        }
        if !rules.ships, let m = line.wholeMatch(of: #/(?:he|she) was (not with|in the same (?:room|area) as) (.+)/#),
          let j = target(m.2), j != k {
          let together = m.1 != "not with"
          result.append(Link(a: k, b: j) { (areas[$0] == areas[$1]) == together })
        }
        if !rules.ships, let m = line.wholeMatch(of: #/there was (an? .+) in (?:his|her) (row|column) in the same (?:area|room)/#),
          let item = objects.resolve(String(m.1)), !item.edge, item != .cat {
          let objects = map.cells.indices.filter { map.cells[$0].matchesObject(item) }
          if !objects.isEmpty {
            domains[k].removeAll { i in !objects.contains { j in
              areas[i] == areas[j] && (m.2 == "row" ? i / cols == j / cols : i % cols == j % cols)
            } }
          }
        }
        if let glyph = line.wholeMatch(of: #/(?:he|she) was (not )?beside a glyph square/#),
          map.cells.contains(where: { $0.corner == .ra || $0.corner == .anubis }) {
          domains[k].removeAll { i in (glyph.1 != nil) == (0..<4).contains { side in
            guard let j = map.neighbor(i, side), !map.cells[i].dividesRoom(side),
              !map.cells[j].dividesRoom((side + 2) % 4) else { return false }
            return map.cells[j].corner == .ra || map.cells[j].corner == .anubis
          } }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was (?:higher on the mountain than|north of) every other (man|woman)/#) {
          let gender = m.1 == "man" ? "he" : "she"
          for j in game.people.indices where j != k && game.people[j].cluePronoun == gender {
            result.append(Link(a: k, b: j) { $0 / cols < $1 / cols })
          }
        }
        if let m = line.wholeMatch(of: #/the (row|column) directly (above|below|east of|west of) (?:him|her) was empty/#) {
          let vertical = m.1 == "row"
          if vertical != m.2.hasSuffix(" of") {
            let delta = m.2 == "above" || m.2 == "west of" ? -1 : 1
            domains[k].removeAll { !(0..<(vertical ? map.rows : cols)).contains((vertical ? $0 / cols : $0 % cols) + delta) }
            for j in domains.indices where j != k {
              result.append(Link(a: k, b: j) { a,b in
                vertical ? a / cols + delta != b / cols : a % cols + delta != b % cols
              })
            }
          }
        }
        if let m = line.wholeMatch(of: #/(\w+) was (?:exactly )?(\w+) rows? (above|below) (?:him|her)/#),
          let j = target(m.1), j != k, let n = CaseRules.number(String(m.2)), n > 0 {
          let step = m.3 == "above" ? -n : n
          result.append(Link(a: k, b: j) { $0 / cols + step == $1 / cols })
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was ((?:exactly )?\w+ (?:rows?|columns?) (?:north|south|east|west)) of the person (?:at|in) (.+)/#),
          let ids = roomIDs(String(m.2), owner: p.name), let offset = ClueOffset(String(m.1)) {
          var reverse = offset
          reverse.rows = offset.rows.map { -$0 }
          reverse.columns = offset.columns.map { -$0 }
          witnesses.append(Witness(owner: k, eligible: Set(game.people.indices).subtracting([k]),
            cells: Set(areas.indices.filter { ids.contains(areas[$0]) }), offset: reverse))
          for j in domains.indices where j != k {
            result.append(Link(a: k, b: j) { i, other in
              !ids.contains(areas[other]) || offset.matches(i / cols - other / cols, i % cols - other % cols)
            })
          }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was (?:in|at) (.+?) beside (.+)/#),
          let ids = roomIDs(String(m.1), owner: p.name), let item = objects.resolve(String(m.2)),
          !item.edge, item != .cat, map.cells.contains(where: { $0.matchesObject(item) }) {
          domains[k].removeAll { !ids.contains(areas[$0]) ||
            !map.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was the only person (?:in|inside) (.+)/#),
          let ids = roomIDs(String(m.1), owner: p.name), ids.count == 1 || m.1.hasPrefix("any ") {
          domains[k].removeAll { !ids.contains(areas[$0]) }
          for j in domains.indices where j != k { domains[j].removeAll { ids.contains(areas[$0]) } }
        }
        if let glyph = line.wholeMatch(of: #/(?:he|she) was on (?:a|the) glyph of (anubis|ra)/#) {
          let mark: Feature = glyph.1 == "ra" ? .ra : .anubis
          domains[k].removeAll { map.cells[$0].corner != mark }
        }
        if line.wholeMatch(of: #/(?:he|she) was on a glyph square/#) != nil,
          map.cells.contains(where: { $0.corner == .ra || $0.corner == .anubis }) {
          domains[k].removeAll { map.cells[$0].corner != .ra && map.cells[$0].corner != .anubis }
        }
        if let m = line.wholeMatch(of: #/someone ((?:exactly )?\w+ (?:rows?|columns?) (?:north|south|east|west)) of (?:him|her) was beside (.+)/#),
          let offset = ClueOffset(String(m.1)), let item = objects.resolve(String(m.2)),
          !item.edge, item != .cat, map.cells.contains(where: { $0.matchesObject(item) }) {
          let cells = Set(map.cells.indices.filter { map.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) })
          witnesses.append(Witness(owner: k, eligible: Set(game.people.indices).subtracting([k]),
            cells: cells, offset: offset))
        }
        if let rows = rules.otherRows[p.key]?[line] {
          reservedRows.append(rows)
          for j in domains.indices { domains[j].removeAll { rows.contains($0 / cols) != (j == k) } }
        }
        if let m = line.wholeMatch(of: CaseRules.namedAreas), let j = target(m.1), j != k,
          let labels = map.labels, Frigate(game) == nil {
          let groups = Dictionary(grouping: labels, by: { areas[map.labelCell($0)] })
          let names = groups.compactMapValues { group -> String? in
            guard group.count == 1, let label = group.first, !label.unknown else { return nil }
            return CaseRules.normalized(label.text)
          }
          result.append(Link(a: k, b: j) { a,b in
            guard areas[a] != areas[b] else { return false }
            guard let x = names[areas[a]], let y = names[areas[b]] else { return true }
            return x == y
          })
        }
        if line == "the other bed was in an empty row",
          p.clue.split(separator: ".").contains(where: { CaseRules.normalized(String($0)).wholeMatch(of: #/(?:he|she) was in a bed/#) != nil }) {
          let beds = spans.filter { $0.kind == .bed }
          if beds.count == 2, beds.flatMap(\.cells).count == map.cells.filter({ $0.feature == .bed }).count,
            beds.allSatisfy({ Set($0.cells.map { $0 / cols }).count == 1 }) {
            let rows = Set(beds.map { $0.cells[0] / cols })
            domains[k].removeAll { map.cells[$0].feature != .bed }
            if rows.count == 2 { reservedRows.append(rows) }
            // The occupied bed takes one row and the unused bed reserves the other.
            for j in domains.indices where j != k { domains[j].removeAll { rows.contains($0 / cols) } }
          }
        }
        if !atSea.isEmpty,
          let pair = line.wholeMatch(of: CaseRules.oppositeTerrain),
          pair.2 != pair.3, let j = target(pair.1), j != k {
          result.append(Link(a: k, b: j) { [atSea] a,b in
            guard let x = atSea[areas[a]], let y = atSea[areas[b]] else { return true }
            return x != y
          })
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was exactly one row (north|south) of an empty row/#) {
          let delta = m.1 == "north" ? 1 : -1
          nearEmpty.append((k, delta))
          domains[k].removeAll { !(0..<map.rows).contains($0 / cols + delta) }
          for j in domains.indices where j != k {
            result.append(Link(a: k, b: j) { $0 / cols + delta != $1 / cols })
          }
        }
        if line == "the other row was empty",
          p.clue.localizedCaseInsensitiveContains("in either the top or bottom row") {
          reservedRows.append([0, map.rows - 1])
          for j in domains.indices where j != k {
            domains[j].removeAll { $0 / cols == 0 || $0 / cols == map.rows - 1 }
          }
        }
        if let service = rules.plateRules {
          let condition = line.replacingOccurrences(of: #"^(?:he|she) was "#, with: "", options: .regularExpression)
          if condition == "beside a plate" || condition == "not beside a plate" {
            domains[k].removeAll { service.plates[$0].isEmpty != condition.hasPrefix("not ") }
          } else if condition == "beside a plate and sitting at a table" {
            domains[k].removeAll { service.plates[$0].isEmpty || map.cells[$0].feature != .chair || service.tables[$0].isEmpty }
          } else if let m = line.wholeMatch(of: #/the sushi type was the same as (.+) s plate/#), let j = target(m.1) {
            result.append(Link(a: k, b: j) { !service.plates[$0].isDisjoint(with: service.plates[$1]) })
          } else if condition == "the only customer beside this type of sushi" {
            for j in game.people.indices where j != k && !service.chefs.contains(game.people[j].key) {
              result.append(Link(a: k, b: j) { !service.plates[$0].isSubset(of: service.plates[$1]) })
            }
          }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was either (?:sitting )?(?:in|on) (.+?) or (?:in|on) (.+)/#),
          let a = objects.resolve(String(m.1)), let b = objects.resolve(String(m.2)),
          !a.edge, !b.edge, !Feature.tasks.contains(a), !Feature.tasks.contains(b), a != .cat, b != .cat,
          map.cells.contains(where: { $0.matchesObject(a) }), map.cells.contains(where: { $0.matchesObject(b) }) {
          domains[k].removeAll { !map.cells[$0].matchesObject(a) && !map.cells[$0].matchesObject(b) }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was (?:in|on) either (.+) or (.+)/#),
          let left = roomIDs(String(m.1), owner: p.name), let right = roomIDs(String(m.2), owner: p.name) {
          domains[k].removeAll { !left.contains(areas[$0]) && !right.contains(areas[$0]) }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was beside (.+) or (.+)/#),
          let a = objects.resolve(String(m.1)), let b = objects.resolve(String(m.2)),
          [a,b].allSatisfy({ item in !item.edge && item != .cat && map.cells.contains { $0.matchesObject(item) } }) {
          domains[k].removeAll { i in
            ![a,b].contains { map.besideObject($0, at: i, spans: spans, rules: rules, placed: []) }
          }
        }
        if let rule = rules.relations[p.key]?[line] {
          result.append(Link(a: rule.first, b: rule.second) { rule.accepts($0, $1, columns: cols) })
          continue
        }
        if let extreme = rules.extremes[line] {
          if extreme.standing { domains[k].removeAll { CaseRules.seats.contains(map.cells[$0].feature) } }
          for j in game.people.indices where j != k {
            result.append(Link(a: k, b: j) { a, b in areas[a] != areas[b] || extreme.beyond(a, b, columns: cols) })
          }
          continue
        }
        if let rule = rules.roomExclusions[p.key]?[line] {
          domains[k].removeAll(where: rule.cells.contains)
          for j in game.people.indices where j != k {
            result.append(Link(a: k, b: j) { a, b in areas[a] != areas[b] || !rule.cells.contains(b) })
          }
          continue
        }
        if let m = line.wholeMatch(of: #/there was an? (.+) in (?:his|her) (row|column)/#),
          let item = objects.resolve(String(m.1)), !item.edge {
          func axis(_ i: Int) -> Int { m.2 == "row" ? i / cols : i % cols }
          let allowed = Set(map.cells.indices.filter { map.cells[$0].matchesObject(item) }.map(axis))
          if !allowed.isEmpty { domains[k].removeAll { !allowed.contains(axis($0)) } }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was the only (\w+) in a (.+) s column/#),
          let item = objects.resolve(String(m.2)), CaseRules.normalized(p.role) == m.1,
          game.people.allSatisfy({ !$0.role.isEmpty }) {
          let columns = Set(map.cells.indices.filter { map.cells[$0].matchesObject(item) }.map { $0 % cols })
          if !columns.isEmpty {
            for j in game.people.indices where CaseRules.normalized(game.people[j].role) == m.1 {
              domains[j].removeAll { columns.contains($0 % cols) != (j == k) }
            }
          }
        }
        if let m = line.wholeMatch(of: ClueOffset.relativeOccupant),
          let offset = ClueOffset("\(m.2) \(m.3)"),
          let noun = m.1.wholeMatch(of: #/(?:on|in|at) (.+)/#)?.1,
          let ids = roomIDs(String(noun), owner: p.name) {
          witnesses.append(Witness(owner: k, eligible: Set(game.people.indices).subtracting([k]),
            cells: Set(areas.indices.filter { ids.contains(areas[$0]) }), offset: offset))
        }
        if !shipAreas.isEmpty, let m = line.wholeMatch(of: #/(?:there was )?a (man|woman) on a ship ((?:exactly )?\w+ (?:rows?|columns?) (?:north|south|east|west)) of (?:him|her)/#),
          let offset = ClueOffset(String(m.2)), let cells = fixedLocation("on a ship") {
          let gender = m.1 == "man" ? "he" : "she"
          let eligible = Set(game.people.indices.filter { $0 != k && (game.people[$0].cluePronoun ?? gender) == gender })
          witnesses.append(Witness(owner: k, eligible: eligible, cells: cells, offset: offset))
        }
        if let m = line.wholeMatch(of: ClueOffset.relativeOccupant),
          let offset = ClueOffset("\(m.2) \(m.3)"),
          let noun = m.1.wholeMatch(of: #/(?:on|in) (.+)/#)?.1,
          places.resolve(String(noun), owner: p.name) == nil,
          let item = objects.resolve(String(noun)), !item.edge, !Feature.tasks.contains(item) {
          let cells = Set(map.cells.indices.filter { map.cells[$0].matchesObject(item) })
          if !cells.isEmpty {
            witnesses.append(Witness(owner: k, eligible: Set(game.people.indices).subtracting([k]),
              cells: cells, offset: offset))
          }
        }
        if let m = line.wholeMatch(of: ClueOffset.locatedPerson),
          let ids = roomIDs(String(m.3), owner: p.name), let offset = ClueOffset(String(m.4)) {
          let gender = m.1 == "man" ? "he" : "she"
          let eligible = Set(game.people.indices.filter { $0 != k && (game.people[$0].cluePronoun ?? gender) == gender })
          witnesses.append(Witness(owner: k, eligible: eligible,
            cells: Set(areas.indices.filter { ids.contains(areas[$0]) }), offset: offset))
        }
        if !rules.ships, let m = line.wholeMatch(of: #/there was no (man|woman) in (?:his|her) (?:room|area)/#) {
          let gender = m.1 == "man" ? "he" : "she"
          for j in game.people.indices where j != k && game.people[j].cluePronoun == gender {
            result.append(Link(a: k, b: j) { areas[$0] != areas[$1] })
          }
        }
        if !rules.ships, let m = line.wholeMatch(of: #/everyone in (?:his|her) (?:room|area) was beside (.+)/#),
          let item = CaseRules.object(String(m.1)), !item.edge, item != .cat,
          map.cells.contains(where: { $0.matchesObject(item) }) {
          let allowed = Set(map.cells.indices.filter { map.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) })
          domains[k].removeAll { !allowed.contains($0) }
          for j in game.people.indices where j != k {
            result.append(Link(a: k, b: j) { areas[$0] != areas[$1] || allowed.contains($1) })
          }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was at least (\w+) rows? (north|south) of (.+) and in the same column/#),
          let n = CaseRules.number(String(m.1)), n > 0, let item = CaseRules.object(String(m.3)), !item.edge {
          let targets = map.cells.indices.filter { map.cells[$0].matchesObject(item) }
          if !targets.isEmpty {
            domains[k].removeAll { i in !targets.contains { j in
              j % cols == i % cols && (m.2 == "north" ? j / cols - i / cols : i / cols - j / cols) >= n
            } }
          }
        }
        if let m = line.wholeMatch(of: #/there was (.+) on (?:his|her) square/#),
          let item = objects.resolve(String(m.1)), !item.edge, !Feature.tasks.contains(item),
          map.cells.contains(where: { $0.matchesObject(item) }) {
          domains[k].removeAll { !map.cells[$0].matchesObject(item) }
        }
        guard let clause = line.wholeMatch(of: #/(?:he|she) was (.+)/#) else { continue }
        let text = String(clause.1)
        if let m = text.wholeMatch(of: #/(?:in|on) (.+) in its (top|bottom) row/#),
          !rules.ships, let locations = places.resolve(String(m.1), owner: p.name) {
          let ids = Set(locations.compactMap { $0.label.map { areas[$0] } })
          let rooms = Dictionary(grouping: areas.indices.filter { ids.contains(areas[$0]) }, by: { areas[$0] })
          let rows = rooms.mapValues { (m.2 == "top" ? $0.min()! : $0.max()!) / cols }
          domains[k].removeAll { rows[areas[$0]] != $0 / cols }
        }
        if let m = text.wholeMatch(of: #/in (.+?) (?:and )?(?:standing |sitting )?on (.+)/#),
          let ids = roomIDs(String(m.1), owner: p.name),
          let item = objects.resolve(String(m.2)), !item.edge, !Feature.tasks.contains(item),
          places.resolve(String(m.2), owner: p.name) == nil, map.cells.contains(where: { $0.matchesObject(item) }) {
          domains[k].removeAll { !ids.contains(areas[$0]) || !map.cells[$0].matchesObject(item) }
        }
        if !atSea.isEmpty {
          if let m = text.wholeMatch(of: #/either (.+) or (.+)/#),
            let first = fixedLocation(String(m.1)), let second = fixedLocation(String(m.2)) {
            domains[k].removeAll { !first.contains($0) && !second.contains($0) }
          } else if let m = text.wholeMatch(of: #/alone with a (?:woman|man) ((?:in|on) the .+)/#),
            let cells = fixedLocation(String(m.1)) {
            domains[k].removeAll { !cells.contains($0) }
          } else if let m = text.wholeMatch(of: #/((?:in|on) the .+?) (?:and )?beside (.+)/#),
            let cells = fixedLocation(String(m.1)), let item = objects.resolve(String(m.2)), !item.edge, item != .cat,
            map.cells.contains(where: { $0.matchesObject(item) }) {
            domains[k].removeAll { !cells.contains($0) || !map.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) }
          } else if text != "on a ship", let cells = fixedLocation(text) {
            domains[k].removeAll { !cells.contains($0) }
          } else if text == "on a dock", let labels = map.labels {
            let docks = Set(labels.filter { SolutionReport.Terrain($0.text) == .dock }.map { areas[map.labelCell($0)] })
            domains[k].removeAll { !docks.contains(areas[$0]) && atSea[areas[$0]] != nil }
          } else if text == "alone on a ship" {
            domains[k].removeAll { !shipAreas.contains(areas[$0]) && atSea[areas[$0]] != nil }
          } else if let m = text.wholeMatch(of: #/((?:exactly )?\w+ rows? (?:north|south)) of someone (on land|at sea|on a ship)/#),
            let offset = ClueOffset(String(m.1)) {
            var reverse = offset
            reverse.rows = offset.rows.map { -$0 }
            let cells = Set(areas.indices.filter { i in
              if m.2 == "on a ship" { return shipAreas.contains(areas[i]) || atSea[areas[i]] == nil }
              return atSea[areas[i]] != (m.2 == "on land")
            })
            witnesses.append(Witness(owner: k, eligible: Set(game.people.indices).subtracting([k]), cells: cells, offset: reverse))
          } else if text == "not on a ship" {
            domains[k].removeAll { shipAreas.contains(areas[$0]) }
          } else if text == "on land" || text == "at sea" {
            domains[k].removeAll { atSea[areas[$0]] == (text == "on land") }
          }
        }
        if text == "not on a glyph square" {
          domains[k].removeAll { map.cells[$0].corner == .ra || map.cells[$0].corner == .anubis }
        }
        if !rules.ships, text.wholeMatch(of: #/not in a corner of (?:his|her|their) (?:room|area)/#) != nil {
          domains[k].removeAll { PortraitReview.corner(map, $0, map.room(containing: $0)) }
        }
        if let m = text.wholeMatch(of: #/the only person (?:sitting )?(?:on|in) (.+?) in ((?:any|either) .+)/#),
          let item = objects.resolve(String(m.1)), !item.edge, let ids = roomIDs(String(m.2), owner: p.name) {
          let spots = Set(areas.indices.filter { ids.contains(areas[$0]) && map.cells[$0].matchesObject(item) })
          if !spots.isEmpty {
            for j in domains.indices { domains[j].removeAll { spots.contains($0) != (j == k) } }
          }
        }
        if !rules.ships, let m = text.wholeMatch(of: #/alone with a (man|woman) and the only (woman|man) sitting in a chair/#),
          m.1 != m.2 {
          let gender = m.2 == "woman" ? "she" : "he"
          for j in game.people.indices where game.people[j].cluePronoun == gender {
            if j == k { domains[k].removeAll { map.cells[$0].feature == .chair } }
            else {
              result.append(Link(a: k, b: j) { a,b in (areas[a] == areas[b]) == (map.cells[b].feature == .chair) })
            }
          }
        }
        if let m = text.wholeMatch(of: #/the only (woman|man) sitting in a chair/#),
          map.cells.contains(where: { $0.feature == .chair }) {
          let gender = m.1 == "man" ? "he" : "she"
          for j in game.people.indices where j == k || game.people[j].cluePronoun == gender {
            domains[j].removeAll { (map.cells[$0].feature == .chair) != (j == k) }
          }
        }
        if let m = text.wholeMatch(of: #/the only (woman|man) beside (.+)/#),
          let item = objects.resolve(String(m.2)), !item.edge, item != .cat,
          map.cells.contains(where: { $0.matchesObject(item) }) {
          let gender = m.1 == "woman" ? "she" : "he"
          for j in game.people.indices where j == k || game.people[j].cluePronoun == gender {
            domains[j].removeAll { map.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) != (k == j) }
          }
        }
        switch text {
        case "on the border of the grid":
          domains[k].removeAll { $0 / cols > 0 && $0 / cols < map.rows - 1 && $0 % cols > 0 && $0 % cols < cols - 1 }
        case "in one of the four corners of the grid", "in one of the four corners":
          domains[k].removeAll { ($0 / cols != 0 && $0 / cols != map.rows - 1) || ($0 % cols != 0 && $0 % cols != cols - 1) }
        case "not beside any wall", "not beside a wall":
          domains[k].removeAll { i in (0..<4).contains { map.neighbor(i, $0) == nil || map.cells[i].dividesRoom($0) } }
        case "inside", "outside", "not inside", "not outside":
          let location = String(text.split(separator: " ").last!)
          let negated = text.hasPrefix("not ")
          if let outdoors {
            let wantsOutside = (location == "outside") != negated
            domains[k].removeAll { outdoors.contains($0) != wantsOutside }
          } else if let ids = roomIDs(location, owner: p.name) {
            domains[k].removeAll { ids.contains(areas[$0]) == negated }
          }
        default: break
        }
        if text == "beside exactly two of the same object or animal" {
          domains[k].removeAll { !map.besideMatchingPair($0) }
        }
        if let list = text.wholeMatch(of: #/beside at least one animal (.+)/#) {
          let words = list.1.split(separator: " ").filter { $0 != "or" && $0 != "and" }
          let items = words.compactMap { CaseRules.object(String($0)) }
          if !items.isEmpty, words.count == items.count, items.allSatisfy({ item in map.cells.contains { $0.feature == item } }) {
            domains[k].removeAll { i in
              !items.contains { map.besideObject($0, at: i, spans: spans, rules: rules, placed: []) }
            }
          }
        }
        if !rules.ships, let m = text.wholeMatch(of: #/in (.+?) in the (top|bottom) row/#),
          let ids = roomIDs(String(m.1), owner: p.name) {
          let row = m.2 == "top" ? 0 : map.rows - 1
          domains[k].removeAll { !ids.contains(areas[$0]) || $0 / cols != row }
        }
        if !rules.ships, let m = text.wholeMatch(of: #/in (.+?) beside (.+)/#),
          let ids = roomIDs(String(m.1), owner: p.name) {
          if m.2 == "an empty area" || m.2 == "an empty room" {
            domains[k].removeAll { i in
              !ids.contains(areas[i]) || !(0..<4).contains { side in
                guard let j = map.neighbor(i, side) else { return false }
                return areas[j] != areas[i] && map.cells[j].feature != .outside
              }
            }
          } else if let named = m.2.wholeMatch(of: #/(\w+) s (?:room|area)/#),
            let j = target(named.1), j != k {
            domains[k].removeAll { !ids.contains(areas[$0]) }
            result.append(Link(a: k, b: j) { i,other in
              areas[i] != areas[other] && (0..<4).contains { side in
                map.neighbor(i, side).map { areas[$0] == areas[other] } == true
              }
            })
          }
        }
        if let m = text.wholeMatch(of: CaseRules.objectSide), let item = objects.resolve(String(m.1)),
          !item.edge, map.cells.contains(where: { $0.matchesObject(item) }) {
          let side = String(m.2)
          domains[k].removeAll { !map.isBeside(item, at: $0, from: side, spans: spans) }
        }
        if !rules.ships, let m = text.wholeMatch(of: #/in (?:the )?(top|bottom) row of (?:his|her|their) (?:room|area)/#) {
          let bounds = Dictionary(grouping: areas.indices, by: { areas[$0] }).mapValues {
            (m.1 == "top" ? $0.first! : $0.last!) / cols
          }
          domains[k].removeAll { $0 / cols != bounds[areas[$0]] }
        }
        if let m = text.wholeMatch(of: #/in the same (row|column) as (the .+)/#),
          let item = CaseRules.object(String(m.2)), !item.edge, !Feature.tasks.contains(item) {
          let rows = m.1 == "row"
          let lines = Set(map.cells.indices.filter { map.cells[$0].matchesObject(item) }.map { rows ? $0 / cols : $0 % cols })
          if !lines.isEmpty { domains[k].removeAll { !lines.contains(rows ? $0 / cols : $0 % cols) } }
        }
        if let m = text.wholeMatch(of: #/in (.+?) and beside (?:a|the) (.+)/#),
          let here = roomIDs(String(m.1), owner: p.name),
          let nearby = roomIDs("a " + m.2, owner: p.name) {
          domains[k].removeAll { i in
            !here.contains(areas[i]) || nearby.contains(areas[i]) ||
              !(0..<4).contains { side in map.neighbor(i,side).map { nearby.contains(areas[$0]) } == true }
          }
        }
        if let m = text.wholeMatch(of: #/either in (.+) or in (.+)/#),
          let first = roomIDs(String(m.1), owner: p.name), let second = roomIDs(String(m.2), owner: p.name) {
          domains[k].removeAll { !first.contains(areas[$0]) && !second.contains(areas[$0]) }
        }
        if let m = text.wholeMatch(of: #/not in ((?:a|an|any|either|one of the) .+)/#),
          let ids = roomIDs(String(m.1), owner: p.name) {
          domains[k].removeAll { ids.contains(areas[$0]) }
        }
        if text.hasPrefix("in one of the "), let ids = roomIDs(String(text.dropFirst(3)), owner: p.name) {
          domains[k].removeAll { !ids.contains(areas[$0]) }
        }
        if text == "not standing on a carpet" { domains[k].removeAll { map.cells[$0].hasCarpet } }
        if !rules.ships, let m = text.wholeMatch(of: #/in (.+) alone with someone/#),
          let ids = roomIDs(String(m.1), owner: p.name) {
          domains[k].removeAll { !ids.contains(areas[$0]) }
        }
        if text == "not sitting" { domains[k].removeAll { CaseRules.seats.contains(map.cells[$0].feature) } }
        if text == "beside an empty car" {
          let cars = spans.filter { $0.kind == .car }
          if !cars.isEmpty {
            domains[k].removeAll { i in
              !(0..<4).contains { side in
                guard let j = map.neighbor(i, side), cars.contains(where: { $0.cells.contains(j) }) else { return false }
                return !map.cells[i].dividesRoom(side) && !map.cells[j].dividesRoom((side+2)%4)
              }
            }
          }
        }
        if let m = text.wholeMatch(of: CaseRules.vehicleSeat), let kind = objects.resolve(String(m.3)) {
          let vehicles = spans.filter { $0.kind == kind }
          let known = Set(vehicles.compactMap { vehicle -> Int? in
            guard let nose = vehicle.front(on: map) else { return nil }
            return m.2 == "front" ? nose : (nose == vehicle.cells.first ? vehicle.cells.last : vehicle.cells.first)
          })
          let uncertain = Set(vehicles.filter { $0.front(on: map) == nil }.flatMap(\.cells))
          let covered = Set(vehicles.flatMap(\.cells))
          domains[k].removeAll { map.cells[$0].feature != kind || (covered.contains($0) && !known.contains($0) && !uncertain.contains($0)) }
          if m.1 != nil {
            for j in game.people.indices where j != k { domains[j].removeAll { known.contains($0) } }
          }
        }
        if text.hasPrefix("at "), let ids = roomIDs(String(text.dropFirst(3)), owner: p.name), ids.count == 1 {
          domains[k].removeAll { !ids.contains(areas[$0]) }
        }
        if text.hasPrefix("sitting in a chair "), !text.contains(" or ") { domains[k].removeAll { map.cells[$0].feature != .chair } }
        if let m = text.wholeMatch(of: #/in column (\d+) or (\d+)/#), let a = Int(m.1), let b = Int(m.2),
          (1...cols).contains(a), (1...cols).contains(b) {
          domains[k].removeAll { $0 % cols + 1 != a && $0 % cols + 1 != b }
        }
        if let m = text.wholeMatch(of: #/not beside (?:a|the) (window|door)/#) {
          let edge: Feature = m.1 == "door" ? .door : .window
          domains[k].removeAll { map.cells[$0].edges.values.contains(edge) }
        }
        if let m = text.wholeMatch(of: #/(beside|sitting on) (?:either )?(.+?) or (.+)/#),
          let a = objects.resolve(String(m.2)), let b = objects.resolve(String(m.3)),
          ![a,b].contains(where: { $0.edge || $0 == .cat || Feature.tasks.contains($0) }),
          [a,b].allSatisfy({ item in map.cells.contains { $0.matchesObject(item) } }) {
          domains[k].removeAll { i in
            ![a,b].contains { item in
              m.1 == "beside" ? map.besideObject(item, at: i, spans: spans, rules: rules, placed: []) : map.cells[i].matchesObject(item)
            }
          }
        }
        if let m = text.wholeMatch(of: #/((?:north|south)(?:east|west)?|east|west) of (?:both )?(\w+) and (\w+)/#),
          let a = target(m.2), let b = target(m.3), a != k, b != k {
          let direction = String(m.1)
          for j in [a,b] {
            result.append(Link(a: k, b: j) { i,l in
              ClueOffset.compass(direction, rows: i / cols - l / cols, columns: i % cols - l % cols)
            })
          }
        }
        if let m = text.wholeMatch(of: #/alone with (?:a (?:woman|man)|\w+) (?:in|on) (.+)/#),
          let ids = roomIDs(String(m.1), owner: p.name) {
          domains[k].removeAll { !ids.contains(areas[$0]) }
        }
        if !rules.ships, let m = text.wholeMatch(of: #/the only person beside (.+) in (?:his|her) (?:room|area)/#),
          let item = objects.resolve(String(m.1)), !item.edge, item != .cat {
          let near = Set(map.cells.indices.filter { map.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) })
          if !near.isEmpty {
            domains[k].removeAll { !near.contains($0) }
            for j in game.people.indices where j != k {
              result.append(Link(a: k, b: j) { areas[$0] != areas[$1] || !near.contains($1) })
            }
          }
        }
        if let m = text.wholeMatch(of: #/((?:north|south)(?:east|west)?|east|west) of every (?:other )?(knight|noble|villager)(?: and every (?:other )?(noble|knight|villager))?/#),
          game.people.allSatisfy({ !$0.role.isEmpty }) {
          let direction = String(m.1)
          for j in game.people.indices where j != k {
            let role = game.people[j].role.lowercased()
            if role == m.2 || role == (m.3 ?? "") {
              result.append(Link(a: k, b: j) { i,l in
                ClueOffset.compass(direction, rows: i / cols - l / cols, columns: i % cols - l % cols)
              })
            }
          }
        }
        if let m = text.wholeMatch(of: #/(?:alone )?(?:on|in) (.+)/#),
          let ids = roomIDs(String(m.1), owner: p.name) {
          domains[k].removeAll { !ids.contains(areas[$0]) }
        }
        if let m = text.wholeMatch(of: #/alone in (.+) with (.+)/#),
          let ids = roomIDs(String(m.1), owner: p.name), ids.count == 1, let j = target(m.2), j != k {
          for l in game.people.indices {
            domains[l].removeAll { ids.contains(areas[$0]) != (l == k || l == j) }
          }
        }
        if let m = text.wholeMatch(of: #/(the only person )?(?:beside|in front of) (?:a|the) (window|door)/#) {
          let opening: Feature = m.2 == "window" ? .window : .door
          if map.cells.contains(where: { $0.edges.values.contains(opening) }) {
            for j in game.people.indices where k == j || m.1 != nil {
              domains[j].removeAll { map.cells[$0].edges.values.contains(opening) != (k == j) }
            }
          }
        }
        if let m = text.wholeMatch(of: #/beside (.+?) directly (north|south|west|east|north or south|east or west) of it/#),
          let item = objects.resolve(String(m.1)), !Feature.tasks.contains(item), !item.edge,
          map.cells.contains(where: { $0.matchesObject(item) }) {
          domains[k].removeAll { i in
            !["south", "west", "north", "east"].enumerated().contains { side, direction in
              guard m.2.contains(direction), let j = map.neighbor(i,side) else { return false }
              return !map.cells[i].dividesRoom(side) && map.cells[j].matchesObject(item)
            }
          }
        }
        if text.hasPrefix("in a chair and so was ") || text.hasPrefix("sitting in a chair beside ") {
          domains[k].removeAll { map.cells[$0].feature != .chair }
        }
        if let m = text.wholeMatch(of: #/(.+) of (.+)/#),
          let offset = ClueOffset(String(m.1)), let j = target(m.2), k != j {
          result.append(Link(a: k, b: j) { i,l in offset.matches(i / cols - l / cols, i % cols - l % cols) })
          continue
        }
        if let m = text.wholeMatch(of: #/(?:alone )?(?:in|on) (.+?) with .+/#),
          let ids = roomIDs(String(m.1), owner: p.name) {
          domains[k].removeAll { !ids.contains(areas[$0]) }
        }
        if let m = text.wholeMatch(of: #/(?:alone )?(?:with|in the same (?:room|area) as) (.+)/#),
          !rules.ships, let j = target(m.1), k != j {
          result.append(Link(a: k, b: j, sharedRoom: true) { i,l in
            areas[i] == areas[l] && i / cols != l / cols && i % cols != l % cols &&
              map.cells[i].corner != .anubis && map.cells[l].corner != .anubis
          })
        }
        let pieces = text.components(separatedBy: " and ")
        guard pieces.count == 1 || pieces.allSatisfy({
          $0.firstMatch(of: #/^(?:(?:he|she) was )?(?:east of|west of|north of|south of|beside|on|in) /#) != nil
        }) else { continue }
        for phrase in pieces {
          let condition = phrase.replacing(#/^(?:he|she) was /#, with: "")
          if let m = condition.wholeMatch(of: #/((?:north|south)(?:east|west)?|east|west) of (.+)/#),
            let j = target(m.2), j != k {
            let direction = String(m.1)
            result.append(Link(a: k, b: j) { i,l in
              ClueOffset.compass(direction, rows: i / cols - l / cols, columns: i % cols - l % cols)
            })
          } else if rules.cats, let cat = condition.wholeMatch(of: #/(not )?beside (?:a|the) cat(?: in (.+))?/#) {
            let ids = cat.2.flatMap { roomIDs(String($0), owner: p.name) }
            if cat.2 != nil && (ids == nil || cat.1 != nil) { continue }
            domains[k].removeAll { i in
              ids?.contains(areas[i]) == false || map.besideCat(i) == (cat.1 != nil)
            }
          } else if let side = map.sideOfDivider(condition) {
            domains[k].removeAll { !side.contains($0) }
          } else if let m = condition.wholeMatch(of: #/((?:north|south)(?:east|west)?|east|west) of the (.+)/#),
            let item = objects.resolve(String(m.2)), !item.edge {
            let targets = map.cells.indices.filter { map.cells[$0].matchesObject(item) }
            if targets.count == 1, let j = targets.first {
              domains[k].removeAll { !ClueOffset.compass(String(m.1), rows: $0 / cols - j / cols, columns: $0 % cols - j % cols) }
            }
          } else if let m = condition.wholeMatch(of: #/(not )?(beside|on|in|sitting in|sitting on) (.+?)(?: in (?:the )?(.+))?/#),
            let item = objects.resolve(String(m.3)), !Feature.tasks.contains(item), !item.edge,
            map.cells.contains(where: { $0.matchesObject(item) }) {
            let ids = m.4.flatMap { roomIDs(String($0), owner: p.name) }
            if m.4 != nil && (ids == nil || m.1 != nil) { continue }
            domains[k].removeAll { i in
              if let ids, !ids.contains(areas[i]) { return true }
              let match = m.2 == "beside" ?
                map.besideObject(item, at: i, spans: spans, rules: rules, placed: []) : map.cells[i].matchesObject(item)
              return match == (m.1 != nil)
            }
          } else if let m = condition.wholeMatch(of: #/(?:in|on) (.+?) (?:beside|in a corner of|in front of|sitting in) (.+)/#),
            let ids = roomIDs(String(m.1), owner: p.name) {
            domains[k].removeAll { !ids.contains(areas[$0]) }
            if condition.contains(" beside "), let item = objects.resolve(String(m.2)), !Feature.tasks.contains(item),
              !item.edge, map.cells.contains(where: { $0.matchesObject(item) }) {
              domains[k].removeAll { !map.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) }
            }
          }
        }
      }
    }
    // Each disjoint pair reserves one empty row. If that accounts for all
    // empty rows, clues measured from an empty row must point into these pairs.
    let rows = reservedRows.reduce(into: Set<Int>()) { $0.formUnion($1) }
    if !rows.isEmpty, rows.count == reservedRows.count * 2,
      map.rows - game.people.count == reservedRows.count {
      for (person, delta) in nearEmpty {
        domains[person].removeAll { !rows.contains($0 / cols + delta) }
      }
    }
    // Two clues can demand overlapping empty columns. Reject pairs whose
    // combined requirements would leave too few columns for everyone.
    let spare = cols - game.people.count
    for k in emptyOffsets.keys.sorted() {
      let offsets = emptyOffsets[k]!
      domains[k].removeAll { i in offsets.contains { !(0..<cols).contains(i % cols + $0) } }
      for j in domains.indices where j != k {
        let other = emptyOffsets[j] ?? []
        let distances = Set((1-cols..<cols).filter { d in
          !offsets.contains(d) && offsets.union(other.map { $0 + d }).count <= spare
        })
        result.append(Link(a: k, b: j) { distances.contains($1 % cols - $0 % cols) })
      }
    }
    return result
  }

  // Give each board its own rows and columns by laying the grids along a
  // diagonal. Only real cells enter domains. The checker always sees the
  // original boards, including their walls, labels and local coordinates.
  struct GridIndex {
    let rows, cols: Int
    var spots = [Int: ClueHint.Spot]()
    var ids = [[Int]]()

    init(_ boards: [MapBoard]) {
      rows = boards.reduce(0) { $0 + $1.rows }
      cols = boards.reduce(0) { $0 + $1.cols }
      var r = 0, c = 0
      for (b, board) in boards.enumerated() {
        var local = [Int]()
        for i in board.cells.indices {
          let id = (r + i / board.cols) * cols + c + i % board.cols
          spots[id] = .init(board: b, cell: i)
          local.append(id)
        }
        ids.append(local)
        r += board.rows
        c += board.cols
      }
    }
  }

  private var grids: GridIndex?

  private init?(multiple game: Puzzle, deadline: ContinuousClock.Instant) {
    let rules = game.interpretation, people = game.people
    guard !people.isEmpty, Set(people.map(\.key)).count == people.count,
      rules.ambiguous.isEmpty, !rules.ships, game.boards.allSatisfy({
        $0.rows > 0 && $0.cols > 0 && $0.uncertain != true && $0.cells.count == $0.rows * $0.cols
      }) else { return nil }
    let index = GridIndex(game.boards)
    guard index.rows <= 128, index.cols <= 128 else { return nil }
    self.game = game
    grids = index
    map = MapBoard("", index.rows, index.cols)
    self.deadline = deadline
    budget = 500_000
    pending = Array(people.indices)
    anubis = []; ra = []; company = []; frigate = nil
    var required = [Witness]()
    requiredRooms = []
    var areas = Array(repeating: -1, count: index.rows * index.cols)
    var playable = [Int]()
    for (b, board) in game.boards.enumerated() {
      for (i, id) in index.ids[b].enumerated() {
        if !rules.blocks(board.cells[i].feature) { playable.append(id) }
        if areas[id] == -1 {
          for j in board.room(containing: i) { areas[index.ids[b][j]] = id }
        }
      }
    }
    room = areas
    var domains = Array(repeating: playable, count: people.count)
    for (person, spots, _, only) in ClueHint.openingCandidates(game) {
      let cells = Set(spots.map { index.ids[$0.board][$0.cell] })
      for k in people.indices where people[k].key == person.key || only {
        domains[k].removeAll { cells.contains($0) != (people[k].key == person.key) }
      }
    }
    var pairs = [Link](), alone = Set<Int>(), outlaws = Set<Int>()
    var quotas = [(Set<Int>, Int)]()
    let places = CluePlaces(game.boards)
    let names = people.map { CaseRules.normalized($0.name) }
    func target(_ name: String) -> Int? {
      let matches = names.indices.filter { names[$0] == name }
      return matches.count == 1 ? matches.first : nil
    }
    let text = CaseRules.normalized(game.rules)
    for part in game.rules.split(separator: ".") {
      let line = CaseRules.normalized(String(part))
      if let m = line.wholeMatch(of: #/each grid has (\w+) empty (rows?|columns?)/#),
        let n = CaseRules.number(String(m.1)) {
        for (b,board) in game.boards.enumerated() {
          quotas.append((Set(index.ids[b]), (m.2.hasPrefix("row") ? board.rows : board.cols) - n))
        }
      }
    }
    for (item,n) in rules.totals where !item.edge {
      let cells = Set(playable.filter { id in
        let s = index.spots[id]!
        return game.boards[s.board].cells[s.cell].matchesObject(item)
      })
      if !cells.isEmpty { quotas.append((cells,n)) }
    }
    if rules.emptyOrFull && rules.capacities.count == game.boards.count {
      let capacity = rules.capacities.values.reduce(0,+)
      for (b,n) in rules.capacities where capacity - n < people.count || domains.contains(where: { Set(index.ids[b]).isSuperset(of: $0) }) {
        quotas.append((Set(index.ids[b]), n))
      }
    }
    if game.rules.split(whereSeparator: { ".!?\n".contains($0) }).contains(where: { CaseRules.normalized(String($0)) == "no two people were in adjacent columns" }) {
      for k in people.indices {
        for j in people.indices where j > k {
          pairs.append(Link(a:k,b:j) { a,b in
            index.spots[a]?.board != index.spots[b]?.board || abs(a % index.cols - b % index.cols) > 1
          })
        }
      }
    }
    let cars = text.contains("each car is its own grid")
    if let m = text.firstMatch(of: #/(\w+) people ride in each (\w+) except the (.+?) which has (\w+)/#),
      let count = CaseRules.number(String(m.1)), let exception = CaseRules.number(String(m.4)),
      game.boards.filter({ CaseRules.normalized($0.name) == m.3 }).count == 1,
      game.boards.allSatisfy({ CaseRules.normalized($0.name).split(separator: " ").contains(m.2) }) {
      for (b, board) in game.boards.enumerated() {
        quotas.append((Set(index.ids[b]), CaseRules.normalized(board.name) == m.3 ? exception : count))
      }
    }
    func restrict(_ k: Int, _ place: String, row: String? = nil, side: String? = nil) {
      guard let locations = places.resolve(place, owner: people[k].name) else { return }
      var allowed = Set<Int>()
      for location in locations {
        let b = location.board, board = game.boards[b]
        let cells = location.label.map { board.room(containing: $0) } ?? Set(board.cells.indices)
        let rows = cells.map { $0 / board.cols }, columns = cells.map { $0 % board.cols }
        let r = row == "top" ? rows.min() : rows.max()
        let c = side == "left" ? columns.min() : columns.max()
        for i in cells where (row == nil || i / board.cols == r) && (side == nil || i % board.cols == c) {
          allowed.insert(index.ids[b][i])
        }
      }
      domains[k].removeAll { !allowed.contains($0) }
    }
    let victims = people.indices.filter { people[$0].victim == true }
    if victims.count == 1 {
      for part in game.rules.split(whereSeparator: { ".!?\n".contains($0) }) {
        guard let m = CaseRules.normalized(String(part)).wholeMatch(of: CaseRules.victimArea) else { continue }
        let regions = game.boards.enumerated().flatMap { b, board in
          (board.labels ?? []).compactMap { label -> Set<Int>? in
            let name = CaseRules.normalized(label.text)
            guard name == m.1 || name == m.1 + " area" else { return nil }
            return Set(board.room(containing: board.labelCell(label)).map { index.ids[b][$0] })
          }
        }
        if regions.count == 1 {
          let cells = regions[0]
          domains[victims[0]].removeAll { !cells.contains($0) }
          quotas.append((cells, 2))
        }
      }
    }
    let drivers = people.indices.filter { people[$0].role.lowercased() == "driver" ||
      CaseRules.normalized(people[$0].clue).hasPrefix("driver ") }
    let race = drivers.isEmpty ? nil : RaceOrder(game)
    if rules.driverCars || rules.exclusiveTracks {
      let track = Set(playable.filter { id in
        let spot = index.spots[id]!
        return game.boards[spot.board].roomName(at: spot.cell)?.hasPrefix("track") == true
      })
      for k in people.indices {
        if rules.driverCars && drivers.contains(k) {
          domains[k].removeAll { id in
            let spot = index.spots[id]!
            return game.boards[spot.board].cells[spot.cell].feature != .car
          }
        } else if rules.exclusiveTracks && !drivers.contains(k) {
          domains[k].removeAll(where: track.contains)
        }
      }
      // When all lines are used, each separate grid must fill its own
      // share. Recheck capacity as drivers and other people are assigned.
      for (b, board) in game.boards.enumerated() {
        if people.count == index.rows || people.count == index.cols {
          quotas.append((Set(index.ids[b]), people.count == index.rows ? board.rows : board.cols))
        }
      }
    }
    let floors = game.boards.map { board in
      CaseRules.normalized(board.name).wholeMatch(of: CaseRules.floorNumber).flatMap { Int($0.1) }
    }
    func samePosition(_ a: Int, _ b: Int) -> Bool {
      let x = index.spots[a]!, y = index.spots[b]!
      let u = game.boards[x.board].cols, v = game.boards[y.board].cols
      return x.cell / u == y.cell / v && x.cell % u == y.cell % v
    }
    func compareFloors(_ k: Int, _ j: Int, higher: Bool, aligned: Bool) {
      pairs.append(Link(a: k, b: j) { a,b in
        guard let x = floors[index.spots[a]!.board], let y = floors[index.spots[b]!.board] else { return true }
        return (higher ? x > y : x < y) && (!aligned || samePosition(a,b))
      })
    }
    let spans = game.boards.map { $0.objectSpans(parade: game.paradeFloats) }
    func filter(_ k: Int, _ fits: (Int, MapBoard, Int) -> Bool) {
      domains[k].removeAll { id in
        let x = index.spots[id]!
        return !fits(x.board, game.boards[x.board], x.cell)
      }
    }
    let clueObjects = ClueObjects(game)
    for (k, person) in people.enumerated() {
      for line in CaseRules.ownerSentences(person.clue) {
        if let rule = ObjectConstraint.personal(line, objects: clueObjects, boards: game.boards, rules: rules) {
          for j in people.indices where j == k || rule.exclusive {
            filter(j) { n, board, i in rule.allows(i, on: board, spans: spans[n], rules: rules) == (j == k) }
          }
          continue
        }
        if line == "an outlaw" { outlaws.insert(k) }
        let clause = line.replacing(#/^(?:he|she) was /#, with: "")
        for piece in clause.components(separatedBy: " and ") {
          if piece == "on a bed" { filter(k) { _,b,i in b.cells[i].feature == .bed } }
          if piece == "on a carpet" { filter(k) { _,b,i in b.cells[i].hasCarpet } }
          if let m = piece.wholeMatch(of: #/(not )?beside (.+)/#), let item = CaseRules.object(String(m.2)),
            item != .cat, !item.edge, !Feature.tasks.contains(item),
            game.boards.contains(where: { $0.cells.contains { $0.matchesObject(item) } }) {
            filter(k) { n,board,i in board.besideObject(item, at: i, spans: spans[n], rules: rules, placed: []) == (m.1 == nil) }
          }
        }
        if let m = clause.wholeMatch(of: #/in the (\w+) or (\w+) column of (?:his|her) train car/#),
          let one = CaseRules.ordinals[String(m.1)], let two = CaseRules.ordinals[String(m.2)] {
          filter(k) { _,b,i in [one,two].contains(i % b.cols + 1) }
        }
        if let m = clause.wholeMatch(of: #/not on the same train car as (.+)/#), let j = target(String(m.1)) {
          pairs.append(Link(a:k,b:j) { index.spots[$0]?.board != index.spots[$1]?.board })
        }
        if let m = clause.wholeMatch(of: #/in the same column as (.+) on another train car/#), let j = target(String(m.1)) {
          pairs.append(Link(a:k,b:j) { a,b in
            let x = index.spots[a]!, y = index.spots[b]!
            return x.board != y.board && x.cell % game.boards[x.board].cols == y.cell % game.boards[y.board].cols
          })
        }
        if let m = clause.wholeMatch(of: #/(south|north) of (.+) and on the same train car/#), let j = target(String(m.2)) {
          pairs.append(Link(a:k,b:j) { a,b in
            index.spots[a]?.board == index.spots[b]?.board && (m.1 == "south" ? a > b : a < b)
          })
        }
        if let m = clause.wholeMatch(of: #/alone in (.+) with a (man|woman)/#),
          let matches = places.resolve(String(m.1), owner:person.name), matches.count == 1,
          let location = matches.first, let label = location.label {
          let b = location.board, gender = m.2 == "man" ? "he" : "she"
          let cells = Set(game.boards[b].room(containing: label).map { index.ids[b][$0] })
          quotas.append((cells,2))
          domains[k].removeAll { !cells.contains($0) }
          for j in people.indices where j != k && (people[j].cluePronoun ?? gender) != gender {
            domains[j].removeAll(where:cells.contains)
          }
        }
        if let m = line.wholeMatch(of: #/the (top and bottom|two bottom) rows of (?:his|her) grid were empty/#) {
          let outer = m.1 == "top and bottom"
          func allowed(_ id: Int) -> Bool {
            let x = index.spots[id]!, board = game.boards[x.board], r = x.cell / board.cols
            return board.rows >= 2 && r != board.rows - 1 && r != (outer ? 0 : board.rows - 2)
          }
          domains[k].removeAll { !allowed($0) }
          // If all columns must be used, each needs a distinct playable
          // row after removing the rows this person would leave empty.
          for (b,board) in game.boards.enumerated() where board.rows <= 32 &&
            (people.count == index.cols || quotas.contains(where: { $0.1 == board.cols && $0.0 == Set(index.ids[b]) })) {
            var masks = Array(repeating: UInt32(0), count: board.cols)
            for id in playable where index.spots[id]?.board == b && allowed(id) {
              let i = index.spots[id]!.cell
              masks[i % board.cols] |= 1 << (i / board.cols)
            }
            if Self.supportedLines(masks, size: board.rows) == nil {
              domains[k].removeAll { index.spots[$0]?.board == b }
            }
          }
          for j in people.indices where j != k {
            pairs.append(Link(a: k, b: j) { index.spots[$0]?.board != index.spots[$1]?.board || allowed($1) })
          }
        }
        if clause == "not sitting in a chair" { filter(k) { _,board,i in board.cells[i].feature != .chair } }
        if let m = line.wholeMatch(of: #/someone was sitting in a chair (.+) of (?:him|her)/#),
          let offset = ClueOffset(String(m.1)) {
          let cells = Set(playable.filter { id in
            let s = index.spots[id]!
            return game.boards[s.board].cells[s.cell].feature == .chair
          })
          required.append(Witness(owner: k, eligible: Set(people.indices).subtracting([k]), cells: cells, offset: offset))
        }
        if let m = clause.wholeMatch(of: #/in a corner of (.+)/#),
          places.resolve(String(m.1), owner: person.name) != nil {
          restrict(k, String(m.1))
          filter(k) { _,board,i in PortraitReview.corner(board, i, board.room(containing: i)) }
        }
        if let m = clause.wholeMatch(of: #/(beside (.+)|sitting in a chair) in (.+)/#),
          let b = game.boards.firstIndex(where: { CaseRules.normalized($0.name) == m.3 }),
          game.boards.filter({ CaseRules.normalized($0.name) == m.3 }).count == 1 {
          if m.2 == nil { filter(k) { n,board,i in n == b && board.cells[i].feature == .chair } }
          else if let noun = m.2, let item = CaseRules.object(String(noun)), item != .cat, !item.edge {
            filter(k) { n,board,i in
              n == b && board.besideObject(item, at: i, spans: spans[n], rules: rules, placed: [])
            }
          }
        }
        if clause == "in a car or a bus in the driver s seat" || clause == "in the driver s seat of a car or a bus" {
          filter(k) { n,board,i in
            guard [.car,.bus].contains(board.cells[i].feature) else { return false }
            return spans[n].first { $0.cells.contains(i) }?.front(on: board).map { $0 == i } ?? true
          }
        }
        if clause == "not on a grass square" {
          filter(k) { _,board,i in !board.cells[i].matchesObject(.grass) }
        }
        if clause == "not beside the border of his area" || clause == "not beside the border of her area" {
          filter(k) { _,board,i in
            let region = board.room(containing: i)
            return (0..<4).allSatisfy { side in
              !board.cells[i].dividesRoom(side) && board.neighbor(i,side).map(region.contains) == true
            }
          }
        }
        if let condition = PortraitReview.condition(line), case .aloneIn(let name) = condition.scope,
          let matched = places.resolve(name, owner: person.name), matched.count == 1,
          let location = matched.first, let label = location.label {
          let b = location.board
          let cells = Set(game.boards[b].room(containing: label).map { index.ids[b][$0] })
          domains[k].removeAll { !cells.contains($0) }
          quotas.append((cells, 2))
          for j in people.indices where j != k && people[j].portraitTraits?[condition.trait.rawValue] == false {
            domains[j].removeAll(where: cells.contains)
          }
        }
        if let m = clause.wholeMatch(of: #/in (.+) in the same position as (.+)/#),
          let j = target(String(m.2)) {
          restrict(k, String(m.1))
          pairs.append(Link(a: k, b: j, accepts: samePosition))
        }
        if line == "no one was in the same position in the other city" && game.boards.count == 2 {
          for j in people.indices where j != k {
            pairs.append(Link(a: k, b: j) { !samePosition($0,$1) })
          }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) and (.+) were in the same city/#),
          let j = target(String(m.1)) {
          pairs.append(Link(a: k, b: j) { index.spots[$0]?.board == index.spots[$1]?.board })
        }
        if text.contains("in the same city"), let m = clause.wholeMatch(of: #/(.+) of (.+)/#),
          let j = target(String(m.2)), let offset = ClueOffset(String(m.1)) {
          pairs.append(Link(a: k, b: j) { a,b in
            index.spots[a]?.board == index.spots[b]?.board &&
              offset.matches(a / index.cols - b / index.cols, a % index.cols - b % index.cols)
          })
        }
        if let race, drivers.contains(k) {
          func ahead(_ a: Int, _ b: Int) {
            pairs.append(Link(a: a, b: b) { i,j in
              let x = index.spots[i]!, y = index.spots[j]!
              guard let first = race.rank(x.board,x.cell), let last = race.rank(y.board,y.cell) else { return true }
              return first < last
            })
          }
          if let m = clause.wholeMatch(of: #/ahead of (\w+)(?: and behind (\w+))?/#),
            let j = target(String(m.1)), drivers.contains(j) {
            ahead(k,j)
            if let name = m.2, let other = target(String(name)), drivers.contains(other) { ahead(other,k) }
          }
          if let m = line.wholeMatch(of: #/of the (\w+) drivers (?:he|she) was last/#),
            CaseRules.number(String(m.1)) == drivers.count {
            for j in drivers where j != k { ahead(j,k) }
          }
        }
        if let m = clause.wholeMatch(of: #/(east|west|north|south) of (.+) on the same grid/#),
          let j = target(String(m.2)) {
          let direction = String(m.1)
          pairs.append(Link(a: k, b: j) { a,b in
            index.spots[a]?.board == index.spots[b]?.board &&
              ClueOffset.compass(direction, rows: a / index.cols - b / index.cols, columns: a % index.cols - b % index.cols)
          })
        }
        if clause.wholeMatch(of: #/in the center square of (?:his|her|their) (?:grid|floor|car|train car)/#) != nil {
          domains[k].removeAll { id in
            let x = index.spots[id]!, b = game.boards[x.board]
            return 2 * (x.cell / b.cols) + 1 != b.rows || 2 * (x.cell % b.cols) + 1 != b.cols
          }
        }
        if let m = line.wholeMatch(of: #/there was a (man|woman) (.+) of (?:him|her)/#),
          let offset = ClueOffset(String(m.2)) {
          let gender = m.1 == "woman" ? "she" : "he"
          let eligible = Set(people.indices.filter { $0 != k && (people[$0].cluePronoun ?? gender) == gender })
          required.append(Witness(owner: k, eligible: eligible, cells: Set(playable), offset: offset))
        }
        if let m = line.wholeMatch(of: #/someone (.+) of (?:him|her) was beside (.+)/#),
          let offset = ClueOffset(String(m.1)), let item = CaseRules.object(String(m.2)), !item.edge, item != .cat {
          var cells = Set<Int>()
          for (b,board) in game.boards.enumerated() {
            let spans = board.objectSpans(parade: game.paradeFloats)
            guard board.cells.contains(where: { $0.matchesObject(item) }) else { continue }
            for i in board.cells.indices where board.besideObject(item, at: i, spans: spans, rules: rules, placed: []) {
              cells.insert(index.ids[b][i])
            }
          }
          if !cells.isEmpty {
            required.append(Witness(owner: k, eligible: Set(people.indices).subtracting([k]), cells: cells, offset: offset))
          }
        }
        if let m = clause.wholeMatch(of: #/the only (man|woman) sitting in a chair/#),
          person.cluePronoun == (m.1 == "man" ? "he" : "she") {
          for j in people.indices where people[j].cluePronoun == person.cluePronoun {
            domains[j].removeAll { id in
              let spot = index.spots[id]!
              return (game.boards[spot.board].cells[spot.cell].feature == .chair) != (j == k)
            }
          }
        }
        if let m = line.wholeMatch(of: #/there was an? (.+) in (?:his|her) (row|column)/#),
          let item = CaseRules.object(String(m.1)), !item.edge {
          let rows = m.2 == "row"
          let allowed = game.boards.map { board in
            Set(board.cells.indices.filter { board.cells[$0].matchesObject(item) }.map { rows ? $0 / board.cols : $0 % board.cols })
          }
          domains[k].removeAll { id in
            let spot = index.spots[id]!, cols = game.boards[spot.board].cols
            return !allowed[spot.board].isEmpty && !allowed[spot.board].contains(rows ? spot.cell / cols : spot.cell % cols)
          }
        }
        if let m = line.wholeMatch(of: CaseRules.relativeFloor), let j = target(String(m.2)) {
          compareFloors(k, j, higher: m.1 == "higher", aligned: false)
        } else if let m = clause.wholeMatch(of: CaseRules.alignedFloor), let j = target(String(m.2)) {
          compareFloors(k, j, higher: m.1 == "higher", aligned: true)
        } else if let m = clause.wholeMatch(of: #/in the same position as (.+) on another (?:floor|train car)/#),
          let j = target(String(m.1)) {
          pairs.append(Link(a: k, b: j) { index.spots[$0]?.board != index.spots[$1]?.board && samePosition($0,$1) })
        }
        if clause == "in a corner of the grid" || clause == "in a corner of his grid" || clause == "in a corner of her grid" {
          domains[k].removeAll { id in
            let s = index.spots[id]!, b = game.boards[s.board]
            return ![0, b.rows - 1].contains(s.cell / b.cols) || ![0, b.cols - 1].contains(s.cell % b.cols)
          }
        }
        if clause == "alone" || clause.hasPrefix("alone in ") && !clause.contains(" with ") && !clause.contains(" or ") {
          alone.insert(k)
        }
        // Local corners and edges belong to a room, which can occupy part
        // of a board or a whole grid. Keep each matching room separate.
        if let m = clause.wholeMatch(of: #/(?:in|on) (.+) in its (top|bottom) row/#) {
          restrict(k, String(m.1), row: String(m.2))
        } else if let m = clause.wholeMatch(of: #/in the (top|bottom) (left|right) corner of (.+)/#) {
          restrict(k, String(m.3), row: String(m.1), side: String(m.2))
        } else if let m = clause.wholeMatch(of: #/(?:alone )?(?:in|on) (.+?)(?: with (?:another suspect|an outlaw|the outlaw))?/#),
          !clause.contains(" or "), CaseRules.object(String(m.1)) == nil {
          restrict(k, String(m.1))
        }
        if let m = line.wholeMatch(of: #/(?:he|she) and (.+) were (?:on|in) different (?:cities|grids) in the same position/#),
          let j = target(String(m.1)) {
          pairs.append(Link(a: k, b: j) { a,b in
            index.spots[a]?.board != index.spots[b]?.board && samePosition(a,b)
          })
        } else if let peers = CaseRules.sharedGridNames(clause, in: game) {
          for name in peers {
            if let j = target(name) {
              pairs.append(Link(a: k, b: j) { index.spots[$0]?.board == index.spots[$1]?.board })
            }
          }
        } else if let m = clause.wholeMatch(of: #/(?:in the same (?:room|area) as|with) (.+)/#), let j = target(String(m.1)) {
          pairs.append(Link(a: k, b: j, sharedRoom: true) { [areas] in areas[$0] == areas[$1] })
        } else if let m = clause.wholeMatch(of: #/((?:north|south)(?:east|west)?|east|west) of (.+)/#),
          let j = target(String(m.2)), cars || text.contains("in the same city") {
          let direction = String(m.1)
          pairs.append(Link(a: k, b: j) { a,b in
            index.spots[a]?.board == index.spots[b]?.board &&
              ClueOffset.compass(direction, rows: a / index.cols - b / index.cols, columns: a % index.cols - b % index.cols)
          })
        } else if let m = clause.wholeMatch(of: #/in the (\w+) (row|column) of (.+)/#) {
          let axis = String(m.2), word = String(m.1), scope = String(m.3)
          if (m.1 == "top" || m.1 == "bottom") && axis == "row" {
            restrict(k, scope, row: word)
          }
          let boards = game.boards.indices.filter { CaseRules.normalized(game.boards[$0].name) == CluePlaces.name(scope) }
          guard boards.count == 1 || scope.wholeMatch(of: #/(?:his|her|their) (?:grid|floor|car|train car)/#) != nil else { continue }
          domains[k].removeAll { id in
            let spot = index.spots[id]!, board = game.boards[spot.board]
            if boards.count == 1 && boards.first != spot.board { return true }
            let row = axis == "row"
            let n: Int? = word == "bottom" || word == "last" ? (row ? board.rows : board.cols) :
              (word == "top" ? 1 : CaseRules.ordinals[word])
            guard let n else { return false }
            return (row ? spot.cell / board.cols : spot.cell % board.cols) != n - 1
          }
        }
      }
    }
    if cars && text.contains("every outlaw was in a different car") {
      for k in outlaws {
        for j in outlaws where j > k {
          pairs.append(Link(a: k, b: j) { index.spots[$0]?.board != index.spots[$1]?.board })
        }
      }
    }
    victim = victims.count == 1 && rules.culpritClues.isEmpty ? victims.first : nil
    solo = alone
    links = pairs
    witnesses = required
    totals = quotas
    initial = domains
  }

  struct Solutions: Codable {
    let layouts: [[Int]]
    let exhaustive: Bool
    let needsReview: Bool
    var adopted: [String: ClueHint.Spot]?
    var selected: [String: ClueHint.Spot]?
    // One origin per layout, or a single origin for an adopted board.
    var shipOrigins: [Int]?
    var variantChoice: Int?
    var portraitLetters: [String: String]?
    var reusable: Bool { adopted != nil || (exhaustive && (selected != nil || !layouts.isEmpty)) }

    static func saved(_ game: Puzzle) -> Self? {
      guard PuzzleVariants(game) == nil, !game.requiresPortraitMatching, game.readyToCheck, SolutionReport(game).passes else { return nil }
      var spots = [String: ClueHint.Spot]()
      for (b, map) in game.boards.enumerated() {
        for (i, cell) in map.cells.enumerated() {
          if let key = cell.placed { spots[key] = .init(board: b, cell: i) }
        }
      }
      return Self(layouts: [], exhaustive: false, needsReview: false, adopted: spots, shipOrigins: game.frigateOrigin.map { [$0] })
    }

    func savedHint(_ game: Puzzle) -> ClueHint? {
      if let origin = game.frigateOrigin, shipOrigins?.first != origin { return nil }
      var known = selected ?? adopted ?? [:]
      if let portraitLetters, portraitLetters != game.portraitLetters { return nil }
      if game.boards.count > 1 || portraitLetters != nil, exhaustive, !needsReview, !layouts.isEmpty {
        let index = GridIndex(game.boards)
        let viable = layouts.filter { layout in
          game.people.enumerated().allSatisfy { k, p in
            guard layout.indices.contains(k), let spot = index.spots[layout[k]] else { return false }
            return !game.placed.contains(p.key) || game.boards[spot.board].cells[spot.cell].placed == p.key
          }
        }
        guard let first = viable.first else { return nil }
        for (k,p) in game.people.enumerated() where viable.allSatisfy({ $0[k] == first[k] }) {
          known[p.key] = index.spots[first[k]]
        }
      }
      guard !known.isEmpty else { return nil }
      for (b, map) in game.boards.enumerated() {
        for (i, cell) in map.cells.enumerated() {
          if let key = cell.placed, !symbols.contains(key), known[key] != .init(board: b, cell: i) { return nil }
        }
      }
      for p in game.people where !game.placed.contains(p.key) && !game.markedAbsent(p) {
        guard let spot = known[p.key], game.boards.indices.contains(spot.board) else { continue }
        let map = game.boards[spot.board]
        guard map.cells.indices.contains(spot.cell), map.cells[spot.cell].allowsPerson(p.key),
          !map.excludes(spot.cell) else { continue }
        let grid = game.boards.count > 1 ? " on \(map.name)" : ""
        let square = "R\(spot.cell / map.cols + 1)C\(spot.cell % map.cols + 1)"
        let clear = map.cells[spot.cell].excluded ? "Clear the × at \(square). " : ""
        return ClueHint(action: game.boards.count == 1 ? .place(p.key, spot.cell) : .placeOnBoard(p.key, spot),
          title: "Use a saved answer for \(p.name)?", focus: "This is an answer reveal. I don’t have a short deduction for this move.",
          explanation: "\(clear)Select \(p.name) and hold \(square)\(grid) to place \(game.playKey(p.key)).", isReveal: true)
      }
      return nil
    }
  }

  // Work from the definition alone. A timed-out search is never a proof.
  static func solve(_ original: Puzzle, duration: Duration = .seconds(3)) -> Solutions? {
    guard !original.skipAutomaticSolve else { return nil }
    let puzzle = original.definition
    if let panel = GamerPortraits(puzzle) { return solvePortraits(puzzle, panel: panel, duration: duration) }
    if puzzle.suspectPool != nil { return solvePool(puzzle, duration: duration) }
    guard let variants = PuzzleVariants(puzzle) else { return solveFixed(puzzle, duration: duration) }
    var winner: Solutions?
    var incomplete = false, ambiguous = false
    for i in 0..<variants.count {
      guard !Task.isCancelled else { return nil }
      let candidate = variants.applying(i, to: puzzle)
      guard var result = solveFixed(candidate, duration: duration, variant: true),
        result.exhaustive, !result.needsReview else { incomplete = true; continue }
      guard !result.layouts.isEmpty else { continue }
      if winner != nil || (result.layouts.count > 1 && variants.requiresSinglePlacement) {
        ambiguous = true
      }
      result.variantChoice = i
      winner = result
    }
    if incomplete { return Solutions(layouts: [], exhaustive: false, needsReview: true) }
    if ambiguous { return Solutions(layouts: [], exhaustive: true, needsReview: true) }
    return winner ?? Solutions(layouts: [], exhaustive: true, needsReview: false)
  }

  private struct PortraitSearch {
    let original: Puzzle
    let assignments: [[String: String]]
    let relations: [(owner: Int, item: String, accepts: (Int, Int) -> Bool)]
    let traits: [String: Set<String>]
    var answer: [String: String]?

    func viable(_ domains: [[Int]]) -> [[String: String]] {
      assignments.filter { assignment in
        relations.allSatisfy { rule in
          domains.indices.contains { other in
            guard other != rule.owner, let letter = assignment[original.people[other].key],
              traits[letter]?.contains(rule.item) == true else { return false }
            return domains[rule.owner].contains { i in domains[other].contains { rule.accepts(i, $0) } }
          }
        }
      }
    }
  }
  private var portraitSearch: PortraitSearch?

  // First match the visible attributes. All possible matchings share one
  // board search. A finished board still has to prove the identity of each
  // portrait, including witnesses mentioned on other people's cards.
  private static func solvePortraits(_ original: Puzzle, panel: GamerPortraits, duration: Duration) -> Solutions? {
    let deadline = ContinuousClock.now + duration
    guard original.boards.count == 1, let board = original.boards.first else { return nil }
    var choices = [String: [String]](), fixed = original
    fixed.sampleKey = nil
    fixed.rules = panel.remainingRules
    var relations = [(owner: Int, item: String, accepts: (Int, Int) -> Bool)]()
    let rooms = board.cells.indices.map { board.room(containing: $0) }
    for (index, person) in original.people.enumerated() {
      choices[person.key] = original.portraitKeys.filter { !panel.mismatch(person, letter: $0) }
      var ordinary = [String]()
      for part in person.clue.split(separator: ".") {
        let text = CaseRules.normalized(String(part))
        if let first = original.portraitKeys.first, panel.matches(text, letter: first) != nil { continue }
        if let link = GamerPortraits.relation(text) {
          relations.append((index, link.item, { i, j in
            i / board.cols != j / board.cols && i % board.cols != j % board.cols &&
              link.fits(board, i, j, rooms[i].contains(j))
          }))
          continue
        }
        if text == "the victim" { continue }
        // Restore the omitted subject for the ordinary location grammar.
        let condition = GamerPortraits.location(text, on: board)
        ordinary.append("They were " + condition)
      }
      fixed.people[index].clue = ordinary.joined(separator: ". ")
    }
    guard choices.count == original.people.count else { return nil }
    let order = original.people.map(\.key).sorted { choices[$0]!.count < choices[$1]!.count }
    var assignments = [[String: String]](), current = [String: String]()
    func match(_ k: Int) -> Bool {
      guard assignments.count < layoutLimit, !Task.isCancelled, ContinuousClock.now < deadline else { return false }
      if k == order.count { assignments.append(current); return true }
      let key = order[k]
      for letter in choices[key]! where !current.values.contains(letter) {
        current[key] = letter
        if !match(k + 1) { return false }
        current[key] = nil
      }
      return true
    }
    guard match(0), !assignments.isEmpty else { return nil }
    let lists = ClueHint.options(fixed)
    guard var search = PuzzleSolver(fixed, lists: lists, budget: 500_000,
      duration: ContinuousClock.now.duration(to: deadline)) else { return nil }
    search.portraitSearch = PortraitSearch(original: original, assignments: assignments,
      relations: relations, traits: panel.traits)
    search.full = true
    search.enumerating = true
    guard case .impossible = search.find(search.initial), search.layouts.count == 1,
      let letters = search.portraitSearch?.answer, ContinuousClock.now < deadline else { return nil }
    return Solutions(layouts: search.layouts, exhaustive: true, needsReview: false, portraitLetters: letters)
  }

  // Optional cards cannot reserve a line or impose a rule on the whole board.
  // Remove a card only when every possible square contradicts a known fact.
  static func possibleRoster(_ game: Puzzle, deadline: ContinuousClock.Instant) -> [Person]? {
    guard let pool = game.suspectPool, let board = game.boards.first, game.boards.count == 1,
      board.uncertain != true, !board.needsObjectReview else { return nil }
    let people = game.people, rules = game.interpretation
    guard rules.ambiguous.isEmpty, !rules.ships else { return nil }
    let playable = board.cells.indices.filter { !rules.blocks(board.cells[$0].feature) }
    let places = CluePlaces(game.boards), objects = ClueObjects(game), portraits = PortraitReview(game)
    let spans = board.objectSpans(parade: game.paradeFloats)
    let rooms = board.cells.indices.map { rules.areaLinks.room(board, $0) }
    let required = people.indices.filter { pool.required.contains(people[$0].key) }
    var domains = Array(repeating: Set(playable), count: people.count)
    var solo = Set<Int>(), pairedObjects = Set<Int>()
    var checks = [(Int, Int, [Set<Int>]) -> Bool]()
    let cols = board.cols
    func separate(_ i: Int, _ j: Int) -> Bool { i / cols != j / cols && i % cols != j % cols }
    for (k, person) in people.enumerated() {
      if let key = ClueHint.Company(person, people: people)?.named,
        let other = people.firstIndex(where: { $0.key == key }) {
        checks.append { n, i, choices in
          n != k || choices[other].contains { separate(i, $0) && rooms[i].contains($0) }
        }
      }
      for sentence in person.clue.split(separator: ".") {
        let text = CaseRules.normalized(String(sentence))
        if let rule = portraits.conditions[text], !portraits.missing.contains(rule.trait),
          case .offset(let dr, let dc, let gender) = rule.scope {
          let holders = people.indices.filter { j in
            j != k && people[j].portraitTraits?[rule.trait.rawValue] == true &&
              (people[j].cluePronoun == nil || people[j].cluePronoun == gender)
          }
          checks.append { n, i, choices in
            guard n == k else { return true }
            let row = i / cols + dr, col = i % cols + dc
            return (0..<board.rows).contains(row) && (0..<cols).contains(col) &&
              holders.contains { choices[$0].contains(row * cols + col) }
          }
        }
        if text.wholeMatch(of: #/(?:he|she) was alone/#) != nil { solo.insert(k) }
        if let m = text.wholeMatch(of: CaseRules.onlyCompanion), pool.required.contains(person.key),
          let item = objects.resolve(String(m.1)), !item.edge, places.resolve(String(m.1), owner: person.name) == nil {
          pairedObjects.formUnion(playable.filter { board.cells[$0].matchesObject(item) })
        }
        if let m = text.wholeMatch(of: #/(?:he|she) was the (westernmost|easternmost) (woman|man)/#),
          pool.required.contains(person.key) {
          let gender = m.2 == "woman" ? "she" : "he", west = m.1 == "westernmost"
          checks.append { n, i, choices in
            n == k || people[n].cluePronoun != gender ||
              choices[k].contains { separate(i, $0) && (west ? $0 % cols < i % cols : $0 % cols > i % cols) }
          }
        }
        if text.wholeMatch(of: #/(?:he|she) was in a corner of the grid/#) != nil {
          domains[k] = domains[k].filter { ($0 % cols == 0 || $0 % cols == cols - 1) &&
            ($0 / cols == 0 || $0 / cols == board.rows - 1) }
        } else if let m = text.wholeMatch(of: #/(?:he|she) was in (a corner of )?(.+?)(?: with (\w+) other people)?/#),
          let locations = places.resolve(String(m.2), owner: person.name),
          locations.allSatisfy({ $0.label != nil }), !locations.isEmpty {
          let area = Set(locations.compactMap(\.label).flatMap { rooms[$0] })
          domains[k] = domains[k].filter { area.contains($0) &&
            (m.1 == nil || PortraitReview.corner(board, $0, rooms[$0])) }
          if let word = m.3, let count = CaseRules.number(String(word)) {
            checks.append { n, i, choices in
              guard n == k else { return true }
              let available = playable.filter { rooms[i].contains($0) && separate(i, $0) }
              for axis in [{ (v: Int) in v / cols }, { (v: Int) in v % cols }] {
                let lines = Set(available.map(axis))
                if lines.count < count { return false }
                // A required outsider may have to consume one of these lines.
                if lines.count == count && required.contains(where: { j in
                  j != k && !choices[j].contains { separate(i, $0) && (rooms[i].contains($0) || !lines.contains(axis($0))) }
                }) { return false }
              }
              return true
            }
          }
        }
        if let m = text.wholeMatch(of: #/(?:he|she) was beside (.+?)(?: directly (north|south|east|west) of it| on (.+))?/#),
          let item = objects.resolve(String(m.1)), !item.edge, !Feature.tasks.contains(item), item != .cat {
          domains[k] = domains[k].filter { i in
            guard board.besideObject(item, at: i, spans: spans, rules: rules, placed: []) else { return false }
            if let name = m.3, let places = places.resolve(String(name), owner: person.name),
              !places.contains(where: { $0.label.map(rooms[i].contains) ?? true }) { return false }
            if let direction = m.2, let side = ["south","west","north","east"].firstIndex(of: String(direction)) {
              guard let j = board.neighbor(i, side), board.cells[j].matchesObject(item) else { return false }
            }
            return true
          }
        }
      }
    }
    for k in solo {
      domains[k] = domains[k].filter { i in
        guard !pairedObjects.contains(i) else { return false }
        let outside = playable.filter { separate(i, $0) && !rooms[i].contains($0) }
        return Set(outside.map { $0 / cols }).count >= pool.count - 1 &&
          Set(outside.map { $0 % cols }).count >= pool.count - 1
      }
    }
    while true {
      guard !Task.isCancelled, ContinuousClock.now < deadline else { return nil }
      let before = domains
      for k in people.indices {
        domains[k] = before[k].filter { i in
          required.allSatisfy { j in j == k || before[j].contains { separate(i, $0) } } &&
            checks.allSatisfy { $0(k, i, before) }
        }
      }
      if before == domains { break }
    }
    guard required.allSatisfy({ !domains[$0].isEmpty }) else { return nil }
    return people.indices.compactMap { domains[$0].isEmpty ? nil : people[$0] }
  }

  private static func solvePool(_ game: Puzzle, duration: Duration) -> Solutions? {
    let deadline = ContinuousClock.now + duration
    guard let roster = possibleRoster(game, deadline: deadline), roster.count == game.placementTarget else { return nil }
    var fixed = game
    fixed.people = roster
    guard let result = solveFixed(fixed, duration: ContinuousClock.now.duration(to: deadline)),
      result.exhaustive, result.layouts.count == 1, let cells = result.layouts.first else { return nil }
    // Recheck against the original cards, including the selection instructions.
    var trial = game
    for (person, i) in zip(roster, cells) { trial.boards[0].cells[i].placed = person.key }
    guard let spots = Solutions.saved(trial)?.adopted, ContinuousClock.now < deadline else { return nil }
    return Solutions(layouts: [], exhaustive: true, needsReview: false, selected: spots)
  }

  private static func solveFixed(_ puzzle: Puzzle, duration: Duration, variant: Bool = false) -> Solutions? {
    let start = ContinuousClock.now
    guard var search = puzzle.boards.count > 1
      ? PuzzleSolver(multiple: puzzle, deadline: start + duration)
      : PuzzleSolver(puzzle, lists: ClueHint.options(puzzle), budget: 500_000, duration: duration - start.duration(to: .now), variant: variant)
    else { return nil }
    search.full = true
    search.enumerating = true
    let end: Result = search.initial.contains(where: \.isEmpty) ? .impossible : search.find(search.initial)
    let exhaustive: Bool
    if case .impossible = end { exhaustive = true } else { exhaustive = false }
    return Solutions(layouts: search.layouts, exhaustive: exhaustive, needsReview: search.needsReview,
      shipOrigins: search.frigate == nil ? nil : search.shipOrigins)
  }

  // Each person needs a distinct line. Find a matching, then keep only
  // edges on an alternating cycle or a path ending at a spare line.
  // This detects a stranded group even if everyone still has options.
  static func supportedLines(_ masks: [UInt32], size: Int) -> [UInt32]? {
    guard masks.count <= size, size <= 32 else { return nil }
    var owner = Array(repeating: -1, count: size)
    func augment(_ k: Int, seen: inout UInt32) -> Bool {
      var choices = masks[k]
      while choices & ~seen != 0 {
        let line = (choices & ~seen).trailingZeroBitCount
        seen |= 1 << line
        let previous = owner[line]
        if previous < 0 || augment(previous, seen: &seen) {
          owner[line] = k
          return true
        }
        choices &= ~seen
      }
      return false
    }
    for k in masks.indices {
      var seen: UInt32 = 0
      if !augment(k, seen: &seen) { return nil }
    }
    var free: UInt32 = 0
    var reach = owner.map { $0 < 0 ? 0 : masks[$0] }
    for i in owner.indices {
      if owner[i] < 0 { free |= 1 << i }
      for j in owner.indices where reach[j] & (1 << i) != 0 { reach[j] |= reach[i] }
    }
    var supported = masks
    for i in owner.indices where owner[i] >= 0 {
      for j in owner.indices where owner[j] >= 0 && reach[j] & (free | (1 << i)) == 0 {
        supported[owner[i]] &= ~(1 << j)
      }
    }
    return supported
  }

  // Match each required place in an area to a distinct person. A spare
  // place tests who can still go elsewhere without leaving an area short.
  static func reserveAreaOccupants(_ minimum: [Int:Int], room: [Int], choices: inout [[Int]]) -> Bool {
    let count = choices.count
    guard count <= 32, !minimum.isEmpty else { return true }
    let slots = minimum.keys.sorted().flatMap { Array(repeating: $0, count: minimum[$0]!) }
    guard slots.count <= count else { return false }
    var people = [Int:UInt32]()
    for k in choices.indices {
      for i in choices[k] { people[room[i], default: 0] |= 1 << k }
    }
    var options = slots.map { people[$0, default: 0] }
    if slots.count < count { options.append(UInt32.max >> (32 - count)) }
    guard let support = supportedLines(options, size: count) else { return false }
    let free: UInt32 = slots.count < count ? support[slots.count] : 0
    var allowed = [Int:UInt32]()
    for k in slots.indices { allowed[slots[k], default: 0] |= support[k] }
    for k in choices.indices where free & (1 << k) == 0 {
      choices[k].removeAll { allowed[room[$0], default: 0] & (1 << k) == 0 }
      if choices[k].isEmpty { return false }
    }
    return true
  }

  // A room can reserve lines before its occupants are identified. Give
  // each required occupant a slot. A spare slot tests which lines could
  // still be used by someone outside those rooms.
  static func reserveRoomLines(_ minimum: [Int:Int], room: [Int], rows: Int, columns: Int,
    choices: inout [[Int]]) -> Bool {
    guard !minimum.isEmpty else { return true }
    let ids = minimum.keys.sorted()
    let slots = ids.flatMap { Array(repeating: $0, count: minimum[$0]!) }
    guard slots.count <= choices.count else { return false }
    for width in [true, false] {
      let size = width ? columns : rows
      guard size <= 32 else { continue }
      func bit(_ i: Int) -> UInt32 { 1 << (width ? i % columns : i / columns) }
      var masks = [Int:UInt32]()
      for cells in choices {
        for i in cells where minimum[room[i]] != nil { masks[room[i], default: 0] |= bit(i) }
      }
      var options = slots.map { masks[$0, default: 0] }
      if slots.count < size { options.append(UInt32.max >> (32 - size)) }
      guard let support = supportedLines(options, size: size) else { return false }
      let free: UInt32 = slots.count < size ? support[slots.count] : 0
      var allowed = [Int:UInt32]()
      for k in slots.indices { allowed[slots[k], default: 0] |= support[k] }
      for k in choices.indices {
        choices[k].removeAll { (free | allowed[room[$0], default: 0]) & bit($0) == 0 }
        if choices[k].isEmpty { return false }
      }
    }
    return true
  }

  // Two people can fit in a room and still leave another group short
  // of lines. Test one room at a time, without guessing either square.
  static func restrictSharedRoom(_ a: Int, _ b: Int, room: [Int], rows: Int, columns: Int,
    choices: inout [[Int]]) -> Bool {
    var candidates = Set(choices[a].map { room[$0] }).intersection(choices[b].map { room[$0] })
    guard !candidates.isEmpty else { return false }
    for width in [true, false] where candidates.count > 1 {
      let size = width ? columns : rows
      guard size <= 32 else { continue }
      func mask(_ cells: [Int]) -> UInt32 {
        cells.reduce(UInt32(0)) { $0 | (1 << (width ? $1 % columns : $1 / columns)) }
      }
      var masks = choices.map(mask)
      candidates = candidates.filter { id in
        masks[a] = mask(choices[a].filter { room[$0] == id })
        masks[b] = mask(choices[b].filter { room[$0] == id })
        return supportedLines(masks, size: size) != nil
      }
    }
    guard !candidates.isEmpty else { return false }
    for k in [a, b] { choices[k].removeAll { !candidates.contains(room[$0]) } }
    return true
  }

  // On a full axis a single usable square reserves its perpendicular
  // line, even if several people can still be the occupant.
  static func requiredSquares(_ choices: [[Int]], rows: Int, columns: Int) -> Set<Int> {
    var required = Set<Int>()
    for vertical in [true, false] where choices.count == (vertical ? columns : rows) {
      var only = Array(repeating: -1, count: choices.count)
      for cells in choices {
        for i in cells {
          let line = vertical ? i % columns : i / columns
          if only[line] == -1 { only[line] = i }
          else if only[line] != i { only[line] = -2 }
        }
      }
      required.formUnion(only.filter { $0 >= 0 })
    }
    return required
  }

  // An occupied square must leave every other person at least one
  // choice off both its row and its column. A blocking cross has to
  // pass through the first candidate, so only two axes need checking.
  static func blockingCrosses(_ cells: [Int], columns: Int) -> Set<Int> {
    guard cells.count > 1, let first = cells.first else { return [] }
    var result = Set<Int>()
    let r = first / columns, c = first % columns
    if let other = cells.first(where: { $0 / columns != r }) {
      let col = other % columns
      if cells.allSatisfy({ $0 / columns == r || $0 % columns == col }) { result.insert(r * columns + col) }
    }
    if let other = cells.first(where: { $0 % columns != c }) {
      let row = other / columns
      if cells.allSatisfy({ $0 / columns == row || $0 % columns == c }) { result.insert(row * columns + c) }
    }
    return result
  }

  private func propagate(_ choices: inout [[Int]]) -> Bool {
    for k in choices.indices where choices[k].count > 1 {
      let blocked = Self.blockingCrosses(choices[k], columns: map.cols)
      if !blocked.isEmpty {
        for j in choices.indices where j != k { choices[j].removeAll(where: blocked.contains) }
      }
    }
    guard !choices.contains(where: \.isEmpty) else { return false }
    for width in [true, false] {
      let size = width ? map.cols : map.rows
      guard size <= 32 else { continue }
      func bit(_ i: Int) -> UInt32 { 1 << (width ? i % map.cols : i / map.cols) }
      let masks = choices.map { cells in cells.reduce(UInt32(0)) { $0 | bit($1) } }
      guard let support = Self.supportedLines(masks, size: size) else { return false }
      for k in choices.indices where support[k] != masks[k] {
        choices[k].removeAll { support[k] & bit($0) == 0 }
      }
    }
    return true
  }

  private struct CompanyRule {
    let owner: Int
    let count: Int?
    let eligible: Set<Int>
    let squares: Set<Int>?
    var minimum = 1
    var direction: String? = nil
  }

  private static func company(_ game: Puzzle, rules: CaseRules) -> [CompanyRule] {
    let people = game.people, board = game.boards[0]
    let spans = board.objectSpans(parade: game.paradeFloats)
    var constraints = [CompanyRule]()
    for (k,p) in people.enumerated() {
      let clue = ClueHint.Company(p, people: people)
      for sentence in CaseRules.expanded(p.clue).split(separator: ".") {
        let line = CaseRules.normalized(String(sentence))
        if line.wholeMatch(of: #/(?:he|she) was in a (?:room|area) with a (?:man and a woman|woman and a man)/#) != nil {
          for gender in ["he", "she"] {
            let eligible = Set(people.indices.filter { $0 != k && (people[$0].cluePronoun ?? gender) == gender })
            constraints.append(CompanyRule(owner: k, count: nil, eligible: eligible, squares: nil))
          }
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was alone with a (man|woman) and the only (woman|man) sitting in a chair/#),
          m.1 != m.2 {
          let gender = m.2 == "woman" ? "she" : "he"
          let other = Set(people.indices).subtracting([k])
          let seated = other.filter { (people[$0].cluePronoun ?? gender) == gender }
          constraints.append(CompanyRule(owner: k, count: 2, eligible: other, squares: nil))
          constraints.append(CompanyRule(owner: k, count: nil, eligible: seated,
            squares: Set(board.cells.indices.filter { board.cells[$0].feature == .chair })))
        }
        if let group = line.wholeMatch(of: #/(?:he|she) was alone with (?:exactly )?(\w+) (men|women|people)/#),
          let n = CaseRules.number(String(group.1)), n > 0 {
          let gender = group.2 == "people" ? nil : (group.2 == "men" ? "he" : "she")
          let eligible = Set(people.indices.filter { j in
            j != k && (gender == nil || people[j].cluePronoun == nil || people[j].cluePronoun == gender)
          })
          constraints.append(CompanyRule(owner: k, count: n, eligible: eligible, squares: nil))
        }
        if let m = line.wholeMatch(of: CaseRules.taskPartner), let task = CaseRules.object(String(m.2)),
          Feature.tasks.contains(task), rules.tasks.contains(task) {
          let pronoun = m.1 == "woman" ? "she" : "he"
          let eligible = Set(people.indices.filter { j in j != k && (people[j].cluePronoun ?? pronoun) == pronoun })
          let cells = Set(board.cells.indices.filter { board.cells[$0].corner == task })
          constraints.append(CompanyRule(owner: k, count: 1, eligible: eligible, squares: cells))
        }
        if let pair = line.wholeMatch(of: #/(?:he|she) was (alone )?(?:(?:in|on) (?:the|a|an) [a-z0-9 ]+ )?with a (man|woman)(?: who was (north|south|east|west) of (?:him|her))?/#) {
          let pronoun = pair.2 == "woman" ? "she" : "he"
          let partners = Set(people.indices.filter { j in j != k && (people[j].cluePronoun ?? pronoun) == pronoun })
          constraints.append(CompanyRule(owner: k, count: pair.1 == nil ? nil : 1, eligible: partners,
            squares: nil, direction: pair.3.map(String.init)))
        } else if let pair = line.wholeMatch(of: #/(?:he|she) was alone with a (man|woman)(?: (?:in|on) the [a-z0-9 ]+)?/#) {
          let pronoun = pair.1 == "woman" ? "she" : "he"
          let partners = Set(people.indices.filter { j in j != k && (people[j].cluePronoun ?? pronoun) == pronoun })
          constraints.append(CompanyRule(owner: k, count: 1, eligible: partners, squares: nil))
        }
        if line == "he was alone with someone" || line == "she was alone with someone" ||
          line.wholeMatch(of: CaseRules.onlyCompanion) != nil ||
          line.wholeMatch(of: #/(?:he|she) was in .+ alone with someone/#) != nil {
          constraints.append(CompanyRule(owner: k, count: 1, eligible: Set(people.indices).subtracting([k]), squares: nil))
        }
        if line.wholeMatch(of: CaseRules.namedPair) != nil {
          constraints.append(CompanyRule(owner: k, count: 2, eligible: Set(people.indices).subtracting([k]), squares: nil))
        }
        if let m = line.wholeMatch(of: #/a (man|woman) was beside (.+) in (?:his|her) (?:room|area)/#),
          let item = CaseRules.object(String(m.2)), !item.edge, item != .cat {
          let gender = m.1 == "woman" ? "she" : "he"
          if let ownerGender = p.cluePronoun, ownerGender != gender {
            let eligible = Set(people.indices.filter { $0 != k && (people[$0].cluePronoun ?? gender) == gender })
            let cells = Set(board.cells.indices.filter { board.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) })
            if !cells.isEmpty { constraints.append(CompanyRule(owner: k, count: nil, eligible: eligible, squares: cells)) }
          }
        }
        if line == "he was not alone" || line == "she was not alone" {
          constraints.append(CompanyRule(owner: k, count: nil, eligible: Set(people.indices).subtracting([k]), squares: nil))
        }
        if let m = line.wholeMatch(of: #/(?:he|she) was alone with (?:a|another) (woman|man)(?: in .+)?/#) {
          let gender = m.1 == "woman" ? "she" : "he"
          let eligible = Set(people.indices.filter { $0 != k && (people[$0].cluePronoun ?? gender) == gender })
          let car = CaseRules.normalized(p.clue).hasSuffix(" both were in a car")
          let cells = car ? Set(board.cells.indices.filter { board.cells[$0].feature == .car }) : nil
          constraints.append(CompanyRule(owner: k, count: 1, eligible: eligible, squares: cells))
        }
        if let m = line.wholeMatch(of: CaseRules.roomLineCompanion), let item = ClueObjects(game).resolve(String(m.4)), !item.edge {
          let targets = board.cells.indices.filter { board.cells[$0].matchesObject(item) }
          let gender = m.2 == "woman" ? "she" : "he"
          let eligible = Set(people.indices.filter { $0 != k && (people[$0].cluePronoun ?? gender) == gender })
          if !targets.isEmpty {
            let squares = Set(board.cells.indices.filter { i in
              targets.contains { m.3 == "row" ? $0 / board.cols == i / board.cols : $0 % board.cols == i % board.cols }
            })
            constraints.append(CompanyRule(owner: k, count: nil, eligible: eligible, squares: squares))
          }
        }
        if let clue = CaseRules.OpeningCompanion(line) {
          let squares = Set(board.cells.indices.filter { board.cells[$0].edges.values.contains(clue.opening) })
          let eligible = Set(people.indices.filter { j in
            j != k && people[j].victim != true && (people[j].cluePronoun ?? clue.gender) == clue.gender
          })
          if !squares.isEmpty {
            constraints.append(CompanyRule(owner: k, count: nil, eligible: eligible, squares: squares))
          }
        }
        if line.wholeMatch(of: #/(?:he|she) was alone with (?:a|another) suspect/#) != nil {
          let eligible = Set(people.indices.filter { $0 != k && people[$0].victim != true })
          constraints.append(CompanyRule(owner: k, count: 1, eligible: eligible, squares: nil))
        }
        if let group = line.wholeMatch(of: #/(?:he|she) was (?:in a (?:room|area) )?with (?:exactly )?(\w+) other suspects/#),
          let n = CaseRules.number(String(group.1)), n > 0, p.victim != true,
          rules.culpritClues.isEmpty, people.filter({ $0.victim == true }).count == 1 {
          // The victim must be alone with the murderer, so cannot join this group.
          let eligible = Set(people.indices.filter { $0 != k && people[$0].victim != true })
          constraints.append(CompanyRule(owner: k, count: n, eligible: eligible, squares: nil))
        }
        if let other = line.wholeMatch(of: #/there was another (woman|man|person) in (?:his|her) (?:room|area)/#) {
          let gender = other.1 == "woman" ? "she" : other.1 == "man" ? "he" : nil
          let eligible = Set(people.indices.filter { j in
            j != k && (gender == nil || people[j].cluePronoun == nil || people[j].cluePronoun == gender)
          })
          constraints.append(CompanyRule(owner: k, count: nil, eligible: eligible, squares: nil))
        }
        if let role = line.wholeMatch(of: #/(?:he|she) was (alone )?with (?:a|another) (knight|noble|villager)/#) {
          let eligible = Set(people.indices.filter { j in
            j != k && (people[j].role.isEmpty || people[j].role.lowercased() == role.2)
          })
          constraints.append(CompanyRule(owner: k, count: role.1 == nil ? nil : 1, eligible: eligible, squares: nil))
        }
        let accompanied = line.wholeMatch(of: #/(?:he|she) was (?:alone )?with (?:a )?(man|woman|someone) who was (.+)/#)
        let companion = line.wholeMatch(of: #/there was (?:another )?(man|woman|person|someone else) in (?:his|her) (?:room|area) (?:who was )?(.+)/#)
        let other = line.wholeMatch(of: #/there was another (man|woman|person) (beside .+) in (?:his|her) (?:room|area)/#)
        let sole = line.wholeMatch(of: #/(?:he|she) was alone with someone (?:who was )?(.+)/#)
        let condition = accompanied?.2 ?? companion?.2 ?? other?.2 ?? sole?.1
          ?? line.wholeMatch(of: #/(?:he|she) was in (?:a|an) (?:room|area) with someone (?:who was )?(.+)/#)?.1
          ?? line.wholeMatch(of: #/someone else in (?:his|her) (?:room|area) was (.+)/#)?.1
          ?? line.wholeMatch(of: #/someone else was (.+) in (?:his|her) (?:room|area)/#)?.1
        if let condition {
          let noun = accompanied?.1 ?? companion?.1 ?? other?.1
          let gender = noun == "man" ? "he" : noun == "woman" ? "she" : nil
          let eligible = Set(people.indices.filter { j in
            j != k && (gender == nil || people[j].cluePronoun == nil || people[j].cluePronoun == gender)
          })
          let squares: Set<Int>?
          switch condition {
          case "on a bed", "on the bed": squares = Set(board.cells.indices.filter { board.cells[$0].feature == .bed })
          case "on a carpet", "on the carpet": squares = Set(board.cells.indices.filter { board.cells[$0].hasCarpet })
          case "sitting in a chair": squares = Set(board.cells.indices.filter { board.cells[$0].feature == .chair })
          case "in a corner":
            squares = Set(board.cells.indices.filter { PortraitReview.corner(board, $0, board.room(containing: $0)) })
          case "in front of a window": squares = Set(board.cells.indices.filter { board.cells[$0].edges.values.contains(.window) })
          default:
            if let m = condition.wholeMatch(of: #/beside (.+)/#), let item = CaseRules.object(String(m.1)),
              item != .cat, !item.edge {
              squares = Set(board.cells.indices.filter { board.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) })
            } else { squares = nil }
          }
          if let squares, !squares.isEmpty {
            constraints.append(CompanyRule(owner: k, count: sole != nil || line.contains(" was alone with ") ? 1 : nil, eligible: eligible, squares: squares))
          }
        }
        if let pair = line.wholeMatch(of: #/(?:he|she) was (?:alone )?with a (man|woman) and a (man|woman) who was (.+)/#),
          pair.1 != pair.2, let task = CaseRules.object(String(pair.3)), Feature.tasks.contains(task) {
          let roleCells = Set(board.cells.indices.filter { board.cells[$0].corner == task })
          for gender in [pair.1, pair.2] {
            let pronoun = gender == "woman" ? "she" : "he"
            let eligible = Set(people.indices.filter { $0 != k && (people[$0].cluePronoun ?? pronoun) == pronoun })
            constraints.append(CompanyRule(owner: k, count: nil, eligible: eligible,
              squares: gender == pair.2 ? roleCells : nil))
          }
        }
        if let m = line.wholeMatch(of: #/there was an outlaw beside (.+) in (?:his|her) area/#),
          let item = CaseRules.object(String(m.1)), !item.edge, board.cells.contains(where: { $0.matchesObject(item) }) {
          let eligible = Set(people.indices.filter { j in
            j != k && people[j].victim != true && !people[j].clue.split(separator: ".").contains {
              ["not an outlaw", "not the outlaw"].contains(CaseRules.personalSentence($0))
            }
          })
          let squares = Set(board.cells.indices.filter { board.besideObject(item, at: $0, spans: spans, rules: rules, placed: []) })
          constraints.append(CompanyRule(owner: k, count: nil, eligible: eligible, squares: squares))
        }
        guard let m = line.wholeMatch(of: #/there were (?:exactly )?(\w+) (men|women) in (his|her) (?:room|area) (?:who were )?(?:beside|next to) (.+)/#),
          let n = CaseRules.number(String(m.1)), n > 0,
          (m.2 == "men") == (m.3 == "her"),
          let item = CaseRules.object(String(m.4)), !item.edge, item != .cat,
          board.cells.contains(where: { $0.matchesObject(item) }) else { continue }
        let pronoun = m.2 == "men" ? "he" : "she"
        let eligible = Set(people.indices.filter { $0 != k && (people[$0].cluePronoun ?? pronoun) == pronoun })
        let spots = Set(board.cells.indices.filter {
          board.besideObject(item, at: $0, spans: spans, rules: rules, placed: [])
        })
        constraints.append(CompanyRule(owner: k, count: nil, eligible: eligible, squares: spots, minimum: n))
      }
      var count: Int? = clue?.alone == true ? 1 : nil
      var gender = clue?.pronoun
      let text = CaseRules.normalized(p.clue)
      if text.hasSuffix(" alone with two women those women were on opposing teams"),
        let teams = SolutionReport.columnTeams(game) {
        let women = Set(people.indices.filter { $0 != k && (people[$0].cluePronoun ?? "she") == "she" })
        for team in Set(teams) {
          let cells = Set(board.cells.indices.filter { teams[$0 % board.cols] == team })
          constraints.append(CompanyRule(owner: k, count: nil, eligible: women, squares: cells))
        }
        count = 2
        gender = "she"
      } else if let group = text.wholeMatch(of: #/(?:he|she) was alone in the .+ with (?:exactly )?(\w+) (men|women|people)/#),
        let n = CaseRules.number(String(group.1)) {
        count = n
        gender = group.2 == "people" ? nil : (group.2 == "men" ? "he" : "she")
      } else if let pair = text.wholeMatch(of: #/(?:he|she) was alone in the .+ with (?:another |a )?(man|woman)/#) {
        count = 1
        gender = pair.1 == "woman" ? "she" : "he"
      } else if clue == nil { continue }
      let eligible = Set(people.indices.filter { j in
        guard k != j else { return false }
        if clue?.suspectOnly == true && people[j].victim == true { return false }
        if let gender, let known = people[j].cluePronoun, gender != known { return false }
        return clue?.named == nil || clue?.named == people[j].key
      })
      var squares: Set<Int>?
      if let item = clue?.object, board.cells.contains(where: { $0.matchesObject(item) }) {
        squares = Set(board.cells.indices.filter {
          board.besideObject(item, at: $0, spans: spans, rules: rules, placed: [])
        })
      } else if let item = clue?.standingOn, board.cells.contains(where: { $0.matchesObject(item) }) {
        squares = Set(board.cells.indices.filter { board.cells[$0].matchesObject(item) })
      } else if clue?.seated == true && board.cells.contains(where: { $0.feature == .chair }) {
        squares = Set(board.cells.indices.filter { board.cells[$0].feature == .chair })
      }
      constraints.append(CompanyRule(owner: k, count: count, eligible: eligible, squares: squares))
    }
    return constraints
  }

  // Each bit is a possible headcount, including zero. Match rooms to
  // different totals, then force or exclude people at the remaining bounds.
  static func restrictRoomCounts(_ group: [Int], areas: [Set<Int>], room: [Int], choices: inout [[Int]]) -> Bool {
    let possible = group.map { id in areas.indices.filter { areas[$0].contains(id) } }
    let forced = possible.map { people in people.filter { areas[$0].count == 1 }.count }
    let masks = group.indices.map { i in
      (forced[i]...possible[i].count).reduce(UInt32(0)) { $0 | (1 << $1) }
    }
    guard let supported = supportedLines(masks, size: choices.count + 1) else { return false }
    for i in group.indices {
      let full = supported[i].leadingZeroBitCount == 31 - forced[i]
      let needed = supported[i].trailingZeroBitCount == possible[i].count
      if full || needed {
        for k in possible[i] where areas[k].count > 1 {
          choices[k].removeAll { (room[$0] == group[i]) == full }
          if choices[k].isEmpty { return false }
        }
      }
    }
    return true
  }

  private func checkRooms(_ choices: inout [[Int]], required: Set<Int>) -> Bool {
    guard occupiedRoomCount != nil || !distinctRooms.isEmpty || !company.isEmpty || !requiredRooms.isEmpty || !solo.isEmpty || victim != nil ||
      !anubis.isEmpty || !ra.isEmpty else { return true }
    let areas = choices.map { cells in Set(cells.map { room[$0] }) }
    if let count = occupiedRoomCount {
      let fixed = Set(areas.compactMap { $0.count == 1 ? $0.first : nil })
      let possible = Set(areas.joined())
      guard fixed.count <= count, possible.count >= count,
        fixed.count + areas.filter({ $0.count > 1 }).count >= count else { return false }
      if fixed.count == count {
        for k in choices.indices { choices[k].removeAll { !fixed.contains(room[$0]) } }
      } else if possible.count == count {
        for id in possible.subtracting(fixed) {
          let owners = areas.indices.filter { areas[$0].contains(id) }
          if owners.count == 1 { choices[owners[0]].removeAll { room[$0] != id } }
        }
      }
    }
    for group in distinctRooms {
      guard Self.restrictRoomCounts(group, areas: areas, room: room, choices: &choices) else { return false }
    }
    // A solo occupant must have a compatible square outside each other
    // person's room, even before either person has a fixed room.
    for k in solo where areas[k].count > 1 {
      let options = choices[k]
      for j in choices.indices where j != k && !areas[k].isDisjoint(with: areas[j]) {
        choices[j].removeAll { i in
          !options.contains { s in room[i] != room[s] && i / map.cols != s / map.cols && i % map.cols != s % map.cols }
        }
        let others = choices[j]
        choices[k].removeAll { s in
          !others.contains { i in room[i] != room[s] && i / map.cols != s / map.cols && i % map.cols != s % map.cols }
        }
      }
    }
    // Knowing a room can be enough even when the exact square is unknown.
    for k in choices.indices {
      let committed = areas[k].count == 1
      if committed, let id = areas[k].first {
        let alone = solo.contains(k) || anubis.isSuperset(of: choices[k])
        for j in choices.indices where j != k && areas[j].contains(id) {
          if alone || solo.contains(j) {
            choices[j].removeAll { room[$0] == id }
          } else if !anubis.isEmpty {
            choices[j].removeAll { room[$0] == id && anubis.contains($0) }
          }
        }
      }
      if k == victim || !ra.isEmpty {
        let others = choices.indices.filter { $0 != k && !solo.contains($0) }
        let snapshot = choices
        let viable = choices[k].filter { i in
          if k != victim && !ra.contains(i) { return true }
          if solo.contains(k) || anubis.contains(i) { return false }
          return others.contains { j in
            snapshot[j].contains { b in
              room[i] == room[b] && b / map.cols != i / map.cols && b % map.cols != i % map.cols && !anubis.contains(b)
            }
          }
        }
        choices[k] = viable
      }
    }
    guard !choices.contains(where: \.isEmpty) else { return false }
    for id in requiredRooms {
      let owners = areas.indices.filter { areas[$0].contains(id) }
      guard let first = owners.first else { return false }
      if owners.count == 1 { choices[first].removeAll { room[$0] != id } }
    }
    var minimum = [Int:Int]()
    for rule in company {
      if areas[rule.owner].count == 1, let id = areas[rule.owner].first {
        minimum[id] = max(minimum[id, default: 0], 1 + (rule.count ?? rule.minimum))
      }
      let k = rule.owner
      if rule.minimum > 0 {
        let partners = rule.eligible.filter { !solo.contains($0) }
        let spots = partners.flatMap { partner in
          choices[partner].filter { rule.squares?.contains($0) != false && !anubis.contains($0) }.map { (partner, $0) }
        }
        // Count the unnamed companion too. If everyone else restricted to
        // these lines is outside the possible rooms, only a companion fits.
        if areas[k].count > 1 {
          let cells = Set(spots.compactMap { areas[k].contains(room[$0.1]) ? $0.1 : nil })
          for vertical in [false, true] {
            func axis(_ i: Int) -> Int { vertical ? i % map.cols : i / map.cols }
            let lines = Set(choices[k].map(axis)).union(cells.map(axis))
            let outsiders = choices.indices.filter { j in
              j != k && (!partners.contains(j) || cells.isDisjoint(with: choices[j])) &&
                choices[j].allSatisfy { lines.contains(axis($0)) }
            }
            guard outsiders.count + 2 <= lines.count else { return false }
            if outsiders.count + 2 == lines.count {
              for j in choices.indices where j != k && !outsiders.contains(j) {
                choices[j].removeAll { lines.contains(axis($0)) && (!partners.contains(j) || !cells.contains($0)) }
              }
            }
          }
        }
        // Two occupants cannot take both remaining lines of a third person.
        let narrow = choices.indices.filter { $0 != k && choices[$0].count <= 4 }.map { ($0, choices[$0]) }
        let cols = map.cols
        choices[k].removeAll { i in
          anubis.contains(i) || !spots.contains { partner,j in
            guard room[i] == room[j], i / cols != j / cols, i % cols != j % cols else { return false }
            for (other, cells) in narrow where other != partner {
              if !cells.contains(where: { $0 / cols != i / cols && $0 / cols != j / cols &&
                $0 % cols != i % cols && $0 % cols != j % cols }) { return false }
            }
            return rule.direction.map { ClueOffset.compass($0, rows: j / cols - i / cols, columns: j % cols - i % cols) } ?? true
          }
        }
      }
      for id in areas[k] {
        let forced = areas.indices.filter { $0 != k && areas[$0].count == 1 && areas[$0].contains(id) }
        let candidates = rule.eligible.filter { j in
          !solo.contains(j) && areas[j].contains(id) && choices[j].contains { room[$0] == id && rule.squares?.contains($0) != false }
        }
        let needed = rule.count ?? rule.minimum
        if candidates.count < needed || (rule.count != nil && (forced.count > needed || !candidates.isSuperset(of: forced))) {
          choices[k].removeAll { room[$0] == id }
          continue
        }
        if areas[k].count == 1 {
          for j in areas.indices where j != k {
            // Exact company also restricts each companion's square, even
            // when several different people could fill the last place.
            if rule.count != nil, let cells = rule.squares {
              choices[j].removeAll { room[$0] == id && !cells.contains($0) }
            }
            if let count = rule.count, !candidates.contains(j) || (forced.count == count && !forced.contains(j)) {
              choices[j].removeAll { room[$0] == id }
            } else if candidates.count == needed && candidates.contains(j) {
              choices[j].removeAll { room[$0] != id || rule.squares?.contains($0) == false }
            }
          }
        }
      }
    }
    for i in required where ra.contains(i) { minimum[room[i]] = max(2, minimum[room[i], default: 0]) }
    for id in requiredRooms { minimum[id] = max(1, minimum[id, default: 0]) }
    // All options can require company even before a specific glyph is chosen.
    for k in areas.indices where areas[k].count == 1 && (k == victim || ra.isSuperset(of: choices[k])) {
      if let id = areas[k].first { minimum[id] = max(2, minimum[id, default: 0]) }
    }
    if !minimum.isEmpty {
      let fixed = areas.compactMap { $0.count == 1 ? $0.first : nil }
      for (id, group) in Dictionary(grouping: fixed, by: { $0 }) {
        minimum[id] = max(group.count, minimum[id, default: 0])
      }
      if !Self.reserveAreaOccupants(minimum, room: room, choices: &choices) { return false }
      if !Self.reserveRoomLines(minimum, room: room, rows: map.rows, columns: map.cols, choices: &choices) { return false }
    }
    return !choices.contains(where: \.isEmpty)
  }

  private enum Result { case possible([Int]), impossible, unknown }

  private mutating func find(_ domains: [[Int]]) -> Result {
    budget -= 1
    guard budget >= 0, !Task.isCancelled, ContinuousClock.now < deadline else { return .unknown }
    var next = domains
    var rows = Set<Int>(), cols = Set<Int>(), alone = Set<Int>()
    var counts = [Int: Int]()
    for k in domains.indices where domains[k].count == 1 {
      let i = domains[k][0]
      guard rows.insert(i / map.cols).inserted, cols.insert(i % map.cols).inserted else { return .impossible }
      counts[room[i], default: 0] += 1
      if solo.contains(k) { alone.insert(room[i]) }
    }
    if alone.contains(where: { counts[$0, default: 0] > 1 }) { return .impossible }
    let pairRoom = victim.flatMap { domains[$0].count == 1 ? room[domains[$0][0]] : nil }
    if let pairRoom, counts[pairRoom, default: 0] > 2 { return .impossible }
    for k in domains.indices where domains[k].count > 1 {
      next[k].removeAll { i in
        let area = room[i]
        return rows.contains(i / map.cols) || cols.contains(i % map.cols) || alone.contains(area)
          || (solo.contains(k) && counts[area] != nil)
          || (area == pairRoom && counts[area] == 2) || (victim == k && counts[area, default: 0] >= 2)
      }
    }
    for link in links {
      let a = link.a, b = link.b
      let right = next[b]
      next[a].removeAll { i in !right.contains { j in link.accepts(i,j) } }
      let left = next[a]
      next[b].removeAll { j in !left.contains { i in link.accepts(i,j) } }
    }
    for witness in witnesses {
      let cols = map.cols
      func fits(_ i: Int, _ j: Int) -> Bool {
        (grids == nil || grids?.spots[i]?.board == grids?.spots[j]?.board) &&
          i / cols != j / cols && i % cols != j % cols
          && (!witness.alone || room[i] != room[j])
          && witness.offset.matches(j / cols - i / cols, j % cols - i % cols)
      }
      let owner = next[witness.owner]
      var candidates = [Int: [Int]]()
      for k in witness.eligible where k != witness.owner {
        let cells = next[k].filter { j in witness.cells.contains(j) && owner.contains { fits($0, j) } }
        if !cells.isEmpty { candidates[k] = cells }
      }
      guard let first = candidates.first else { return .impossible }
      if candidates.count == 1 { next[first.key] = first.value }
      let possible = candidates.values.flatMap { $0 }
      next[witness.owner].removeAll { i in !possible.contains { fits(i, $0) } }
    }
    guard !next.contains(where: \.isEmpty) else { return .impossible }
    if let pairRoom, !next.indices.contains(where: { k in
      k != victim && next[k].contains { room[$0] == pairRoom }
    }) { return .impossible }
    for group in coverage {
      if group.count <= 16 && !Self.preserveRequiredSquare(group, in: &next, columns: map.cols) { return .impossible }
      let possible = next.indices.filter { !group.isDisjoint(with: next[$0]) }
      guard let owner = possible.first else { return .impossible }
      if possible.count == 1 { next[owner].removeAll { !group.contains($0) } }
    }
    if typeCoverage?.feasible(next) == false { return .impossible }
    // Exact totals cut both ways. If every possible occupant is needed,
    // those people must be on the feature. Once the quota is guaranteed,
    // everyone else must be off it.
    for (cells, count) in totals {
      if count > 0 && cells.count <= 16 && !Self.preserveRequiredSquare(cells, in: &next, columns: map.cols) { return .impossible }
      let possible = next.indices.filter { !cells.isDisjoint(with: next[$0]) }
      guard possible.count >= count else { return .impossible }
      let forced = possible.filter { cells.isSuperset(of: next[$0]) }
      guard forced.count <= count else { return .impossible }
      if possible.count == count {
        for k in possible { next[k].removeAll { !cells.contains($0) } }
      } else if forced.count == count {
        for k in possible where !forced.contains(k) { next[k].removeAll { cells.contains($0) } }
      }
    }
    for minimum in minimums where !minimum.restrict(&next, columns: map.cols) { return .impossible }
    if caves?.restrict(&next, solo: solo) == false { return .impossible }
    if outlaws?.restrict(&next, room: room, cols: map.cols, solo: solo) == false { return .impossible }
    let required = Self.requiredSquares(next, rows: map.rows, columns: map.cols)
    if !required.isEmpty {
      let usedRows = Set(required.map { $0 / map.cols }), usedCols = Set(required.map { $0 % map.cols })
      guard usedRows.count == required.count, usedCols.count == required.count else { return .impossible }
      for k in next.indices {
        next[k].removeAll { !required.contains($0) && (usedRows.contains($0 / map.cols) || usedCols.contains($0 % map.cols)) }
      }
    }
    if grammar.ranks?.restrict(&next) == false { return .impossible }
    guard propagate(&next), checkRooms(&next, required: required) else { return .impossible }
    if next == domains {
      for link in links where link.sharedRoom {
        if !Self.restrictSharedRoom(link.a, link.b, room: room, rows: map.rows, columns: map.cols, choices: &next) {
          return .impossible
        }
      }
    }
    if next != domains { return find(next) }
    let matches = portraitSearch?.viable(next)
    if matches?.isEmpty == true { return .impossible }
    if let k = pending.filter({ domains[$0].count > 1 }).min(by: { next[$0].count < next[$1].count }) {
      for i in next[k] {
        next[k] = [i]
        switch find(next) {
        case .impossible: continue
        case let result: return result
        }
      }
      return .impossible
    }
    let positions = next.map { $0[0] }
    if full && !checked.contains(positions) {
      if rejected.contains(positions) { return .impossible }
      var trial = game
      for k in pending {
        let spot = grids?.spots[positions[k]] ?? ClueHint.Spot(board: 0, cell: positions[k])
        trial.boards[spot.board].cells[spot.cell].placed = game.people[k].key
      }
      if let matches, let search = portraitSearch {
        trial = search.original
        for k in pending { trial.boards[0].cells[positions[k]].placed = game.people[k].key }
        for letters in matches {
          guard !Task.isCancelled, ContinuousClock.now < deadline else { return .unknown }
          trial.portraitLetters = letters
          let report = SolutionReport(trial, stopOnConflict: true, grammar: grammar)
          if !report.conflicts.isEmpty { continue }
          guard report.passes, layouts.isEmpty else { return .unknown }
          portraitSearch?.answer = letters
          layouts.append(positions)
        }
        return .impossible
      }
      // The movable deck shares coordinates with the main board. Check each
      // legal footprint before accepting or rejecting this set of placements.
      if let frigate {
        for start in frigate.origins where game.frigateOrigin == nil || game.frigateOrigin == start {
          guard !Task.isCancelled, ContinuousClock.now < deadline else { return .unknown }
          trial.boards[0].cells[start].frigateStart = true
          let report = SolutionReport(trial, stopOnConflict: true, grammar: grammar)
          trial.boards[0].cells[start].frigateStart = false
          guard report.conflicts.isEmpty else { continue }
          if !enumerating {
            checked.insert(positions)
            return .possible(positions)
          }
          needsReview = needsReview || !report.review.isEmpty
          layouts.append(positions)
          shipOrigins.append(start)
          if layouts.count >= Self.layoutLimit { return .unknown }
        }
        if !enumerating { rejected.insert(positions) }
        return .impossible
      }
      let report = SolutionReport(trial, stopOnConflict: true, grammar: grammar)
      if !report.conflicts.isEmpty {
        if !enumerating { rejected.insert(positions) }
        return .impossible
      }
      // A review warning leaves this possibility open.
      if enumerating {
        needsReview = needsReview || !report.review.isEmpty
        layouts.append(positions)
        return layouts.count >= Self.layoutLimit ? .unknown : .impossible
      }
      checked.insert(positions)
    }
    return .possible(positions)
  }

  private func square(_ i: Int) -> String { "R\(i / map.cols + 1)C\(i % map.cols + 1)" }

  mutating func hint() -> ClueHint? {
    for check in [false, true] {
      full = check
      guard case let .possible(seed) = find(initial) else { return nil }
      var seen = Set(seed)
      for k in pending {
        var test = initial
        test[k].removeAll { $0 == seed[k] }
        switch find(test) {
        case .unknown: return nil
        case .possible(let other): seen.formUnion(other)
        case .impossible:
          let p = game.people[k], i = seed[k]
          let clear = map.cells[i].excluded ? "Clear the × at \(square(i)). " : ""
          let why = explanation(test[k], person: p)
          return ClueHint(action: .place(p.key, i), title: "What happens if you try \(p.name)’s other options?",
            focus: why, explanation: "\(clear)Select \(p.name) and hold \(square(i)) to place \(game.playKey(p.key)).", isReveal: true)
        }
      }
      // Try marked squares and squares with few possible occupants first.
      let owners = Dictionary(grouping: pending.flatMap { k in initial[k].map { ($0,k) } }, by: { $0.0 })
      let targets = owners.keys.filter { !map.cells[$0].excluded && map.cells[$0].placed == nil }.sorted {
        let a = map.cells[$0], b = map.cells[$1]
        if a.notes.isEmpty != b.notes.isEmpty { return !a.notes.isEmpty }
        let x = owners[$0]!.count, y = owners[$1]!.count
        return x != y ? x < y : $0 < $1
      }
      for i in targets where !seen.contains(i) {
        var names = [String]()
        for (_,k) in owners[i]! {
          var test = initial
          test[k] = [i]
          switch find(test) {
          case .unknown: return nil
          case .possible(let other): seen.formUnion(other)
          case .impossible: names.append(game.people[k].name)
          }
          if seen.contains(i) { break }
        }
        if !seen.contains(i) {
          let who = names.count <= 3 ? names.formatted(.list(type: .or)) : "any remaining person"
          return ClueHint(action: .cross([i]), title: "Can anyone use \(square(i))?",
            focus: "Putting \(who) at \(square(i)) leaves no way to fit everyone under the known clues and row and column rules.",
            explanation: "Select × and cross off \(square(i)).", isReveal: true)
        }
      }
    }
    return nil
  }

  private func explanation(_ alternatives: [Int], person: Person) -> String {
    let whereElse = alternatives.count <= 4 ? alternatives.map(square).formatted(.list(type: .or)) : "any other square"
    return "Putting \(person.name) at \(whereElse) leaves no arrangement that fits the clues and the remaining rows and columns."
  }
}

extension PuzzleSolver.Solutions {
  // Positions follow roster order. Re-filter on every request, including
  // after undo. Ordinary pencil marks and manual crosses do not prove a move.
  func hint(_ game: Puzzle, lists: [ClueHint.Options]) -> ClueHint? {
    guard exhaustive, !layouts.isEmpty, game.boards.count == 1, let map = game.boards.first,
      layouts.allSatisfy({ $0.count == game.people.count && $0.allSatisfy(map.cells.indices.contains) })
    else { return nil }
    func label(_ i: Int) -> String { "R\(i / map.cols + 1)C\(i % map.cols + 1)" }
    var valid = layouts
    if let origin = game.frigateOrigin {
      guard let shipOrigins, shipOrigins.count == layouts.count else { return nil }
      valid = zip(layouts, shipOrigins).compactMap { $1 == origin ? $0 : nil }
      guard !valid.isEmpty else {
        return ClueHint(action: .review(origin), title: "Check the ship’s position.",
          focus: "The selected deck doesn’t fit the clues.",
          explanation: "Use the ship menu to try a different position.")
      }
    }
    for i in map.cells.indices {
      guard let key = map.cells[i].placed, let k = game.people.firstIndex(where: { $0.key == key }) else { continue }
      valid.removeAll { $0[k] != i }
      if valid.isEmpty {
        return ClueHint(action: .review(i), title: "Check your placements.",
          focus: "The placed initials can’t all fit the clues together.",
          explanation: "Undo a recent placement and check its clue against the remaining rows and columns.")
      }
    }
    valid.removeAll { layout in
      game.people.indices.contains { !map.cells[layout[$0]].allowsPerson(game.people[$0].key) }
    }
    guard let first = valid.first else {
      guard let i = map.cells.firstIndex(where: { $0.onlyPerson?.isEmpty == false }) else { return nil }
      return ClueHint(action: .review(i), title: "Check your Nobody else marks.",
        focus: "No arrangement fits all those restrictions and the current placements.",
        explanation: "Review the slashed squares. Tap a restriction with Nobody else to lift it.")
    }
    let placed = game.placed
    let unplaced = game.people.indices.filter { !placed.contains(game.people[$0].key) }
    let forced = unplaced.filter { k in valid.allSatisfy { $0[k] == first[k] } }
    // Start with a square the player marked, then prefer the shortest list.
    let sizes = Dictionary(uniqueKeysWithValues: lists.map { ($0.person.key, $0.choices.count) })
    func rank(_ k: Int) -> Int {
      let p = game.people[k], cell = map.cells[first[k]]
      return (cell.excluded ? 0 : cell.notes.contains(p.key) ? 1 : 2) * map.cells.count + (sizes[p.key] ?? 0)
    }
    if let k = forced.min(by: { rank($0) < rank($1) }) {
      let person = game.people[k], i = first[k], square = label(i)
      let clear = map.cells[i].excluded ? "Clear the × at \(square). " : ""
      return ClueHint(action: .place(person.key, i), title: "See a solver result for \(person.name)?",
        focus: "Every arrangement that fits the checked clues and your current restrictions agrees on one square. I don’t have a short deduction for it.",
        explanation: "\(clear)Only \(square) works. Select \(person.name) and hold \(square) to place \(person.key).", isReveal: true)
    }
    let possible = Set(valid.flatMap { $0 })
    let rules = game.interpretation
    let unused = map.cells.indices.filter { i in
      !possible.contains(i) && !map.cells[i].excluded && map.cells[i].placed == nil &&
        !rules.blocks(map.cells[i].feature) && !map.excludes(i)
    }
    guard let i = unused.first(where: { !map.cells[$0].notes.isEmpty }) ?? unused.first else { return nil }
    let batch = Array(unused.filter { $0 / map.cols == i / map.cols }.prefix(6))
    return ClueHint(action: .cross(batch), title: "Look at row \(i / map.cols + 1).",
      focus: "Every arrangement that fits the checked clues leaves these squares empty.",
      explanation: "Select × and cross off " + batch.map(label).joined(separator: ", ") + ".", isReveal: true)
  }
}
