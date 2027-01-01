// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import Foundation

enum ObjectPalette {
  // Counts across 246 reviewed cases, including markers, layered carpets and cats at crossings.
  static let frequency: [Feature: Int] = [
    .table: 1399, .chair: 1343, .carpet: 912, .bed: 512, .shelf: 421, .plant: 370,
    .shrub: 227, .tree: 226, .tv: 217, .car: 190, .crate: 140, .boulder: 137, .ra: 104,
    .barrel: 103, .anubis: 93, .horse: 88, .boat: 78, .palm: 78, .gatherer: 77,
    .fisher: 73, .statue: 73, .grass: 72, .basket: 64, .hunter: 59, .pillar: 58,
    .toolmaker: 45, .mud: 43, .weaponsRack: 43, .path: 40, .flowers: 36,
    .wolfTamer: 36, .sack: 35, .grain: 34, .trashcan: 31, .water: 31, .bones: 30,
    .rubble: 30, .tomatoSplatter: 29, .telescope: 28, .chest: 27, .computer: 27,
    .hammock: 26, .rope: 26, .jar: 25, .bus: 24, .camel: 23, .fire: 23, .carriage: 22,
    .conveyorBelt: 20, .lava: 20, .register: 19, .solarPanel: 19, .blueContainer: 18,
    .cactus: 18, .cow: 18, .boar: 17, .bicycle: 16, .sarcophagus: 16, .windmill: 16,
    .lamppost: 15, .shark: 15, .block: 14, .crocodile: 14, .lantern: 14, .cannon: 13,
    .mammoth: 12, .raft: 12, .treasure: 12, .cat: 11, .dynamite: 11, .jerrycan: 11,
    .pig: 11, .confetti: 10, .eiffelTower: 10, .oilSlick: 10, .redContainer: 10,
    .papyrus: 9, .tracks: 9, .catapult: 8, .sheep: 8, .sphinx: 8, .bear: 7,
    .present: 7, .safe: 7, .sand: 7, .blood: 6, .bonsai: 6, .clockTower: 6, .cone: 6,
    .gasPump: 6, .goldOre: 6, .locker: 6, .obelisk: 6, .penguin: 6, .pumpkin: 6,
    .rocket: 6, .shrimpRoll: 6, .timeMachine: 6, .truck: 6, .yacht: 6, .buffalo: 5,
    .camera: 5, .engine: 5, .house: 5, .monkey: 5, .skiRack: 5, .transformer: 5,
    .wineSpill: 5, .chicken: 4, .coal: 4, .cooler: 4, .dragonCostume: 4, .elephant: 4,
    .lion: 4, .maki: 4, .oilDerrick: 4, .piano: 4, .roboticArm: 4, .sabertooth: 4,
    .shell: 4, .suitcase: 4, .tank: 4, .tombstone: 4, .torpedo: 4, .waterTank: 4,
    .well: 4, .woodpile: 4, .babyGorilla: 3, .driveInScreen: 3, .jet: 3, .lilyPad: 3,
    .mineCart: 3, .nigiri: 3, .ox: 3, .phoneBooth: 3, .punchingBag: 3, .evaporator: 2,
    .iceHole: 2, .kangaroo: 2, .loom: 2, .waterwheel: 2, .zebra: 2, .easel: 1,
    .guitarCase: 1, .lighthouseLamp: 1, .projector: 1, .volleyball: 1,
  ]

  static func recent(_ stored: String, adding item: Feature? = nil) -> [Feature] {
    var items = [Feature]()
    if let item { items.append(item) }
    for name in stored.split(separator: ",") {
      guard let f = Feature(rawValue: String(name)), f != .ship, !items.contains(f) else { continue }
      items.append(f)
    }
    return items
  }
}

extension Feature {
  var canSetDirection: Bool {
    [.bed, .truck, .car, .bus, .boat, .torpedo, .sarcophagus, .dragonCostume, .hammock, .yacht, .carriage].contains(self)
  }
}

// Editor coordinates are in squares, measured from the upper left of the grid.
struct MapStroke {
  private(set) var map: MapBoard
  private(set) var skipped = Set<Int>()
  private(set) var painted = Set<Int>()
  private(set) var lastCell: Int?
  private var previous: CGPoint?
  private var edge: (vertical: Bool, line: Int, erase: Bool)?
  let brush: Brush
  let rules: CaseRules

  enum Brush: Equatable {
    case feature(Feature)
    case clearMarker, clearEdge
    case flip, face(ObjectDirection?)
    case place(Feature, ObjectDirection)

    var isEdge: Bool {
      switch self {
      case .feature(let f): return f.edge
      case .clearEdge: return true
      case .clearMarker, .flip, .face, .place: return false
      }
    }
  }

  init(_ board: MapBoard, _ brush: Brush, _ rules: CaseRules) {
    map = board
    self.brush = brush
    self.rules = rules
  }

  mutating func draw(to point: CGPoint) {
    if brush == .feature(.cat) {
      guard previous == nil else { return }
      previous = point
      let col = Int(point.x.rounded()), row = Int(point.y.rounded())
      guard col > 0, col < map.cols, row > 0, row < map.rows else { return }
      let crossing = row * map.cols + col
      var cats = Set(map.cats ?? [])
      if !cats.insert(crossing).inserted { cats.remove(crossing) }
      map.cats = cats.sorted()
      return
    }
    // Interpolate fast strokes. Crossing the same edge twice in a drag must
    // never toggle it twice or erase an already correct part of a long wall.
    let start = previous ?? point
    previous = point
    let dx = point.x - start.x
    let dy = point.y - start.y
    let count = max(1, Int(ceil(max(abs(dx), abs(dy)) * 3)))
    for n in 1...count {
      let t = CGFloat(n) / CGFloat(count)
      let x = start.x + dx * t
      let y = start.y + dy * t
      if brush.isEdge {
        drawEdge(x: x, y: y)
      } else if x >= 0, y >= 0, x < CGFloat(map.cols), y < CGFloat(map.rows) {
        apply(to: Int(y) * map.cols + Int(x))
      }
    }
  }

  private mutating func drawEdge(x: CGFloat, y: CGFloat) {
    let outsideX = x < 0 || x > CGFloat(map.cols)
    let outsideY = y < 0 || y > CGFloat(map.rows)
    let vertical = edge?.vertical ?? (outsideX || (!outsideY && abs(x - x.rounded()) < abs(y - y.rounded())))
    let line = edge?.line ?? Int((vertical ? x : y).rounded())
    let segment = Int(floor(vertical ? y : x))
    let limit = vertical ? map.cols : map.rows
    guard (0...limit).contains(line), (0..<(vertical ? map.rows : map.cols)).contains(segment)
    else { return }
    let offset = min(line, limit - 1)
    let i = vertical ? segment * map.cols + offset : offset * map.cols + segment
    let side = vertical ? (line == limit ? 1 : 3) : (line == limit ? 2 : 0)
    let current = map.cells[i].edges[side]
    let value: Feature?
    if case .feature(let f) = brush { value = f } else { value = nil }
    if edge == nil { edge = (vertical, line, value == nil || (value == .wall && value == current)) }
    let border = map.exposed(i, side) || (map.neighbor(i, side).map {
      map.exposed($0, (side + 2) % 4)
    } ?? false)
    let desired = edge?.erase == true ? (border ? Feature.wall : nil) : value
    guard desired != current, let change = desired ?? current else { return }
    map.paint(change, i, side)
  }

  // Only a completed single click can erase. Drag and batch painting stay additive.
  mutating func finishObjectClick(on original: MapBoard) {
    guard painted.count == 1, skipped.isEmpty, let i = lastCell,
      case .feature(let object) = brush, !object.edge else { return }
    let old = original.cells[i]
    if object.cornerMarker {
      guard old.corner == object else { return }
      map.cells[i].marker = nil
    } else if object == .carpet {
      guard old.hasCarpet else { return }
      map.cells[i].hasCarpet = false
    } else {
      guard old.feature == object else { return }
      map.cells[i].feature = old.hasCarpet ? .carpet : .floor
      map.cells[i].carpetUnderneath = nil
    }
    lastCell = nil
  }

  // An explicit arrow places the front at the tapped end. This can also
  // separate two parallel vehicles when automatic grouping chose the wrong axis.
  private mutating func orient(_ i: Int) {
    let kind: Feature
    if case .place(let item, _) = brush { kind = item } else { kind = map.cells[i].feature }
    guard kind.canSetDirection else { return }
    let spans = map.objectSpans(parade: true)
    let current = spans.first { $0.cells.contains(i) }
    guard current?.cells.count != 8 else { return }
    var indices = current?.cells ?? [i]
    let facing: ObjectDirection?
    switch brush {
    case .flip:
      guard let current else { return }
      facing = map.cells[i].orientation?.reversed ?? (current.vertical ? .south : .east)
    case .face(nil): facing = nil
    case .face(let direction?), .place(_, let direction):
      facing = direction
      let side = switch direction {
      case .north: 2
      case .east: 3
      case .south: 0
      case .west: 1
      }
      indices = [i]
      let length = kind == .bus ? 3 : 2
      // Only start a new object on open squares. Validate its full footprint
      // before painting so a boundary or an obstacle cannot leave half a car.
      if case .place = brush, map.cells[i].feature != kind {
        while indices.count < length {
          guard let last = indices.last, let next = map.neighbor(last, side),
            map.cells[next].area == map.cells[i].area,
            !map.cells[last].dividesRoom(side), !map.cells[next].dividesRoom((side+2)%4)
          else { return }
          indices.append(next)
        }
        guard indices.allSatisfy({ j in
          let cell = map.cells[j]
          return (cell.feature == .floor || cell.feature == .carpet)
            && (!rules.blocks(kind) || !cell.hasPlayMarks)
        }) else { return }
        for j in indices { map.cells[j].paintObject(kind) }
        break
      }
      while indices.count < length || kind == .boat {
        guard let last = indices.last, let next = map.neighbor(last, side),
          map.cells[next].feature == kind, map.cells[next].area == map.cells[i].area,
          !map.cells[last].dividesRoom(side), !map.cells[next].dividesRoom((side+2)%4) else { break }
        indices.append(next)
      }
      guard indices.count >= length else { return }
      for span in spans where !Set(indices).isDisjoint(with: span.cells) {
        for j in span.cells { map.cells[j].orientation = nil }
      }
    default: return
    }
    for j in indices { map.cells[j].orientation = facing }
    painted.formUnion(indices)
    lastCell = i
  }

  mutating func apply(to i: Int) {
    guard map.cells.indices.contains(i), !painted.contains(i), brush != .feature(.cat), !brush.isEdge else { return }
    var cell = map.cells[i]
    // Lift legacy single-layer markers without overwriting a second object.
    if cell.feature.cornerMarker {
      if cell.feature != .crown { cell.marker = cell.corner }
      cell.feature = .floor
    }
    switch brush {
    case .flip, .face, .place:
      if painted.isEmpty { orient(i) }
      return
    case .feature(let f) where f.cornerMarker:
      guard f != .crown, cell.feature != .outside else { return }
      cell.marker = f
    case .feature(let f):
      if (rules.blocks(f) || f == .outside)
        && cell.hasPlayMarks
      {
        skipped.insert(i)
        return
      }
      cell.paintObject(f)
      if f == .outside { cell.marker = nil }
    case .clearMarker: cell.marker = nil
    case .clearEdge: return
    }
    lastCell = i
    painted.insert(i)
    let reshaped = (map.cells[i].feature == .outside) != (cell.feature == .outside)
    if reshaped {
      // Discard the old outline where the map expands or contracts.
      for side in 0..<4 where cell.edges[side] == .wall {
        if let j = map.neighbor(i, side) {
          map.cells[j].edges[(side + 2) % 4] = nil
        }
        cell.edges[side] = nil
      }
    }
    map.cells[i] = cell
    if reshaped { map.closePerimeter() }
  }
}

// Compare the printed cells, never the rendered symbols or player annotations.
// Use local contrast so a change of paper brightness doesn't dominate the score.
struct PhotoMatches {
  struct Match: Identifiable {
    let id: Int
    let score: Double
  }

  static func find(_ image: CGImage, rows: Int, cols: Int, example: Int) -> [Match] {
    guard rows > 0, cols > 0, (0..<(rows * cols)).contains(example) else { return [] }
    let step = 20
    let width = cols * step
    let height = rows * step
    var gray = [UInt8](repeating: 0, count: width * height)
    let rendered = gray.withUnsafeMutableBytes { bytes -> Bool in
      guard
        let ctx = CGContext(
          data: bytes.baseAddress, width: width, height: height,
          bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
          bitmapInfo: 0)
      else { return false }
      ctx.interpolationQuality = .high
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard rendered else { return [] }

    // Ignore the printed frame. Match a small translation to tolerate
    // hand-drawn icons, shadows near a fold and small registration errors.
    let radius = 7
    var offsets = [Int]()
    for y in -radius..<radius {
      for x in -radius..<radius { offsets.append(y * width + x) }
    }
    func center(_ i: Int) -> Int {
      (i / cols * step + step / 2) * width + i % cols * step + step / 2
    }
    let sample = center(example)
    let count = Double(offsets.count)
    let mean = offsets.reduce(0.0) { $0 + Double(gray[sample + $1]) } / count
    let pattern = offsets.map { Double(gray[sample + $0]) - mean }
    let energy = pattern.reduce(0.0) { $0 + $1 * $1 }
    guard energy > 25 * count else { return [] }
    var results = [Match]()
    for i in 0..<(rows * cols) where i != example {
      if Task.isCancelled { return [] }
      var best = 0.0
      for dy in -2...2 {
        for dx in -2...2 {
          let start = center(i) + dy * width + dx
          var sum = 0.0
          var squares = 0.0
          var product = 0.0
          for j in offsets.indices {
            let v = Double(gray[start + offsets[j]])
            sum += v
            squares += v * v
            product += pattern[j] * v
          }
          let variance = squares - sum * sum / count
          guard variance > 25 * count else { continue }
          let correlation = product / sqrt(energy * variance)
          best = max(best, correlation - 0.012 * Double(abs(dx) + abs(dy)))
        }
      }
      if best >= 0.48 { results.append(Match(id: i, score: best)) }
    }
    return results.sorted { $0.score > $1.score }
  }
}
