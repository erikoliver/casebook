// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import Foundation

// Follow connected ink around each scene. Unlike rectangle detectors this keeps
// stepped outlines and separate nearby maps. Coordinates are in the upright photo.
struct Outline {
  let points: [CGPoint]
  let bounds: CGRect
  let area: Int
  let width: Double
  let height: Double
  var ratio: Double { width / height }
}
extension Pixels {
  // Statues and room labels can protrude beyond the actual grid. Look
  // inward for the outermost extended ink strokes on a stepped outline.
  private func trimSteps(_ box: CGRect) -> Outline? {
    let x = Int((box.minX * Double(width)).rounded())...Int((box.maxX * Double(width)).rounded())
    let y = Int((box.minY * Double(height)).rounded())...Int((box.maxY * Double(height)).rounded())
    func border(_ range: ClosedRange<Int>, _ cross: ClosedRange<Int>, _ vertical: Bool, _ end: Bool) -> Int? {
      for offset in 0...range.count / 9 {
        let p = end ? range.upperBound - offset : range.lowerBound + offset
        let dark = cross.filter { values[vertical ? $0 * width + p : p * width + $0] < 120 }
        if dark.count * 4 >= cross.count { return p }
      }
      return nil
    }
    guard let l = border(x, y, true, false), let r = border(x, y, true, true),
      let t = border(y, x, false, false), let b = border(y, x, false, true) else { return nil }
    let corners = [(l,t), (r,t), (r,b), (l,b)].map {
      CGPoint(x: Double($0.0) / Double(width), y: Double($0.1) / Double(height))
    }
    return Outline(points: corners, bounds: CGRect(origin: corners[0], size: CGSize(
      width: corners[2].x - corners[0].x, height: corners[2].y - corners[0].y)),
      area: (r-l)*(b-t), width: Double(r-l), height: Double(b-t))
  }

  // Estimate paper brightness near each stroke with a summed-area table.
  // Only use the contrast image to locate a faint worksheet. Shading and
  // walls are always read from the original photograph.
  func localInk() -> Pixels {
    let stride = width + 1
    var sum = [Int](repeating: 0, count: stride * (height + 1))
    for y in 0..<height {
      var row = 0
      for x in 0..<width {
        row += Int(values[y * width + x])
        sum[(y + 1) * stride + x + 1] = row + sum[y * stride + x + 1]
      }
    }
    var adjusted = self
    let radius = max(5, min(width, height) / 130)
    for y in 0..<height {
      let t = max(0, y - radius)
      let b = min(height, y + radius + 1)
      for x in 0..<width {
        let l = max(0, x - radius)
        let r = min(width, x + radius + 1)
        let total =
          sum[b * stride + r] - sum[b * stride + l]
          - sum[t * stride + r] + sum[t * stride + l]
        let index = y * width + x
        let contrast = total / ((r - l) * (b - t)) - Int(values[index])
        adjusted.values[index] = UInt8(clamping: 255 - contrast)
      }
    }
    return adjusted
  }

  func outlines(light: Bool = false, thresholds: [UInt8]? = nil, small: Bool = false,
                stepped: Bool = false) -> [Outline] {
    let w = width
    let h = height
    var found = [Outline]()
    for threshold: UInt8 in thresholds ?? (light ? [170, 190, 205, 220] : [82, 116, 145]) {
      var ink = values.map { $0 < threshold }
      for x in 0..<w {
        ink[x] = false
        ink[(h - 1) * w + x] = false
      }
      for y in 0..<h {
        ink[y * w] = false
        ink[y * w + w - 1] = false
      }
      for start in ink.indices where ink[start] {
        var q = [start]
        var head = 0
        ink[start] = false
        var x0 = w
        var x1 = 0
        var y0 = h
        var y1 = 0
        while head < q.count {
          let p = q[head]
          let x = p % w
          let y = p / w
          head += 1
          x0 = min(x0, x)
          x1 = max(x1, x)
          y0 = min(y0, y)
          y1 = max(y1, y)
          for j in [p + 1, p - 1, p + w, p - w] where ink[j] {
            ink[j] = false
            q.append(j)
          }
        }
        let dx = x1 - x0
        let dy = y1 - y0
        guard dx > w / (small ? 36 : 14), dy > h / (small ? 42 : 18), dx < w * 9 / 10,
          dy < h * 8 / 10, dx * 2 >= dy,
          dy * 2 >= dx, q.count > 2 * (dx + dy), q.count < dx * dy / 2
        else { continue }
        // The outer border must run along most of each side, allowing a missing corner.
        var bins = Array(repeating: Set<Int>(), count: 4)
        var best = [Int](repeating: Int.max, count: 4)
        var points = [CGPoint](repeating: .zero, count: 4)
        for p in q {
          let x = p % w
          let y = p / w
          let a = x - x0
          let b = y - y0
          let c = x1 - x
          let d = y1 - y
          if a < dx / 10 { bins[0].insert(b * 12 / dy) }
          if c < dx / 10 { bins[1].insert(b * 12 / dy) }
          if b < dy / 10 { bins[2].insert(a * 12 / dx) }
          if d < dy / 10 { bins[3].insert(a * 12 / dx) }
          for (i, dist) in [a + b, c + b, c + d, a + d].enumerated() where dist < best[i] {
            best[i] = dist
            points[i] = CGPoint(x: Double(x) / Double(w), y: Double(y) / Double(h))
          }
        }
        let coverage = bins.map(\.count)
        guard coverage.min()! >= (stepped ? 3 : 5),
          coverage.reduce(0, +) >= (stepped ? 22 : 33) else {
          continue
        }
        let box = CGRect(
          x: Double(x0) / Double(w), y: Double(y0) / Double(h), width: Double(dx) / Double(w),
          height: Double(dy) / Double(h))
        if stepped {
          if let trimmed = trimSteps(box) { found.append(trimmed) }
          continue
        }
        for i in 0..<4 {
          let insetX = abs(points[i].x - ([0, 3].contains(i) ? box.minX : box.maxX)) / box.width
          let insetY = abs(points[i].y - (i < 2 ? box.minY : box.maxY)) / box.height
          // A perspective skew shifts both axes. A step takes a full
          // square from just one edge of an otherwise straight border.
          let inset = max(insetX, insetY)
          guard
            best[i] > min(dx, dy) / 6 || inset > 0.091
              || (insetX > (light ? 0.052 : 0.066) && insetY < 0.05 && i == 0)
          else { continue }
          points[i] = CGPoint(
            x: [0, 3].contains(i) ? box.minX : box.maxX, y: i < 2 ? box.minY : box.maxY)
        }
        found.append(
          Outline(points: points, bounds: box, area: dx * dy, width: Double(dx), height: Double(dy))
        )
      }
    }
    var result = [Outline]()
    for o in found.sorted(by: { $0.area > $1.area }) {
      if !result.contains(where: { $0.bounds.contains(CGPoint(x: o.bounds.midX, y: o.bounds.midY)) }
      ) {
        result.append(o)
      }
    }
    return result
  }
}

extension GridSample {
  // Pencil strokes can hide recesses in a worksheet. When the worksheet
  // already establishes a stepped perimeter, follow the paper outside
  // the illustration until an extended border stroke stops the fill.
  func extendSteps(_ board: inout MapBoard) {
    let rows = board.rows, cols = board.cols
    // The six-pixel search band assumes at least 40 samples per square.
    guard board.cells.contains(where: { $0.feature == .outside }),
      min(rows, cols) >= 5, max(rows, cols) <= 9 else { return }
    func open(_ i: Int, _ side: Int) -> Bool {
      let vertical = side % 2 == 1
      let line = (vertical ? i % cols : i / cols) + ((side == 1 || side == 2) ? 1 : 0)
      let center = line * 360 / (vertical ? cols : rows)
      let start = vertical ? i / cols : i % cols
      let span = vertical ? rows : cols
      var light = 0
      for y in (10 * start + 2) * 36 / span..<(10 * start + 8) * 36 / span {
        if (center - 6...center + 6).allSatisfy({ (vertical ? at($0,y) : at(y,$0)) > 135 }) {
          light += 1
        }
      }
      return light * 2 > (10 * start + 8) * 36 / span - (10 * start + 2) * 36 / span
    }
    var queue = board.cells.indices.filter { i in
      (0..<4).contains { board.neighbor(i, $0) == nil && open(i, $0) }
    }
    var cut = Set<Int>()
    while let i = queue.popLast() {
      guard cut.insert(i).inserted else { continue }
      for side in 0..<4 {
        if let j = board.neighbor(i, side), !cut.contains(j), open(i, side) { queue.append(j) }
      }
    }
    guard cut.count * 3 < board.cells.count,
      cut.contains(where: { board.cells[$0].feature == .outside }) else { return }
    for i in cut { board.cells[i] = Square(feature: .outside) }
  }

  // A missing corner is connected to the paper outside both bounding edges.
  // Test ink near both axes to distinguish it from a bright playable cell.
  func clipMissing(_ map: inout MapBoard) {
    for i in map.cells.indices {
      let c = i % map.cols
      let r = i / map.cols
      guard (c == 0 || c == map.cols - 1) && (r == 0 || r == map.rows - 1) else { continue }
      let x = c == 0 ? 4 : 356
      let y = r == 0 ? 4 : 356
      let x0 = c * 360 / map.cols
      let y0 = r * 360 / map.rows
      let h = line(y, x0 + 14, x0 + 360 / map.cols - 14, false, 10)
      let v = line(x, y0 + 14, y0 + 360 / map.rows - 14, true, 10)
      if max(h, v) < 0.38 { map.cells[i].feature = .outside }
    }
  }
}

extension GridSample {
  func brightness(_ rows: Int, _ cols: Int) -> [Int] {
    (0..<rows * cols).map { i in
      var readings = [Int]()
      for j in 2...8 {
        for k in 2...8 {
          let u = (i % cols * 10 + k) * 36 / cols
          let v = (i / cols * 10 + j) * 36 / rows
          readings.append(at(u, v))
        }
      }
      return readings.sorted()[33]
    }
  }
}

extension GridSample {
  // Sample multiple perpendicular slices through the middle of each edge.
  // Integrated contrast distinguishes a narrow ruling from a wide room wall.
  func weight(_ vertical: Bool, _ pos: Int, _ start: Int, _ length: Int, _ plain: Bool = false,
              relativeWidth: Bool = false) -> Int
  {
    var slices = [Int]()
    // A bowed outer border may occupy half the first worksheet cell.
    // Favor the inner portion of that segment when checking its divider.
    let nearFold = plain && !relativeWidth && !vertical && start == 0 && length <= 30
    for t in 2...8 {
      let y = start + (nearFold ? (10 + t) * length / 20 : t * length / 10)
      // The shadow at a book fold can enter the first interior search
      // window. Keep that search clear of the outside border.
      let radius = plain ? min(relativeWidth ? 12 : 16, min(pos, 360 - pos) / 3) : 8
      let profile = (-radius...radius).map { k in vertical ? at(pos + k, y) : at(y, pos + k) }
      // A tint change at a cell boundary is not a wall. Measure contrast
      // against the darker of its two neighbors on shaded worksheets.
      let base =
        plain ? profile.sorted()[profile.count * 3 / 4] : min(profile.prefix(5).max()!, profile.suffix(5).max()!)
      let depth = profile.map { max(0, base - $0 - (relativeWidth ? 4 : 5)) }
      if plain {
        // A bowed page can shift a thin grid line by half a square.
        var peak = 0
        for j in 0...depth.count - 7 { peak = max(peak, depth[j..<j + 7].reduce(0, +)) }
        // Estimate stroke width in a local contrast range. A thin line by
        // the fold can have more total ink than a wall on a bright page.
        slices.append(relativeWidth ? peak * 100 / (8 + (depth.max() ?? 0)) : peak)
      } else {
        slices.append(depth.reduce(0, +))
      }
    }
    return slices.sorted()[3]
  }
}

// Match a stack of illustrated maps to the corresponding stack of worksheets.
// Offset between columns is allowed, but size, ordering and pitch must agree.
extension Outline {
  // Compact maps often share one block of miniature worksheets.
  // Match every column in reading order, then verify each pair's scale.
  static func compactSheets(_ maps: [Outline], _ sheets: [Outline]) -> [Outline]? {
    guard let bottom = maps.map({ $0.bounds.maxY }).max(), maps.count > 1 else { return nil }
    let choices = sheets.filter { sheet in
      sheet.bounds.minY > bottom && sheet.bounds.midX > 0.5
        && maps.contains { scene in
          (0.37...0.65).contains(sheet.width / scene.width) && abs(scene.ratio - sheet.ratio) < 0.14
        }
    }
    guard choices.count == maps.count else { return nil }
    let ordered = choices.sorted { a, b in
      abs(a.bounds.midX - b.bounds.midX) < min(a.bounds.width, b.bounds.width) * 0.7
        ? a.bounds.minY < b.bounds.minY : a.bounds.midX < b.bounds.midX
    }
    let scales = zip(maps, ordered).map { $1.width / $0.width }
    guard scales.max()! - scales.min()! < 0.12,
      zip(maps, ordered).allSatisfy({ abs($0.ratio - $1.ratio) < 0.14 })
    else { return nil }
    return ordered
  }

  func worksheet(in sheets: [Outline], maps: [Outline]) -> Outline? {
    let stack = maps.filter { abs($0.bounds.midX - bounds.midX) < bounds.width * 0.36 }.sorted {
      $0.bounds.midY < $1.bounds.midY
    }
    let neighbors = sheets.filter { candidate in
      let scale = candidate.width / width
      return scale > 0.40 && scale < 0.75 && abs(candidate.ratio - ratio) < 0.12
    }
    if stack.count > 1, let position = stack.firstIndex(where: { $0.bounds == bounds }) {
      let column = sheets.filter { candidate in
        stack.contains {
          candidate.width > $0.width * 0.40 && candidate.width < $0.width * 0.75
            && abs(candidate.ratio - $0.ratio) < 0.12
        } && abs(candidate.bounds.midX - bounds.midX) < bounds.width * 1.4
          && !candidate.bounds.intersects(bounds)
      }.sorted { $0.bounds.midY < $1.bounds.midY }
      if column.count == stack.count, let first = column.first,
        column.allSatisfy({ abs($0.bounds.midX - first.bounds.midX) < bounds.width * 0.25 })
      {
        return column[position]
      }
    }
    return neighbors.first { a in
      let below =
        a.bounds.minY > bounds.maxY - 0.02 && abs(a.bounds.midX - bounds.midX) < bounds.width * 0.52
      let alongside =
        abs(a.bounds.midY - bounds.midY) < bounds.height * 0.23
        && abs(a.bounds.midX - bounds.midX) < bounds.width * 1.10
      return below || alongside
    }
  }
}

extension GridSample {
  // Digital illustrations can have equally black thin and thick rules.
  // Measure stroke width in the source image before downsampling loses it.
  private func blackWidth(_ i: Int, _ side: Int, _ rows: Int, _ cols: Int, below: Int = 20) -> Int {
    guard let pixels = originalPixels else { return 0 }
    let vertical = side == 1
    let c = corners
    var widths = [Int]()
    for t in 2...8 {
      var width = 0
      for h in -30...30 {
        let across = 1 + Double(h) / 200, along = Double(t) / 10
        let x = (Double(i % cols) + (vertical ? across : along)) / Double(cols)
        let y = (Double(i / cols) + (vertical ? along : across)) / Double(rows)
        let u = (c[0].x * (1 - y) + c[3].x * y) * (1 - x) + (c[1].x * (1 - y) + c[2].x * y) * x
        let v = (c[0].y * (1 - y) + c[3].y * y) * (1 - x) + (c[1].y * (1 - y) + c[2].y * y) * x
        if pixels.at(u, v) < below { width += 1 }
      }
      widths.append(width)
    }
    return widths.sorted()[3]
  }

  // A pencil stroke can obscure one flank, or a shifted crop one tip.
  // Look for a sustained dark band in the middle half of the cell edge,
  // with lighter paper on both sides and a taper at either end.
  func filledDoor(vertical: Bool, across: Int, along: Int, line: Int, start: Int) -> Bool {
    let pitch = 360.0 / Double(across)
    let radius = Int(0.38 * pitch)
    guard radius >= 6 else { return false }
    let center = Int((Double(line) * pitch).rounded())
    func sample(_ k: Int, _ step: Int) -> Int {
      let y = Int(((Double(start) + (Double(step) + 0.5) / 20) * 360 / Double(along)).rounded())
      let x = center + k - radius
      return vertical ? at(x, y) : at(y, x)
    }
    let profile = (0...2 * radius).map { k in (5..<15).map { sample(k, $0) }.sorted()[5] }
    let paper = min(profile.prefix(6).sorted()[4], profile.suffix(6).sorted()[4])
    var left = 0, right = 0, run = 0
    for (k, ink) in profile.enumerated() {
      run = ink < paper - 55 ? run + 1 : 0
      if run > right - left {
        left = k + 1 - run
        right = k + 1
      }
    }
    let width = right - left
    guard Double(width) >= 0.14 * pitch, Double(width) <= 0.32 * pitch,
      abs(Double(left + right - profile.count)) <= 0.32 * pitch else { return false }
    let middle = profile[left..<right].reduce(0, +)
    func lighter(_ step: Int) -> Bool {
      (left..<right).reduce(0) { $0 + sample($1, step) } > middle + 20 * width
    }
    return [1, 2, 17, 18].contains(where: lighter)
  }

  // An outlined door bulges on both sides of the ruling. Look for a pale
  // channel flanked by continuous ink and closed by two inset end caps.
  // A neighbouring blocked square often has parallel strokes too, but its
  // ends extend the full pitch of the grid.
  func hollowDoor(vertical: Bool, across: Int, along: Int, line: Int, start: Int) -> Bool {
    let xs = (0..<64).map { k in
      Int(((Double(line) + Double(k - 32) * 0.015) * 360 / Double(across)).rounded())
    }
    func sample(_ k: Int, _ step: Int) -> Int {
      let y = Int(((Double(start) + Double(step) / 64) * 360 / Double(along)).rounded())
      return vertical ? at(xs[k], y) : at(y, xs[k])
    }
    let rows = stride(from: 16, to: 48, by: 3).map { step in xs.indices.map { sample($0, step) } }
    func mean(_ row: [Int], _ range: Range<Int>) -> Int { row[range].reduce(0, +) / range.count }
    for left in 12...32 {
      for width in 14...21 {
        let right = left + width
        let channel = (left + 4)..<(right - 3)
        var misses = 0, total = 0
        for row in rows {
          let center = mean(row, channel)
          total += center
          let paper = min(center, mean(row, (left-8)..<(left-3)), mean(row, (right+4)..<(right+9)))
          let ink = max(row[(left-1)...(left+1)].min()!, row[(right-1)...(right+1)].min()!)
          if paper - ink < 27 {
            misses += 1
            if misses > 2 { break }
          }
        }
        guard misses <= 2 else { continue }
        func cap(_ step: Int) -> Bool {
          let sum = channel.reduce(0) { $0 + sample($1, step) }
          return sum / channel.count <= total / rows.count - 27
        }
        for first in 0..<16 where cap(first) {
          if (max(48, first + 40)...min(63, first + 54)).contains(where: cap) { return true }
        }
      }
    }
    return false
  }

  // Grow connected rooms across faint ruling first. Each label seeds a different
  // room. A dark object cannot create a wall between two cells of the same room.
  func partition(_ m: inout MapBoard, detectDoors: Bool = false, illustration: GridSample? = nil) {
    struct Link {
      let a: Int
      let b: Int
      let side: Int
      let cost: Int
    }
    let rows = m.rows
    let cols = m.cols
    let outlineOnly = m.referenceCorners != nil && occupancyMask(rows, cols) == nil
    let relativeWidth = outlineOnly && rows != cols && max(rows, cols) >= 10
    let plain = outlineOnly && (rows >= 10 || relativeWidth)
    var links = [Link]()
    var seeds = Set<Int>()
    if var labels = m.labels {
      for i in labels.indices {
        var cell = m.labelCell(labels[i])
        // Printed names sit just above the bottom rule. A small OCR shift
        // below a heavy rule must not seed a second room inside the next one.
        let row = cell / cols
        let offset = labels[i].y * Double(rows) - Double(row)
        if m.referenceCorners != nil, labels[i].line == nil, labels[i].manuallyNamed != true,
          row > 0, offset >= 0, offset < 0.08, m.cells[cell - cols].feature != .outside,
          weight(false, row * 360 / rows, (cell % cols) * 360 / cols, 360 / cols) > 55 {
          labels[i].y = (Double(row) - 0.08) / Double(rows)
          cell -= cols
        }
        if m.cells[cell].feature != .outside { seeds.insert(cell) }
      }
      m.labels = labels
    }
    for i in m.cells.indices {
      m.cells[i].edges = m.cells[i].edges.filter { $0.value != .wall }
      guard m.cells[i].feature != .outside else { continue }
      let x = i % cols
      let y = i / cols
      if x + 1 < cols && m.cells[i + 1].feature != .outside {
        links.append(
          Link(
            a: i, b: i + 1, side: 1,
            cost: weight(true, (x + 1) * 360 / cols, y * 360 / rows, 360 / rows, plain, relativeWidth: relativeWidth)))
      }
      if y + 1 < rows && m.cells[i + cols].feature != .outside {
        links.append(
          Link(
            a: i, b: i + cols, side: 2,
            cost: weight(false, (y + 1) * 360 / rows, x * 360 / cols, 360 / cols, plain, relativeWidth: relativeWidth)))
      }
    }
    // A filled door can hide the entire narrow contrast strip used for walls.
    // Compare its centre with paper further out, then test for narrow ends.
    if detectDoors {
      for link in links {
        let vertical = link.side == 1
        let across = vertical ? cols : rows
        let along = vertical ? rows : cols
        let line = (vertical ? link.a % cols : link.a / cols) + 1
        let start = vertical ? link.a / cols : link.a % cols
        func thickness(_ t: Double) -> Int {
          let y = Int((Double(start) + t) * 360 / Double(along))
          let profile = (-20...20).map { k in
            let x = Int((Double(line) + Double(k) / 50) * 360 / Double(across))
            return vertical ? at(x, y) : at(y, x)
          }
          let paper = min(profile.prefix(5).sorted()[2], profile.suffix(5).sorted()[2])
          var width = 0
          var run = 0
          for value in profile {
            run = value < paper - 35 ? run + 1 : 0
            width = max(width, run)
          }
          return width
        }
        let broad = thickness(0.5) >= 11 && thickness(0.3) >= 10 && thickness(0.7) >= 10
          && thickness(0.07) <= 10 && thickness(0.93) <= 10
        guard broad || filledDoor(vertical: vertical, across: across, along: along, line: line, start: start)
          || hollowDoor(vertical: vertical, across: across, along: along, line: line, start: start)
        else { continue }
        if m.cells[link.a].edges[link.side] == nil { m.paint(.door, link.a, link.side) }
      }
    }
    // Let the worksheet define the rooms when thin and heavy strokes
    // form coherent outlines. A name near a wall can land in either cell.
    // Water can also appear on both sides of a ship with just one label.
    func worksheetRooms() -> [Int]? {
      let names = m.labels?.count ?? 0
      guard m.referenceCorners != nil, names >= 2, links.count >= 8 else { return nil }
      let ink = links.map { link in
        let x = link.a % cols, y = link.a / cols
        return link.side == 1
          ? weight(true, (x + 1) * 360 / cols, y * 360 / rows, 360 / rows, true)
          : weight(false, (y + 1) * 360 / rows, x * 360 / cols, 360 / cols, true)
      }
      // Estimate both ink levels locally so low-contrast pages qualify too.
      var threshold = ink.sorted()[ink.count * 9 / 10] * 3 / 5
      for _ in 0..<6 {
        let thin = ink.filter { $0 <= threshold }, heavy = ink.filter { $0 > threshold }
        guard !thin.isEmpty, !heavy.isEmpty else { return nil }
        let low = thin.reduce(0, +) / thin.count, high = heavy.reduce(0, +) / heavy.count
        guard high >= low + 35 else { return nil }
        threshold = (low + high) / 2
      }
      return components(ink, threshold, illustrated: false)
    }
    func components(_ ink: [Int], _ threshold: Int, illustrated: Bool) -> [Int]? {
      let names = m.labels?.count ?? 0
      var parts = Array(m.cells.indices)
      for (link, value) in zip(links, ink) where value <= threshold {
        guard m.cells[link.a].edges[link.side] == nil else { continue }
        let a = parts[link.a], b = parts[link.b]
        if a != b {
          for i in parts.indices where parts[i] == b { parts[i] = a }
        }
      }
      var sizes = [Int: Int]()
      for i in parts.indices where m.cells[i].feature != .outside { sizes[parts[i], default: 0] += 1 }
      if illustrated {
        guard sizes.count >= max(2, seeds.count), sizes.count <= max(3, seeds.count * 3) else { return nil }
      } else {
        guard (names...names + 1).contains(sizes.count), !sizes.values.contains(1) else { return nil }
      }
      let gaps = zip(links, ink).filter { link, value in
        value > threshold && parts[link.a] == parts[link.b]
      }
      guard gaps.count * 100 <= links.count * (illustrated ? 10 : 3) else { return nil }
      return parts
    }
    func illustratedRooms() -> [Int]? {
      guard m.referenceCorners == nil, min(rows, cols) >= 5, originalPixels != nil,
        links.count >= 20 else { return nil }
      let widths = links.map { blackWidth($0.a, $0.side, rows, cols) }
      let ordered = widths.sorted()
      let heavy = ordered[ordered.count * 95 / 100]
      guard heavy >= 16, ordered[ordered.count / 2] > 0,
        ordered[ordered.count / 2] * 2 < heavy else { return nil }
      let cutoff = max((heavy - 1) / 2, ordered[ordered.count / 2] + 4)
      guard let parts = components(widths, cutoff, illustrated: true) else { return nil }
      // A cut-out corner has white paper inside two printed inner
      // borders. Leave room for the frame around the entire image.
      for i in [0, cols - 1, (rows - 1) * cols, rows * cols - 1] {
        let x = i % cols, y = i / cols
        let horizontal = x == 0 ? i + 1 : i - 1
        let vertical = y == 0 ? i + cols : i - cols
        guard blackWidth(min(i, horizontal), 1, rows, cols, below: 60) >= heavy / 2,
          blackWidth(min(i, vertical), 2, rows, cols, below: 60) >= heavy / 2 else { continue }
        let blank = (2...7).allSatisfy { dx in
          (2...7).allSatisfy { dy in
            at(x == 0 ? dx * 36 / cols : 360 - dx * 36 / cols,
               y == 0 ? dy * 36 / rows : 360 - dy * 36 / rows) >= 245
          }
        }
        if blank { m.cells[i].feature = .outside }
      }
      return parts
    }
    // Worked sheets can contain pencil strokes or clipped rulings. On
    // small maps require the bold illustrated walls to enclose exactly
    // one printed label per room before preferring them to the worksheet.
    func labelledRooms() -> [Int]? {
      guard let illustration, !detectDoors, rows == cols, (5...8).contains(rows),
        seeds.count >= 2, seeds.count == m.labels?.count,
        !m.cells.contains(where: { $0.feature == .outside }) else { return nil }
      let widths = links.map { illustration.blackWidth($0.a, $0.side, rows, cols, below: 75) }
      let sorted = widths.sorted()
      let thick = sorted[sorted.count * 9 / 10]
      guard thick >= 18, sorted[sorted.count / 2] * 2 < thick,
        let parts = components(widths, thick / 2, illustrated: true),
        Set(parts).count == seeds.count, Set(seeds.map { parts[$0] }).count == seeds.count
      else { return nil }
      return parts
    }
    let measured = labelledRooms() ?? worksheetRooms() ?? illustratedRooms()
    links.sort { $0.cost < $1.cost }
    var region = Array(m.cells.indices)
    let unlabelled = seeds.isEmpty
    let strong = links.isEmpty ? 0 : max(140, links[links.count * 95 / 100].cost * 2 / 3)
    for link in links where measured == nil && m.cells[link.a].edges[link.side] == nil {
      let a = region[link.a]
      let b = region[link.b]
      if a == b || (seeds.contains(a) && seeds.contains(b)) { continue }
      if unlabelled && link.cost > strong { continue }
      let keep = seeds.contains(b) ? b : a
      let merge = keep == a ? b : a
      for i in region.indices where region[i] == merge { region[i] = keep }
    }
    if let measured { region = measured }
    for link in links
    where region[link.a] != region[link.b] && m.cells[link.a].edges[link.side] == nil {
      m.paint(.wall, link.a, link.side)
    }
    m.partitioned = true
  }
}

extension GridSample {
  // A reference can carry walls without occupancy shading. Remove the
  // page's lighting gradient before deciding whether two ink tones exist.
  func occupancyMask(_ rows: Int, _ cols: Int) -> [Bool]? {
    var shades = brightness(rows, cols)
    let paper = (0..<cols).map { col in
      (0..<rows).map { shades[$0 * cols + col] }.max()!
    }
    if rows >= 5 && cols >= 5 && paper.max()! - paper.min()! >= 24 {
      var depth = shades.indices.map { paper[$0 % cols] - shades[$0] }
      for row in 0..<rows {
        let indices = row * cols..<(row + 1) * cols
        let background = depth[indices].sorted()[cols / 4]
        for i in indices { depth[i] -= background }
      }
      guard depth.max()! >= 12 else { return nil }
      let threshold = min(18, max(12, depth.sorted()[depth.count * 9 / 10] * 7 / 10))
      let blocked = depth.map { $0 >= threshold }
      // A page crease or shadow can be the only dark outlier. Don't let
      // it veto every other illustrated object on a large worksheet.
      if rows * cols >= 64 && blocked.filter({ $0 }).count * 20 < blocked.count { return nil }
      return blocked
    }

    // In moderate side lighting, the page gradient can be as strong as
    // the printed shading. Preserve small differences within each column.
    if rows >= 5 && cols >= 5 && paper.max()! - paper.min()! >= 9 {
      for i in shades.indices { shades[i] -= paper[i % cols] }
    }
    let sorted = shades.sorted()
    var dark = sorted[sorted.count / 10]
    var light = sorted[sorted.count * 3 / 4]
    for _ in 0..<5 {
      let split = (dark + light) / 2
      let low = sorted.filter { $0 <= split }
      let high = sorted.filter { $0 > split }
      if low.isEmpty || high.isEmpty { break }
      dark = low.reduce(0, +) / low.count
      light = high.reduce(0, +) / high.count
    }
    let contrast = light - dark
    guard contrast >= 9 else { return nil }
    let cutoff = (light + dark) / 2
    // Water or other lightly tinted areas can form a third band. Prefer
    // a distinct break in the darker tones over cutting through that band.
    let gaps = zip(sorted, sorted.dropFirst()).filter {
      $0.0 >= dark - contrast / 2 && $0.1 <= cutoff && $0.1 - $0.0 >= 4
    }
    var boundary = cutoff
    if contrast >= 12, let gap = gaps.max(by: { $0.1 - $0.0 < $1.1 - $1.0 }),
      sorted.filter({ $0 <= gap.0 }).count >= 3,
      sorted.filter({ $0 >= gap.1 && $0 <= cutoff }).count >= max(5, shades.count / 8)
    {
      boundary = gap.0
    }
    if contrast >= 20,
      let gap = zip(sorted, sorted.dropFirst()).first(where: {
        $0.1 - $0.0 >= 9 && $0.0 <= dark + 3 && abs($0.1 - cutoff) <= 4
      }), sorted.filter({ $0 <= gap.0 }).count >= 4
    {
      boundary = min(boundary, gap.0)
    }
    let mask = shades.indices.map { i in
      guard shades[i] <= boundary else { return false }
      if shades[i] < dark { return true }
      // Reject gradual shadows at the page edges. Retain solid interiors.
      let row = i / cols
      let col = i % cols
      var localWhite = shades[i]
      for y in max(0, row - 1)...min(rows - 1, row + 1) {
        for x in max(0, col - 1)...min(cols - 1, col + 1) {
          localWhite = max(localWhite, shades[y * cols + x])
        }
      }
      return localWhite < cutoff - 1 || 2 * (localWhite - shades[i]) > contrast
    }
    // A diagonal shadow can leave the brightest square in every column
    // unchanged. Compare each candidate with the upper quartile of its
    // neighborhood. Use this estimate only when paper varies gradually
    // and the printed marks form a separate high-contrast band.
    guard min(rows, cols) >= 6, contrast >= 15 else { return mask }
    var local = [Int]()
    for i in shades.indices {
      let row = i / cols, col = i % cols
      var nearby = [Int]()
      for y in max(0, row - 1)...min(rows - 1, row + 1) {
        for x in max(0, col - 1)...min(cols - 1, col + 1) {
          nearby.append(shades[y * cols + x])
        }
      }
      local.append(nearby.sorted()[3 * nearby.count / 4])
    }
    let levels = Set(local).sorted()
    guard let low = levels.first, let high = levels.last, high - low >= 18,
      zip(levels, levels.dropFirst()).allSatisfy({ $1 - $0 <= 6 })
    else { return mask }
    let depth = shades.indices.map { local[$0] - shades[$0] }
    guard depth.allSatisfy({ $0 <= 7 || $0 >= 13 }),
      depth.filter({ $0 >= 13 }).count >= 5 else { return mask }
    return depth.map { $0 >= 13 }
  }
}

// Windows extend past the perimeter of the illustrated grid and may be
// absent from the worksheet. Sample across both sides of the printed edge.
extension Pixels {
  static func wideWindow(_ values: [Int]) -> Bool {
    guard values.count == 43 else { return false }
    for mid in 16...26 {
      for step in 5...7 {
        let a = mid - step, b = mid + step
        let left = values[a-1...a+1].min()!, right = values[b-1...b+1].min()!
        // Both panes should have similar brightness. A dark header
        // above a light board can also produce three narrow strokes.
        let first = values[a+2...mid-2].max()!, second = values[mid+2...b-2].max()!
        let pane = min(first, second)
        if abs(first - second) < 45, pane > 105, pane - values[mid] > 38, pane - max(left, right) > 32,
          values[a-3] - left > 30, values[b+3] - right > 30,
          values[a-1...b+1].filter({ $0 < pane - 25 }).count <= 8 {
          return true
        }
      }
    }
    return false
  }

  // Some windows have no matching clue. After room detection, require a
  // pair of similarly bright panes between three narrow, evenly spaced
  // strokes. Search only existing walls so furniture cannot split a room.
  static func framedWindow(_ profile: [Int]) -> Bool {
    guard profile.count == 64 else { return false }
    func average(_ start: Int, _ end: Int) -> Double {
      Double(profile[start..<end].reduce(0, +)) / Double(end - start)
    }
    for mid in 19...45 {
      let center = profile[mid-1...mid+1].min()!
      for gap in 7...10 {
        let a = mid - gap, b = mid + gap
        let left = profile[a-1...a+1].min()!, right = profile[b-1...b+1].min()!
        let lightest = max(left, right, center)
        guard lightest - min(left, right, center) < 65 else { continue }
        let first = average(a + 3, mid - 2), second = average(mid + 3, b - 2)
        let pane = min(first, second)
        guard abs(first - second) < 35, pane > 110, pane - Double(lightest) > 80,
          average(a - 4, a - 1) - Double(left) > 80 / 1.7,
          average(b + 2, b + 5) - Double(right) > 80 / 1.7,
          profile[a...b].filter({ Double($0) < pane - 28 }).count < 10
        else { continue }
        return true
      }
    }
    return false
  }

  // At an exterior window the frame protrudes beyond the printed wall.
  // Locate the wall at the ends of this cell, then look outward for the
  // raised rim and two similarly bright panes separated by a thin stroke.
  static func protrudingWindow(_ profile: [Int], ends: [Int]) -> Bool {
    guard profile.count == 64, ends.count == 64,
      let wall = (12..<52).min(by: { ends[$0] < ends[$1] }) else { return false }
    for shift in 5...11 {
      let left = wall - shift
      guard left >= 2, ends[left] / 4 - profile[left] >= 30,
        profile[left - 2] - profile[left] >= 30, profile[left + 3] - profile[left] >= 30
      else { continue }
      for gap in 6...10 {
        let mid = left + gap, right = mid + gap
        guard right + 1 < profile.count else { continue }
        let center = profile[mid-1...mid+1].min()!
        let rim = profile[right-1...right+1].min()!
        let first = profile[left+2...mid-2].max()!
        let second = profile[mid+2...right-2].max()!
        let pane = min(first, second)
        if pane >= 145, abs(first - second) <= 38,
          pane - max(center, rim, profile[left]) > 45,
          profile[left...right].filter({ $0 < pane - 40 }).count <= 10 {
          return true
        }
      }
    }
    return false
  }

  func recoverWindows(_ board: inout MapBoard) {
    guard board.corners.count == 4, board.manuallyEdited != true else { return }
    let p = board.corners
    let rows = board.rows, cols = board.cols
    for i in board.cells.indices {
      let row = i / cols, col = i % cols
      for side in 0..<4 where board.cells[i].edges[side] == .wall {
        if (side == 0 && row > 0) || (side == 3 && col > 0) { continue }
        let vertical = side % 2 == 1
        func sample(_ j: Int, _ pos: Int) -> Int {
          let across = Double(j - 32) * 0.015
          let along = Double(pos) / 64
          let x = vertical ? across + (side == 1 ? 1 : 0) : along
          let y = vertical ? along : across + (side == 2 ? 1 : 0)
          let u = (Double(col) + x) / Double(cols)
          let v = (Double(row) + y) / Double(rows)
          let l = p[0].x + (p[3].x - p[0].x) * v, r = p[1].x + (p[2].x - p[1].x) * v
          let top = p[0].y + (p[3].y - p[0].y) * v, bottom = p[1].y + (p[2].y - p[1].y) * v
          return at(l + (r - l) * u, top + (bottom - top) * u)
        }
        var profile = [Int]()
        for j in 0..<64 {
          var total = 0
          for pos in stride(from: 17, to: 49, by: 3) { total += sample(j, pos) }
          profile.append(total / 11)
        }
        if Self.framedWindow(profile) {
          board.paint(.window, i, side)
          continue
        }
        // Nameplates also project outside the border.
        guard board.neighbor(i, side) == nil,
          board.labels?.contains(where: { board.labelCell($0) == i }) != true else { continue }
        let reverse = side == 1 || side == 2
        if reverse { profile.reverse() }
        var ends = [Int]()
        for j in 0..<64 {
          let x = reverse ? 63 - j : j
          var near = 0, far = 0
          for pos in 0..<4 {
            near += sample(x, pos)
            far += sample(x, 63 - pos)
          }
          ends.append(min(near, far))
        }
        // Compare the rim with four-sample sums without rounding the
        // wall position to a different pixel on a low-contrast page.
        if Self.protrudingWindow(profile, ends: ends) { board.paint(.window, i, side) }
      }
    }
  }

  func readWindows(_ board: inout MapBoard) {
    let points = board.corners
    guard points.count == 4 else { return }
    let a = points[0]
    let b = points[1]
    let c = points[2]
    let d = points[3]
    func sample(_ u: Double, _ v: Double) -> Int {
      let left = a.x + (d.x - a.x) * v
      let right = b.x + (c.x - b.x) * v
      let top = a.y + (b.y - a.y) * u
      let bottom = d.y + (c.y - d.y) * u
      return at(left + (right - left) * u, top + (bottom - top) * v)
    }
    let rows = board.rows
    let cols = board.cols
    for side in 0...3 {
      let vertical = side % 2 == 1
      for i in 0..<(vertical ? rows : cols) {
        let index = [i, (i + 1) * cols - 1, (rows - 1) * cols + i, i * cols][side]
        guard board.cells[index].feature != .outside, ![Feature.window, .door].contains(board.cells[index].edges[side] ?? .wall) else {
          continue
        }
        var profile = [Int]()
        for offset in -21...21 {
          var value = 0
          for position in 3...7 {
            let along = Double(i) + Double(position) / 10
            let across = Double(offset) / 40
            let x = vertical ? (side == 1 ? Double(cols) : 0) + across : along
            let y = vertical ? along : (side == 2 ? Double(rows) : 0) + across
            value += sample(x / Double(cols), y / Double(rows))
          }
          profile.append(value / 5)
        }
        // On small grids the frame is wider in cell units. Look for
        // three separate narrow strokes with two bright gaps.
        // Lettering on a sign along the frame can mimic a wider window.
        if rows == cols && (5...8).contains(rows) && Self.wideWindow(profile),
          board.labels?.contains(where: { board.labelCell($0) == index }) != true {
          board.paint(.window, index, side)
          continue
        }
        // Two thin outlines and a central pane divider. Permit a shift
        // of up to a quarter square for curvature near the book binding.
        for mid in 11...31 {
          let left = profile[(mid - 6)...(mid - 4)].min()!
          let right = profile[(mid + 4)...(mid + 6)].min()!
          let pane = min(
            profile[(mid - 3)...(mid - 2)].max()!, profile[(mid + 2)...(mid + 3)].max()!)
          if pane - max(left, right, profile[mid]) >= 30,
            profile[mid - 8] - left > 22, profile[mid + 8] - right > 22
          {
            // A solid wall next to lettering can also produce three dips.
            let band = profile[(mid - 7)...(mid + 7)]
            let strokes = band.filter { $0 < pane - 25 }
            if band.split(whereSeparator: { $0 >= pane - 55 }).contains(where: { $0.count >= 3 }) {
              continue
            }
            guard strokes.count <= 7, max(left, right) - min(left, right) < 40 else { continue }
            board.paint(.window, index, side)
            break
          }
        }
      }
    }
  }
}

// Couplings connect the cars into a single ink component. Look for a row
// of separate roofs, then trace each side down to the floor above the wheels.
extension Pixels {
  func trainGrids(count: Int) -> [[CGPoint]] {
    guard (2...8).contains(count), width >= 240, height >= 240 else { return [] }
    let unit = width / count
    let tolerance = max(3, unit / 20)
    func dark(_ x: Int, _ y: Int) -> Bool {
      x >= 0 && y >= 0 && x < width && y < height && values[y * width + x] < 78
    }
    var roofs = [ClosedRange<Int>]()
    var level = 0
    for y in stride(from: height / 3, to: height - unit / 2, by: tolerance / 2) {
      var runs = [ClosedRange<Int>]()
      var start = 0
      var last = -unit
      for x in stride(from: 0, to: width, by: 2) {
        if !(y..<(y + tolerance)).contains(where: { dark(x, $0) }) { continue }
        if x - last > tolerance / 3 {
          if last - start >= unit / 2 { runs.append(start...last) }
          start = x
        }
        last = x
      }
      if last - start >= unit / 2 { runs.append(start...last) }
      guard runs.count == count, runs.allSatisfy({ $0.count < unit }) else { continue }
      let clearAbove = runs.allSatisfy { run in
        let samples = stride(from: run.lowerBound, through: run.upperBound, by: 4)
        return samples.filter { dark($0, y - tolerance) }.count * 4 < run.count / 5
      }
      guard clearAbove else { continue }
      if runs.reduce(0, { $0 + $1.count }) > roofs.reduce(0, { $0 + $1.count }) {
        roofs = runs
        level = y
      }
    }
    var grids = [[CGPoint]]()
    for roof in roofs {
      let size = roof.count
      func top(_ x: Int) -> Int {
        let offsets = (-size / 16...size / 16).compactMap { dx in
          (level - tolerance...level + tolerance).first { dark(x + dx, $0) }
        }.sorted()
        return offsets.isEmpty ? level : offsets[offsets.count / 2]
      }
      let l = roof.lowerBound
      let r = roof.upperBound
      let leftTop = top(l + size / 8)
      let rightTop = top(r - size / 8)
      let middle = (leftTop + rightTop) / 2
      // Find a dark line spanning the full play field, excluding the
      // shorter compartment walls and the undercarriage below it.
      var bottom: (y: Int, slope: Int, score: Int)?
      for y in (middle + size * 9 / 10)...(middle + size * 6 / 5) {
        for slope in stride(from: -size / 16, through: size / 16, by: 2) {
          var score = 0
          for x in stride(from: l + size / 16, to: r - size / 16, by: 3) {
            let v = y + (x - (l + r) / 2) * slope / size
            if dark(x, v) { score += 2 }
            if dark(x, v) && !dark(x, v - 6) { score += 1 }
          }
          score -= (y - middle - size * 9 / 10) * 2 / 3
          if score > (bottom?.score ?? 0) { bottom = (y, slope, score) }
        }
      }
      guard let bottom, bottom.score > size / 3 else { return [] }
      func edge(_ left: Bool, _ y: Int) -> Int {
        let base = left ? l : r
        let direction = left ? 1 : -1
        let samples = (-size / 30...size / 30).compactMap { dy -> Int? in
          guard
            let offset = (-size / 8...size / 8).first(where: {
              dark(base + $0 * direction, y + dy) && dark(base + ($0 + 2) * direction, y + dy)
            })
          else { return nil }
          return base + direction * offset
        }.sorted()
        return samples.isEmpty ? base : samples[samples.count / 2]
      }
      let inset = max(2, size / 50)
      func point(_ x: Int, _ y: Int) -> CGPoint {
        CGPoint(x: Double(x) / Double(width), y: Double(y) / Double(height))
      }
      grids.append([
        point(edge(true, leftTop + size / 6) + inset, leftTop + inset),
        point(edge(false, rightTop + size / 6) - inset, rightTop + inset),
        point(edge(false, bottom.y - size / 7) - inset, bottom.y + bottom.slope / 2),
        point(edge(true, bottom.y - size / 7) + inset, bottom.y - bottom.slope / 2),
      ])
    }
    return grids
  }
}

extension Pixels {
  // The number inside a printed star is often omitted by text recognition.
  // Use the two short captions as a scale and center for the numeral. Compare
  // only known glyphs and decline ambiguous, incomplete or low-contrast reads.
  func outlawBadge(in lines: [Line]) -> Int? {
    if let singular = lines.first(where: { $0.text.uppercased() == "OUTLAW" }),
      lines.contains(where: {
        $0.text.uppercased() == "THERE IS" && abs($0.x - singular.x) < 0.015
          && (0.008...0.05).contains(singular.y - $0.y)
      })
    {
      return 1
    }
    guard let bottom = lines.first(where: { $0.text.uppercased() == "OUTLAWS" }),
      let top = lines.first(where: {
        ["THERE ARE", "HERE ARE"].contains($0.text.uppercased())
          && abs($0.x - bottom.x) < 0.012 && (0.009...0.045).contains(bottom.y - $0.y)
      }),
      !lines.contains(where: {
        $0.y > top.y && $0.y < bottom.y && abs($0.x - bottom.x) < 0.012 && Int($0.text) != nil
      })
    else { return nil }
    let midX = (top.x + bottom.x) / 2
    let midY = (top.y + bottom.y) / 2
    let unit = (bottom.y - top.y) / 16
    let prototypes = [
      [62, 98, 99, 103, 102, 56, 28, 70, 98, 127, 127, 0],
      [60, 118, 103, 102, 48, 60, 96, 102, 103, 115, 28, 0],
    ]
    var costs = [96, 96]
    for dy in -2...2 {
      for dx in -2...2 {
        var samples = [Int]()
        for r in 0..<12 {
          for c in 0..<8 {
            let x =
              midX + (Double(c) - 3.5 + Double(dx) / 2) * unit * Double(height) / Double(width)
            let y = midY + (Double(r) - 5.5 + Double(dy) / 2) * unit
            samples.append(at(x, y))
          }
        }
        let levels = samples.sorted()
        guard levels[80] - levels[15] > 48 else { continue }
        let threshold = (levels[80] + levels[15]) / 2
        for j in prototypes.indices {
          var cost = 0
          for k in samples.indices {
            let expected = (prototypes[j][k / 8] & (1 << (k % 8))) != 0
            if expected != (samples[k] < threshold) { cost += 1 }
          }
          costs[j] = min(costs[j], cost)
        }
      }
    }
    guard min(costs[0], costs[1]) <= 14, abs(costs[0] - costs[1]) >= 5 else { return nil }
    return costs[0] < costs[1] ? 2 : 3
  }
}

extension GridSample {
  // Trace unruled paper from the perimeter. A notch can begin anywhere
  // along an edge. Start only where two sides are missing, then follow
  // gaps to the end of the notch, even if its last cell has three walls.
  func clipSteps(_ map: inout MapBoard, illustration: GridSample? = nil) {
    let rows = map.rows
    let cols = map.cols
    guard min(rows, cols) >= 5 else { return }
    func stroke(_ edge: Int, _ start: Int, _ vertical: Bool) -> Int {
      let n = vertical ? cols : rows
      let length = vertical ? rows : cols
      var best = 0
      for shift in -min(8, 90 / n)...min(8, 90 / n) {
        let x = edge * 360 / n + shift
        guard (0...360).contains(x) else { continue }
        var score = 0
        for t in 2...8 {
          let y = (10 * start + t) * 36 / length
          func value(_ u: Int) -> Int { vertical ? at(u, y) : at(y, u) }
          let paper = max(value(x - 6), value(x + 6))
          if paper - value(x) >= 12 { score += 1 }
        }
        best = max(best, score)
      }
      return best
    }
    let horizontal = (0...rows).map { r in (0..<cols).map { stroke(r, $0, false) } }
    let vertical = (0..<rows).map { r in (0...cols).map { stroke($0, r, true) } }
    func sides(_ i: Int) -> [Int] {
      let r = i / cols
      let c = i % cols
      return [horizontal[r][c], vertical[r][c + 1], horizontal[r + 1][c], vertical[r][c]]
    }
    // A faint or badly aligned sheet cannot reliably establish the outline.
    let all = horizontal.flatMap { $0 } + vertical.flatMap { $0 }
    guard all.filter({ $0 >= 4 }).count * 4 >= all.count * 3 else { return }
    var pending = [Int]()
    for i in map.cells.indices {
      let r = i / cols
      let c = i % cols
      let outer = [r == 0, c == cols - 1, r == rows - 1, c == 0]
      let scores = sides(i)
      let missing = scores.indices.filter { scores[$0] < 3 }
      // A tilted sheet can lose several parallel rulings in a row
      // while retaining all cross-strokes. Require a closed notch.
      if missing == [0, 2] || missing == [1, 3] {
        let step = missing[0] == 0 ? cols : 1
        let j = i + (outer[missing[0]] ? step : -step)
        guard map.cells.indices.contains(j),
          sides(j)[outer[missing[0]] ? missing[1] : missing[0]] >= 4
        else { continue }
      }
      if missing.count >= 2 && missing.contains(where: { outer[$0] }) { pending.append(i) }
    }
    var cut = Set<Int>()
    while let i = pending.popLast() {
      guard cut.insert(i).inserted else { continue }
      let edges = sides(i)
      for side in edges.indices where edges[side] < 3 {
        let j = i + [-cols, 1, cols, -1][side]
        if map.cells.indices.contains(j), abs(i % cols - j % cols) <= 1 { pending.append(j) }
      }
    }
    guard cut.count * 3 < map.cells.count else { return }
    // A fit to the interior rulings can move the outer border off a curved
    // worksheet. A confidently recognized printed object inside a proposed
    // notch contradicts that cut. Preserve the connected patch, including
    // blank cells, without affecting separate notches elsewhere.
    if let illustration, !cut.isEmpty, occupancyMask(rows, cols) == nil {
      var keep = cut.filter { i in
        let kind = map.cells[i].feature
        guard kind != .floor, kind != .blocked, kind != .outside else { return false }
        let shape = SymbolPrint(illustration, i, rows: rows, cols: cols)
        return [SymbolPrint.samples, SymbolPrint.bookSamples].contains { library in
          library[kind]?.contains { shape.distance($0) <= 10 } == true
        }
      }
      while let i = keep.popFirst() {
        guard cut.remove(i) != nil else { continue }
        for j in [i - cols, i + 1, i + cols, i - 1]
          where cut.contains(j) && abs(i % cols - j % cols) <= 1 {
          keep.insert(j)
        }
      }
    }
    for i in cut { map.cells[i].feature = .outside }

  }
}

extension GridSample {
  // The pale line near the spine can disappear into the page. The detected
  // left edge then starts one column late. Recover the missing strip from
  // repeated vertical strokes in both halves, including the outer border.
  func expandedWorksheet(_ n: Int, pixels: Pixels) -> GridSample? {
    guard (6...16).contains(n) else { return nil }
    let width = (corners[1].x + corners[2].x - corners[0].x - corners[3].x) * Double(pixels.width)
    let height = (corners[2].y + corners[3].y - corners[0].y - corners[1].y) * Double(pixels.height)
    guard height > 0, (0.76...0.975).contains(width / height) else { return nil }
    func point(_ x: Double, _ y: Double) -> CGPoint {
      let u = x / 360, v = y / 360
      func mix(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        (a + (b-a)*u)*(1-v) + (d + (c-d)*u)*v
      }
      return CGPoint(x: mix(corners[0].x, corners[1].x, corners[2].x, corners[3].x),
                     y: mix(corners[0].y, corners[1].y, corners[2].y, corners[3].y))
    }
    func fit(_ start: Int) -> (Int, Int)? {
      var ink = Array(repeating: 0, count: 500)
      for y in stride(from: start, to: start+140, by: 3) {
        let row = (-100...399).map { x in
          let p = point(Double(x), Double(y))
          return pixels.at(p.x, p.y)
        }
        for x in 6..<494 {
          ink[x] += max(0, min(32, min(row[x-6],row[x+6]) - row[x] - 4))
        }
      }
      func score(_ a: Int, _ b: Int) -> Int {
        var total = 0
        for i in 0...n {
          let x = 100 + a + ((b-a)*i + n/2)/n
          let strength = ink[x] + (ink[x-1]+ink[x+1])/2
          if i == 0 && strength < 360 { return 0 }
          total += min(1300, strength)
        }
        return total
      }
      var best = max(760*(n+1), score(0, 360)*5/4)
      var limits: (Int, Int)?
      for a in -90...0 {
        for b in 344...370 {
          let value = score(a,b)
          if value > best { best = value; limits = (a,b) }
        }
      }
      return limits
    }
    guard let top = fit(20), let bottom = fit(200),
      top.0 + bottom.0 < -300/n, abs(top.0-bottom.0) <= 18, abs(top.1-bottom.1) <= 14,
      abs(width / height * Double(top.1-top.0+bottom.1-bottom.0)/720 - 1) < 0.065
    else { return nil }
    func extend(_ a: Int, _ b: Int) -> Double { Double(3*a-b)/2 }
    let points = [point(extend(top.0,bottom.0),0), point(extend(top.1,bottom.1),0),
                  point(extend(bottom.1,top.1),360), point(extend(bottom.0,top.0),360)]
    guard points.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }) else { return nil }
    let result = GridSample(pixels, points)
    return result.confirmedSize() == n ? result : nil
  }

  // A shadow or a pencilled note can make the outline follow the paper
  // instead of the grid. Recover the pitch and origin together. Two strips
  // per axis allow opposite sides of a photographed page to tilt differently.
  func insetWorksheet(_ n: Int, pixels: Pixels) -> GridSample? {
    guard (6...16).contains(n) else { return nil }
    func limits(_ vertical: Bool, _ start: Int) -> (Int, Int)? {
      var ink = [Int](repeating: 0, count: 361)
      for x in 5...355 {
        for y in stride(from: start, to: start + 120, by: 2) {
          func value(_ u: Int) -> Int { vertical ? at(u, y) : at(y, u) }
          let depth = min(value(x - 5), value(x + 5)) - value(x)
          ink[x] += min(32, max(0, depth - 5))
        }
      }
      // Cap each ruling's contribution so a few heavy walls cannot win.
      let profile = ink.indices.map { x in
        min(1600, ink[x] + (ink[max(0, x-1)] + ink[min(360, x+1)]) / 2)
      }
      func score(_ lo: Int, _ hi: Int) -> Int {
        var sum = 0
        for i in 0...n {
          sum += profile[lo + ((hi - lo) * i + n/2) / n]
        }
        return sum
      }
      var best = 0, left = 0, right = 360
      for lo in 5...50 {
        for hi in 310...355 where hi - lo >= 270 {
          let s = score(lo, hi)
          if s > best { best = s; left = lo; right = hi }
        }
      }
      guard best > 820 * (n + 1), best > score(0, 360) * 3 / 2 else { return nil }
      return (left, right)
    }
    guard let top = limits(true, 30), let bottom = limits(true, 210),
      let left = limits(false, 30), let right = limits(false, 210)
    else { return nil }
    func extend(_ a: Int, _ b: Int) -> Double { Double(3*a - b) / 720 }
    let u = [extend(top.0, bottom.0), extend(top.1, bottom.1),
             extend(bottom.1, top.1), extend(bottom.0, top.0)]
    let v = [extend(left.0, right.0), extend(right.0, left.0),
             extend(right.1, left.1), extend(left.1, right.1)]
    let a = corners[0], b = corners[1], c = corners[2], d = corners[3]
    var points = [CGPoint]()
    for i in 0..<4 {
      let x = u[i], y = v[i]
      guard (0...1).contains(x), (0...1).contains(y) else { return nil }
      func mix(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        (a + x * (b-a)) * (1-y) + (d + x * (c-d)) * y
      }
      points.append(CGPoint(x: mix(a.x,b.x,c.x,d.x), y: mix(a.y,b.y,c.y,d.y)))
    }
    let result = GridSample(pixels, points)
    // Demand continuous narrow strokes at the predicted interior lines.
    // Isolated pencil marks and room walls alone cannot confirm the grid.
    for vertical in [true, false] {
      var supported = 0
      for i in 1..<n {
        let mid = 360 * i / n
        var hits = 0
        for y in stride(from: 10, to: 350, by: 2) {
          func value(_ x: Int) -> Int { vertical ? result.at(x, y) : result.at(y, x) }
          let paper = min(value(mid - 7), value(mid + 7))
          if (mid-3...mid+3).contains(where: { value($0) + 14 < paper }) { hits += 1 }
        }
        if hits >= 85 { supported += 1 }
      }
      guard supported * 5 >= (n - 1) * 4 else { return nil }
    }
    return result
  }

  // Search small corrections to each corner when a stepped outline leaves
  // a corner unobserved. Score the repeating rulings across the whole sheet.
  func refittedSteps(_ n: Int, pixels: Pixels) -> GridSample? {
    guard n >= 5 else { return nil }
    // A notch leaves a corner unobserved. Correct pitch alone cannot
    // establish where its last few rulings cross the top or side.
    var shape = MapBoard("", n, n)
    clipSteps(&shape)
    guard shape.cells.contains(where: { $0.feature == .outside }) else { return nil }
    return fittedSheet(n, pixels: pixels)
  }

  func fittedSheet(_ n: Int, pixels: Pixels) -> GridSample? {
    guard (4...16).contains(n) else { return nil }
    let w = abs(corners[1].x - corners[0].x)
    let h = abs(corners[3].y - corners[0].y)
    func score(_ p: [CGPoint]) -> Int {
      var sum = 0
      for i in 1..<n {
        for j in 0..<n {
          for vertical in [true, false] {
            let a = Double(i) / Double(n)
            let b = (Double(j) + 0.5) / Double(n)
            let u = vertical ? a : b
            let v = vertical ? b : a
            let x = (p[0].x * (1 - u) + p[1].x * u) * (1 - v) + (p[3].x * (1 - u) + p[2].x * u) * v
            let y = (p[0].y * (1 - u) + p[1].y * u) * (1 - v) + (p[3].y * (1 - u) + p[2].y * u) * v
            func value(_ offset: Double) -> Int {
              pixels.at(x + (vertical ? offset * w : 0), y + (vertical ? 0 : offset * h))
            }
            let paper = min(value(-0.022), value(0.022))
            let line = min(value(-0.004), value(0), value(0.004))
            sum += max(0, min(35, paper - line - 4))
          }
        }
      }
      return sum
    }
    var points = corners
    let initial = score(points)
    var best = initial
    for step in [0.016, 0.006] {
      for i in points.indices {
        let start = points[i]
        for x in -3...3 {
          for y in -3...3 {
            var proposal = points
            proposal[i] = CGPoint(
              x: start.x + Double(x) * step * w, y: start.y + Double(y) * step * h)
            let value = score(proposal)
            if value > best {
              best = value
              points = proposal
            }
          }
        }
      }
    }
    guard best > initial * 11 / 10 else { return nil }
    let result = GridSample(pixels, points)
    return result.confirmedSize() == n ? result : nil
  }
}

extension Pixels {
  // Map-only spreads sometimes put two matching worksheets ABOVE their
  // artwork. A landmark may extend beyond the top border and connect to
  // the decoration. Use the ruled pair to isolate the illustrated band.
  func scenesBelowWorksheets() -> (scenes: [Outline], sheets: [Outline], size: Int)? {
    let sheets = outlines(light: true).filter {
      $0.bounds.midY < 0.45 && $0.bounds.width > 0.1 && abs($0.ratio - 1) < 0.1
    }.sorted { $0.bounds.midX < $1.bounds.midX }
    guard sheets.count == 2, sheets[0].bounds.midX < 0.5, sheets[1].bounds.midX > 0.5,
      abs(sheets[0].bounds.midY - sheets[1].bounds.midY) < 0.04,
      abs(sheets[0].width / sheets[1].width - 1) < 0.12
    else { return nil }
    let axes = sheets.map { GridSample(self, $0.points) }.flatMap { grid in
      [grid.rulingCount(vertical: true), grid.rulingCount(vertical: false)].compactMap { $0 }
    }
    guard let size = axes.first(where: { n in axes.filter { $0 == n }.count >= 3 }) else {
      return nil
    }
    let start = sheets.map { $0.bounds.maxY + $0.bounds.height * 0.20 }.min()!
    var clipped = self
    let end = Int(start * Double(height)) * width
    clipped.values.replaceSubrange(0..<end, with: repeatElement(UInt8(255), count: end))
    let scenes = clipped.outlines(thresholds: [40, 48, 60, 70, 82, 95, 105, 118, 128]).filter {
      abs($0.ratio - 1) < 0.1 && $0.bounds.width > 0.20 && $0.bounds.minY - start < 0.09
    }.sorted { $0.bounds.midX < $1.bounds.midX }
    guard scenes.count == sheets.count,
      zip(scenes, sheets).allSatisfy({ scene, ref in
        (0.4...0.7).contains(ref.width / scene.width) && scene.bounds.minX < ref.bounds.midX
          && ref.bounds.midX < scene.bounds.maxX
          && GridSample(self, scene.points).rulingCount(vertical: true) == size
      })
    else { return nil }
    return (scenes, sheets, size)
  }
}
