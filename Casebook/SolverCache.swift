// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

extension Puzzle {
  var solverInput: Puzzle {
    var input = definition
    input.title = ""
    input.sourceTitle = nil
    input.grouping = nil
    input.pages = []
    for i in input.boards.indices {
      input.boards[i].checkedObjects = nil
      input.boards[i].checkedMarkers = nil
      input.boards[i].manuallyEdited = nil
    }
    return input
  }
}

#if os(iOS)
import UIKit
#endif

actor SolverCache {
  enum Power: String {
    case library, pluggedIn, battery, low
    var seconds: Int {
      switch self {
      case .library, .low: return 3
      case .battery: return 7
      case .pluggedIn: return 120
      }
    }
    @MainActor static var current: Power {
      if ProcessInfo.processInfo.isLowPowerModeEnabled { return .low }
      #if os(iOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        switch UIDevice.current.batteryState {
        case .charging, .full: return .pluggedIn
        default: return .battery
        }
      #else
        return .library
      #endif
    }
  }

  static let shared = SolverCache(benchmark: CommandLine.arguments.contains("--solver-benchmark"),
    arguments: CommandLine.arguments)
  typealias Result = PuzzleSolver.Solutions
  private struct Stored: Codable {
    let key: String
    let result: Result
  }
  private struct Job {
    let key: String
    var game: Puzzle
    var queued = ContinuousClock.now
    var retry = false
  }
  private let directory: URL?
  private let benchmark: Bool
  private let benchmarkKeys: Set<String>
  private let quickSeconds: Int
  private let solve: @Sendable (Puzzle, Duration) async -> Result?
  private var waiting = [String: [CheckedContinuation<Result?, Never>]]()
  private var destinations = [String: Set<URL>]()
  private var queue = [Job]()
  private var retries = [Job]()
  private var running = [String: Task<Void, Never>]()
  private var budgets = [String: Int]()
  private var current: String?
  private var power: Power = .library
  private var batch: Bool { benchmark && power == .library }
  private var preparing = 0
  private var finished = [String: Result]()
  private var lastBudget = [String: Int]()
  private var skipped = Set<String>()
  private var attempted = Set<String>()
  #if os(macOS)
  private var watcher: DispatchSourceFileSystemObject?
  private var paused = false
  private var quickSelection = Set<String>()
  private var catalog = [String: Puzzle]()
  private var interrupted = Set<String>()
  private var probes = [Job]()
  private var probeSeconds = 3
  private var probeTask: Task<Void, Never>?
  private var probeKey: String?
  private var probeResults = [String]()
  private var retryBudget = 120
  private var quickBudget = 3
  private var preferred = [String]()
  private var started = [String: ContinuousClock.Instant]()
  private var labels = [String: String]()
  private var caseKeys = [UUID: String]()
  enum Indicator: String {
    case waiting = "Not tried"
    case skipped = "Skipped or unsupported"
    case running = "Solving"
    case retry = "Waiting for a longer retry"
    case solved = "Solved"
    case review = "Needs manual review"
    case failed = "Search ended without a verified solution"
  }
  func indicators() -> [UUID: Indicator] {
    let queued = Set(retries.map(\.key))
    return caseKeys.mapValues { key in
      if running[key] != nil { return .running }
      if queued.contains(key) { return .retry }
      if let result = finished[key] {
        if !result.reusable { return .failed }
        return result.needsReview ? .review : .solved
      }
      return skipped.contains(key) ? .skipped : .waiting
    }
  }
  #endif

  init(directory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
    .appendingPathComponent("net.valdemar.casebook/Solutions", isDirectory: true),
    benchmark: Bool = false, arguments: [String] = [],
    solve: @escaping @Sendable (Puzzle, Duration) async -> Result? = { PuzzleSolver.solve($0, duration: $1) }) {
    self.directory = directory
    self.benchmark = benchmark
    #if os(macOS)
    paused = !benchmark && arguments.contains("--solver-paused")
    #endif
    func value(_ prefix: String) -> String? {
      guard benchmark, let arg = arguments.first(where: { $0.hasPrefix(prefix) }) else { return nil }
      return String(arg.dropFirst(prefix.count))
    }
    benchmarkKeys = Set((value("--solver-keys=") ?? "").split(separator: ",").map(String.init))
    quickSeconds = min(60, max(1, Int(value("--solver-seconds=") ?? "") ?? 3))
    self.solve = solve
  }

  static func key(_ game: Puzzle) throws -> String {
    let digest = SHA256.hash(data: try game.solverInput.saveData())
    // Earlier builds could save layouts without checking these room clues.
    // Keep unrelated saved answers valid across this grammar change.
    let roomRule = game.people.contains { person in
      let text = CaseRules.normalized(person.clue)
      return text.contains("no one in ") || text.contains("nobody in ") || text.contains("no person in ")
        || text.contains(" s rooms") || text.contains(" s areas") || text.contains(" s regions")
        || text.contains("farthest ") || text.contains("furthest ") || text.contains("most person")
        || text.contains("in his room he ") || text.contains("in her room she ")
    }
    let changedClue = game.people.contains { person in
      let text = CaseRules.normalized(person.clue)
      return text.contains("a man was on ") || text.contains("a woman was on ") || CaseRules.expanded(person.clue) != person.clue || text.contains("vase")
        || text.hasPrefix("high priest ") || text.contains("the one she wasn t in")
        || text.contains("the one he wasn t in") || text.contains("the one she was not in")
        || text.contains("the one he was not in") || text.contains("both at sea or both on land")
        || text.contains("both on land or both at sea") || text.contains("either ") && text.contains(" or ") && text.contains(" was on ")
        || text.contains(" of her") && text.contains(" was sitting ") || text.contains(" of him") && text.contains(" was sitting ")
    }
    let changedRule = game.paradeFloats || game.rules.localizedCaseInsensitiveContains("vase")
      || (game.rules.contains(",") && game.rules.localizedCaseInsensitiveContains("be occupied"))
    let revised = Frigate(game) != nil || game.rules.localizedCaseInsensitiveContains("towel")
      || game.people.contains { person in
        let text = CaseRules.normalized(person.clue)
        return text.contains("towel") || (text.hasPrefix("there ") &&
          (text.contains(" of her") || text.contains(" of him")) && person.cluePronoun != nil)
      }
    let updated = game.people.contains { person in
      let text = CaseRules.normalized(person.clue)
      return text.contains("beside an empty room") || text.contains("directly beside an empty area")
        || text.contains("and was beside an empty area")
        || text.firstMatch(of: #/\bthe \w+(?: \w+)? was a (?:man|woman)\b/#) != nil
    }
    let terrain = game.people.contains { $0.clue.localizedCaseInsensitiveContains("at sea")
      || $0.clue.localizedCaseInsensitiveContains("on land") }
    let clarified = game.people.contains {
      let text = CaseRules.normalized($0.clue)
      return text.wholeMatch(of: CaseRules.sharedOpening) != nil
        || text.wholeMatch(of: CaseRules.roomLineCompanion) != nil || text.wholeMatch(of: CaseRules.sharedObject) != nil
        || CaseRules.OpeningCompanion(text) != nil || text.contains("in another area") || text.contains("in another room") || text.contains("in a different area")
        || text.contains("they were in the same room") || text.contains("they were in the same area")
        || (text.contains("was in the ") && text.contains(" alone with a "))
    }
    let carpetRule = game.people.contains { CaseRules.normalized($0.clue).wholeMatch(of: CaseRules.unusedCarpet) != nil }
    let version = carpetRule ? "v9-" : clarified ? "v8-" : terrain ? "v7-" : updated ? "v6-" : revised ? "v5-" : (changedClue || changedRule ? "v4-" : (roomRule ? "v3-" : "v2-"))
    let modal = game.people.contains {
      let clue = CaseRules.normalized($0.clue)
      return clue.contains("must be ") || clue.contains("cannot be ") || clue.contains("must not be ")
    }
    return (modal ? "v10-" : version) + digest.map { String(format: "%02x", $0) }.joined()
  }

  private func valid(_ result: Result, for game: Puzzle) -> Bool {
    guard result.reusable else { return false }
    if let panel = GamerPortraits(game) {
      guard let letters = result.portraitLetters, result.exhaustive, !result.needsReview, result.layouts.count == 1,
        Set(letters.keys) == Set(game.people.map(\.key)), Set(letters.values) == Set(panel.traits.keys) else { return false }
    } else if result.portraitLetters != nil { return false }
    if let variants = PuzzleVariants(game) {
      guard let choice = result.variantChoice, (0..<variants.count).contains(choice), !result.needsReview,
        !variants.requiresSinglePlacement || result.layouts.count == 1 else { return false }
    } else if result.variantChoice != nil { return false }
    if let ship = Frigate(game) {
      guard let origins = result.shipOrigins, origins.count == (result.adopted == nil ? result.layouts.count : 1),
        origins.allSatisfy(ship.origins.contains) else { return false }
    } else if result.shipOrigins != nil { return false }
    if !result.needsReview {
      var roster = game
      if let spots = result.selected ?? result.adopted, game.suspectPool != nil {
        roster.people.removeAll { spots[$0.key] == nil }
      }
      if result.portraitLetters == nil && PortraitReview(roster).reminder != nil { return false }
    }
    if let spots = result.selected ?? result.adopted {
      guard result.exhaustive == (result.selected != nil), spots.count == game.placementTarget else { return false }
      if let pool = game.suspectPool {
        guard pool.required.isSubset(of: spots.keys), Set(spots.values).count == pool.count else { return false }
      } else if result.selected != nil { return false }
      return spots.allSatisfy { key, spot in
        game.people.contains { $0.key == key } && game.boards.indices.contains(spot.board)
          && game.boards[spot.board].cells.indices.contains(spot.cell)
      }
    }
    guard !game.boards.isEmpty, game.boards.allSatisfy({ $0.cols > 0 }),
      result.layouts.count < PuzzleSolver.layoutLimit else { return false }
    let index = PuzzleSolver.GridIndex(game.boards)
    return result.layouts.allSatisfy { cells in
      cells.count == game.people.count && cells.allSatisfy({ index.spots[$0] != nil })
        && Set(cells.map { $0 / index.cols }).count == cells.count
        && Set(cells.map { $0 % index.cols }).count == cells.count
    }
  }

  private func publish(_ result: Result, key: String, id: UUID, to folder: URL) {
    if let data = LibraryPackage.solution(id, in: folder),
      let stored = try? JSONDecoder().decode(Stored.self, from: data), stored.key == key,
      stored.result.reusable, result.needsReview || (!stored.result.needsReview && stored.result.variantChoice == result.variantChoice) { return }
    guard let data = try? JSONEncoder().encode(Stored(key: key, result: result)) else { return }
    try? LibraryPackage.storeSolution(data, for: id, in: folder) { (try? Self.key($0)) == key }
  }

  func prepareLibrary(current: Puzzle, library: [Puzzle], power: Power = .library, folder: URL? = nil) async {
    #if os(macOS)
    if self === SolverCache.shared { listenForCommands() }
    catalog.removeAll()
    if power != .library { probes.removeAll(); probeTask?.cancel() }
    #endif
    preparing += 1
    defer { preparing -= 1; start() }
    self.power = power
    prepare(current, priority: true, folder: folder)
    restrictWork()
    if batch {
      if !benchmarkKeys.isEmpty {
        for game in library where game.id != current.id && batch {
          prepare(game)
          await Task.yield()
        }
        return
      }
      // A reproducible spread across books. Run one cold quick pass per case.
      let sorted = library.filter { $0.id != current.id }.sorted {
        ($0.sampleKey ?? $0.id.uuidString) < ($1.sampleKey ?? $1.id.uuidString)
      }
      let count = min(36, sorted.count)
      for i in 0..<count where batch {
        prepare(sorted[i * sorted.count / count])
        await Task.yield()
      }
      return
    }
    for game in library where game.id != current.id {
      guard self.power == .library else { break }
      prepare(game, folder: folder)
      await Task.yield()
    }
  }

  // Only the desktop library queue keeps working after navigation.
  private func restrictWork() {
    guard power != .library else { return }
    for (key, task) in running where key != current || (!benchmark && (budgets[key] ?? 0) > power.seconds) {
      task.cancel()
    }
    let keep = current
    let dropped = queue.filter { $0.key != keep } + retries
    queue.removeAll { $0.key != keep }
    retries.removeAll()
    finished = finished.filter { $0.key == keep }
    for job in dropped { notify(job.key, nil) }
  }

  @discardableResult
  func prepare(_ game: Puzzle, priority: Bool = false, folder: URL? = nil) -> String? {
    let definition = game.solverInput
    let fingerprint = definition.boards.isEmpty || definition.people.isEmpty ? nil : try? Self.key(definition)
    #if os(macOS)
    caseKeys[game.id] = fingerprint
    if let key = fingerprint, !benchmark {
      catalog[key] = definition
      labels[key] = game.sampleKey ?? String(key.prefix(19))
    }
    #endif
    if priority {
      current = fingerprint
      restrictWork()
    } else if power != .library { return nil }
    guard let key = fingerprint,
      benchmarkKeys.isEmpty || benchmarkKeys.contains(String(key.prefix(19))) else { return nil }
    if definition.skipAutomaticSolve {
      if skipped.insert(key).inserted {
        let job = Job(key: key, game: definition)
        record(job, start: job.queued, outcome: "skipped")
      }
      return nil
    }
    let adopt = !benchmark && game.readyToCheck
    if let result = finished[key] {
      if result.reusable {
        if !benchmark, let folder { publish(result, key: key, id: game.id, to: folder) }
        return key
      }
      if benchmark || !priority || (!adopt && power != .library && (lastBudget[key] ?? 0) >= power.seconds) { return key }
      finished[key] = nil
    }
    if waiting[key] == nil {
      let job = Job(key: key, game: adopt ? game : definition)
      if !benchmark, let folder, let data = LibraryPackage.solution(game.id, in: folder),
        let stored = try? JSONDecoder().decode(Stored.self, from: data), stored.key == key,
        valid(stored.result, for: definition) {
        finished[key] = stored.result
        record(job, start: job.queued, outcome: "library")
        return key
      }
      if !benchmark, let file = directory?.appendingPathComponent(key + ".json"),
        let data = try? Data(contentsOf: file),
        let cached = try? JSONDecoder().decode(Result.self, from: data), valid(cached, for: definition) {
        finished[key] = cached
        if let folder { publish(cached, key: key, id: game.id, to: folder) }
        record(job, start: job.queued, outcome: "cached")
        return key
      }
      if !adopt && (skipped.contains(key) || (power == .low && attempted.contains(key))) { return nil }
      waiting[key] = []
      queue.append(job)
    }
    if !benchmark, let folder { destinations[key, default: []].insert(folder) }
    if priority || (adopt && waiting[key]?.isEmpty == false) {
      if let i = queue.firstIndex(where: { $0.key == key }) {
        var job = queue.remove(at: i)
        if adopt { job.game = game }
        queue.insert(job, at: 0)
      } else if let i = retries.firstIndex(where: { $0.key == key }) {
        var job = retries.remove(at: i)
        if adopt { job.game = game; job.retry = false; queue.insert(job, at: 0) }
        else { retries.insert(job, at: 0) }
      }
    }
    start()
    return key
  }

  func solutions(for game: Puzzle, power: Power = .library, folder: URL? = nil) async -> Result? {
    guard !Task.isCancelled else { return nil }
    self.power = power
    guard let key = prepare(game, priority: true, folder: folder) else { return nil }
    if let result = finished[key] { return result }
    return await withCheckedContinuation { waiting[key, default: []].append($0) }
  }

  private func start() {
    #if os(macOS)
    if probeTask != nil { return }
    if paused && power == .library && quickSelection.isEmpty {
      if running.isEmpty && !probes.isEmpty { startProbe() }
      return
    }
    #endif
    while running.count < (power == .library && !benchmark ? 2 : 1) {
      #if os(macOS)
      // While paused, only explicitly selected quick jobs may run. Leave retries queued.
      if paused && power == .library {
        guard let index = queue.firstIndex(where: { quickSelection.contains($0.key) }) else {
          quickSelection.removeAll()
          return
        }
        queue.swapAt(0, index)
        quickSelection.remove(queue[0].key)
      }
      #endif
      let job: Job
      if !queue.isEmpty { job = queue.removeFirst() }
      else {
        guard preparing == 0, running.isEmpty, !retries.isEmpty, power == .library else { return }
        job = retries.removeFirst()
      }
      attempted.insert(job.key)
      var seconds = benchmark && power != .low ? quickSeconds : job.retry ? 120 : power.seconds
      #if os(macOS)
      if !benchmark && power == .library { seconds = job.retry ? retryBudget : quickBudget }
      started[job.key] = .now
      #endif
      let variants = PuzzleVariants(job.game)
      if variants != nil { seconds = min(seconds, power == .pluggedIn ? 7 : power.seconds) }
      let duration = Duration.seconds(seconds) / (power == .low ? (variants?.count ?? 1) : 1)
      budgets[job.key] = seconds
      running[job.key] = Task.detached(priority: .background) { [solve, directory, benchmark, seconds] in
        let start = ContinuousClock.now
        let result: Result?
        if let saved = Result.saved(job.game) { result = saved }
        else { result = await solve(job.game.solverInput, duration) }
        let end = ContinuousClock.now
        if !Task.isCancelled, !benchmark, let result, result.reusable, let directory {
          try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
          try? JSONEncoder().encode(result).write(to: directory.appendingPathComponent(job.key + ".json"), options: .atomic)
        }
        await self.finish(job, result, start: start, end: end, seconds: seconds)
      }
    }
  }

  private func notify(_ key: String, _ result: Result?) {
    destinations[key] = nil
    for listener in waiting.removeValue(forKey: key) ?? [] { listener.resume(returning: result) }
  }

  private func finish(_ job: Job, _ result: Result?, start: ContinuousClock.Instant, end: ContinuousClock.Instant, seconds: Int) {
    let cancelled = running.removeValue(forKey: job.key)?.isCancelled == true
    budgets[job.key] = nil
    #if os(macOS)
    started[job.key] = nil
    #endif
    defer { self.start() }
    let capped = result?.layouts.count == PuzzleSolver.layoutLimit
    let outcome = cancelled ? "cancelled" : result == nil ? "unsupported" : result?.adopted != nil ? "adopted" :
      result?.reusable == true ? (result?.needsReview == true ? "needsReview" : "solved") :
      result?.exhaustive == true ? "noMatch" : capped ? "layoutLimit" : "limit"
    record(job, start: start, end: end, outcome: outcome, seconds: seconds)
    if cancelled {
      #if os(macOS)
      if interrupted.remove(job.key) != nil && power == .library {
        if job.retry { retries.insert(job, at: 0) } else { queue.insert(job, at: 0) }
        prioritize()
        return
      }
      #endif
      if current == job.key && power != .low {
        queue.insert(Job(key: job.key, game: job.game), at: 0)
        return
      }
      notify(job.key, nil)
      return
    }
    if outcome == "limit", !job.retry, !benchmark, PuzzleVariants(job.game) == nil, power == .library || power.seconds > seconds {
      var next = job
      next.retry = power == .library
      next.queued = .now
      if !next.retry { queue.insert(next, at: 0) }
      else if job.key == current { retries.insert(next, at: 0) } else { retries.append(next) }
      #if os(macOS)
      prioritize()
      #endif
      return
    }
    if let result {
      finished[job.key] = result
      lastBudget[job.key] = seconds
      if result.reusable {
        for folder in destinations[job.key] ?? [] {
          publish(result, key: job.key, id: job.game.id, to: folder)
        }
      }
    }
    else { skipped.insert(job.key) }
    notify(job.key, result)
  }

  private var timings: FileHandle?
  private func record(_ job: Job, start: ContinuousClock.Instant, end: ContinuousClock.Instant = .now,
    outcome: String, seconds: Int = 0, probe: Bool = false) {
    guard let root = directory?.deletingLastPathComponent() else { return }
    func ms(_ d: Duration) -> Double {
      let c = d.components
      return Double(c.seconds) * 1000 + Double(c.attoseconds) / 1e15
    }
    let entry: [String: Any] = ["key": String(job.key.prefix(19)), "power": power.rawValue,
      "finishedAt": Date().timeIntervalSince1970,
      "benchmark": benchmark || probe, "probe": probe, "retry": job.retry, "current": current == job.key, "budgetSeconds": seconds,
      "waitMS": ms(job.queued.duration(to: start)), "elapsedMS": ms(start.duration(to: end)), "outcome": outcome]
    do {
      if timings == nil {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(benchmark ? "Benchmark.jsonl" : "SolverTimings.jsonl")
        if benchmark || !FileManager.default.fileExists(atPath: url.path) {
          try Data().write(to: url, options: .atomic)
        }
        timings = try FileHandle(forWritingTo: url)
        try timings?.seekToEnd()
      }
      if let offset = try timings?.offset(), offset >= 2_000_000 {
        try timings?.truncate(atOffset: 0)
      }
      var data = try JSONSerialization.data(withJSONObject: entry)
      data.append(10)
      try timings?.write(contentsOf: data)
    } catch { /* Diagnostics must never interrupt play. */ }
  }
}

#if os(macOS)
extension SolverCache {
  private func prioritize() {
    guard !preferred.isEmpty else { return }
    func rank(_ job: Job) -> Int { preferred.firstIndex(of: job.key) ?? preferred.count }
    queue.sort { rank($0) < rank($1) }
    retries.sort { rank($0) < rank($1) }
  }

  // Run cold searches serially without adopting, caching or publishing their answers.
  private func startProbe() {
    let job = probes.removeFirst()
    let seconds = PuzzleVariants(job.game) == nil ? probeSeconds : min(3, probeSeconds)
    probeKey = job.key
    probeTask = Task.detached(priority: .utility) { [solve] in
      let start = ContinuousClock.now
      let result = await solve(job.game, .seconds(seconds))
      await self.endProbe(job, result, start, .now, seconds)
    }
  }

  private func endProbe(_ job: Job, _ result: Result?, _ startTime: ContinuousClock.Instant,
    _ end: ContinuousClock.Instant, _ seconds: Int) {
    let outcome = probeTask?.isCancelled == true ? "cancelled" : result == nil ? "unsupported" :
      result?.reusable == true ? (result?.needsReview == true ? "needsReview" : "solved") :
      result?.exhaustive == true ? "noMatch" : result?.layouts.count == PuzzleSolver.layoutLimit ? "layoutLimit" : "limit"
    record(job, start: startTime, end: end, outcome: outcome, seconds: seconds, probe: true)
    let elapsed = startTime.duration(to: end).components
    let ms = elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
    probeResults.append("\(labels[job.key] ?? String(job.key.prefix(19)))  \(outcome)  \(ms) ms")
    probeKey = nil
    probeTask = nil
    start()
  }

  private func halt() {
    quickSelection.removeAll()
    paused = true
    for (key, task) in running { interrupted.insert(key); task.cancel() }
    probes.removeAll()
    probeTask?.cancel()
  }

  // Commands select known maps only and cannot supply file paths or shell code.
  func control(_ input: String) -> String {
    let args = input.split(whereSeparator: \.isWhitespace).map(String.init)
    let pending = queue + retries
    func label(_ key: String) -> String { labels[key] ?? String(key.prefix(19)) }
    guard let command = args.first else { return "error: missing command" }
    if command != "status" && command != "list" && (benchmark || power != .library) {
      return "error: scheduling requires normal library mode"
    }
    switch (command, args.count) {
    case ("status", 1), ("list", 1): break
    case ("pause", 1): paused = true; quickSelection.removeAll()
    case ("stop", 1): halt()
    case ("catalog", 1): return catalog.keys.map { label($0) + "  " + String($0.prefix(19)) }.sorted().joined(separator: "\n")
    case ("probe", 3...):
      guard let seconds = Int(args[1]), (1...600).contains(seconds) else { return "error: expected 1–600 seconds" }
      guard probeTask == nil && probes.isEmpty else { return "error: stop the current probe first" }
      var selected = [Job]()
      for name in args.dropFirst(2) {
        let matches = catalog.keys.filter { label($0) == name || String($0.prefix(19)) == name }
        guard matches.count == 1, let key = matches.first, let game = catalog[key], !game.skipAutomaticSolve
        else { return "error: unknown, ambiguous or skipped map " + name }
        selected.append(Job(key: key, game: game))
      }
      halt()
      probeResults.removeAll()
      probes = selected
      probeSeconds = seconds
    case ("resume", 1):
      guard probeTask == nil && probes.isEmpty else { return "error: stop the current probe first" }
      quickSelection.removeAll()
      paused = false
    case ("budgets", 3):
      guard let quick = Int(args[1]), let deep = Int(args[2]),
        (1...60).contains(quick), (quick...600).contains(deep)
      else { return "error: expected quick 1–60 and retry quick–600 seconds" }
      quickBudget = quick
      retryBudget = deep
    case ("next", 2...), ("quick", 2...):
      var keys = [String]()
      for name in args.dropFirst() {
        let matches = (pending.map(\.key) + running.keys).filter {
          label($0) == name || String($0.prefix(19)) == name
        }
        guard matches.count == 1, let key = matches.first else { return "error: no unique pending job for " + name }
        if !keys.contains(key) { keys.append(key) }
      }
      if command == "quick" {
        guard paused, running.isEmpty, probeTask == nil, probes.isEmpty,
              Set(keys).isSubset(of: queue.map(\.key))
        else { return "error: pause and wait for idle, then select only pending quick jobs" }
        quickSelection = Set(keys)
      }
      preferred = keys
      prioritize()
    default: return "error: use status, list, catalog, probe SECONDS KEY..., quick KEY..., next KEY..., pause, stop, resume or budgets QUICK RETRY"
    }
    start()
    var lines = ["\(paused ? "paused" : "active")  quick \(queue.count) (\(quickBudget)s)  retries \(retries.count) (\(retryBudget)s)"]
    if let key = probeKey { lines.append("testing \(label(key))  budget \(probeSeconds)s") }
    for job in probes { lines.append("test queued " + label(job.key)) }
    lines += probeResults
    for key in running.keys.sorted() {
      let elapsed = started[key]?.duration(to: .now).components.seconds ?? 0
      lines.append("running \(label(key))  \(elapsed)/\(budgets[key] ?? 0)s")
    }
    for job in (queue + retries).prefix(command == "list" ? Int.max : 5) {
      lines.append("\(job.retry ? "retry" : "quick") \(label(job.key))  \(job.key.prefix(19))")
    }
    return lines.joined(separator: "\n")
  }

  // Watch a process-local inbox. No polling or command execution in the app.
  private func listenForCommands() {
    guard watcher == nil, let root = directory?.deletingLastPathComponent() else { return }
    let inbox = root.appendingPathComponent("Queue-\(getpid())", isDirectory: true)
    do { try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]) } catch { return }
    let fd = open(inbox.path, O_EVTONLY)
    guard fd >= 0 else { return }
    let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .global(qos: .utility))
    source.setCancelHandler { close(fd) }
    source.setEventHandler { [weak self] in
      Task { await self?.readCommands(inbox) }
    }
    watcher = source
    source.resume()
  }

  private func readCommands(_ inbox: URL) {
    guard let files = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil) else { return }
    for file in files where file.pathExtension == "request" {
      let base = file.deletingPathExtension()
      guard UUID(uuidString: base.lastPathComponent) != nil,
        let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]),
        info.isRegularFile == true, info.isSymbolicLink == false, (info.fileSize ?? 4097) <= 4096,
        let date = info.contentModificationDate, abs(date.timeIntervalSinceNow) < 5,
        let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
      do { try FileManager.default.removeItem(at: file) } catch { continue }
      try? control(text).write(to: base.appendingPathExtension("reply"), atomically: true, encoding: .utf8)
    }
  }
}
#endif
