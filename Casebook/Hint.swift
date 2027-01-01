// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

struct ClueHint {
  // Both people need distinct rows and columns in one room. The companion
  // can already be placed. Only an explicit "alone with" forbids a third.
  struct Company {
    var alone = false
    var seated = false
    var object: Feature?
    var standingOn: Feature?
    var companionRole: String?
    var requirement: String?
    var suspectOnly = false
    var avoid = [Feature]()
    var pronoun: String?
    var named: String?
    let description: String

    init?(_ person: Person, people: [Person]) {
      var text = CaseRules.normalized(person.clue)
      if person.victim == true && text.hasPrefix("the victim ") { text.removeFirst(11) }
      if text.hasSuffix(" both were sitting in a chair") {
        seated = true
        text.removeLast(" both were sitting in a chair".count)
      }
      if let m = text.wholeMatch(of: #/there was (?:someone else|another person) in (?:his|her|their) (?:room|area) who was not beside (.+)/#) {
        let objects = m.1.components(separatedBy: " or ")
        avoid = objects.compactMap(CaseRules.object)
        guard avoid.count == objects.count, !avoid.contains(.cat),
          Set(avoid).isDisjoint(with: Feature.tasks) else { return nil }
        description = "Someone else in \(person.name)’s room cannot be beside \(m.1). Check only shared sides within the room."
        return
      }
      if let m = text.wholeMatch(of: #/(?:there was (?:another person|someone else) in (?:his|her|their) (?:room|area)|someone else in (?:his|her|their) (?:room|area) was) beside (.+)/#),
        let item = CaseRules.object(String(m.1)), item != .cat, !Feature.tasks.contains(item) {
        object = item
        description = "A different person in the same room must be beside \(m.1)."
        return
      }
      if let m = text.wholeMatch(of: #/another (suspect|person|man|woman) was (beside|on|in|sitting in|sitting on) (.+) in (?:his|her|their) (?:room|area)/#),
        let item = CaseRules.object(String(m.3)), !item.edge, !Feature.tasks.contains(item), item != .cat {
        if m.2 == "beside" { object = item } else { standingOn = item }
        companionRole = String(m.1)
        requirement = "\(m.2) \(m.3)"
        suspectOnly = m.1 == "suspect"
        pronoun = m.1 == "man" ? "he" : m.1 == "woman" ? "she" : nil
        description = "\(person.name) needs another \(m.1) \(m.2) \(m.3) in the same room."
        return
      }
      if let m = text.wholeMatch(of: #/(?:he|she) was (alone )?in (?:a room|an area) with a (woman|man) who was (?:on|in|sitting in) (.+)/#),
        let item = CaseRules.object(String(m.3)), !item.edge, !Feature.tasks.contains(item), item != .cat {
        alone = m.1 != nil
        pronoun = m.2 == "woman" ? "she" : "he"
        standingOn = item
        companionRole = String(m.2)
        requirement = "on \(m.3)"
        description = "\(person.name) needs a \(m.2) on \(m.3) in the same room." + (alone ? " Nobody else can be there." : "")
        return
      }
      let companion: String
      if let m = text.wholeMatch(of: #/(?:he was|she was|they were) (alone )?with (.+)/#) {
        alone = m.1 != nil
        companion = String(m.2)
      } else if let m = text.wholeMatch(of: #/there was (a woman|a man|another person) in (?:his|her|their) (?:room|area)/#) {
        companion = String(m.1)
      } else { return nil }
      switch companion {
      case "a woman": pronoun = "she"
      case "a man": pronoun = "he"
      case "another person", "someone else", "someone", "the murderer": break
      default:
        let matches = people.filter { CaseRules.normalized($0.name) == companion }
        guard matches.count == 1 else { return nil }
        named = matches[0].key
      }
      description = "\(person.name) needs \(named.flatMap { key in people.first { $0.key == key }?.name } ?? companion) in the same room."
        + (alone ? " Nobody else can be there." : "")
        + (seated ? " Both need chairs." : "")
    }
  }

  private static func companyFilters(_ game: Puzzle, map: MapBoard, rules: CaseRules,
    spans: [ObjectSpan], occupied: [Int], domains: [[Int]], room: (Int) -> Set<Int>
  ) -> [String: Filter] {
    var result = [String: Filter]()
    let placed = game.placed
    let solo = Set(game.people.filter {
      CaseRules.normalized($0.clue).firstMatch(of: #/(?:^| )(?:he|she) was alone(?: in (?:the|his|her) (?:room|area))?$/#) != nil
    }.map(\.key))
    let closed = occupied.filter { map.cells[$0].placed.map(solo.contains) == true }
    for (index, owner) in game.people.enumerated() where !placed.contains(owner.key) {
      guard let clue = Company(owner, people: game.people) else { continue }
      var partners = Set<Int>(), eligible = [Int]()
      var solitary = [String]()
      for (k, other) in game.people.enumerated() where k != index {
        if clue.suspectOnly && other.victim == true { continue }
        if let required = clue.named, required != other.key { continue }
        if let required = clue.pronoun, let actual = other.cluePronoun, required != actual { continue }
        if solo.contains(other.key) { solitary.append(other.name); continue }
        partners.formUnion(domains[k])
        eligible.append(k)
      }
      if let item = clue.standingOn {
        guard map.cells.contains(where: { $0.matchesObject(item) }) else { continue }
        partners = partners.filter { map.cells[$0].matchesObject(item) }
      }
      if let object = clue.object {
        guard map.cells.contains(where: { $0.matchesObject(object) }) else { continue }
        partners = partners.filter { map.besideObject(object, at: $0, spans: spans, rules: rules, placed: placed) }
      }
      if !clue.avoid.isEmpty {
        guard clue.avoid.allSatisfy({ f in map.cells.contains { $0.matchesObject(f) } }) else { continue }
        partners = partners.filter { j in
          !clue.avoid.contains { map.besideObject($0, at: j, spans: spans, rules: rules, placed: placed) }
        }
      }
      var choices = [Int](), columns = Set<Int>(), rows = Set<Int>(), witnesses = Set<Int>()
      if clue.seated {
        guard map.cells.contains(where: { $0.matchesObject(.chair) }) else { continue }
        partners = partners.filter { map.cells[$0].matchesObject(.chair) }
      }
      for i in domains[index] {
        if clue.seated && !map.cells[i].matchesObject(.chair) { continue }
        let area = room(i)
        guard area.isDisjoint(with: closed) else { continue }
        let present = occupied.filter(area.contains)
        var supported = false
        for j in partners where area.contains(j) && i / map.cols != j / map.cols && i % map.cols != j % map.cols {
          if clue.alone && present.contains(where: { $0 != j }) { continue }
          supported = true
          witnesses.insert(j)
          columns.formUnion([i % map.cols, j % map.cols])
          rows.formUnion([i / map.cols, j / map.cols])
        }
        if supported { choices.append(i) }
      }
      var reason = clue.description + " Which rooms have space for both people in different rows and columns?"
      if columns.count == 2 {
        reason += " Together they must use columns \(columns.min()! + 1) and \(columns.max()! + 1)."
      } else if rows.count == 2 {
        reason += " Together they must use rows \(rows.min()! + 1) and \(rows.max()! + 1)."
      }
      result[owner.key] = Filter(reason: reason, cells: choices)
      // A witness has to satisfy two cards at once. Notes never decide eligibility.
      if let role = clue.companionRole, let requirement = clue.requirement {
        let possible = eligible.filter { !witnesses.isDisjoint(with: domains[$0]) }
        if possible.count == 1, let k = possible.first, !placed.contains(game.people[k].key),
          !witnesses.isEmpty, witnesses.count < domains[k].count {
          let objects = ClueObjects(game)
          func personalClue(_ person: Person) -> String? {
            let conditions = CaseRules.ownerSentences(person.clue).compactMap {
              ObjectConstraint.personal($0, objects: objects, boards: game.boards, rules: rules)
            }
            return conditions.first(where: { !$0.negative })?.phrase
              .replacingOccurrences(of: #"\btv\b"#, with: "TV", options: .regularExpression)
          }
          let comparisons = eligible.map { index in
            let person = game.people[index]
            guard let phrase = personalClue(person) else { return "Check \(person.name)’s options." }
            return "\(person.name) must be \(phrase)."
          }.joined(separator: " ")
          let alone = solitary.map { "\($0) must be alone. " }.joined()
          let focus = "\(alone)\(owner.name) needs another \(role) \(requirement). \(comparisons) Which squares satisfy both clues?"
          let partner = game.people[k]
          let cells = witnesses.sorted()
          let squares = cells.map { "R\($0 / map.cols + 1)C\($0 % map.cols + 1)" }.formatted(.list(type: .or))
          let overlap = personalClue(partner).map { "\($0) and \(requirement)" } ?? requirement
          let why = "Only \(partner.name) can be \(overlap). \(owner.name) must share that room."
          let action: Action
          let move: String
          if cells.count == 1, let i = cells.first {
            action = .place(partner.key, i)
            let clear = map.cells[i].excluded ? "Clear the × at \(squares). " : ""
            move = "\(clear)Place \(partner.key) at \(squares)."
          } else {
            let missing = cells.filter { !map.cells[$0].notes.contains(partner.key) && !map.cells[$0].excluded }
            guard !missing.isEmpty else { continue }
            action = .pencil(partner.key, missing.map { Spot(board: 0, cell: $0) }, exclusive: false)
            move = "Keep \(squares) as possibilities for \(partner.name)."
          }
          result[owner.key]?.connection = ClueHint(action: action,
            title: "Which other \(role) could share \(owner.name)’s room?",
            focus: focus, explanation: "\(why) \(move)")
        }
      }
      // An object restriction can identify the companion as well as the speaker.
      if !clue.avoid.isEmpty {
        let possible = eligible.filter { !witnesses.isDisjoint(with: domains[$0]) }
        if possible.count == 1, let k = possible.first, !placed.contains(game.people[k].key),
          Company(game.people[k], people: game.people) == nil {
          let why = "\(clue.description) Only \(game.people[k].name) can satisfy that clue."
          result[game.people[k].key] = Filter(reason: why, cells: witnesses.sorted())
        }
      }
    }
    return result
  }

  struct Options {
    let person: Person
    let choices: [Int]
    let steps: [Reduction]
    var reasons: [String] { steps.map(\.reason) }
    // A line can depend on someone else's earlier room or offset deduction.
    enum Stage: Int { case direct, roomOrOffset, line }
    let stage: Stage
    var connection: ClueHint? = nil
    var onlyObjectReason: String? = nil
    var bounds: [DirectionalBound] = []
  }
  struct Reduction {
    let reason: String
    let before, after: [Int]
    var soleLine: String? = nil
  }
  struct DirectionalBound {
    let removed: Set<Int>
    let question: String
    let reason: String
    let partner, relation: String
    let horizontal, greater: Bool
    let limit: Int
  }

  struct Spot: Hashable, Codable {
    let board: Int
    let cell: Int
  }

  enum Action: Equatable {
    case place(String, Int)
    case placeOnBoard(String, Spot)
    case cross([Int])
    case review(Int)
    case portraits(String, [String])
    case pencil(String, [Spot], exclusive: Bool)
  }
  let action: Action
  let title: String
  let focus: String
  let explanation: String
  // A completed search is not itself a human explanation. Keep its answer
  // behind a separate, explicit reveal, including when the cache is cold.
  var isReveal = false
  var followUp: String? = nil

  // Choose a trial from clue-derived alternatives only. Neither the answer
  // nor the order of solver layouts decides which branch we suggest trying.
  func trialPrompt(_ game: Puzzle) -> String {
    guard isReveal else { return "" }
    if game.trial != nil {
      return "In this trial, check whether every unplaced person still has an open square. If a clue no longer fits, roll back and try the other branch."
    }
    if game.boards.count == 1, let map = game.boards.first,
      let list = Self.options(game).filter({ (2...5).contains($0.choices.count) &&
        !$0.steps.isEmpty && $0.choices.allSatisfy { !map.cells[$0].excluded && map.cells[$0].placed == nil }
      }).min(by: { $0.choices.count < $1.choices.count }) {
      let squares = list.choices.map { "R\($0 / map.cols + 1)C\($0 % map.cols + 1)" }.formatted(.list(type: .or))
      return "\(list.person.name)’s candidates are \(squares). In Trial mode, try one and check whose options disappear when its row and column are taken. Roll back before trying another."
    }
    return "In Trial mode, try one possibility from a clue you’ve narrowed down. Check whether anyone loses their last square, then roll back to compare another option."
  }

  // Check confirmed placements only. A player's crosses, shapes and shortlists
  // are hypotheses, so they cannot make a placement fail this check.
  static func placementCheck(_ original: Puzzle) -> String {
    var game = original
    for b in game.boards.indices {
      var board = original.displayBoard(b)
      for i in board.cells.indices {
        if let key = board.cells[i].placed, symbols.contains(key) { board.cells[i].placed = nil }
        board.cells[i].onlyPerson = nil
        board.cells[i].excluded = false
        board.cells[i].notes = []
      }
      game.boards[b] = board
    }
    let rules = game.interpretation
    var keys = Set<String>()
    _ = rules.conflicts(in: game) { keys.insert($0) }
    if game.boards.count == 1, let map = game.boards.first {
      let placed = map.cells.indices.filter { map.cells[$0].placed != nil }
      for i in placed where map.excludes(i) {
        if let key = map.cells[i].placed { keys.insert(key) }
      }
      if requiresEveryRoom(game, rules: rules), map.uncertain != true, game.suspectPool == nil,
        RoomPrototypes(game) == nil {
        let playable = map.cells.indices.filter { !rules.blocks(map.cells[$0].feature) }
        for region in Region.verified(map, playable: playable, links: rules.areaLinks) where region.cells.isDisjoint(with: placed) {
          guard !playable.contains(where: { region.cells.contains($0) && !map.excludes($0) }) else { continue }
          for i in placed where region.rows.contains(i / map.cols) || region.columns.contains(i % map.cols) {
            if let key = map.cells[i].placed { keys.insert(key) }
          }
        }
      }
      // Check each placed person's own clue by lifting them on a copy.
      for i in placed {
        guard let key = map.cells[i].placed, !keys.contains(key) else { continue }
        var trial = game
        trial.boards[0].cells[i].placed = nil
        if let list = options(trial).first(where: { $0.person.key == key }), !list.choices.contains(i) {
          keys.insert(key)
        }
      }
      if keys.isEmpty {
        for list in options(game) where list.choices.isEmpty { keys.insert(list.person.key) }
      }
    }
    let names = game.people.filter { keys.contains($0.key) }.map(\.name)
    guard !names.isEmpty else { return "Not seeing an error" }
    return "I see violation of the clues for \(names.formatted(.list(type: .and)))."
  }

  // A contradiction with a printed clue is more useful than the fact that
  // no saved layout fits. Use only placed people, never marks or a solution.
  private static func mistake(_ game: Puzzle) -> ClueHint? {
    let placed = game.placed
    guard !placed.isEmpty, game.suspectPool == nil, !game.skipAutomaticSolve,
      game.boards.allSatisfy({ $0.uncertain != true && !$0.needsObjectReview }) else { return nil }
    let rules = game.interpretation
    guard rules.ambiguous.isEmpty else { return nil }
    let objects = ClueObjects(game)
    let clues = game.people.flatMap { person in
      CaseRules.ownerSentences(person.clue).compactMap { line in
        ObjectConstraint.personal(line, objects: objects,
          boards: game.boards, rules: rules).map { (person, $0) }
      }
    }
    for map in game.boards {
      let spans = map.objectSpans(parade: game.paradeFloats)
      let grid = game.boards.count == 1 ? "" : " on \(map.name)"
      var rows = [Int: Person](), columns = [Int: Person]()
      for (i, cell) in map.cells.enumerated() {
        guard let key = cell.placed, placed.contains(key), let person = game.people.first(where: { $0.key == key }) else { continue }
        let row = i / map.cols + 1, column = i % map.cols + 1
        let square = "R\(row)C\(column)\(grid)"
        func review(_ question: String, _ reason: String) -> ClueHint {
          ClueHint(action: .review(i), title: question, focus: reason,
            explanation: "Lift \(person.name) from \(square) and reconsider the open squares.")
        }
        if rules.blocks(cell.feature) {
          return review("Can someone stand on \(person.name)’s square?",
            "\(person.name) is on a blocked square (\(cell.feature.noun)).")
        }
        for (owner, rule) in clues where owner.key == key || rule.exclusive {
          let matches = rule.allows(i, on: map, spans: spans, rules: rules)
          guard matches != (owner.key == key) else { continue }
          if owner.key != key {
            return review("Who is allowed to be \(rule.phrase)?",
              "Only \(owner.name) can be \(rule.phrase). You placed \(person.name) there.")
          }
          let why = rule.negative ? "cannot" : "must"
          let side = rule.beside ? " Count shared sides only, without crossing a wall." : ""
          return review("Does \(owner.name)’s square fit the clue about \(rule.noun)?",
            "\(owner.name) \(why) be \(rule.phrase). This square conflicts with that clue.\(side)")
        }
        if let previous = rows[row] ?? columns[column] {
          let axis = rows[row] == nil ? "column \(column)" : "row \(row)"
          return ClueHint(action: .review(i), title: "How many people can share a line?",
            focus: "\(previous.name) and \(person.name) both use \(axis)\(grid). Only one can stay.",
            explanation: "Compare their clues before moving either person.")
        }
        rows[row] = person
        columns[column] = person
      }
    }
    return nil
  }

  // When the board forces a square, explain who cannot use it. The eventual
  // occupant's own filters usually explain a completely different question.
  private static func soleLineHint(_ game: Puzzle, lists: [Options], owner: Person,
    cell i: Int, line: String, move: String) -> ClueHint? {
    let map = game.boards[0], rules = game.interpretation
    let square = "R\(i / map.cols + 1)C\(i % map.cols + 1)"
    let room = rules.areaLinks.room(map, i).filter { !rules.blocks(map.cells[$0].feature) }
    let shared = room.allSatisfy { $0 % map.cols == i % map.cols } ? "column \(i % map.cols + 1)" :
      room.allSatisfy { $0 / map.cols == i / map.cols } ? "row \(i / map.cols + 1)" : nil
    let partners = room.filter { $0 / map.cols != i / map.cols && $0 % map.cols != i % map.cols }
    var simple = [String](), linked = [String]()
    var pair: (person: Person, cell: Int)?
    var repeated = Set<String>()
    var chains = [String: DirectionalBound]()
    for other in lists where other.person.key != owner.key {
      guard let step = other.steps.first(where: { $0.before.contains(i) && !$0.after.contains(i) })
      else { return nil }
      if let shared, let company = Company(other.person, people: game.people) {
        linked.append("\(company.description) All playable squares in this room share \(shared), so there’s no space for a second person.")
      } else if partners.count == 1, let j = partners.first, pair == nil,
        Company(other.person, people: game.people) != nil, game.placed.isEmpty,
        lists.allSatisfy({ $0.person.key == other.person.key || !$0.choices.contains(j) }) {
        pair = (other.person, j)
      } else if let bound = other.bounds.first(where: { $0.removed.contains(i) }),
        let partner = lists.first(where: { $0.person.key == bound.partner }),
        let previous = partner.bounds.first(where: { $0.horizontal == bound.horizontal &&
          $0.greater == bound.greater && $0.limit + (bound.greater ? 1 : -1) == bound.limit }) {
        let axis = bound.horizontal ? "column" : "row"
        let side = bound.horizontal ? (bound.greater ? "farther right" : "farther left") :
          (bound.greater ? "below" : "above")
        let limit = bound.limit + (bound.greater ? 1 : -1)
        chains[partner.person.key] = previous
        chains[other.person.key] = bound
        linked.append("\(previous.reason) \(bound.relation) Even if \(partner.person.name) takes \(axis) \(bound.limit), \(other.person.name) needs \(axis) \(limit) or \(side).")
      } else {
        if let j = partners.first, step.before.contains(j), !step.after.contains(j) {
          repeated.insert(other.person.key)
        }
        simple.append(step.reason.replacingOccurrences(of: " Which squares in that line are still possible?", with: "")
          .replacingOccurrences(of: " Count only shared sides without crossing a wall.", with: "")
          .replacingOccurrences(of: " tv.", with: " TV."))
      }
    }
    if let pair {
      let j = pair.cell
      let spot = "R\(j / map.cols + 1)C\(j % map.cols + 1)"
      let same = lists.allSatisfy { list in
        let key = list.person.key
        if key == pair.person.key || repeated.contains(key) { return true }
        guard let bound = chains[key] else { return false }
        let value = (bound.horizontal ? j % map.cols : j / map.cols) + 1
        return bound.greater ? value <= bound.limit : value >= bound.limit
      }
      let why = same ? "The same clues rule out every possible companion there, even \(owner.name)." :
        "Check each person’s clues again at \(spot). Nobody else fits."
      linked.append("\(pair.person.name) needs company. From \(square), only \(spot) in this room is in both a different row and a different column. \(why)")
    }
    guard simple.count + linked.count > 0 else { return nil }
    if linked.isEmpty { linked = simple; simple = [] }
    let subject = map.cells[i].feature == .chair ? "The chair at \(square)" : square
    let start = "\(subject) is the only playable spot left in \(line). Who can you rule out?"
    return ClueHint(action: .place(owner.key, i), title: "How many playable squares are left in \(line)?",
      focus: ([start] + simple).joined(separator: "\n"),
      explanation: "That leaves \(owner.name). \(move)", followUp: linked.joined(separator: "\n\n"))
  }

  static func suggestions(_ game: Puzzle, solutions: PuzzleSolver.Solutions? = nil, history: [Puzzle] = []) -> [ClueHint] {
    if let portraits = GamerPortraits(game), let board = game.boards.first, !board.cells.isEmpty {
      let free = game.portraitKeys.filter { !game.portraitLetters.values.contains($0) }
      var choices = [(Person, [String])]()
      for person in game.people {
        if let letter = game.portraitLetters[person.key] {
          if portraits.mismatch(person, letter: letter) {
            return [ClueHint(action: .portraits(person.key, []), title: "Check \(person.name)’s portrait.",
              focus: "Compare portrait \(letter) with the appearance clue.",
              explanation: person.clue)]
          }
        } else {
          let possible = free.filter { !portraits.mismatch(person, letter: $0) }
          if possible.count < free.count || free.count == 1 { choices.append((person, possible)) }
        }
      }
      // A group with exactly as many portraits as people reserves all of
      // them, even before anyone knows which person gets which letter.
      var forced = [ClueHint]()
      for (owner, group) in choices where group.count > 1 {
        let members = choices.filter { $0.1 == group }.map { $0.0 }
        guard members.count == group.count, members.first?.key == owner.key else { continue }
        for (other, options) in choices where options.count > 1 {
          let rest = options.filter { !group.contains($0) }
          guard rest.count == 1, let letter = rest.first else { continue }
          let names = members.map(\.name).formatted(.list(type: .and))
          let labels = group.formatted(.list(type: .and))
          forced.append(ClueHint(action: .portraits(other.key, rest),
            title: "Compare the portraits for \(names).",
            focus: "Which portraits do they need between them?",
            explanation: "\(names) need \(labels). That leaves only \(letter) for \(other.name)."))
        }
      }
      if !forced.isEmpty { return forced }
      if choices.isEmpty, let solutions, let letters = solutions.portraitLetters,
        game.portraitLetters.allSatisfy({ letters[$0.key] == $0.value }) {
        if let p = game.people.first(where: { game.portraitLetters[$0.key] == nil }), let letter = letters[p.key] {
          return [ClueHint(action: .portraits(p.key, [letter]), title: "Check the clues for \(p.name).",
            focus: "Look at the clues about other people’s clothing and accessories.",
            explanation: "Matching the portraits and positions together leaves \(letter) for \(p.name).", isReveal: true)]
        }
        if let hint = solutions.savedHint(game) { return [hint] }
      }
      return choices.sorted { $0.1.count < $1.1.count }.map { person, letters in
        ClueHint(action: .portraits(person.key, letters), title: "Look at \(person.name)’s portrait clue.",
          focus: String(person.clue.prefix { $0 != "." }) + ".",
          explanation: letters.isEmpty ? "No unassigned portrait fits. Check your earlier matches." :
            "Among the unassigned portraits, \(letters.formatted(.list(type: .or))) could fit.")
      }
    }
    if let variants = PuzzleVariants(game) {
      guard let solutions, let i = solutions.variantChoice, (0..<variants.count).contains(i) else { return [] }
      if case .room(let options) = variants, game.prototypeChoice != i {
        return [ClueHint(action: .review(options.cells[0]), title: "Compare the layouts for the \(options.name).",
          focus: "Check which layouts leave a square for each person.",
          explanation: "Only P\(i + 1) fits all the clues.", isReveal: true)]
      }
      return suggestions(variants.applying(i, to: game), solutions: solutions, history: history)
    }
    if let correction = mistake(game) { return [correction] }
    var reservations = [RoomLine]()
    let lists = options(game, reservations: &reservations)
    guard let map = game.boards.first else { return [] }
    if game.boards.count > 1 || lists.isEmpty {
      let opening = openingNotes(game)
      if opening.isEmpty, let saved = solutions?.savedHint(game) { return [saved] }
      return opening
    }
    if let i = map.cells.firstIndex(where: { $0.onlyPersonConflict }), let key = map.cells[i].onlyPerson {
      return [ClueHint(action: .review(i), title: "Check the conflicting marks at \(square(i)).",
        focus: "You marked this square for \(key) only, but another person is marked here too.",
        explanation: "Remove the other person’s mark, or select Nobody else and tap \(square(i)) to lift the restriction.")]
    }
    let cached = solutions?.hint(game, lists: lists)
    if let cached, case .review = cached.action { return [cached] }
    if let empty = lists.first(where: { $0.choices.isEmpty }) {
      var unrestricted = game
      for i in map.cells.indices { unrestricted.boards[0].cells[i].onlyPerson = nil }
      if let original = options(unrestricted).first(where: { $0.person.key == empty.person.key }),
        let i = original.choices.first(where: { !map.cells[$0].allowsPerson(empty.person.key) }) {
        return [ClueHint(action: .review(i), title: "No squares remain for \(empty.person.name).",
          focus: "Check your Nobody else marks. Without them, \(square(i)) is an option.",
          explanation: "Compare \(square(i)) with the clue. If the restriction is wrong, select Nobody else and tap that square to remove it.")]
      }
      return []
    }
    let placed = game.placed
    let occupied = map.cells.indices.filter { map.cells[$0].placed.map(placed.contains) == true }
    let rows = Set(occupied.map { $0 / map.cols }), columns = Set(occupied.map { $0 % map.cols })
    let rules = game.interpretation
    func square(_ i: Int) -> String { "R\(i / map.cols + 1)C\(i % map.cols + 1)" }
    var hints = [ClueHint]()
    let singles = lists.filter { $0.choices.count == 1 }
    // Conflicting deductions mean an earlier placement or the scan needs review.
    guard Set(singles.map { $0.choices[0] / map.cols }).count == singles.count,
      Set(singles.map { $0.choices[0] % map.cols }).count == singles.count else { return [] }
    // A final singleton may need several earlier deductions. Teach the
    // prerequisite first, then let the player follow its consequences.
    var derived = [ClueHint]()
    for list in singles.sorted(by: { ($0.stage.rawValue, $0.steps.count) < ($1.stage.rawValue, $1.steps.count) }) {
      let i = list.choices[0], p = list.person
      let clear = map.cells[i].excluded ? "Clear the × at \(square(i)). " : ""
      var reasons = list.steps.map { step in
        let lost = step.before.filter { !step.after.contains($0) }
        guard step.before.count <= 4, !lost.isEmpty else { return step.reason }
        return step.reason + " That rules out " + lost.map(square).formatted(.list(type: .and)) + "."
      }
      if reasons.isEmpty { reasons = ["Only one playable square remains outside the occupied rows and columns."] }
      let notes = game.people.filter { $0.key != p.key && map.cells[i].notes.contains($0.key) }
      let correction = notes.isEmpty ? "" : "You penciled in \(notes.map(\.name).joined(separator: ", ")) here. "
      let title = map.cells[i].excluded ? "Do the × marks leave room for \(p.name)?" :
        "Which squares still fit \(p.name)’s clue?"
      let move = "\(correction)\(clear)Select \(p.name) and hold \(square(i)) to place \(p.key)."
      let hint = list.steps.last?.soleLine.flatMap {
        soleLineHint(game, lists: lists, owner: p, cell: i, line: $0, move: move)
      } ?? ClueHint(action: .place(p.key, i), title: title,
        focus: reasons.joined(separator: "\n\n"),
        explanation: move)
      if list.stage == .direct || map.cells[i].excluded { hints.append(hint) }
      else { derived.append(hint) }
    }

    // Only offer a cross if every unplaced person has been ruled out.
    // Neither an incomplete shortlist nor a manual cross can prove this.
    let possible = Set(lists.flatMap(\.choices))
    var unused = map.cells.indices.filter { i in
      let cell = map.cells[i]
      return !possible.contains(i) && !cell.excluded && cell.placed == nil && !rules.blocks(cell.feature)
        && !rows.contains(i / map.cols) && !columns.contains(i % map.cols)
    }
    func cross(_ cells: [Int], title: String, reason: String) {
      guard !cells.isEmpty else { return }
      let batch = Array(cells.prefix(6))
      hints.append(ClueHint(action: .cross(batch), title: title, focus: reason,
        explanation: "Select × and cross off " + batch.map(square).joined(separator: ", ") + "."))
      unused.removeAll(where: batch.contains)
    }
    for rule in reservations {
      cross(unused.filter(rule.removed.contains),
        title: "Which lines are still open in the \(rule.room)?", reason: rule.reason)
    }
    hints += lists.compactMap(\.connection)
    hints += derived
    // A full line can force a square even when several people could occupy it.
    // Keep deductions that rely on manual crosses separate from proven moves.
    func forcedSquare(usingCrosses: Bool) {
      let candidates = possible.filter { !usingCrosses || !map.cells[$0].excluded }
      for row in [true, false] where game.placementTarget == (row ? map.rows : map.cols) {
        func line(_ i: Int) -> Int { row ? i / map.cols : i % map.cols }
        func across(_ i: Int) -> Int { row ? i % map.cols : i / map.cols }
        let groups = Dictionary(grouping: candidates, by: line)
        for n in groups.keys.sorted() {
          guard let cells = groups[n], cells.count == 1, let i = cells.first,
            map.cells[i].placed == nil, !map.cells[i].excluded else { continue }
          let removed = candidates.filter { $0 != i && across($0) == across(i) }.sorted()
          guard !removed.isEmpty, removed.allSatisfy({ map.cells[$0].placed == nil }),
            lists.allSatisfy({ $0.choices.contains { !removed.contains($0) && (!usingCrosses || !map.cells[$0].excluded) } })
          else { continue }
          let axis = row ? "row" : "column"
          let other = "\(row ? "column" : "row") \(across(i) + 1)"
          let premise = usingCrosses ? "If your × marks are right, " : ""
          cross(removed.filter { !map.cells[$0].excluded }, title: "Where could someone go in \(axis) \(n + 1)?",
            reason: "Every \(axis) needs someone. \(premise)\(square(i)) is the only option in \(axis) \(n + 1), so nobody else can use \(other).")
          if !hints.isEmpty { return }
          // The player may already have crossed out the perpendicular line.
          // Show what that forces for a person's remaining candidates.
          guard !usingCrosses else { continue }
          for list in lists {
            let lost = list.choices.filter(removed.contains)
            let kept = list.choices.filter { !removed.contains($0) }
            guard !lost.isEmpty, lost.count <= 3, (2...5).contains(kept.count),
              let first = kept.first, !kept.contains(i) else { continue }
            let sameRow = kept.allSatisfy { $0 / map.cols == first / map.cols }
            guard sameRow || kept.allSatisfy({ $0 % map.cols == first % map.cols }) else { continue }
            func sharesLine(_ j: Int) -> Bool {
              sameRow ? j / map.cols == first / map.cols : j % map.cols == first % map.cols
            }
            guard !sharesLine(i), lists.allSatisfy({ $0.person.key == list.person.key ||
              $0.choices.contains { !removed.contains($0) && !sharesLine($0) } }) else { continue }
            let targets = map.cells.indices.filter { j in
              sharesLine(j) && !kept.contains(j) && !removed.contains(j)
                && !rules.blocks(map.cells[j].feature) && !map.cells[j].excluded
                && map.cells[j].placed == nil && !rows.contains(j / map.cols) && !columns.contains(j % map.cols)
            }
            guard !targets.isEmpty else { continue }
            let name = list.person.name
            let reserved = sameRow ? "row \(first / map.cols + 1)" : "column \(first % map.cols + 1)"
            let why = list.reasons.first.map { $0 + " " } ?? ""
            let options = kept.map(square).formatted(.list(type: .or))
            let exclusions = lost.map(square).formatted(.list(type: .or))
            let batch = Array(targets.prefix(6))
            hints.append(ClueHint(action: .cross(batch), title: "How does \(axis) \(n + 1) limit \(name)?",
              focus: "\(why)\(axis.capitalized) \(n + 1) has only \(square(i)). That takes \(other), so \(name) can’t use \(exclusions).",
              explanation: "\(name) can only be at \(options). Cross off \(batch.map(square).formatted(.list(type: .and))) in \(reserved)."))
            return
          }
        }
      }
    }
    if hints.isEmpty { forcedSquare(usingCrosses: false) }
    for list in lists where list.choices.count > 1 {
      for row in [true, false] {
        func line(_ i: Int) -> Int { row ? i / map.cols : i % map.cols }
        let number = line(list.choices[0])
        guard list.choices.allSatisfy({ line($0) == number }) else { continue }
        let axis = row ? "row" : "column"
        let removed = unused.filter { line($0) == number }
        let marked = removed.filter { map.cells[$0].notes.contains(list.person.key) }
        let conflicts = lists.filter { other in
          guard other.person.key != list.person.key, let first = other.choices.first else { return false }
          func perpendicular(_ i: Int) -> Int { row ? i % map.cols : i / map.cols }
          return other.choices.allSatisfy { perpendicular($0) == perpendicular(first) }
            && marked.contains { perpendicular($0) == perpendicular(first) }
        }
        if let other = conflicts.first, let first = other.choices.first {
          let crossing = row ? "column \(first % map.cols + 1)" : "row \(first / map.cols + 1)"
          let i = row ? number * map.cols + first % map.cols : first / map.cols * map.cols + number
          cross([i], title: "Check \(list.person.name)’s mark at \(square(i)).",
            reason: "\(list.person.name) needs \(axis) \(number + 1), and \(other.person.name) needs \(crossing). Neither can take their intersection without blocking the other.")
        }
        cross(unused.filter { line($0) == number },
          title: "What do \(list.person.name)’s remaining squares have in common?",
          reason: "All \(list.choices.count) options for \(list.person.name) are in \(axis) \(number + 1). Nobody else can use it.")
      }
    }
    // Check this clue's own marks. Unrelated notes don't mean the player
    // has spotted an exclusive object, and crosses are never proof.
    for list in lists.sorted(by: { $0.choices.count < $1.choices.count }) {
      guard let reason = list.onlyObjectReason, list.choices.count > 1 else { continue }
      let key = list.person.key
      let missing = list.choices.filter { i in
        let cell = map.cells[i]
        return !cell.excluded && cell.placed == nil && !cell.notes.contains(key)
          && cell.onlyPerson == nil && cell.notes.allSatisfy(symbols.contains)
      }
      guard !missing.isEmpty else { continue }
      let spots = missing.map { Spot(board: 0, cell: $0) }
      hints.append(ClueHint(action: .pencil(key, spots, exclusive: true),
        title: "Look at \(list.person.name)’s clue.",
        focus: "\(reason) Which matching squares are still open? Reserve them for \(list.person.name).",
        explanation: "Pencil \(key) into \(missing.map(square).formatted(.list(type: .and))) and add Nobody else (5) to each. Leave the final placement open."))
    }
    // Show the pair before asking the player to follow any resulting chain.
    for row in [true, false] {
      func line(_ i: Int) -> Int { row ? i / map.cols : i % map.cols }
      for list in lists {
        let lines = Set(list.choices.map(line))
        guard lines.count == 2 else { continue }
        let pair = lists.filter { Set($0.choices.map(line)) == lines }
        guard pair.count == 2, pair[0].person.key == list.person.key else { continue }
        let targets = unused.filter { lines.contains(line($0)) }
        guard !targets.isEmpty else { continue }
        let names = pair.map { $0.person.name }.formatted(.list(type: .and))
        let axis = row ? "rows" : "columns"
        let numbers = lines.sorted().map { String($0 + 1) }.formatted(.list(type: .and))
        let steps = pair.map { "\($0.person.name) can only use \($0.choices.map(square).formatted(.list(type: .or)))." }
        let batch = Array(targets.prefix(6))
        hints.append(ClueHint(action: .cross(batch), title: "Compare \(names).",
          focus: steps.joined(separator: " ") + " They need \(axis) \(numbers), one each. Nobody else can use either line.",
          explanation: "Cross off \(batch.map(square).formatted(.list(type: .and)))."))
        unused.removeAll(where: batch.contains)
      }
    }
    // A row through one option and a column through the other block both.
    // Keep the two intersections together, even when they span rooms.
    for list in lists where list.choices.count == 2 {
      let a = list.choices[0], b = list.choices[1]
      guard a / map.cols != b / map.cols, a % map.cols != b % map.cols else { continue }
      let targets = unused.filter {
        ($0 / map.cols == a / map.cols && $0 % map.cols == b % map.cols) ||
        ($0 / map.cols == b / map.cols && $0 % map.cols == a % map.cols)
      }
      guard !targets.isEmpty else { continue }
      let name = list.person.name
      let chairs = [a, b].allSatisfy { map.cells[$0].feature == .chair }
      let pair = chairs ? "chairs" : "squares"
      let steps = targets.map { i in
        let r = i / map.cols == a / map.cols ? a : b
        return "Cross off \(square(i)). Its row blocks \(square(r)) and its column blocks \(square(r == a ? b : a))."
      }
      hints.append(ClueHint(action: .cross(targets), title: "Look at \(name)’s two possible \(pair).",
        focus: "Trace the row of each option across to the column of the other. Anyone at either intersection would leave \(name) nowhere to go.",
        explanation: steps.joined(separator: "\n\n")))
      unused.removeAll(where: targets.contains)
    }
    // Unlike a pair of people, a rectangle starts with two compulsory
    // lines. The occupants can still be completely unknown.
    if !map.cells.contains(where: { $0.onlyPerson != nil }) {
      hints += rectangles(map, target: game.placementTarget, lists: lists, possible: possible)
    }
    for list in lists {
      for bound in list.bounds.reversed() {
        let cells = Array(unused.filter(bound.removed.contains).prefix(6))
        guard !cells.isEmpty else { continue }
        hints.append(ClueHint(action: .cross(cells), title: "Revisit \(list.person.name)’s options.",
          focus: bound.question,
          explanation: "\(bound.reason) Nobody else fits \(cells.count == 1 ? "that square" : "those squares"). Cross off \(cells.map(square).formatted(.list(type: .and)))."))
        unused.removeAll(where: cells.contains)
      }
    }
    // Prefer squares the player is actively considering. Group only the
    // exclusions supported by the same reasoning.
    for list in lists {
      for step in list.steps {
        let marked = unused.filter {
          map.cells[$0].notes.contains(list.person.key) && step.before.contains($0) && !step.after.contains($0)
        }
        guard !marked.isEmpty else { continue }
        let spots = marked.prefix(6).map(square).formatted(.list(type: .and))
        let mark = marked.count == 1 ? "mark" : "marks"
        cross(marked, title: "Check \(list.person.name)’s \(mark) at \(spots).",
          reason: step.reason + (marked.count == 1 ? " Nobody else fits there either." : " Nobody else fits those squares either."))
      }
    }
    // Teach a room restriction even when it does not force a line or allow
    // a global cross. A pencil mark applies to this person alone.
    let playable = map.cells.indices.filter { !rules.blocks(map.cells[$0].feature) }
    let regions = Region.verified(map, playable: playable, links: rules.areaLinks)
    var reserved = [String: Set<Int>]()
    if regions.count > 1 {
      if placed.isEmpty, lists.count == game.placementTarget,
        let triple = companionLines(regions, lists: lists, map: map, reserved: &reserved) {
        hints.insert(triple, at: singles.isEmpty ? 0 : hints.count)
      }
      if requiresEveryRoom(game, rules: rules), lists.count + placed.count == game.placementTarget {
        let empty = regions.filter { $0.cells.isDisjoint(with: occupied) }
        var domains = lists.map(\.choices)
        hints += roomSplits(empty, people: game.people, lists: lists, map: map, domains: &domains)
        if hints.isEmpty {
          hints += roomQuotas(empty, lists: lists, map: map, domains: domains, rules: rules)
        }
      }
      for list in lists where (2...5).contains(list.choices.count) && !list.steps.isEmpty {
        let p = list.person
        guard !map.cells.contains(where: { $0.notes.contains(p.key) }),
          list.choices.allSatisfy({ !map.cells[$0].excluded && map.cells[$0].placed == nil }),
          let region = regions.first(where: { $0.cells.isSuperset(of: list.choices) }) else { continue }
        let spots = list.choices.map { Spot(board: 0, cell: $0) }
        let why = list.reasons.joined(separator: " ")
        hints.append(ClueHint(action: .pencil(p.key, spots, exclusive: false),
          title: "Which room can still hold \(p.name)?",
          focus: "\(why) All \(spots.count) remaining squares are in the \(region.name).",
          explanation: "Pencil \(p.key) at \(list.choices.map(square).formatted(.list(type: .and))). Leave the final square open."))
      }
    }
    if let i = unused.first {
      let region = map.room(containing: i)
      let cells = unused.filter(region.contains)
      let residents = lists.filter { !region.isDisjoint(with: $0.choices) }
      let label = map.labels?.first { !$0.unknown && region.contains(map.labelCell($0)) }
      let area = label?.text.capitalized ?? "the room containing \(square(i))"
      let names = residents.map { $0.person.name }.formatted(.list(type: .and))
      let why = residents.isEmpty ? "Nobody left to place can use this room. Cross off its open squares." :
        "Only \(names) can still use this room. Compare their clues and cross off any square that fits none of them."
      cross(cells, title: "Focus on \(area).", reason: why)
    }
    if hints.isEmpty, let hint = crossingPressure(game, map: map, lists: lists, regions: regions,
      rules: rules, occupied: occupied) { hints.append(hint) }
    let gaps = lists.compactMap { list -> ClueHint? in
      guard let gap = missingNote(list, game: game, map: map, rules: rules, history: history),
        case let .pencil(key, spots, _) = gap.action,
        !spots.contains(where: { reserved[key]?.contains($0.cell) == true }) else { return nil }
      return gap
    }
    if hints.isEmpty, gaps.isEmpty, let cached, case let .place(key, i) = cached.action,
      map.cells[i].notes.contains(key), !map.cells[i].excluded,
      let list = lists.first(where: { $0.person.key == key }),
      list.choices.filter({ !map.cells[$0].excluded }) == [i] {
      let lost = list.choices.filter { $0 != i }.map(square).formatted(.list(type: .and))
      let why = list.reasons.first ?? "Compare the remaining squares with the clue."
      return [ClueHint(action: .place(key, i), title: "What do your crosses leave for \(list.person.name)?",
        focus: "\(why) Check your × marks at \(lost). If they hold, only one candidate remains.",
        explanation: "That leaves \(square(i)). Select \(list.person.name) and hold that square.")]
    }
    if hints.isEmpty {
      let ranked = lists.filter { !$0.reasons.isEmpty }.sorted { $0.choices.count < $1.choices.count }
      for list in ranked {
        let key = list.person.key
        // Avoid repeating a shortlist the player already worked on, or
        // suggesting they undo deductions of their own to fill it out.
        if map.hasMarks && (map.cells.contains { $0.notes.contains(key) }
          || list.choices.contains(where: { map.cells[$0].excluded })
          || list.choices.count > 12) { continue }
        let others = Set(lists.filter { $0.person.key != key }.flatMap(\.choices))
        let exclusive = list.choices.allSatisfy { !others.contains($0) }
        // If crosses already separate the two people, marking both groups
        // "Nobody else" would just repeat the same deduction.
        if exclusive, lists.count == 2, placed.isEmpty, map.hasMarks,
          !map.cells.contains(where: { !$0.notes.isEmpty }) { continue }
        // A cross elsewhere says nothing about whether this clue has been explored.
        // Avoid jumping back to a two-square pair whose intersections were just crossed.
        if list.choices.count == 2, map.hasMarks, !exclusive {
          let a = list.choices[0], b = list.choices[1]
          if map.cells[a / map.cols * map.cols + b % map.cols].excluded &&
            map.cells[b / map.cols * map.cols + a % map.cols].excluded { continue }
        }
        guard list.choices.count <= 8 || exclusive ||
          (list.choices.count <= 12 && list.steps.contains { $0.before.count >= 2 * $0.after.count }) else { continue }
        let spots = list.choices.map { Spot(board: 0, cell: $0) }
        hints.append(pencil(game, list.person, spots, reason: list.reasons.joined(separator: " "), exclusive: exclusive))
      }
      // A cross can guide a conditional move, but never propagate it as a fact.
      if hints.isEmpty && map.cells.contains(where: \.excluded) { forcedSquare(usingCrosses: true) }
      if hints.isEmpty {
        for list in lists where list.choices.count > 1 {
          let remaining = list.choices.filter { !map.cells[$0].excluded }
          let p = list.person
          if remaining.count == 1, let i = remaining.first {
            let crossed = list.choices.filter { $0 != i }.map(square).joined(separator: ", ")
            hints.append(ClueHint(action: .review(i), title: "Check your crosses for \(p.name).",
              focus: "If your × marks are right, only one option remains for \(p.name).",
              explanation: "Check \(crossed) against the clue. If those crosses hold, select \(p.name) and hold \(square(i)) to place \(p.key)."))
          }
        }
      }
      if hints.isEmpty && gaps.isEmpty {
        let opening = openingNotes(game, lists: ranked)
        if !opening.isEmpty { return opening }
        if let cached { return [cached] }
        if let saved = solutions?.savedHint(game) { return [saved] }
        if var search = PuzzleSolver(game, lists: lists), let hint = search.hint() { return [hint] }
      }
    }
    // Keep proven placements first, and leave other deductions available via Different Hint.
    let insertion = hints.firstIndex { hint in
      if case .place = hint.action { return false }
      return true
    } ?? hints.count
    hints.insert(contentsOf: gaps, at: insertion)
    return hints
  }

  // A missing note is an invitation to check a clue, never evidence for a placement.
  private static func missingNote(_ list: Options, game: Puzzle, map: MapBoard, rules: CaseRules, history: [Puzzle]) -> ClueHint? {
    let person = list.person
    guard !list.steps.isEmpty, list.onlyObjectReason == nil, !game.markedAbsent(person) else { return nil }
    let open = list.choices.filter { !map.cells[$0].excluded && map.cells[$0].placed == nil }
    guard (3...8).contains(open.count) else { return nil }
    let missing = open.filter { !map.cells[$0].notes.contains(person.key) }
    guard missing.count == 1, let i = missing.first, !map.excludes(i),
      map.cells[i].onlyPerson == nil, rules.permits(person.key, on: map.cells[i].feature),
      map.cells[i].notes.allSatisfy({ !symbols.contains($0) }) else { return nil }
    // A tap that removes a note leaves its previous state in the undo stack.
    // Respect that choice for reminders only, up to the last reset or edit.
    for previous in history.reversed() {
      guard previous.id == game.id, let prior = previous.boards.first, prior.id == map.id,
        prior.hasMarks, prior.rows == map.rows, prior.cols == map.cols,
        previous.people == game.people, previous.rules == game.rules else { break }
      if prior.cells[i].notes.contains(person.key) { return nil }
    }
    let feature = map.cells[i].feature
    let square = "R\(i / map.cols + 1)C\(i % map.cols + 1)"
    let label = feature == .floor ? square : "\(square) (\(feature.noun))"
    var why = list.steps[0].reason.replacingOccurrences(of: #"\btv\b"#, with: "TV", options: .regularExpression)
    if feature != .floor, CaseRules.ownerSentences(person.clue).contains(where: {
      ObjectConstraint.personal($0, objects: ClueObjects(game), boards: game.boards, rules: rules)?.beside == true
    }) {
      why += " Remember to check playable squares with objects on them, too."
    }
    return ClueHint(action: .pencil(person.key, [Spot(board: 0, cell: i)], exclusive: false),
      title: "Could one more square fit \(person.name)’s clue?",
      focus: "\(why) You’ve marked \(open.count - 1) of \(open.count) open candidates.",
      explanation: "\(label) also fits this check. If you haven’t ruled it out another way, pencil \(person.key) there.")
  }

  // A room that can fit only two people cannot hold a required pair plus a third.
  // After excluding such rooms, check whether three people now occupy three lines.
  private static func companionLines(_ rooms: [Region], lists: [Options], map: MapBoard,
    reserved: inout [String: Set<Int>]) -> ClueHint? {
    let locations = lists.map { list in rooms.indices.filter { !rooms[$0].cells.isDisjoint(with: list.choices) } }
    let clues = lists.map { CaseRules.ownerSentences($0.person.clue) }
    for solo in lists.indices where locations[solo].count == 2 &&
      clues[solo].contains(where: { $0 == "she was alone" || $0 == "he was alone" }) {
      let pair = locations[solo]
      guard pair.allSatisfy({ min(rooms[$0].rows.count, rooms[$0].columns.count) <= 2 }) else { continue }
      for owner in lists.indices where owner != solo {
        guard let need = clues[owner].compactMap({ $0.wholeMatch(of: #/there was another (woman|man) in (?:his|her|their) (?:room|area)/#) }).first,
          let other = lists.indices.first(where: { k in
            k != solo && k != owner && locations[k] == pair &&
              lists[k].person.cluePronoun == (need.1 == "woman" ? "he" : "she")
          }), !Set(locations[owner]).isDisjoint(with: pair) else { continue }
        let remaining = locations[owner].filter { !pair.contains($0) }
        guard remaining.count == 1, let home = remaining.first else { continue }
        var options = lists.map(\.choices)
        options[owner].removeAll { !rooms[home].cells.contains($0) }
        for row in [true, false] {
          func line(_ i: Int) -> Int { row ? i / map.cols : i % map.cols }
          let lines = options.map { Set($0.map(line)) }
          let band = lines[owner]
          guard band.count == 3 else { continue }
          let trio = lists.indices.filter { lines[$0].isSubset(of: band) }
          guard trio.count == 3, let partner = trio.first(where: { $0 != owner && locations[$0] == [home] }),
            let third = trio.first(where: { $0 != owner && $0 != partner }),
            !locations[third].contains(home), lists[partner].person.cluePronoun == (need.1 == "woman" ? "she" : "he") else { continue }
          let allowed = Set(trio.flatMap { options[$0] })
          let occupied = Set(options.flatMap { $0 }.filter { band.contains(line($0)) })
          let targets = occupied.subtracting(allowed).filter { !map.cells[$0].excluded }.sorted()
          for k in lists.indices where !trio.contains(k) { reserved[lists[k].person.key] = occupied }
          guard !targets.isEmpty else { continue }
          let name = lists[owner].person.name
          // Explain an apparent alternative when its last square would block the third person.
          var conflict = ""
          for r in locations[third] {
            let lost = lists[owner].steps.flatMap { step in
              step.before.filter { rooms[r].cells.contains($0) && !step.after.contains($0) }
            }
            guard let i = lost.first(where: { i in
              options[third].allSatisfy { $0 / map.cols == i / map.cols || $0 % map.cols == i % map.cols }
            }) else { continue }
            conflict = " R\(i / map.cols + 1)C\(i % map.cols + 1) in \(rooms[r].name) would block every option for \(lists[third].person.name) by taking its row and column."
            break
          }
          let capacities = pair.map { i in
            let r = rooms[i]
            return "\(r.name) has only \(r.rows.count <= 2 ? "\(r.rows.count) rows" : "\(r.columns.count) columns")"
          }.joined(separator: ". ")
          let axis = row ? "rows" : "columns"
          let numbers = band.sorted().map { String($0 + 1) }.formatted(.list(type: .and))
          let names = trio.map { lists[$0].person.name }.formatted(.list(type: .and))
          let batch = Array(targets.prefix(6))
          let squares = batch.map { "R\($0 / map.cols + 1)C\($0 % map.cols + 1)" }.formatted(.list(type: .and))
          return ClueHint(action: .cross(batch),
            title: "Who can share a room with \(name)?",
            focus: "\(capacities). \(lists[solo].person.name) takes one alone. \(lists[other].person.name) needs the other, leaving no space for \(name) plus another \(need.1).\(conflict) That leaves \(rooms[home].name). Which \(axis) do \(names) need?",
            explanation: "\(names) use \(axis) \(numbers), one each. \(lists[third].person.name) is outside \(rooms[home].name), so only \(lists[partner].person.name) can share \(name)’s room. None of the three can use these squares. Cross off \(squares).")
        }
      }
    }
    return nil
  }

  // Two required rooms with the same two possible residents must take one each.
  // Derive the split from clue domains alone, even when the player has crossed a square.
  private static func roomSplits(_ rooms: [Region], people: [Person], lists: [Options], map: MapBoard, domains: inout [[Int]]) -> [ClueHint] {
    var hints = [ClueHint]()
    let residents = rooms.map { room in lists.indices.filter { !room.cells.isDisjoint(with: lists[$0].choices) } }
    func square(_ i: Int) -> String { "R\(i / map.cols + 1)C\(i % map.cols + 1)" }
    for i in rooms.indices where residents[i].count == 2 {
      let pair = residents[i]
      let matching = rooms.indices.filter { residents[$0] == pair }
      guard matching.count == 2, matching.first == i else { continue }
      let first = rooms[i], second = rooms[matching[1]]
      for a in pair {
        let b = pair[0] == a ? pair[1] : pair[0]
        let owner = lists[a].person, partner = lists[b].person
        for sentence in CaseRules.ownerSentences(owner.clue) {
          guard let m = sentence.wholeMatch(of: #/(?:he|she|they) (?:was|were) (north|south|east|west) of (.+)/#),
            CaseRules.normalized(partner.name) == m.2,
            people.filter({ CaseRules.normalized($0.name) == m.2 }).count == 1 else { continue }
          func fits(_ left: Region, _ right: Region) -> Bool {
            lists[a].choices.contains { x in
              left.cells.contains(x) && lists[b].choices.contains { y in
                right.cells.contains(y) && PortraitReview.direction(String(m.1), y, x, map.cols)
              }
            }
          }
          let forward = fits(first, second)
          guard forward != fits(second, first) else { continue }
          let (here, there) = forward ? (first, second) : (second, first)
          domains[a].removeAll { !here.cells.contains($0) }
          domains[b].removeAll { !there.cells.contains($0) }
          // A global cross is safe only if neither of the two can use that square.
          let lost = Set(lists[a].choices.filter(there.cells.contains) + lists[b].choices.filter(here.cells.contains))
          let kept = Set(lists[a].choices.filter(here.cells.contains) + lists[b].choices.filter(there.cells.contains))
          let targets = lost.subtracting(kept).filter { !map.cells[$0].excluded }.sorted()
          guard !targets.isEmpty else { continue }
          let rooms = "the \(first.name) and the \(second.name)"
          let names = "\(owner.name) and \(partner.name)"
          hints.append(ClueHint(action: .cross(targets),
            title: "Who can still occupy \(rooms)?",
            focus: "Both rooms need someone. Only \(names) can use them. If they shared one, the other would be empty. Which way round can they go if \(owner.name) must be \(m.1) of \(partner.name)?",
            explanation: "That puts \(owner.name) in the \(here.name) and \(partner.name) in the \(there.name). Cross off \(targets.map(square).formatted(.list(type: .and)))."))
          break
        }
        if !hints.isEmpty { return hints }
      }
    }
    return hints
  }

  // If a room needs the last free line in a band, anyone pushed outside
  // that band may be forced to use the sole allowed instance of an object.
  private static func roomQuotas(_ rooms: [Region], lists: [Options], map: MapBoard,
    domains: [[Int]], rules: CaseRules) -> [ClueHint] {
    guard !domains.contains(where: \.isEmpty) else { return [] }
    for item in Feature.allCases where rules.totals[item] == 1 && !rules.ambiguous.contains(item)
      && !item.edge && !Feature.tasks.contains(item) {
      let objects = Set(map.cells.indices.filter { i in
        let c = map.cells[i]
        return c.feature == item || c.corner == item || (item == .carpet && c.hasCarpet)
      })
      guard !objects.contains(where: { map.cells[$0].placed != nil }) else { continue }
      for room in rooms {
        for row in [true, false] {
          let lines = row ? room.rows : room.columns
          guard (2...4).contains(lines.count) else { continue }
          func inBand(_ i: Int) -> Bool { lines.contains(row ? i / map.cols : i % map.cols) }
          let confined = lists.indices.filter { k in
            domains[k].allSatisfy(inBand) && room.cells.isDisjoint(with: domains[k])
          }
          guard confined.count + 1 == lines.count else { continue }
          for k in lists.indices where room.cells.isDisjoint(with: domains[k]) && domains[k].contains(where: inBand) {
            let outside = Set(domains[k].filter { !inBand($0) })
            guard !outside.isEmpty, outside.isSubset(of: objects) else { continue }
            let lost = objects.subtracting(outside)
            guard domains.indices.allSatisfy({ !lost.isSuperset(of: domains[$0]) }) else { continue }
            let targets = Set(domains.flatMap { $0 }).intersection(lost).filter { !map.cells[$0].excluded }.sorted()
            guard !targets.isEmpty else { continue }
            let axis = row ? "rows" : "columns"
            let article = "aeiou".contains(item.noun.prefix(1).lowercased()) ? "an" : "a"
            let numbers = lines.sorted().map { String($0 + 1) }.formatted(.list(type: .and))
            let names = (confined.map { lists[$0].person.name } + ["someone in the \(room.name)"]).formatted(.list(type: .and))
            let name = lists[k].person.name
            let squares = targets.map { "R\($0 / map.cols + 1)C\($0 % map.cols + 1)" }.formatted(.list(type: .and))
            return [ClueHint(action: .cross(targets),
              title: "Who needs \(axis) \(numbers)? Remember the \(room.name).",
              focus: "\(names) must all use different \(axis) among those \(lines.count). That leaves none for \(name). What do \(name)’s options outside those \(axis) have in common?",
              explanation: "Every remaining square for \(name) has \(article) \(item.noun). Only one person can use \(article) \(item.noun), so cross off the other \(item.noun) squares at \(squares).")]
          }
        }
      }
    }
    return []
  }

  private static func rectangles(_ map: MapBoard, target: Int, lists: [Options], possible: Set<Int>) -> [ClueHint] {
    var hints = [ClueHint]()
    for row in [true, false] where target == (row ? map.rows : map.cols) {
      func line(_ i: Int) -> Int { row ? i / map.cols : i % map.cols }
      func across(_ i: Int) -> Int { row ? i % map.cols : i / map.cols }
      let groups = Dictionary(grouping: possible, by: line).mapValues { Set($0.map(across)) }
      for a in groups.keys.sorted() {
        guard let pair = groups[a], pair.count == 2 else { continue }
        let sources = groups.keys.filter { groups[$0] == pair }.sorted()
        guard sources.count == 2, sources.first == a else { continue }
        let removed = possible.filter { !sources.contains(line($0)) && pair.contains(across($0)) }
        let batch = removed.filter { !map.cells[$0].excluded && map.cells[$0].placed == nil }.sorted().prefix(6)
        guard !batch.isEmpty, lists.allSatisfy({ !removed.isSuperset(of: $0.choices) }),
          groups.allSatisfy({ sources.contains($0.key) || !pair.isSuperset(of: $0.value) }) else { continue }
        let axis = row ? "rows" : "columns", other = row ? "columns" : "rows"
        let names = sources.map { String($0 + 1) }.joined(separator: " and ")
        let lines = pair.sorted().map { String($0 + 1) }.joined(separator: " and ")
        let squares = batch.map { "R\($0 / map.cols + 1)C\($0 % map.cols + 1)" }
        hints.append(ClueHint(action: .cross(Array(batch)),
          title: "Compare \(axis) \(names). Where can their occupants go?",
          focus: "Both \(axis) need someone, and each has options only in \(other) \(lines). They must use one each, in either order. That leaves neither for the other \(axis).",
          explanation: "Outside those two \(axis), cross off \(squares.formatted(.list(type: .and)))."))
      }
    }
    return hints
  }

  private static func pencil(_ game: Puzzle, _ person: Person, _ spots: [Spot],
    reason: String, exclusive: Bool) -> ClueHint {
    let groups = Dictionary(grouping: spots, by: \.board)
    let lines = groups.keys.sorted().map { b in
      let board = game.boards[b]
      let prefix = game.boards.count > 1 ? "\(board.name) — " : ""
      return prefix + groups[b, default: []].map { "R\($0.cell / board.cols + 1)C\($0.cell % board.cols + 1)" }.joined(separator: ", ")
    }
    let only = exclusive ? " Only \(person.name) can use these squares. Add Nobody else (5) to each." : ""
    return ClueHint(action: .pencil(person.key, spots, exclusive: exclusive),
      title: "Which squares fit \(person.name)’s clue?", focus: reason + " Look for \(spots.count) possible squares.",
      explanation: "Select \(person.name) and tap once to note \(person.key).\(only)\n\n" + lines.joined(separator: "\n"))
  }

  // Multi-board cases cannot share a row/column elimination pass. Instead
  // follow a single printed clue across every board, keeping the board ID.
  private static func openingNotes(_ game: Puzzle, lists: [Options] = []) -> [ClueHint] {
    let notes = openingCandidates(game, lists: lists)
    let rules = game.interpretation
    guard let (person, spots, reason, only) = notes.min(by: { $0.1.count < $1.1.count }) else { return [] }
    if spots.count == 1, let spot = spots.first, game.boards.count > 1,
      game.boards.allSatisfy({ !$0.needsObjectReview }), rules.ambiguous.isEmpty {
      let board = game.boards[spot.board]
      let cell = "R\(spot.cell / board.cols + 1)C\(spot.cell % board.cols + 1)"
      return [ClueHint(action: .placeOnBoard(person.key, spot), title: "Which grid fits \(person.name)’s clue?",
        focus: reason, explanation: "Only one square fits across all grids. Select \(person.name) and hold \(cell) on \(board.name).")]
    }
    return [pencil(game, person, spots, reason: reason, exclusive: only)]
  }

  static func openingCandidates(_ game: Puzzle, lists: [Options] = []) -> [(Person, [Spot], String, Bool)] {
    guard game.boards.allSatisfy({ $0.uncertain != true }) else { return [] }
    let started = game.boards.contains(where: \.hasMarks)
    // On a regular grid use the stronger deductions in options once play starts.
    // In other formats each untouched clue still deserves a turn.
    if started && !lists.isEmpty { return [] }
    let rules = game.interpretation
    let objects = ClueObjects(game)
    let places = CluePlaces(game.boards)
    let pool = game.suspectPool
    let spans = game.boards.map { $0.objectSpans(parade: game.paradeFloats) }
    let playable = game.boards.map { map in
      map.cells.indices.filter { !rules.blocks(map.cells[$0].feature) }
    }
    let total = playable.reduce(0) { $0 + $1.count }
    var notes = [(Person, [Spot], String, Bool)]()
    for list in lists where list.choices.count < total {
      notes.append((list.person, list.choices.map { Spot(board: 0, cell: $0) },
        list.reasons.joined(separator: " "), false))
    }
    let placed = game.placed
    for person in game.people where !placed.contains(person.key) {
      if started && game.boards.contains(where: { $0.cells.contains { $0.notes.contains(person.key) } }) { continue }
      if let pool, !pool.required.contains(person.key) { continue }
      for text in CaseRules.ownerSentences(person.clue) {
        var spots = [Spot]()
        var only = false
        if let m = text.wholeMatch(of: #/(?:(?:he|she) was )?(the only person )?(beside|on|in|inside|sitting in|sitting on|within) ((?:an?|the|some) [a-z ]+?)(?: directly (north|east|south|west) of it)?/#),
          let item = objects.resolve(String(m.3)), item != .cat, !Feature.tasks.contains(item),
          !rules.ambiguous.contains(item), !game.boards.contains(where: \.needsObjectReview),
          RoomPrototypes(game) == nil {
          only = m.1 != nil && m.4 == nil
          for (b, map) in game.boards.enumerated() {
            for i in playable[b] {
              if let direction = m.4, let side = ["south", "west", "north", "east"].firstIndex(of: String(direction)) {
                guard let j = map.neighbor(i, side), !map.cells[i].dividesRoom(side),
                  map.cells[j].matchesObject(item) else { continue }
              }
              let matches = m.2 == "beside"
                ? map.besideObject(item, at: i, spans: spans[b], rules: rules, placed: [])
                : map.cells[i].matchesObject(item)
              if matches { spots.append(Spot(board: b, cell: i)) }
            }
          }
        } else if let m = text.wholeMatch(of: #/(?:he|she) was ((?:directly )?(?:in front of|beside|next to) (?:a|the) (?:window|door))/#),
          let edge = BoundaryClue(String(m.1)), !game.boards.contains(where: \.needsObjectReview) {
          for (b, map) in game.boards.enumerated() {
            for i in playable[b] where edge.matches(map, at: i, room: []) == true {
              spots.append(Spot(board: b, cell: i))
            }
          }
        } else if let m = text.wholeMatch(of: #/(?:he|she) was (?:in|on) (.+)/#) {
          let areas = places.resolve(String(m.1), owner: person.name)
          for (b, map) in game.boards.enumerated() {
            if let areas {
              let local = areas.filter { $0.board == b }
              guard !local.isEmpty else { continue }
              let cells = local.reduce(into: Set<Int>()) { result, place in
                result.formUnion(place.label.map { map.room(containing: $0) } ?? Set(playable[b]))
              }
              spots += playable[b].filter(cells.contains).map { Spot(board: b, cell: $0) }
            } else if let filter = location(text.replacingOccurrences(of: #" of (?:his|her) (?:grid|floor|car)$"#,
              with: "", options: .regularExpression), person: person, regions: [], map: map, playable: playable[b]) {
              spots += filter.cells.map { Spot(board: b, cell: $0) }
            }
          }
        }
        guard !spots.isEmpty, spots.count < total else { continue }
        if started {
          spots.removeAll { spot in
            let board = game.boards[spot.board]
            let cell = board.cells[spot.cell]
            return !cell.allowsPerson(person.key) || board.cells.indices.contains { j in
              board.cells[j].placed.map(placed.contains) == true &&
                (j / board.cols == spot.cell / board.cols || j % board.cols == spot.cell % board.cols)
            }
          }
          guard !spots.isEmpty, spots.count <= 12,
            !spots.contains(where: { spot in
              let cell = game.boards[spot.board].cells[spot.cell]
              return cell.excluded || cell.placed != nil || !rules.permits(person.key, on: cell.feature)
            }) else { continue }
        }
        let grids = Set(spots.map(\.board))
        var why = person.clue
        if game.boards.count > 1 {
          let names = grids.sorted().map { game.boards[$0].name }.formatted(.list(type: .or))
          why += " Compare the grids. Only \(names) \(grids.count == 1 ? "has" : "have") matching squares still open."
        }
        notes.append((person, spots, why, only))
      }
    }
    return notes
  }

  private struct Filter {
    let reason: String
    let cells: [Int]
    var exclusionOnly = false
    var connection: ClueHint? = nil
    var soleLine: String? = nil
  }

  static func options(_ game: Puzzle) -> [Options] {
    var reservations = [RoomLine]()
    return options(game, reservations: &reservations)
  }

  private static func options(_ game: Puzzle, reservations: inout [RoomLine]) -> [Options] {
    guard game.boards.count == 1, let map = game.boards.first,
      map.uncertain != true, !map.needsObjectReview, !game.skipAutomaticSolve, game.suspectPool == nil,
      RoomPrototypes(game) == nil, !game.rules.localizedCaseInsensitiveContains("represent"),
      !game.rules.localizedCaseInsensitiveContains("gamer tag")
    else { return [] }
    let rules = game.interpretation
    guard rules.ambiguous.isEmpty else { return [] }
    let placed = game.placed
    let spans = map.objectSpans(parade: game.paradeFloats)
    // Shapes, manual crosses and pencil marks are hypotheses.
    let occupied = map.cells.indices.filter { map.cells[$0].placed.map(placed.contains) == true }
    let rows = Set(occupied.map { $0 / map.cols })
    let cols = Set(occupied.map { $0 % map.cols })
    let playable = map.cells.indices.filter { !rules.blocks(map.cells[$0].feature) }
    let regions = Region.verified(map, playable: playable, links: rules.areaLinks)
    let open = playable.filter { !rows.contains($0 / map.cols) && !cols.contains($0 % map.cols) }
    guard !open.isEmpty else { return [] }
    var filters = [String: [Filter]]()
    var limits = [(owner: Int, region: Region, count: Int)]()
    var rooms = [Int: Set<Int>]()
    func room(_ i: Int) -> Set<Int> {
      if let cached = rooms[i] { return cached }
      let region = rules.areaLinks.room(map, i)
      for j in region { rooms[j] = region }
      return region
    }
    let objects = ClueObjects(game)
    let places = CluePlaces(game.boards, excluding: rules.areaLinks.repeated)
    var exclusive = [(person: Person, cells: Set<Int>, reason: String)]()
    var onlyObjectReasons = [String: String]()
    for (personIndex, person) in game.people.enumerated() {
      if let task = rules.assignments[person.key] {
        let cells = playable.filter { map.cells[$0].corner == task }
        if !cells.isEmpty {
          let label = rules.taskNames[task] ?? task.noun
          filters[person.key, default: []].append(Filter(
            reason: "\(person.name) has the \(label) task. Look for that symbol in the corners of the squares.",
            cells: cells))
        }
      }
      if !rules.restrictedOccupants.isEmpty {
        let allowed = playable.filter { rules.permits(person.key, on: map.cells[$0].feature) }
        if allowed.count < playable.count {
          filters[person.key, default: []].append(Filter(reason: "Check which squares are reserved for the named occupant.", cells: allowed))
        }
      }
      if !rules.groupExclusions.isEmpty, let gender = person.cluePronoun, let exclusions = rules.groupExclusions[gender] {
        for sentence in exclusions.keys.sorted() {
          guard let cells = exclusions[sentence] else { continue }
          filters[person.key, default: []].append(Filter(reason: "The rule says \(sentence).",
            cells: playable.filter(cells.contains), exclusionOnly: true))
        }
      }
      for sentence in rules.universal.keys.sorted() {
        guard let cells = rules.universal[sentence] else { continue }
        filters[person.key, default: []].append(Filter(reason: "The rule says \(sentence).",
          cells: playable.filter(cells.contains), exclusionOnly: true))
      }
      let sentences = CaseRules.ownerSentences(person.clue)
      if let group = CaseRules.normalized(person.clue).wholeMatch(of: #/(?:he|she) was in the (.+?) with (.+?) and a (?:woman|man)/#) {
        let rooms = regions.filter { CaseRules.normalized($0.name) == group.1 }
        let peers = game.people.filter { $0.key != person.key && CaseRules.normalized($0.name) == group.2 }
        if rooms.count == 1, let area = rooms.first, peers.count == 1, let peer = peers.first {
          let why = "\(person.name) and \(peer.name) must be in the \(area.name) with at least one other person."
          for other in game.people {
            if other.key == person.key || other.key == peer.key {
              filters[other.key, default: []].append(Filter(reason: why, cells: Array(area.cells)))
            } else if CaseRules.normalized(other.clue).wholeMatch(of: #/(?:he|she) was alone/#) != nil
              || Company(other, people: game.people)?.alone == true {
              filters[other.key, default: []].append(Filter(
                reason: "\(why) \(other.name) cannot share a room with that many people.",
                cells: playable.filter { !area.cells.contains($0) }, exclusionOnly: true))
            }
          }
        }
      }
      if let pair = CaseRules.normalized(person.clue).wholeMatch(of: #/(?:he|she) was in the (.+) alone with (.+)/#) {
        let rooms = regions.filter { CaseRules.normalized($0.name) == pair.1 }
        let partners = game.people.filter { CaseRules.normalized($0.name) == pair.2 && $0.key != person.key }
        if rooms.count == 1, let region = rooms.first, partners.count == 1, let partner = partners.first {
          let reason = "\(person.name) and \(partner.name) must be the only two people in the \(region.name)."
          for other in game.people {
            let inside = other.key == person.key || other.key == partner.key
            filters[other.key, default: []].append(Filter(reason: reason,
              cells: playable.filter { region.cells.contains($0) == inside }, exclusionOnly: !inside))
          }
        }
      }
      // Only use exact, verified room names. A negative clause can narrow
      // an object clue without changing what counts as beside the object.
      for sentence in sentences {
        if !rules.ships, let m = sentence.wholeMatch(of: #/(?:he|she) was in the (\w+ (?:row|column)) in (.+)/#),
          let axis = location("he was in the " + m.1, person: person, regions: [], map: map, playable: playable),
          let targets = places.resolve(String(m.2), owner: person.name) {
          let cells = Set(targets.compactMap(\.label).flatMap(room))
          if !cells.isEmpty {
            filters[person.key, default: []].append(Filter(reason: "Find where the \(m.1) crosses \(m.2).",
              cells: axis.cells.filter(cells.contains)))
          }
        }
        if !rules.ships, let m = sentence.wholeMatch(of: #/(?:he|she) was in a corner of (.+)/#),
          let targets = places.resolve(String(m.1), owner: person.name) {
          let cells = Set(targets.compactMap(\.label).flatMap(room))
          if !cells.isEmpty {
            filters[person.key, default: []].append(Filter(
              reason: "Check the corners of \(m.1) for \(person.name).",
              cells: playable.filter { cells.contains($0) && PortraitReview.corner(map, $0, room($0)) }))
          }
        }
        if !rules.ships, let m = CaseRules.roomLineObject(sentence),
          let item = objects.resolve(m.object), !item.edge, !Feature.tasks.contains(item), item != .cat {
          let targets = map.cells.indices.filter { map.cells[$0].matchesObject(item) }
          if !targets.isEmpty {
            filters[person.key, default: []].append(Filter(
              reason: "\(person.name) must share both a \(m.axis) and a room with \(m.object).",
              cells: playable.filter { i in targets.contains { j in
                room(i).contains(j) && (m.axis == "row" ? i / map.cols == j / map.cols : i % map.cols == j % map.cols)
              } }))
          }
        }
        if !rules.ships, let border = places.besideRegion(sentence, owner: person.name, board: map) {
          filters[person.key, default: []].append(Filter(
            reason: "Look just outside the named area for \(person.name). The squares must share a side.",
            cells: playable.filter(border.contains)))
        }
        if let m = sentence.wholeMatch(of: #/(?:he|she) was beside (.+?) directly (north|south|west|east|north or south|east or west) of it/#),
          let item = objects.resolve(String(m.1)), !item.edge, !Feature.tasks.contains(item),
          map.cells.contains(where: { $0.matchesObject(item) }) {
          let allowed = playable.filter { i in
            let span = spans.first { $0.cells.contains(i) }
            return ["south", "west", "north", "east"].enumerated().contains { side, direction in
              guard m.2.contains(direction), let j = map.neighbor(i, side),
                !map.cells[i].dividesRoom(side), !map.cells[j].dividesRoom((side + 2) % 4),
                span?.cells.contains(j) != true, !(item == .carpet && map.cells[i].hasCarpet) else { return false }
              return map.cells[j].matchesObject(item)
            }
          }
          filters[person.key, default: []].append(Filter(
            reason: "Look directly \(m.2) of \(m.1) for \(person.name). Stay in the same room.", cells: allowed))
        }
        if let rule = rules.roomExclusions[person.key]?[sentence] {
          let why = "Nobody in \(person.name)’s room can be \(rule.condition). That includes \(person.name)."
          let forbiddenRooms = Set(occupied.filter(rule.cells.contains).flatMap { room($0) })
          let allowed = playable.filter { !rule.cells.contains($0) && !forbiddenRooms.contains($0) }
          filters[person.key, default: []].append(Filter(reason: why, cells: allowed, exclusionOnly: true))
          if let i = occupied.first(where: { map.cells[$0].placed == person.key }) {
            let area = room(i)
            for other in game.people where other.key != person.key {
              filters[other.key, default: []].append(Filter(reason: why,
                cells: playable.filter { !area.contains($0) || !rule.cells.contains($0) }, exclusionOnly: true))
            }
          }
        }
        if let rule = rules.everyoneElse[person.key]?[sentence] {
          let why = "\(person.name)’s clue says everyone else was \(rule.condition)."
          let allowed = playable.filter(rule.cells.contains)
          for other in game.people where other.key != person.key {
            filters[other.key, default: []].append(Filter(reason: why, cells: allowed))
          }
        }
        if let m = sentence.wholeMatch(of: CaseRules.sharedOpening) {
          let kind: Feature = m.1 == "window" ? .window : .door
          let cells = playable.filter { map.cells[$0].edges.values.contains(kind) }
          if !cells.isEmpty {
            filters[person.key, default: []].append(Filter(
              reason: "\(person.name) and a \(m.2) both need a \(m.1). Find the squares that touch one and keep different rows and columns available for them.",
              cells: cells))
          }
        }
        if sentence.wholeMatch(of: #/(?:he|she) was in the center square of (?:his|her) (?:room|area)/#) != nil,
          !regions.isEmpty, !rules.ships {
          var cells = [Int]()
          for region in regions {
            let rows = Set(region.cells.map { $0 / map.cols }), cols = Set(region.cells.map { $0 % map.cols })
            guard rows.count * cols.count == region.cells.count else {
              cells += region.cells
              continue
            }
            cells += region.cells.filter { 2 * ($0 / map.cols) == rows.min()! + rows.max()! &&
              2 * ($0 % map.cols) == cols.min()! + cols.max()! }
          }
          filters[person.key, default: []].append(Filter(
            reason: "A rectangular room needs an odd number of rows and columns to have a single center. Which centers can \(person.name) use?",
            cells: cells))
        }
        if sentence.wholeMatch(of: #/(?:he|she) was on the border of the grid/#) != nil {
          filters[person.key, default: []].append(Filter(
            reason: "\(person.name) needs the outside edge of the grid. Interior room walls don’t count.",
            cells: playable.filter { $0 / map.cols == 0 || $0 / map.cols == map.rows - 1 ||
              $0 % map.cols == 0 || $0 % map.cols == map.cols - 1 }))
        }
        // A named location and an object can appear in either order. If room
        // names are unassigned, the object alone is still a necessary clue.
        if let m = sentence.wholeMatch(of: #/(?:he|she) was (?:in|on|at) (.+?) ((?:beside|sitting in|on) (?:a|an|the) .+)/#),
          !m.1.contains(" with "), !m.1.contains(" or "), !m.1.contains(" not "),
          !m.1.hasSuffix(" or"), !m.1.hasSuffix(" not"), !m.1.hasSuffix(" who was"),
          let rule = ObjectConstraint(String(m.2), objects: objects, boards: [map]),
          !rule.items.contains(where: { rules.ambiguous.contains($0) }) {
          let areas = places.resolve(String(m.1), owner: person.name)
          let exact = !regions.isEmpty && areas?.count == 1 && areas?.first?.label != nil
          let matches = playable.filter { i in
            (!exact || areas?.first?.label.map(room(i).contains) == true) &&
            rule.allows(i, on: map, spans: spans, rules: rules)
          }
          if !matches.isEmpty {
            let whereText = exact ? " in \(m.1)" : ""
            filters[person.key, default: []].append(Filter(
              reason: "\(person.name) must be \(rule.phrase)\(whereText). Check the object first, then the room boundary.",
              cells: matches))
          }
        }
        if let rule = ObjectConstraint.personal(sentence, objects: objects, boards: game.boards, rules: rules) {
          let matches = playable.filter { rule.allows($0, on: map, spans: spans, rules: rules) }
          var why = "\(person.name) \(rule.negative ? "cannot" : "must") be \(rule.phrase)."
          if rule.beside { why += " Count only shared sides without crossing a wall." }
          if !rule.negative, (2...4).contains(matches.count) {
            for i in matches {
              let r = i / map.cols, c = i % map.cols
              guard let j = occupied.first(where: { $0 / map.cols == r || $0 % map.cols == c }),
                let blocker = game.people.first(where: { $0.key == map.cells[j].placed }) else { continue }
              let line = j / map.cols == r ? "row \(r + 1)" : "column \(c + 1)"
              why += " \(blocker.name) uses \(line), ruling out R\(r + 1)C\(c + 1)."
            }
          }
          filters[person.key, default: []].append(Filter(reason: why, cells: matches,
            exclusionOnly: rule.negative))
          if rule.exclusive {
            let reason = "\(person.name) is the only person \(rule.phrase)."
            onlyObjectReasons[person.key] = reason
            exclusive.append((person, Set(matches), reason))
          }
        }
        if sentence == "he was standing" || sentence == "she was standing",
          map.cells.contains(where: { CaseRules.seats.contains($0.feature) }) {
          filters[person.key, default: []].append(Filter(reason: "\(person.name) was standing. Rule out seats.",
            cells: playable.filter { !CaseRules.seats.contains(map.cells[$0].feature) }))
        }
        if let m = sentence.wholeMatch(of: #/(?:he|she) was alone(?: in (?:the|his|her) (?:room|area))? beside (.+)/#),
          let item = objects.resolve(String(m.1)), !Feature.tasks.contains(item), item != .cat,
          map.cells.contains(where: { $0.matchesObject(item) }) {
          let cells = playable.filter {
            room($0).isDisjoint(with: occupied) &&
              map.besideObject(item, at: $0, spans: spans, rules: rules, placed: placed)
          }
          filters[person.key, default: []].append(Filter(
            reason: "\(person.name) must be alone beside \(m.1). Check only rooms with no one placed.", cells: cells))
        }
        if let m = sentence.wholeMatch(of: #/(?:he|she) was alone in the (.+) with exactly (\w+) (men|women)/#),
          let n = CaseRules.number(String(m.2)), n > 0 {
          let matches = regions.filter { CaseRules.normalized($0.name) == m.1 }
          if matches.count == 1, let region = matches.first {
            limits.append((personIndex, region, n + 1))
            let why = "\(person.name) needs exactly \(n) \(m.3) in the \(region.name)."
            filters[person.key, default: []].append(Filter(reason: why, cells: Array(region.cells)))
            for other in game.people where other.key != person.key {
              let pair = n > 1 && Company(other, people: game.people)?.alone == true
              let wrongGender = other.cluePronoun == (m.3 == "men" ? "she" : "he")
              if pair || wrongGender {
                let detail = pair ? "\(other.name) needs a room with just two people." : "\(other.name) cannot be one of those \(m.3)."
                filters[other.key, default: []].append(Filter(reason: why + " " + detail,
                  cells: playable.filter { !region.cells.contains($0) }, exclusionOnly: true))
              }
            }
          }
        }
        if !regions.isEmpty,
          let m = sentence.wholeMatch(of: #/(?:he was|she was|they were) (alone |the only person )?(?:in|on) (.+?)(?: alone with .+)?/#),
          let areas = places.resolve(String(m.2), owner: person.name),
          objects.resolve(String(m.2)) == nil {
          let selected = regions.filter { region in
            areas.contains { place in place.label.map(region.cells.contains) == true }
          }
          let cells = Set(selected.flatMap(\.cells))
          if !cells.isEmpty {
            let names = selected.map(\.name).joined(separator: " or ")
            filters[person.key, default: []].append(Filter(reason: "Look in \(names) for \(person.name).", cells: Array(cells)))
            if m.1 == "the only person " || (m.1 == "alone " && selected.count == 1) {
              exclusive.append((person, cells, "Only \(person.name) can be in \(names)."))
            }
          }
        }
        if sentences.count > 1, let rule = location(sentence, person: person, regions: regions, map: map, playable: playable) {
          filters[person.key, default: []].append(rule)
        }
        if let m = sentence.wholeMatch(of: #/(?:he|she) was (not )?(.+)/#),
          let boundary = BoundaryClue(String(m.2)) {
          if case .column = boundary, sentences.first?.contains("in a room with") != true { continue }
          let allowed = playable.filter { i in
            boundary.matches(map, at: i, room: room(i)) != (m.1 != nil)
          }
          let reason = m.1 == nil ? "\(person.name) must be \(m.2)." : "Rule out squares \(m.2) for \(person.name)."
          filters[person.key, default: []].append(Filter(reason: reason, cells: allowed))
        } else if let m = sentence.wholeMatch(of: #/(?:he|she) was (beside|sitting in|sitting on|on|in|inside) (.+?) in (.+)/#),
          let object = objects.resolve(String(m.2)), !Feature.tasks.contains(object), object != .cat,
          !regions.isEmpty, let areas = places.resolve(String(m.3), owner: person.name) {
          let allowed = playable.filter { i in
            areas.contains { $0.label.map(room(i).contains) == true }
              && (m.1 == "beside" ? map.besideObject(object, at: i, spans: spans, rules: rules, placed: placed)
                : map.cells[i].matchesObject(object))
          }
          if !allowed.isEmpty {
            let names = regions.filter { region in areas.contains { $0.label.map(region.cells.contains) == true } }
              .map(\.name).formatted(.list(type: .or))
            filters[person.key, default: []].append(Filter(
              reason: "Look for \(person.name) \(m.1) \(m.2) in \(names).", cells: allowed))
          }
        } else if let m = sentence.wholeMatch(of: #/(?:he|she) was in the same (row|column) as (an? [a-z]+) in (?:the same|his|her) (?:room|area)/#),
          let item = objects.resolve(String(m.2)), !Feature.tasks.contains(item), item != .cat {
          let targets = map.cells.indices.filter { map.cells[$0].matchesObject(item) }
          guard !targets.isEmpty else { continue }
          func axis(_ i: Int) -> Int { m.1 == "row" ? i / map.cols : i % map.cols }
          filters[person.key, default: []].append(Filter(
            reason: "\(person.name) needs \(m.2) in the same \(m.1) and room.",
            cells: playable.filter { i in targets.contains { axis(i) == axis($0) && room(i).contains($0) } }))
        }
        guard let match = sentence.wholeMatch(of: #/(?:he|she) was (alone|not) in the (.+)/#)
        else { continue }
        let named = regions.filter { CaseRules.normalized($0.name) == match.2 }
        guard named.count == 1, let region = named.first else { continue }
        if match.1 == "alone" {
          let reason = "Only \(person.name) can be in the \(region.name)."
          filters[person.key, default: []].append(Filter(reason: reason, cells: Array(region.cells)))
          exclusive.append((person, region.cells, reason))
        } else {
          filters[person.key, default: []].append(Filter(
            reason: "Rule out \(region.name) for \(person.name).",
            cells: playable.filter { !region.cells.contains($0) }, exclusionOnly: true))
        }
      }
      let text = sentences.first {
        $0.wholeMatch(of: #/(?:he was|she was|they were) (?:the only person )?(?:beside|on|in|inside|sitting in|sitting on) (?:an?|the|some) [a-z ]+/#) != nil
      } ?? CaseRules.normalized(person.clue)
      let focus: String
      let matches: [Int]
      if let location = location(text, person: person, regions: regions, map: map, playable: playable) {
        filters[person.key, default: []].append(location)
        continue
      }
      if let m = text.wholeMatch(of: #/(?:he|she) was (?:sitting )?in the (front|back)(?: seat)? of a (car|truck|bus)/#),
        let kind = objects.resolve(String(m.2)) {
        let vehicles = spans.filter { $0.kind == kind }
        guard !vehicles.isEmpty else { continue }
        // An unpaired or unoriented vehicle cannot safely rule out either end.
        var seats = Set(playable.filter { map.cells[$0].feature == kind })
        for span in vehicles {
          guard let nose = span.front(on: map) else { continue }
          let end = m.1 == "front" ? nose : (nose == span.cells.first ? span.cells.last : span.cells.first)
          seats.subtract(span.cells.filter { $0 != end })
        }
        focus = "\(person.name) needs the \(m.1) of a \(m.2). Look for the \(m.1 == "back" ? "red tail lights" : "headlights")."
        matches = seats.sorted()
      } else if let m = text.wholeMatch(of: #/(?:he|she) was (?:on|in) the (.+) in front of (?:a|an|the) (window|door)/#) {
        let areas = regions.filter { CaseRules.normalized($0.name) == m.1 }
        let opening: Feature = m.2 == "window" ? .window : .door
        guard areas.count == 1, let area = areas.first else { continue }
        let edges = playable.filter { area.cells.contains($0) && map.cells[$0].edges.values.contains(opening) }
        matches = edges.isEmpty ? playable.filter(area.cells.contains) : edges
        focus = "\(person.name) needs a \(m.2) on the \(area.name) side of the wall."
      } else if let m = text.wholeMatch(of: #/there was (an? [a-z]+) in (?:his|her) (row|column) and in the same (?:room|area)/#),
        let item = objects.resolve(String(m.1)), !Feature.tasks.contains(item), item != .cat {
        let targets = map.cells.indices.filter { map.cells[$0].matchesObject(item) }
        guard !targets.isEmpty else { continue }
        func line(_ i: Int) -> Int { m.2 == "row" ? i / map.cols : i % map.cols }
        matches = playable.filter { i in targets.contains { line($0) == line(i) && room(i).contains($0) } }
        focus = "\(person.name) must share both a \(m.2) and a room with \(item == .tv ? "a TV" : String(m.1))."
      } else if let m = text.wholeMatch(of: #/there was (an? [a-z]+) in (?:his|her) (room|area)( (?:he|she) was alone in the (?:room|area))?/#),
        let object = objects.resolve(String(m.1)), !Feature.tasks.contains(object), object != .cat {
        let targets = map.cells.indices.filter { map.cells[$0].matchesObject(object) }
        guard !targets.isEmpty else { continue }
        let regions = targets.map(room).filter { m.3 == nil || $0.isDisjoint(with: occupied) }
        matches = playable.filter { i in regions.contains { $0.contains(i) } }
        let item = object == .tv ? "a TV" : String(m.1)
        if m.3 == nil {
          focus = "\(person.name) needs a \(m.2) containing \(item)."
        } else if let taken = occupied.first(where: { i in targets.contains(where: room(i).contains) }),
          let occupant = game.people.first(where: { $0.key == map.cells[taken].placed }) {
          focus = "\(person.name) must be alone with \(item) in the \(m.2). \(occupant.name) already occupies one such \(m.2). Where else can you find \(item)?"
        } else {
          focus = "Find every \(m.2) with \(item). \(person.name) must be the only person in one of them."
        }
      } else if text.wholeMatch(of: #/(?:he|she) was alone(?: in (?:the|his|her) (?:room|area))?/#) != nil {
        focus = "\(person.name) must be alone. Rule out every room with someone already placed."
        matches = playable.filter { room($0).isDisjoint(with: occupied) }
      } else if text.wholeMatch(of: #/(?:he|she) was in a corner of the grid/#) != nil {
        focus = "Check the four corners of the whole grid. Which are still open?"
        matches = playable.filter {
          [0, map.rows - 1].contains($0 / map.cols) && [0, map.cols - 1].contains($0 % map.cols)
        }
      } else if text.wholeMatch(of: #/(?:he|she) was in a corner(?: of (?:his|her|the) (?:room|area))?/#) != nil {
        focus = "Look for a top or bottom boundary meeting a left or right boundary in the same room."
        matches = playable.filter { i in
          let region = room(i)
          func boundary(_ side: Int) -> Bool {
            guard let j = map.neighbor(i, side) else { return true }
            return !region.contains(j) || map.cells[i].dividesRoom(side)
          }
          return (boundary(0) || boundary(2)) && (boundary(1) || boundary(3))
        }
      } else { continue }
      filters[person.key, default: []].append(Filter(reason: focus, cells: matches))
    }

    for rule in exclusive {
      let allowed = open.filter { !rule.cells.contains($0) }
      for person in game.people where person.key != rule.person.key {
        filters[person.key, default: []].append(Filter(reason: rule.reason, cells: allowed, exclusionOnly: true))
      }
    }

    // A slash excludes everyone except its owner, without tying that person to this square.
    for person in game.people where !placed.contains(person.key) {
      let allowed = open.filter { map.cells[$0].allowsPerson(person.key) }
      if allowed.count < open.count {
        filters[person.key, default: []].append(Filter(
          reason: "Your Nobody else marks rule out squares marked for someone other than \(person.name).",
          cells: allowed, exclusionOnly: true))
      }
    }
    // Freeze the first pass before comparing people's positions.
    func candidates(_ key: String) -> [Int] {
      if placed.contains(key) { return occupied.filter { map.cells[$0].placed == key } }
      return open.filter { i in filters[key, default: []].allSatisfy { $0.cells.contains(i) } }
    }
    let initial = game.people.map { candidates($0.key) }
    if game.people.contains(where: { $0.portraitTraits != nil }) {
      let portraits = PortraitReview(game)
      for text in portraits.conditions.keys.sorted() {
        guard let rule = portraits.conditions[text], !portraits.missing.contains(rule.trait) else { continue }
        let holders = game.people.indices.filter { game.people[$0].portraitTraits?[rule.trait.rawValue] == true }
        let reason = "Use the portraits you marked. " + text.prefix(1).uppercased() + text.dropFirst() + "."
        if case .allIn(let name) = rule.scope {
          let matches = regions.filter { CaseRules.normalized($0.name) == name }
          guard matches.count == 1, let region = matches.first else { continue }
          for j in game.people.indices where !holders.contains(j) {
            filters[game.people[j].key, default: []].append(Filter(reason: reason,
              cells: playable.filter { !region.cells.contains($0) }, exclusionOnly: true))
          }
        }
        for k in game.people.indices where portraits.cards[game.people[k].key]?[text] != nil {
          let owner = game.people[k].key
          switch rule.scope {
          case .corner, .direction:
            let cells = initial[k].filter { i in
              let area = room(i)
              return holders.contains { j in
                initial[j].contains { candidate in
                  guard area.contains(candidate), j == k ? i == candidate :
                    (candidate / map.cols != i / map.cols && candidate % map.cols != i % map.cols) else { return false }
                  if case .direction(let dir) = rule.scope { return PortraitReview.direction(dir, i, candidate, map.cols) }
                  return PortraitReview.corner(map, candidate, area)
                }
              }
            }
            filters[owner, default: []].append(Filter(reason: reason, cells: cells))
          case .allHere:
            if !holders.contains(k) {
              filters[owner, default: []].append(Filter(reason: reason, cells: []))
            } else if let i = initial[k].first, initial[k].allSatisfy(room(i).contains) {
              let allowed = playable.filter { !room(i).contains($0) }
              for j in game.people.indices where !holders.contains(j) {
                filters[game.people[j].key, default: []].append(Filter(reason: reason, cells: allowed, exclusionOnly: true))
              }
            }
          default: break
          }
        }
      }
    }
    let names = game.people.map { CaseRules.normalized($0.name) }
    var bounds = [String: [DirectionalBound]]()
    func directionalBounds(_ snapshot: [[Int]]) {
      for (a, person) in game.people.enumerated() {
        for text in CaseRules.expanded(person.clue).split(separator: ".").map({ CaseRules.normalized(String($0)) }) {
          guard text.hasPrefix("he was ") || text.hasPrefix("she was ") else { continue }
          let clauses = text.dropFirst(text.hasPrefix("he ") ? 7 : 8).components(separatedBy: " and ")
          let directions = clauses.compactMap { $0.wholeMatch(of: #/(north|south|east|west) of (.+)/#) }
          guard directions.count == clauses.count else { continue }
          for m in directions {
            let targets = names.indices.filter { names[$0] == m.2 }
            guard targets.count == 1, let b = targets.first, a != b else { continue }
            let horizontal = m.1 == "east" || m.1 == "west"
            let positive = m.1 == "east" || m.1 == "south"
            func axis(_ i: Int) -> Int { horizontal ? i % map.cols : i / map.cols }
            for (source, other, greater) in [(a, b, positive), (b, a, !positive)] {
              let who = game.people[source], partner = game.people[other]
              guard !placed.contains(who.key), !snapshot[other].isEmpty else { continue }
              let values = snapshot[other].map(axis)
              guard let bound = greater ? values.min() : values.max() else { continue }
              guard snapshot[source].contains(where: { greater ? axis($0) <= bound : axis($0) >= bound }) else { continue }
              let allowed = open.filter { greater ? axis($0) > bound : axis($0) < bound }
              let side = horizontal ? (greater ? "left" : "right") : (greater ? "above" : "below")
              let position = horizontal ? "column" : "row"
              let relation = "\(person.name) must be \(m.1) of \(game.people[b].name)."
              let edge = bound == (greater ? 0 : (horizontal ? map.cols : map.rows) - 1)
              let reason = edge
                ? "\(relation) Is there space for \(partner.name) \(horizontal ? "to the \(side) of" : side) \(who.name) if \(who.name) takes \(position) \(bound + 1)?"
                : "\(relation) \(partner.name) can be no farther \(horizontal ? (greater ? "left" : "right") : (greater ? "up" : "down")) than \(position) \(bound + 1)."
              filters[who.key, default: []].append(Filter(reason: reason, cells: allowed))
              let removed = Set(snapshot[source]).subtracting(allowed)
              let extreme = horizontal ? (greater ? "leftmost" : "rightmost") : (greater ? "topmost" : "bottommost")
              bounds[who.key, default: []].append(DirectionalBound(removed: removed,
                question: "\(relation) Where is \(partner.name)’s \(extreme) possible square?",
                reason: "\(partner.name)’s \(extreme) option is in \(position) \(bound + 1). \(relation)",
                partner: partner.key, relation: relation, horizontal: horizontal, greater: greater, limit: bound + 1))
            }
          }
        }
      }
    }
    directionalBounds(initial)

    offsetDeductions(game.people, map: map, domains: game.people.map { candidates($0.key) }, names: names, filters: &filters)
    let beforeGroup = game.people.map { candidates($0.key) }
    roomOccupancy(game.people, regions: regions, domains: beforeGroup, filters: &filters)
    let noEmpty = requiresEveryRoom(game, rules: rules)
    groupDeductions(game, map: map, regions: regions, domains: beforeGroup, noEmpty: noEmpty, filters: &filters)
    if noEmpty {
      reservations = roomLines(game, map: map, regions: regions, occupied: occupied, open: open)
      for line in reservations {
        let rule = Filter(reason: line.reason, cells: open.filter { !line.removed.contains($0) }, exclusionOnly: true)
        for person in game.people { filters[person.key, default: []].append(rule) }
      }
    }
    // A forced line belongs to one person even before the exact square is known.
    // Use a snapshot so a speculative mark never starts a chain of eliminations.
    let beforeLines = game.people.map { candidates($0.key) }
    for (k, person) in game.people.enumerated() where !placed.contains(person.key) {
      guard let first = beforeLines[k].first else { continue }
      // A single move consumes both axes. Even a split set of options can
      // disappear if they all lie on the proposed row or column.
      let spots = beforeLines[k]
      if spots.contains(where: { $0 / map.cols != first / map.cols }),
        spots.contains(where: { $0 % map.cols != first % map.cols }) {
        for i in open where spots.allSatisfy({ $0 / map.cols == i / map.cols || $0 % map.cols == i % map.cols }) {
          let row = i / map.cols + 1, col = i % map.cols + 1
          func squares(_ cells: [Int]) -> String {
            cells.map { "R\($0 / map.cols + 1)C\($0 % map.cols + 1)" }.formatted(.list(type: .and))
          }
          let across = spots.filter { $0 / map.cols == i / map.cols }
          let down = spots.filter { $0 / map.cols != i / map.cols }
          let why = "Check \(person.name)’s options. Using R\(row)C\(col) would block \(squares(across)) in row \(row) and \(squares(down)) in column \(col). That leaves \(person.name) no square."
          let rule = Filter(reason: why, cells: open.filter { $0 != i }, exclusionOnly: true)
          for other in game.people where other.key != person.key {
            filters[other.key, default: []].append(rule)
          }
        }
        continue
      }
      for row in [true, false] {
        func line(_ i: Int) -> Int { row ? i / map.cols : i % map.cols }
        guard beforeLines[k].allSatisfy({ line($0) == line(first) }) else { continue }
        let why = "Every option for \(person.name) is in \(row ? "row" : "column") \(line(first) + 1)."
        let allowed = open.filter { line($0) != line(first) }
        for other in game.people where other.key != person.key {
          filters[other.key, default: []].append(Filter(reason: why, cells: allowed, exclusionOnly: true))
        }
      }
    }
    let company = companyFilters(game, map: map, rules: rules, spans: spans, occupied: occupied,
      domains: game.people.map { candidates($0.key) }, room: room)
    for (key, rule) in company { filters[key, default: []].append(rule) }
    companionWitnesses(game, map: map, regions: regions, rules: rules,
      domains: game.people.map { candidates($0.key) }, filters: &filters)
    relativeWitnesses(game.people, map: map, domains: game.people.map { candidates($0.key) }, filters: &filters)
    let domains = game.people.map { candidates($0.key) }
    reservePairs(game.people, map: map, domains: domains, filters: &filters)
    // A pair can remove the outermost option that set a directional bound.
    let afterPairs = game.people.map { candidates($0.key) }
    if afterPairs != initial { directionalBounds(afterPairs) }
    // The converse of a forced line. On a full axis, every line needs an
    // occupant. Do not apply this to the longer axis of a sparse grid.
    let beforeDiagonals = game.people.map { candidates($0.key) }
    let proofs = diagonalDeductions(game.people, map: map, domains: beforeDiagonals,
      names: names, limits: limits, filters: &filters)
    var domainsByPerson = game.people.map { candidates($0.key) }
    while true {
      for row in [true, false] {
        let size = row ? map.rows : map.cols
        guard game.people.count == size else { continue }
        func line(_ i: Int) -> Int { row ? i / map.cols : i % map.cols }
        let lines = domainsByPerson.map { Set($0.map(line)) }
        for n in 0..<size {
          let owners = game.people.indices.filter { lines[$0].contains(n) }
          guard owners.count == 1, let k = owners.first, lines[k].count > 1 else { continue }
          let person = game.people[k]
          let axis = row ? "row" : "column"
          var reason = "Every \(axis) needs someone. Only \(person.name) can fill \(axis) \(n + 1)."
          let squares = Set(domainsByPerson.flatMap { $0 }.filter { line($0) == n })
          if squares.count == 1, let i = squares.first, let proof = proofs[i] {
            reason = "Only R\(i / map.cols + 1)C\(i % map.cols + 1) is available in \(axis) \(n + 1). \(proof) That leaves \(person.name)."
          }
          let available = open.filter { line($0) == n }
          filters[person.key, default: []].append(Filter(reason: reason,
            cells: available, exclusionOnly: true,
            soleLine: available.count == 1 && proofs[available[0]] == nil ? "\(axis) \(n + 1)" : nil))
        }
      }
      let next = game.people.map { candidates($0.key) }
      if next == domainsByPerson { break }
      domainsByPerson = next
    }

    return game.people.enumerated().compactMap { index, person in
      guard !placed.contains(person.key) else { return nil }
      var remaining = open
      var steps = [Reduction]()
      let ordered = filters[person.key, default: []].sorted { !$0.exclusionOnly && $1.exclusionOnly }
      for rule in ordered {
        let before = remaining
        remaining.removeAll { !rule.cells.contains($0) }
        if before.count != remaining.count {
          steps.append(Reduction(reason: rule.reason, before: before, after: remaining, soleLine: rule.soleLine))
        }
      }
      let stage: Options.Stage = initial[index].count == 1 ? .direct : beforeLines[index].count == 1 ? .roomOrOffset : .line
      return Options(person: person, choices: remaining, steps: steps, stage: stage,
        connection: ordered.compactMap(\.connection).first, onlyObjectReason: onlyObjectReasons[person.key], bounds: bounds[person.key] ?? [])
    }
  }
}
extension ClueHint {
  // An either/or diagonal must fit one complete pair of positions. Check
  // linked positions together before accepting a diagonal through either end.
  private static func diagonalDeductions(_ people: [Person], map: MapBoard, domains: [[Int]],
    names: [String], limits: [(owner: Int, region: Region, count: Int)],
    filters: inout [String: [Filter]]) -> [Int: String] {
    var proofs = [Int: String]()
    func square(_ i: Int) -> String { "R\(i / map.cols + 1)C\(i % map.cols + 1)" }
    func separate(_ i: Int, _ j: Int) -> Bool { i / map.cols != j / map.cols && i % map.cols != j % map.cols }
    func diagonal(_ i: Int, _ j: Int) -> Bool {
      abs(i / map.cols - j / map.cols) == abs(i % map.cols - j % map.cols)
    }
    for (k, person) in people.enumerated() {
      guard let m = CaseRules.normalized(person.clue).wholeMatch(of: #/(?:he|she) was (?:on|in) the same diagonal(?: line)? as either (.+) or (.+)/#),
        let a = names.firstIndex(of: String(m.1)), let b = names.firstIndex(of: String(m.2)),
        names.lastIndex(of: names[a]) == a, names.lastIndex(of: names[b]) == b,
        Set([a,b,k]).count == 3 else { continue }
      let reason = "\(person.name) must be diagonal to exactly one of \(people[a].name) and \(people[b].name)."
      var allowed = domains[k].filter { i in
        (domains[a] + domains[b]).contains { separate(i, $0) && diagonal(i, $0) }
      }
      for (x,y) in [(a,b),(b,a)] {
        guard let link = CaseRules.normalized(people[x].clue).wholeMatch(of: #/(?:he|she) was (.+) of (.+)/#),
          link.2 == names[y], let offset = ClueOffset(String(link.1)),
          offset.rows != nil, offset.columns != nil else { continue }
        let pairs = domains[x].compactMap { i -> (Int, Int)? in
          guard let j = domains[y].first(where: { offset.matches(i / map.cols - $0 / map.cols, i % map.cols - $0 % map.cols) })
            else { return nil }
          return (i, j)
        }
        allowed.removeAll { i in
          let fits = pairs.filter { u, v in
            separate(i,u) && separate(i,v) && diagonal(i,u) != diagonal(i,v)
          }
          return fits.allSatisfy { u, v in
            guard let limit = limits.first(where: { limit in
              let inside = [(k,i),(x,u),(y,v)].filter { limit.region.cells.contains($0.1) }.map { $0.0 }
              return Set(inside).union([limit.owner]).count > limit.count
            }) else { return false }
            if fits.count == 1 {
              let match = diagonal(i,u) ? "\(people[x].name) at \(square(u))" : "\(people[y].name) at \(square(v))"
              let other = diagonal(i,u) ? "\(people[y].name) at \(square(v))" : "\(people[x].name) at \(square(u))"
              proofs[i] = "If \(person.name) took \(square(i)), the only diagonal match would be \(match). That puts \(other), exceeding \(people[limit.owner].name)’s limit of \(limit.count) people in the \(limit.region.name)."
            }
            return true
          }
        }
      }
      filters[person.key, default: []].append(Filter(reason: reason, cells: allowed))
    }
    return proofs
  }

  // Test both ends of a displacement after room and line deductions.
  // A missing pronoun keeps a potential witness in consideration.
  private static func relativeWitnesses(_ people: [Person], map: MapBoard, domains: [[Int]],
    filters: inout [String: [Filter]]) {
    for (k, owner) in people.enumerated() {
      guard let m = CaseRules.normalized(owner.clue).wholeMatch(of: #/there was a (woman|man) in the square (?:located )?(.+) of (?:him|her)/#),
        let offset = ClueOffset(String(m.2)), let dr = offset.rows, let dc = offset.columns else { continue }
      let eligible = people.indices.filter { j in
        guard j != k else { return false }
        guard let pronoun = people[j].cluePronoun else { return true }
        return pronoun == (m.1 == "woman" ? "she" : "he")
      }
      var supported = [Int](), witnesses = [Int: Set<Int>]()
      var rejected = [Int]()
      for i in domains[k] {
        let r = i / map.cols + dr, c = i % map.cols + dc
        guard (0..<map.rows).contains(r), (0..<map.cols).contains(c) else { continue }
        let target = r * map.cols + c
        let matches = eligible.filter { domains[$0].contains(target) }
        guard !matches.isEmpty else {
          if domains.contains(where: { $0.contains(target) }) { rejected.append(target) }
          continue
        }
        supported.append(i)
        for j in matches { witnesses[j, default: []].insert(target) }
      }
      var why = "Check who could be the \(m.1) \(m.2) of \(owner.name)."
      if witnesses.count == 1, let (j, squares) = witnesses.first {
        if !rejected.isEmpty && rejected.count <= 3 {
          let labels = rejected.map { "R\($0 / map.cols + 1)C\($0 % map.cols + 1)" }.joined(separator: ", ")
          why += " No \(m.1) fits at \(labels)."
        }
        why += " Only \(people[j].name) fits the offset."
        filters[people[j].key, default: []].append(Filter(reason: why, cells: squares.sorted(), exclusionOnly: true))
      }
      filters[owner.key, default: []].append(Filter(reason: why, cells: supported, exclusionOnly: true))
    }
  }

  // Two people confined to the same two lines take both, even when neither
  // has a known line of their own. Work from deductions, never pencil marks.
  private static func reservePairs(_ people: [Person], map: MapBoard, domains: [[Int]],
    filters: inout [String: [Filter]]) {
    for row in [true, false] {
      func line(_ i: Int) -> Int { row ? i / map.cols : i % map.cols }
      let lines = domains.map { Set($0.map(line)) }
      for i in people.indices where lines[i].count == 2 {
        let pair = people.indices.filter { lines[$0] == lines[i] }
        guard pair.count == 2, pair.first == i else { continue }
        let numbers = lines[i].sorted().map { String($0 + 1) }.joined(separator: " and ")
        let reason = "\(people[i].name) and \(people[pair[1]].name) both need \(row ? "rows" : "columns") \(numbers). They use one each, leaving neither for anyone else."
        for j in people.indices where !pair.contains(j) && !lines[i].isDisjoint(with: lines[j]) {
          let allowed = domains[j].filter { !lines[i].contains(line($0)) }
          filters[people[j].key, default: []].append(Filter(reason: reason, cells: allowed, exclusionOnly: true))
        }
      }
    }
  }

  // A person can be certain to occupy a room well before we know their square.
  private static func roomOccupancy(_ people: [Person], regions: [Region],
    domains: [[Int]], filters: inout [String: [Filter]]) {
    guard !regions.isEmpty else { return }
    for (i, person) in people.enumerated() {
      for clause in person.clue.split(separator: ".") {
        let text = CaseRules.normalized(String(clause))
        if text.wholeMatch(of: #/(?:he|she) was alone(?: in (?:the|his|her) (?:room|area))?(?: beside .+)?/#) != nil {
          for region in regions where !region.cells.isDisjoint(with: domains[i]) {
            if let j = people.indices.first(where: {
              $0 != i && !domains[$0].isEmpty && region.cells.isSuperset(of: domains[$0])
            }) {
              let reason = "Every option for \(people[j].name) is in the \(region.name). \(person.name) must be alone, so rule out that room."
              filters[person.key, default: []].append(Filter(reason: reason,
                cells: domains[i].filter { !region.cells.contains($0) }, exclusionOnly: true))
            }
          }
        }
        guard let m = text.wholeMatch(of: #/(?:he|she) was in (?:a room|an area) with (?:exactly )?(\w+) (women|men|people)/#),
          let n = CaseRules.number(String(m.1)), n > 0 else { continue }
        let possible = regions.filter {
          $0.rows.count > n && $0.columns.count > n && !$0.cells.isDisjoint(with: domains[i])
        }
        guard possible.count == 1, let region = possible.first else { continue }
        let reason = "\(person.name) and \(m.1) \(m.2) need \(n + 1) different rows and columns. Only the \(region.name) fits."
        filters[person.key, default: []].append(Filter(reason: reason, cells: Array(region.cells)))
        let companions = people.indices.filter { j in
          guard i != j, !region.cells.isDisjoint(with: domains[j]) else { return false }
          guard let pronoun = people[j].cluePronoun else { return true }
          return m.2 == "people" || pronoun == (m.2 == "women" ? "she" : "he")
        }
        if companions.count == n {
          for j in companions {
            filters[people[j].key, default: []].append(Filter(
              reason: "\(reason) \(people[j].name) is one of only \(n) possible companions.", cells: Array(region.cells)))
          }
        }
      }
    }
  }

  // Test an exact offset as a pair of lines. Even if both lines are open,
  // using them together may strand a third person who needs one of them.
  private static func offsetDeductions(_ people: [Person], map: MapBoard, domains: [[Int]],
    names: [String], filters: inout [String: [Filter]]) {
    for (a, person) in people.enumerated() {
      let clue = CaseRules.normalized(person.clue)
      if let pair = clue.wholeMatch(of: #/(?:he|she) was (.+) of (.+)/#),
        let offset = ClueOffset(String(pair.1)), let dr = offset.rows, let dc = offset.columns,
        abs(dr) < map.rows, abs(dc) < map.cols {
        let targets = names.indices.filter { names[$0] == pair.2 }
        guard targets.count == 1, let b = targets.first, b != a else { continue }
        let starts = Set(domains[a])
        var supported = [Int](), partners = [Int]()
        for i in domains[b] {
          let r = i / map.cols + dr, c = i % map.cols + dc
          guard (0..<map.rows).contains(r), (0..<map.cols).contains(c),
            starts.contains(r * map.cols + c) else { continue }
          supported.append(r * map.cols + c)
          partners.append(i)
        }
        let why = "\(person.name) must be \(pair.1) of \(people[b].name). Keep only squares where both people fit."
        filters[person.key, default: []].append(Filter(reason: why, cells: supported))
        filters[people[b].key, default: []].append(Filter(reason: why, cells: partners))
        continue
      }
      guard let m = clue.wholeMatch(of: #/(?:he|she) was (?:exactly )?(\w+) (rows?|columns?) (north|south|east|west) of (.+)/#),
        let n = CaseRules.number(String(m.1)), n > 0 else { continue }
      let targets = names.indices.filter { names[$0] == m.4 }
      let row = m.2.hasPrefix("row")
      guard targets.count == 1, let b = targets.first, b != a,
        row == (m.3 == "north" || m.3 == "south"), n < (row ? map.rows : map.cols) else { continue }
      let delta = (m.3 == "south" || m.3 == "east") ? n : -n
      func axis(_ i: Int) -> Int { row ? i / map.cols : i % map.cols }
      let lines = domains.map { Set($0.map(axis)) }
      let unit = row ? "row" : "column"
      var reason = "\(person.name) must be \(n) \(unit)\(n == 1 ? "" : "s") \(m.3) of \(people[b].name)."
      var possible = Set<Int>()
      for start in lines[b].sorted() where lines[a].contains(start + delta) {
        let pair: Set<Int> = [start, start + delta]
        if let k = people.indices.first(where: { $0 != a && $0 != b && !lines[$0].isEmpty && lines[$0].isSubset(of: pair) }) {
          let needed = lines[k].sorted().map { "\(unit) \($0 + 1)" }.joined(separator: " or ")
          reason += " \(people[k].name) needs \(needed)."
          reason += " If \(people[b].name) takes \(unit) \(start + 1), \(person.name) takes \(unit) \(start + delta + 1), leaving no \(unit) for \(people[k].name)."
        } else {
          possible.insert(start)
        }
      }
      for k in [a,b] {
        let choices = domains[k].filter { possible.contains(axis($0) - (k == a ? delta : 0)) }
        filters[people[k].key, default: []].append(Filter(reason: reason, cells: choices))
      }
    }
  }

  private struct RoomLine {
    let line: String
    let room: String
    let reason: String
    let removed: Set<Int>
  }

  // Require verified room boundaries. Only placements and physical obstacles
  // consume lines here, never pencil marks, shapes or manual crosses.
  private static func roomLines(_ game: Puzzle, map: MapBoard, regions: [Region],
    occupied: [Int], open: [Int]) -> [RoomLine] {
    var lines = [RoomLine]()
    for region in regions where region.cells.isDisjoint(with: occupied) {
      let spots = open.filter(region.cells.contains)
      guard let first = spots.first else { continue }
      for row in [true, false] {
        func axis(_ i: Int) -> Int { row ? i / map.cols : i % map.cols }
        guard spots.allSatisfy({ axis($0) == axis(first) }) else { continue }
        let removed = Set(open.filter { axis($0) == axis(first) && !region.cells.contains($0) })
        guard !removed.isEmpty else { continue }
        let line = "\(row ? "row" : "column") \(axis(first) + 1)"
        let used = occupied.compactMap { i -> String? in
          guard (row ? region.rows : region.columns).contains(axis(i)),
            let person = game.people.first(where: { $0.key == map.cells[i].placed }) else { return nil }
          return "\(person.name) uses \(row ? "row" : "column") \(axis(i) + 1)."
        }
        let reason = (["Every room needs someone."] + used +
          ["The only space left in the \(region.name) is in \(line). Nobody outside it can use that \(row ? "row" : "column")."]).joined(separator: " ")
        lines.append(RoomLine(line: line, room: region.name, reason: reason, removed: removed))
      }
    }
    return lines
  }

  private struct Region {
    let name: String
    let cells: Set<Int>
    let rows: Set<Int>
    let columns: Set<Int>

    // Only rely on the room count if labels and connected areas agree.
    static func verified(_ map: MapBoard, playable: [Int], links: CaseRules.AreaLinks) -> [Region] {
      var remaining = Set(map.cells.indices.filter { map.cells[$0].feature != .outside })
      var result = [Region]()
      for label in map.labels ?? [] {
        let i = map.labelCell(label)
        if links.repeated.contains(i) { continue }
        guard !label.unknown, remaining.contains(i) else { return [] }
        let cells = links.room(map, i)
        remaining.subtract(cells)
        let spots = cells.intersection(playable)
        guard !spots.isEmpty else { return [] }
        result.append(Region(name: label.text.capitalized, cells: cells,
          rows: Set(spots.map { $0 / map.cols }), columns: Set(spots.map { $0 % map.cols })))
      }
      return remaining.isEmpty ? result : []
    }
  }

  private static func location(_ text: String, person: Person, regions: [Region],
    map: MapBoard, playable: [Int]) -> Filter? {
    if let m = text.wholeMatch(of: #/(?:he|she) was (?:either )?(in .+ or .+)/#),
      let (a, b) = CaseRules.lineAlternatives(String(m.1)),
      let left = location("he was " + a, person: person, regions: [], map: map, playable: playable),
      let right = location("he was " + b, person: person, regions: [], map: map, playable: playable) {
      return Filter(reason: "\(person.name) must be \(a) or \(b).", cells: left.cells + right.cells)
    }
    if let m = text.wholeMatch(of: #/(?:he|she) was in the (.+) (row|column)/#) {
      let row = m.2 == "row", size = row ? map.rows : map.cols
      let word = String(m.1)
      let first = word == (row ? "top" : "leftmost")
      let last = word == "last" || word == (row ? "bottom" : "rightmost")
      guard let n = first ? 1 : last ? size : (CaseRules.ordinals[word] ?? CaseRules.number(word)),
        (1...size).contains(n) else { return nil }
      return Filter(reason: "\(person.name) needs \(m.2) \(n). Which squares in that line are still possible?",
        cells: playable.filter { (row ? $0 / map.cols : $0 % map.cols) == n - 1 })
    }
    guard !regions.isEmpty, let m = text.wholeMatch(of: #/(?:he|she) was in (?:the )?(.+)/#) else { return nil }
    var found = [Region]()
    for phrase in m.1.components(separatedBy: " or in the ") {
      let short = phrase.wholeMatch(of: #/(.+) (?:area|aisle|section)/#).map { String($0.1) }
      let matches = regions.filter {
        let name = CaseRules.normalized($0.name)
        return name == phrase || name == short
      }
      guard matches.count == 1 else { return nil }
      found.append(matches[0])
    }
    let names = found.map(\.name).joined(separator: " or ")
    return Filter(reason: "Look in \(names) for \(person.name). Which squares survive the other clues?",
      cells: playable.filter { i in found.contains { $0.cells.contains(i) } })
  }

  static func requiresEveryRoom(_ game: Puzzle, rules: CaseRules) -> Bool {
    !rules.ships && rules.emptyArea == nil && rules.emptyRooms == 0
      && (rules.areaLinks.declaration != nil || (!game.rules.localizedCaseInsensitiveContains("single room")
        && !game.rules.localizedCaseInsensitiveContains("single area")))
  }

  // A group needs one distinct row and column per person. If it would
  // consume every line available to another required room, it cannot fit.
  private static func groupDeductions(_ game: Puzzle, map: MapBoard, regions: [Region],
    domains: [[Int]], noEmpty: Bool, filters: inout [String: [Filter]]) {
    guard !regions.isEmpty else { return }
    for (index, owner) in game.people.enumerated() {
      let clue = CaseRules.normalized(owner.clue)
      guard clue.wholeMatch(of: #/there was another man and (?:a )?woman in (?:his|her|their) (?:room|area)/#) != nil
        || clue.wholeMatch(of: #/(?:he|she) was with a man and a woman/#) != nil else { continue }
      let count = 3
      var proof = ["\(owner.name) needs two companions. Look for a room with at least three rows and three columns."]
      let options = regions.filter { region in
        guard region.rows.count >= count, region.columns.count >= count else { return false }
        if noEmpty {
          for other in regions where other.cells != region.cells {
            for (axis, lines, needed) in [("columns", region.columns, other.columns), ("rows", region.rows, other.rows)] {
              if lines.count == count && needed.isSubset(of: lines) {
                let list = lines.sorted().map { String($0 + 1) }.joined(separator: ", ")
                if lines == needed {
                  let names = [region.name, other.name].sorted().joined(separator: " and ")
                  let step = "\(names) share \(axis) \(list). Filling all three in either room would break the no-empty-room rule."
                  if !proof.contains(step) { proof.append(step) }
                } else {
                  proof.append("Using \(axis) \(list) in \(region.name) would leave \(other.name) empty.")
                }
                return false
              }
            }
          }
        }
        return true
      }
      guard options.count == 1, let region = options.first else { continue }
      let reason = proof.joined(separator: " ") + " Only \(region.name) fits."
      let positions = domains[index].filter(region.cells.contains)
      guard !positions.isEmpty else { continue }
      filters[owner.key, default: []].append(Filter(reason: reason, cells: positions))
      let victimPair = game.people.filter {
        $0.victim == true && CaseRules.normalized($0.clue).hasSuffix("alone with the murderer")
      }
      let full = region.rows.count == count || region.columns.count == count
      guard full, victimPair.count == 1 else { continue }
      // Three rows or columns cap the room at exactly three occupants.
      let forced = game.people.indices.filter {
        $0 != index && !domains[$0].isEmpty && region.cells.isSuperset(of: domains[$0])
      }
      guard forced.count == 1, let member = forced.first,
        let gender = game.people[member].cluePronoun else { continue }
      let otherGender = gender == "she" ? "he" : "she"
      let others = game.people.indices.filter { i in
        let p = game.people[i]
        return i != index && i != member && p.victim != true &&
          (p.cluePronoun == nil || p.cluePronoun == otherGender) && !region.cells.isDisjoint(with: domains[i])
      }
      guard others.count == 1, let other = others.first else { continue }
      let names = [owner.name, game.people[member].name, game.people[other].name]
      let group = names.joined(separator: ", ")
      let axis = region.rows.count == count ? "rows" : "columns"
      let lines = (axis == "rows" ? region.rows : region.columns).sorted().map { String($0 + 1) }.joined(separator: ", ")
      let detail = "\(game.people[member].name) must be in \(region.name). The victim needs a separate pair. Of the other \(otherGender == "he" ? "men" : "women"), only \(game.people[other].name) can be there. Reserve \(axis) \(lines) for \(group)."
      filters[owner.key]?.removeLast()
      for (i, person) in game.people.enumerated() {
        let inside = [index, member, other].contains(i)
        let allowed = domains[i].filter { j in
          if inside { return region.cells.contains(j) }
          return !region.cells.contains(j) && (region.rows.count != count || !region.rows.contains(j / map.cols))
            && (region.columns.count != count || !region.columns.contains(j % map.cols))
        }
        let why = i == index ? reason + "\n\n" + detail : "Only \(region.name) fits \(owner.name)’s group. " + detail
        filters[person.key, default: []].append(Filter(reason: why, cells: allowed, exclusionOnly: !inside))
      }
    }
  }
}

extension ClueHint {
  // A companion clue restricts both cards. First narrow the speaker's rooms.
  // Then match each witness against their own clue, including other room needs.
  private static func companionWitnesses(_ game: Puzzle, map: MapBoard, regions: [Region],
    rules: CaseRules, domains: [[Int]], filters: inout [String: [Filter]]) {
    guard !regions.isEmpty, !rules.ships else { return }
    let people = game.people
    let objects = ClueObjects(game)
    let spans = map.objectSpans(parade: game.paradeFloats)
    var area = [Int: Int]()
    for (r, region) in regions.enumerated() { for i in region.cells { area[i] = r } }
    var solo = Set<Int>()
    var needs = [(owner: Int, role: String, condition: String, cells: Set<Int>)]()
    let playable = map.cells.indices.filter { !rules.blocks(map.cells[$0].feature) }
    for (k, person) in people.enumerated() {
      for line in CaseRules.ownerSentences(person.clue) {
        if line.wholeMatch(of: #/(?:he|she|they) (?:was|were) alone(?: in (?:the|his|her|their) [a-z ]+)?/#) != nil,
          !line.contains(" with ") { solo.insert(k) }
        let other = line.wholeMatch(of: #/there was (?:another )?(man|woman|person|someone else) in (?:his|her|their) (?:room|area) (?:who was )?(.+)/#)
        let shared = line.wholeMatch(of: #/(?:he|she) was in (?:a room|an area) with someone (?:who was )?(.+)/#)
        let observation = line.wholeMatch(of: #/someone else in (?:his|her|their) (?:room|area) was (.+)/#)
        guard let raw = other?.2 ?? shared?.1 ?? observation?.1 else { continue }
        let condition = String(raw)
        let role = other?.1 == "woman" ? "woman" : other?.1 == "man" ? "man" : "person"
        let cells: [Int]
        if condition == "in a corner" {
          cells = playable.filter { i in
            guard let r = area[i] else { return false }
            return PortraitReview.corner(map, i, regions[r].cells)
          }
        } else if let rule = ObjectConstraint(condition, objects: objects, boards: [map]),
          !rule.negative, !rule.exclusive {
          cells = playable.filter { rule.allows($0, on: map, spans: spans, rules: rules) }
        } else { continue }
        guard !cells.isEmpty else { continue }
        needs.append((k, role, condition.replacingOccurrences(of: #"\btv\b"#, with: "TV", options: .regularExpression), Set(cells)))
      }
    }
    guard !needs.isEmpty else { return }
    var possible = domains
    for _ in 0..<2 {
      let before = possible
      for need in needs {
        let k = need.owner, owner = people[k]
        let pronoun = need.role == "man" ? "he" : need.role == "woman" ? "she" : nil
        let eligible = people.indices.filter { j in
          j != k && !solo.contains(j) && (pronoun == nil || people[j].cluePronoun == nil || people[j].cluePronoun == pronoun)
        }
        var witnesses = [Int: Set<Int>]()
        var supported = Set<Int>()
        for j in eligible {
          for square in before[j] where need.cells.contains(square) {
            for i in before[k] where area[i] == area[square] && i / map.cols != square / map.cols && i % map.cols != square % map.cols {
              witnesses[j, default: []].insert(square)
              supported.insert(i)
            }
          }
        }
        guard !supported.isEmpty else { continue }
        let premise = "\(owner.name) needs another \(need.role) \(need.condition) in the same room."
        // One unavoidable witness square reserves its row and column even
        // before we know the person's name. Partial notes do not prove this.
        if game.placed.contains(owner.key), let position = domains[k].first, let r = area[position] {
          let squares = Set(witnesses.values.flatMap { $0 })
          if squares.count == 1, let fixed = squares.first, map.cells[fixed].placed == nil {
            let row = fixed / map.cols, col = fixed % map.cols
            let why = "\(premise) In the \(regions[r].name), only R\(row + 1)C\(col + 1) is available for that companion. That square takes row \(row + 1) and column \(col + 1)."
            for j in people.indices where j != k && !game.placed.contains(people[j].key) {
              let available = possible[j].filter { i in
                i == fixed ? witnesses[j] != nil : i / map.cols != row && i % map.cols != col
              }
              guard !available.isEmpty, available.count < possible[j].count else { continue }
              possible[j] = available
              filters[people[j].key, default: []].append(Filter(reason: why, cells: available, exclusionOnly: true))
            }
          }
        }
        var steps = [premise]
        let candidateRooms = Set(need.cells.compactMap { area[$0] })
        for j in solo.sorted() {
          guard let i = domains[j].first, let r = area[i], candidateRooms.contains(r),
            domains[j].allSatisfy({ area[$0] == r }) else { continue }
          steps.append("\(people[j].name) must be alone in the \(regions[r].name). Rule out that room.")
        }
        let places = regions.indices.filter { !regions[$0].cells.isDisjoint(with: supported) }
        if places.count == 1, let r = places.first {
          steps.append("Only the \(regions[r].name) fits. The two people need different rows and columns.")
        }
        let reason = steps.joined(separator: " ")
        let narrowed = possible[k].filter(supported.contains)
        guard !narrowed.isEmpty else { continue }
        var filter = Filter(reason: reason, cells: narrowed)
        if witnesses.count == 1, let (j, cells) = witnesses.first, cells.count == 1, let i = cells.first,
          !game.placed.contains(people[j].key), !game.placed.contains(owner.key),
          domains[j].count > 1, let r = area[i] {
          let marked = map.cells[i].placed.map(symbols.contains) == true
          let prompt = marked ? "Which \(need.role) could use the square you marked in the \(regions[r].name)?" :
            "Which \(need.role) could use the remaining square in the \(regions[r].name)?"
          var evidence = [prompt]
          for n in eligible where n != j {
            if let constraint = needs.first(where: { $0.owner == n && $0.cells.isDisjoint(with: regions[r].cells) }) {
              evidence.append("\(people[n].name) needs someone \(constraint.condition), which is impossible there.")
            } else if let text = filters[people[n].key]?.first(where: { !$0.cells.contains(i) })?.reason {
              evidence.append(text)
            } else {
              evidence.append("Check \(people[n].name)’s clue against this square.")
            }
          }
          let square = "R\(i / map.cols + 1)C\(i % map.cols + 1)"
          let clear = map.cells[i].excluded ? "Clear the × at \(square). " : ""
          filter.connection = ClueHint(action: .place(people[j].key, i),
            title: "Who could share \(owner.name)’s room?",
            focus: ([premise] + steps.dropFirst().filter { !$0.hasPrefix("Only the ") }
              + ["Which matching squares are left?"]).joined(separator: " "),
            explanation: "Only \(people[j].name) fits both clues. \(clear)\(marked ? "Replace the marker with" : "Place") \(people[j].key) at \(square).",
            followUp: evidence.joined(separator: " "))
        }
        if possible[k].count != narrowed.count || filter.connection != nil {
          filters[owner.key, default: []].append(filter)
          possible[k] = narrowed
        }
      }
    }
  }
}

extension ClueHint {
  // Try taking both lines at a crossing. A required person, room or line
  // must retain a square. Two distinct occupants cannot share a forced line.
  // Notes and manual crosses affect which hint to show, never the proof.
  private static func crossingPressure(_ game: Puzzle, map: MapBoard, lists: [Options],
    regions: [Region], rules: CaseRules, occupied: [Int]) -> ClueHint? {
    guard lists.count >= 2, lists.count + occupied.count == game.placementTarget,
      lists.allSatisfy({ !$0.choices.isEmpty }) else { return nil }
    let possible = Set(lists.flatMap(\.choices)).sorted()
    func square(_ i: Int) -> String { "R\(i / map.cols + 1)C\(i % map.cols + 1)" }
    struct Need {
      let name: String
      let cells: [Int]
      var person = false
    }
    var needs = lists.map { Need(name: $0.person.name, cells: $0.choices, person: true) }
    if requiresEveryRoom(game, rules: rules) {
      for room in regions where room.cells.isDisjoint(with: occupied) {
        needs.append(Need(name: "someone in the \(room.name)", cells: possible.filter(room.cells.contains)))
      }
    }
    for row in [true, false] where game.placementTarget == (row ? map.rows : map.cols) {
      let axis = row ? "row" : "column"
      func line(_ i: Int) -> Int { row ? i / map.cols : i % map.cols }
      for n in 0..<game.placementTarget where !occupied.contains(where: { line($0) == n }) {
        needs.append(Need(name: "someone in \(axis) \(n + 1)", cells: possible.filter { line($0) == n }))
      }
    }
    guard !needs.contains(where: { $0.cells.isEmpty }) else { return nil }
    // Prefer a simple direct contradiction to one that needs two separate clues.
    var pair: (i: Int, a: Need, b: Need, line: String, count: Int)?
    var direct: (i: Int, a: Need)?
    for i in possible where !map.cells[i].excluded && map.cells[i].placed == nil {
      let r = i / map.cols, c = i % map.cols
      var locked = [Int: [(Need, [Int])]]()
      for need in needs where !need.cells.contains(i) {
        let rest = need.cells.filter { $0 / map.cols != r && $0 % map.cols != c }
        guard let first = rest.first else {
          if need.cells.count <= 6 && need.cells.count < (direct?.a.cells.count ?? .max) { direct = (i, need) }
          continue
        }
        for row in [true, false] {
          func line(_ j: Int) -> Int { row ? j / map.cols : j % map.cols }
          let n = line(first), key = row ? n : map.rows + n
          guard rest.allSatisfy({ line($0) == n }) else { continue }
          for (other, positions) in locked[key, default: []] {
            let count = other.cells.count + need.cells.count
            guard count <= 10, count < (pair?.count ?? .max),
              positions.count + rest.count < count,
              (other.person && need.person) || Set(positions).isDisjoint(with: rest) else { continue }
            pair = (i, other, need, "\(row ? "row" : "column") \(n + 1)", count)
          }
          locked[key, default: []].append((need, rest))
        }
      }
    }
    func options(_ need: Need) -> String {
      need.cells.sorted().map(square).formatted(.list(type: .or))
    }
    if let (i, need) = direct {
      return ClueHint(action: .cross([i]), title: "What would a placement at \(square(i)) block?",
        focus: "You still need \(need.name). The options are \(options(need)). Trace the row and column through \(square(i)).",
        explanation: "Those lines take away every option for \(need.name). Cross off \(square(i)).")
    }
    guard let (i, a, b, line, _) = pair else { return nil }
    return ClueHint(action: .cross([i]), title: "Could anyone use \(square(i)) without causing a clash?",
      focus: "You need \(a.name) at \(options(a)) and \(b.name) at \(options(b)). Imagine taking row \(i / map.cols + 1) and column \(i % map.cols + 1). Where would each go?",
      explanation: "That forces two different people into \(line), which can hold only one. Cross off \(square(i)).")
  }
}
