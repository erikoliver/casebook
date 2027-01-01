// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

enum RaceColor: String {
  case green, mint, orange, brown, blue, red, purple, black, white, yellow
}

extension Puzzle {
  // Cell ranges in a factory legend describe whole cars, never individual seats.
  func factoryColors(on map: MapBoard) -> [Int: RaceColor] {
    guard boards.count == 1, rules.localizedCaseInsensitiveContains("cars occupy"),
      let list = rules.firstMatch(of: #/(?i)\b(\w+) cars occupy ([^.\n]+)\.\s*All other cars are (\w+)\./#),
      let special = RaceColor(rawValue: list.1.lowercased()),
      let other = RaceColor(rawValue: list.3.lowercased()), other != special else { return [:] }
    let cars = map.objectSpans.filter { $0.kind == .car }
    let all = Set(map.cells.indices.filter { map.cells[$0].feature == .car })
    guard Set(cars.flatMap(\.cells)) == all else { return [:] }
    var result = [Int: RaceColor]()
    let ranges = list.2.lowercased().replacingOccurrences(of: #",? and "#, with: ",", options: .regularExpression)
    for range in ranges.split(separator: ",", omittingEmptySubsequences: false) {
      guard let m = range.wholeMatch(of: #/\s*r(\d+)c(\d+)[–-](\d+)\s*/#),
        let row = Int(m.1), let a = Int(m.2), let b = Int(m.3),
        row > 0, row <= map.rows, a > 0, a < b, b <= map.cols else { return [:] }
      let indices = (a...b).map { (row-1)*map.cols + $0-1 }
      guard cars.contains(where: { $0.cells == indices }), indices.allSatisfy({ result[$0] == nil }) else { return [:] }
      for i in indices { result[i] = special }
    }
    guard !result.isEmpty else { return [:] }
    for i in all where result[i] == nil { result[i] = other }
    return result
  }

  func raceColors(on map: MapBoard) -> [Int: RaceColor] {
    let prefix = "race cars on \(map.name.lowercased()):"
    let lines = rules.lowercased().split(whereSeparator: \.isNewline).filter { $0.hasPrefix(prefix) }
    guard lines.count == 1 else { return [:] }
    var result = [Int: RaceColor]()
    for part in lines[0].dropFirst(prefix.count).split(separator: ",") {
      guard let m = part.wholeMatch(of: #/\s*(\w+) r(\d+)c(\d+)\.?\s*/#),
        let color = RaceColor(rawValue: String(m.1)), let r = Int(m.2), let c = Int(m.3),
        r > 0, r <= map.rows, c > 0, c <= map.cols else { return [:] }
      let i = (r-1) * map.cols + c-1
      guard map.cells.indices.contains(i), map.cells[i].feature == .car, result[i] == nil else { return [:] }
      result[i] = color
    }
    return result
  }
}

// Cut the circuit at its finish line. Different paths through a wide bend
// are fine only when they visit the same vehicle fronts in the same order.
struct RaceOrder {
  struct Square: Hashable {
    let board, index: Int
  }
  let order: [Square]
  let colors: [String]

  func rank(_ board: Int, _ index: Int) -> Int? {
    order.firstIndex(of: Square(board: board, index: index))
  }

  init?(_ game: Puzzle) {
    let maps = game.boards
    guard game.rules.localizedCaseInsensitiveContains("nearest the finish line"),
      (1...2).contains(maps.count), maps.allSatisfy({ $0.uncertain != true }) else { return nil }
    var graph = [Square: Set<Square>]()
    var finish = Set<Square>(), vehicles = [Square: RaceColor]()
    var printed = [Square]()
    let trucks = game.rules.firstMatch(of: #/(?i)truck fronts in race order from first to last are ([^.\n]+)/#)
    for (b,map) in maps.enumerated() {
      let labels = (map.labels ?? []).filter { CaseRules.normalized($0.text).split(separator: " ").first == "track" }
      guard labels.count == 1 else { return nil }
      let track = map.room(containing: map.labelCell(labels[0]))
      guard track.count <= 128 else { return nil }
      for i in track {
        let here = Square(board: b,index: i)
        graph[here] = []
        for side in 0..<4 {
          guard let j = map.neighbor(i,side), track.contains(j), !map.cells[i].dividesRoom(side),
            !map.cells[j].dividesRoom((side+2)%4) else { continue }
          let next = Square(board: b,index: j)
          if map.cells[i].edges[side] == .finishLine || map.cells[j].edges[(side+2)%4] == .finishLine {
            finish.formUnion([here,next])
          } else { graph[here]?.insert(next) }
        }
      }
      let cars = Set(track.filter { map.cells[$0].feature == .car })
      if let trucks {
        guard maps.count == 1 else { return nil }
        let spans = map.objectSpans.filter { $0.kind == .car }
        guard Set(spans.flatMap(\.cells)) == cars else { return nil }
        let fronts = Set(spans.compactMap { $0.front(on: map) })
        guard fronts.count == spans.count else { return nil }
        let list = trucks.1.lowercased().replacingOccurrences(of: #",? and "#, with: ", ", options: .regularExpression)
        for part in list.split(separator: ",") {
          guard let m = part.wholeMatch(of: #/\s*(\w+) r(\d+)c(\d+)\s*/#),
            let color = RaceColor(rawValue: String(m.1)), let r = Int(m.2), let c = Int(m.3),
            r > 0, r <= map.rows, c > 0, c <= map.cols else { return nil }
          let pos = Square(board: b,index: (r-1)*map.cols+c-1)
          guard fronts.contains(pos.index), vehicles[pos] == nil else { return nil }
          vehicles[pos] = color
          printed.append(pos)
        }
        guard printed.count == fronts.count else { return nil }
      } else {
        let legend = game.raceColors(on: map)
        guard Set(legend.keys) == cars else { return nil }
        for (i,color) in legend { vehicles[Square(board:b,index:i)] = color }
      }
    }
    if maps.count == 2 {
      guard let west = maps.firstIndex(where: { CaseRules.normalized($0.name) == "west grid" }),
        let east = maps.firstIndex(where: { CaseRules.normalized($0.name) == "east grid" }),
        maps[west].rows == maps[east].rows else { return nil }
      for row in 0..<maps[west].rows {
        let left = Square(board:west,index:(row+1)*maps[west].cols-1)
        let right = Square(board:east,index:row*maps[east].cols)
        guard graph[left] != nil, graph[right] != nil else { continue }
        graph[left]?.insert(right)
        graph[right]?.insert(left)
      }
    }
    guard finish.count == 2, let start = finish.first, vehicles.count > 1,
      let leader = game.rules.firstMatch(of: #/(?i)the (\w+) (?:car|truck) \([^)]*nearest the finish line\)/#),
      let color = RaceColor(rawValue: leader.1.lowercased()), vehicles.values.filter({ $0 == color }).count == 1
    else { return nil }
    var visited = Set<Square>(), sequence = [Square](), found: [Square]?
    var budget = 10000
    func visit(_ i: Square) {
      guard budget > 0, visited.insert(i).inserted else { return }
      budget -= 1
      defer { visited.remove(i) }
      if vehicles[i] != nil { sequence.append(i) }
      defer { if vehicles[i] != nil { sequence.removeLast() } }
      if i != start && finish.contains(i) {
        guard sequence.count == vehicles.count else { return }
        var result = sequence
        if result.first.flatMap({ vehicles[$0] }) != color { result.reverse() }
        guard result.first.flatMap({ vehicles[$0] }) == color, found == nil || found == result else {
          budget = 0
          return
        }
        found = result
        return
      }
      for next in graph[i] ?? [] { visit(next) }
    }
    visit(start)
    guard budget > 0, let found, printed.isEmpty || found == printed else { return nil }
    order = found
    colors = found.compactMap { vehicles[$0]?.rawValue }
  }
}
