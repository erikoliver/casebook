// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import Foundation

extension Scan {
  // The class is encoded by the card backing, including the victim's card.
  // Look for purple, gold and neutral cards only when noble/knight vocabulary
  // is present, as other chapters use unrelated portrait colors.
  mutating func classes(_ anchors: [CGPoint]) {
    let vocabulary = lines.map(\.text).joined(separator: " ").lowercased()
    if vocabulary.contains("glyph") || vocabulary.contains("anubis") {
      rules += "\n" + CaseRules.glyphCaption
    }
    if vocabulary.contains("ship") && (vocabulary.contains("island")
      || (vocabulary.contains("water") && vocabulary.contains("at sea"))) {
      rules += "\n" + CaseRules.shipCaption
      let names = Self.islandNames(lines)
      if names.count > 1 && vocabulary.contains("which is which") {
        rules += "\nIdentify the islands: " + names.joined(separator: ", ") + "."
      }
    }
    let explicit = vocabulary.contains("noble") || vocabulary.contains("knight")
      || vocabulary.contains("villager")
    // Earlier spreads teach the roles visually, without mentioning them in a clue.
    let spread = anchors.count >= 5 && anchors.allSatisfy { $0.x < 0.5 }
      && lines.first?.text == title && title.first?.isNumber == true
      && people.allSatisfy { $0.role.isEmpty }
    guard explicit || spread else { return }
    let w = 500
    let h = Int(Double(w) * Double(image.height) / Double(image.width))
    var rgb = [UInt8](repeating: 0, count: w * h * 4)
    rgb.withUnsafeMutableBytes { buf in
      let ctx = CGContext(
        data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      ctx?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    // A noble's banner hangs from a rod with a dark knob at each end.
    // Search both sides above the nameplate, allowing for page tilt.
    func hasBanner(_ point: CGPoint) -> Bool {
      let cx = Int(point.x * Double(w)), cy = Int(point.y * Double(h))
      func light(_ x: Int, _ y: Int) -> Int {
        Int(rgb[(y * w + x) * 4 + 1])
      }
      func knob(_ side: Int, _ y: Int) -> Bool {
        for offset in 14...23 {
          let x = cx + side * offset
          guard x >= 3, x < w - 3 else { continue }
          let center = light(x, y)
          if light(x, y - 3) > center + 45 && light(x, y + 3) > center + 35
            && light(x + side * 3, y) > center + 40 { return true }
        }
        return false
      }
      guard cy >= 51, cy < h else { return false }
      for y in (cy - 43)...(cy - 27) where knob(-1, y) {
        if (y - 5...y + 5).contains(where: { knob(1, $0) }) { return true }
      }
      return false
    }
    var samples = [(purple: Int, gold: Int, blue: Int, magenta: Int, banner: Bool)]()
    for a in anchors {
      var blues = [Int](), magentas = [Int]()
      var purple = 0
      var gold = 0
      for dy in -25 ... -7 {
        for dx in -14...14 where abs(dx) >= 9 {
          let x = Int(a.x * Double(w)) + dx
          let y = Int(a.y * Double(h)) + dy
          guard x >= 0, x < w, y >= 0, y < h else { continue }
          let p = (y * w + x) * 4
          let r = Int(rgb[p])
          let g = Int(rgb[p + 1])
          let b = Int(rgb[p + 2])
          blues.append(b - r)
          magentas.append(r + b - 2 * g)
          if b > g + 10 && b > r + 4 { purple += 1 }
          if r > b + 35 && g > b + 25 && g > 120 { gold += 1 }
        }
      }
      let mid = blues.count / 2
      samples.append((purple, gold, blues.isEmpty ? 0 : blues.sorted()[mid],
                      magentas.isEmpty ? 0 : magentas.sorted()[mid], hasBanner(a)))
    }
    // The ends of the wooden planks also trip the paired dark-edge test.
    // Require a combination of wood, purple cloth and neutral shields.
    let backing = samples.map { sample -> String in
      if sample.magenta >= 17 && sample.purple > 75 { return "Noble" }
      if sample.banner && sample.blue < 26 && sample.purple < 110 { return "Villager" }
      return "Knight"
    }
    if spread, samples.allSatisfy({ (-35...60).contains($0.magenta) }),
      backing.contains("Noble"), backing.contains("Knight"),
      backing.filter({ $0 == "Villager" }).count >= 2 {
      for i in people.indices { people[i].role = backing[i] }
      rules += "\n" + CaseRules.roleCaption
      return
    }
    guard explicit else { return }
    rules += "\n" + CaseRules.roleCaption
    // Under a strong blue cast, even the neutral shields look blue. Compare
    // the backings with one another and use the banner silhouette as evidence.
    let cool = !samples.isEmpty && samples.map(\.blue).sorted()[samples.count / 2] > 30
    for (i, sample) in samples.enumerated() {
      if cool {
        let banner = sample.magenta > 40 || (sample.banner && sample.magenta > 12)
        people[i].role = banner ? "Noble" : sample.blue < 30 ? "Villager" : "Knight"
      } else {
        let banner = sample.purple > 22 && (sample.banner || sample.magenta > 25)
        people[i].role = banner ? "Noble" : sample.gold > 100 ? "Villager" : "Knight"
      }
    }
  }
}

extension Person {
  static func isClassExample(_ clue: String) -> Bool {
    let text = CaseRules.normalized(clue)
    return ["a knight can be in any area", "a noble must be in a noble area",
            "a villager can t be in a noble area", "a villager cannot be in a noble area"]
      .contains { text.hasPrefix($0) }
  }
}

extension MapBoard {
  var needsObjectColors: Bool {
    cells.contains { [.blocked, .shrub, .shelf].contains($0.feature) }
  }

  mutating func readColors(_ photo: CGImage, grid: GridSample, rules: CaseRules,
                           worksheet: GridSample? = nil) {
    let marked = !rules.glyphs.isEmpty || !rules.tasks.isEmpty
    let tomatoes = rules.totals[.tomatoSplatter] != nil
    if let worksheet, worksheet.occupancyMask(rows, cols) == nil {
      recoverTintedWorksheet(photo, grid, worksheet, rules)
    }
    guard rules.classes || needsObjectColors || marked || tomatoes else { return }
    guard let image = alignedImage(photo) else { return }
    let unit = 32
    let width = cols * unit, height = rows * unit
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    pixels.withUnsafeMutableBytes { bytes in
      let context = CGContext(
        data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    var scores = [Int]()
    for i in cells.indices {
      var stamp = StampColors()
      var purple = 0
      var foliage = 0, dark = 0, white = 0, red = 0
      for y in 0..<32 {
        for x in 0..<32 {
          let k = ((i / cols * unit + y) * width + i % cols * unit + x) * 4
          let r = Int(pixels[k]), g = Int(pixels[k + 1]), b = Int(pixels[k + 2])
          if marked { stamp.sample(x,y,r,g,b) }
          guard (2..<30).contains(x), (2..<30).contains(y) else { continue }
          if x >= 3 && x < 29 && y >= 3 && y < 29,
            r > g + 9 && b > g - 4 && b < r + 25 && r > 145 { purple += 1 }
          if r > g + 45 && r > b + 30 { red += 1 }
          if g > b + 32 && g > r - 10 && r > b + 18 { foliage += 1 }
          if max(r, g, b) < 88 { dark += 1 }
          if min(r, g, b) > 175 && max(r, g, b) - min(r, g, b) < 30 { white += 1 }
        }
      }
      let f = cells[i].feature
      // A broad red patch on a playable square marks a splatter. Small red
      // details on furniture and pink floor tiles should not qualify.
      if tomatoes, !rules.blocks(f), red >= 90 {
        cells[i].feature = .tomatoSplatter
      }
      if marked, f != .outside {
        if f.cornerMarker && f != .crown {
          cells[i].marker = f
          cells[i].feature = .floor
        }
        if let worksheet, cells[i].marker == nil,
          let marker = stamp.marker(worksheet, i, rows, cols, rules) {
          cells[i].marker = marker
          if f == .blocked { cells[i].feature = .floor }
        }
      }
      // A locally aligned symbol can sit outside the nominal color sample.
      // Keep a recovered shrub when the book uses muted foliage.
      if cells[i].marker == nil, [.blocked, .shrub, .shelf].contains(f), rules.blocks(f),
        !(recoveredObjects == true && (f == .shrub || (f == .shelf && rules.classes))) {
        cells[i].feature = grid.outdoorObject(i, rows: rows, cols: cols, original: f,
          foliage: foliage, dark: dark, white: white, rules: rules)
      }
      scores.append(purple)
    }
    guard rules.classes else { return }
    // A pink or lavender floor covers at least a fifth of the inset sample.
    // Blue water and small patches of color on objects should not qualify.
    let strong = Set(cells.indices.filter { scores[$0] >= 150 && cells[$0].feature != .outside })
    let gray = Pixels(image)
    var crowned = Set<Int>()
    if var tags = labels {
      for i in tags.indices {
        let crown = gray.crownCenter(above: tags[i])
        tags[i].crown = crown != nil
        if let crown {
          // The text can hang below a wall. Anchor the room at the icon.
          crowned.insert(labelCell(AreaLabel(text: tags[i].text, x: crown.x, y: crown.y)))
        }
      }
      labels = tags
    }
    guard !strong.isEmpty || !crowned.isEmpty else { return }
    var remaining = Set(cells.indices.filter { cells[$0].feature != .outside })
    while let start = remaining.first {
      let room = room(containing: start)
      remaining.subtract(room)
      // A label or large object may hide the floor. Only extend the color
      // when there is a clear majority, since detected walls can be missing.
      let mostlyNoble = room.intersection(strong).count * 4 >= room.count * 3
      let crownOnly = room.isDisjoint(with: strong) && !room.isDisjoint(with: crowned)
      for i in room {
        let noble = strong.contains(i) || crowned.contains(i) || mostlyNoble || crownOnly
        cells[i].area = noble || cells[i].feature == .crown
          ? .noble : .common
      }
    }
  }
}

extension Pixels {
  // Match the three dark points, solid body and detached base above a
  // printed room name. OCR centroids can drift several pixels sideways.
  func crownCenter(above label: AreaLabel) -> CGPoint? {
    let cx = Int(label.x * Double(width)), cy = Int(label.y * Double(height))
    for size in 6...16 {
      let scale = Double(size) / 10
      for x in (cx - size)...(cx + size) {
        for y in (cy - 3 * size)...(cy - 3 * size / 2) {
          guard x >= size, x + size < width, y >= size, y + size < height else { continue }
          func tone(_ dx: Int, _ dy: Int) -> UInt8 {
            let u = x + Int((Double(dx) * scale).rounded())
            let v = y + Int((Double(dy) * scale).rounded())
            return values[v * width + u]
          }
          // Near the binding the white gaps darken along with the crown.
          let paper = min(Int(tone(-5, -6)), Int(tone(5, -6)))
          let shadow = max(0, 176 - paper)
          guard shadow <= 50, Int(tone(0, -6)) < 145 - shadow,
            Int(min(tone(-10, -6), tone(-9, -6))) < 155 - shadow,
            Int(min(tone(10, -6), tone(9, -6))) < 155 - shadow else { continue }
          if [-6, -3, 0, 3, 6].filter({
            Int(tone($0, 0)) < 145 - shadow && Int(tone($0, 4)) > 165 - shadow
              && Int(tone($0, 7)) < 155 - shadow
          }).count >= 4 {
            return CGPoint(x: Double(x) / Double(width), y: Double(y) / Double(height))
          }
        }
      }
    }
    return nil
  }
}

extension Scan {
  static func islandNames(_ lines: [Line]) -> [String] {
    lines.map(\.text).filter {
      $0 == $0.uppercased() && $0.hasSuffix(" ISLAND") && $0.split(separator: " ").count <= 4
    }.map { $0.capitalized }
  }
}

extension MapBoard {
  // These worksheets distinguish sand, shaded obstacles, and open land or
  // sea by ink color. Luminance alone confuses the sea with shaded cells.
  mutating func readIslands(_ photo: CGImage, worksheet: GridSample, lines: [Line]) {
    let names = Scan.islandNames(lines)
    let words = lines.map(\.text).joined(separator: " ").lowercased()
    guard names.count > 1, words.contains("which is which"), words.contains("sand"),
      let tags = labels else { return }
    var reference = self
    reference.corners = worksheet.corners
    guard let image = alignedImage(photo), let sheet = reference.alignedImage(photo) else { return }
    let width = cols * 32, height = rows * 32
    func raster(_ image: CGImage) -> [UInt8] {
      var bytes = [UInt8](repeating: 0, count: width * height * 4)
      bytes.withUnsafeMutableBytes { data in
        let context = CGContext(data: data.baseAddress, width: width, height: height,
          bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      }
      return bytes
    }
    let paper = raster(sheet), scene = raster(image)
    var tint = [Int](), land = [Int](), water = [Int](), dark = [Int]()
    for i in cells.indices {
      var tones = [Int](), green = 0, blue = 0, shadow = 0
      for y in 5..<27 {
        for x in 5..<27 {
          let k = ((i / cols * 32 + y) * width + i % cols * 32 + x) * 4
          tones.append(Int(paper[k+2]) - Int(paper[k+1]))
          let r = Int(scene[k]), g = Int(scene[k+1]), b = Int(scene[k+2])
          if g > r + 17 && g > b + 2 { green += 1 }
          if b > g + 22 { blue += 1 }
          if g < 95 { shadow += 1 }
        }
      }
      tint.append(tones.sorted()[tones.count / 2])
      land.append(green)
      water.append(blue)
      dark.append(shadow)
    }
    let sea = tint.sorted()[tint.count * 3 / 4]
    guard sea > 20 else { return }
    var map = self
    var terrain = Array(repeating: 0, count: cells.count)
    for i in cells.indices {
      map.cells[i].edges = [:]
      let sand = tint[i] < sea - 32
      let blocked = !sand && tint[i] < sea - 13
      let island = sand || land[i] > 200 || (blocked && water[i] < 100)
      var feature = Feature.floor
      if island { terrain[i] = 1 }
      if blocked {
        if island { feature = land[i] > 240 ? .palm : .treasure }
        else if dark[i] > 150 && words.contains("shark") { feature = .shark }
        else { feature = words.contains("boulder") ? .boulder : .blocked }
      } else if sand { feature = .sand }
      else if !island && water[i] < 130 && dark[i] > 90 && words.contains("raft") {
        feature = .raft
      }
      map.cells[i].feature = feature
    }
    // Retain the printed ship names. The page OCR sometimes has a more
    // complete suffix than the cropped map OCR.
    var markers = [AreaLabel]()
    for var tag in tags {
      if tag.text == "WATER" { markers.append(tag); continue }
      guard tag.text.hasPrefix("SLOOP") else { continue }
      if let line = lines.first(where: { $0.text.hasPrefix(tag.text + " ") && $0.text.count == tag.text.count + 2 }) {
        tag.text = line.text
      }
      let i = labelCell(tag)
      let row = i / cols
      var span = [Int]()
      for j in row * cols..<(row + 1) * cols where abs(Double(j % cols) + 0.5 - tag.x * Double(cols)) < 1.1 {
        if terrain[j] == 0 && water[j] < 100 && map.cells[j].feature == .floor { span.append(j) }
      }
      guard !span.isEmpty else { continue }
      for j in span { terrain[j] = 2 }
      markers.append(tag)
    }
    for i in cells.indices {
      if i % cols + 1 < cols && terrain[i] != terrain[i+1] { map.paint(.wall, i, 1) }
      if i + cols < cells.count && terrain[i] != terrain[i+cols] { map.paint(.wall, i, 2) }
    }
    var remaining = Set(cells.indices.filter { terrain[$0] == 1 })
    var islands = [AreaLabel]()
    while let start = remaining.min() {
      let room = map.room(containing: start)
      remaining.subtract(room)
      let bottom = room.max()!
      let near = room.filter { $0 / cols == bottom / cols }
      let mid = Double(near.reduce(0, +)) / Double(near.count) - Double(bottom / cols * cols)
      islands.append(AreaLabel(text: "???", x: (mid + 0.5) / Double(cols),
        y: (Double(bottom / cols) + 0.85) / Double(rows)))
    }
    guard islands.count == names.count else { return }
    map.labels = markers + islands
    self = map
  }
}

// Worksheet squares locate tasks but do not identify the task. Use the
// illustrated border color, restricted to the roles printed on this page.
private struct StampColors {
  var dark = 0, purple = 0, gold = 0
  var violet = 0, yellow = 0, orange = 0, blue = 0, white = 0
  mutating func sample(_ x: Int, _ y: Int, _ r: Int, _ g: Int, _ b: Int) {
    if x <= 14 && y <= 16 {
      if max(r,g,b) < 120 { dark += 1 }
      if b > g + 9 && b > r + 4 && g < 100 { purple += 1 }
      if r > b + 40 && g > b + 27 && r > 140 { gold += 1 }
    }
    guard (x > 21 && (7..<25).contains(y)) || (y > 21 && (7..<25).contains(x))
      || (x <= 6 && y > 15) || (y <= 6 && x > 15) else { return }
    if b > g + 13 && b > r + 4 && g < 116 { violet += 1 }
    if r > b + 20 && g > b + 22 && r > 138 && abs(r-g) < 35 { yellow += 1 }
    if r > g + 32 && g > b + 12 && r > 140 { orange += 1 }
    if b > g + 22 && g > r + 15 && r < 145 { blue += 1 }
    if b > r + 4 && g > r + 2 && r >= 182 && b-g < 24 { white += 1 }
  }
  func marker(_ sheet: GridSample, _ i: Int, _ rows: Int, _ cols: Int, _ rules: CaseRules) -> Feature? {
    if !rules.glyphs.isEmpty {
      let dot = sheet.cornerStamp(i, rows: rows, cols: cols, square: false)
      if dot.strength >= 37 {
        if dot.hollow && gold >= 18 && dot.strength >= 40 && (dark >= 20 || dot.strength >= 50)
          && rules.glyphs.contains(.ra) { return .ra }
        if !dot.hollow && purple >= 35 && rules.glyphs.contains(.anubis) { return .anubis }
      }
    }
    guard !rules.tasks.isEmpty, dark >= 30,
      sheet.cornerStamp(i, rows: rows, cols: cols, square: true).strength >= 18
    else { return nil }
    if rules.tasks.contains(.gatherer) && violet >= 65 { return .gatherer }
    if rules.tasks.contains(.hunter) && orange >= 36 { return .hunter }
    if rules.tasks.contains(.fisher) && blue >= 70 { return .fisher }
    if rules.tasks.contains(.wolfTamer) && white >= 106 && dark >= 106 { return .wolfTamer }
    if rules.tasks.contains(.toolmaker) && yellow >= 90 { return .toolmaker }
    return nil
  }
}

extension MapBoard {
  // Under colored light the gray worksheet shading can be more distinct
  // in chroma than luminance. Confirm it against known obstacles first.
  private mutating func recoverTintedWorksheet(_ photo: CGImage, _ grid: GridSample, _ sheet: GridSample, _ rules: CaseRules) {
    guard rows * cols >= 64, referenceCorners?.count == 4, !hasMarks, manuallyEdited != true,
      !cells.contains(where: { $0.feature == .outside }) else { return }
    let known = cells.indices.filter { rules.blocks(cells[$0].feature) && cells[$0].feature != .blocked }
    guard known.count >= 5 else { return }
    var source = self
    source.corners = sheet.corners
    guard let image = source.alignedImage(photo) else { return }
    let width = cols * 12, height = rows * 12
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    pixels.withUnsafeMutableBytes { bytes in
      let context = CGContext(data: bytes.baseAddress, width: width, height: height,
        bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    var tint = [Int]()
    for i in cells.indices {
      var samples = [Int]()
      for y in 3...8 {
        for x in 3...8 {
          let p = ((i / cols * 12 + y) * width + i % cols * 12 + x) * 4
          let rgb = [Int(pixels[p]), Int(pixels[p+1]), Int(pixels[p+2])]
          samples.append(1000 * (rgb.max()! - rgb.min()!) / max(1, rgb[1]))
        }
      }
      tint.append(samples.sorted()[18])
    }
    let ordered = tint.sorted()
    let low = ordered[ordered.count / 8], high = ordered[ordered.count * 3 / 4]
    guard high - low >= 45 else { return }
    let split = (low + high) / 2
    let shaded = Set(cells.indices.filter { tint[$0] < split })
    guard shaded.count * 2 < cells.count, shaded.intersection(known).count * 10 >= known.count * 9,
      tint.filter({ abs($0 - split) < 12 }).count <= cells.count / 10 else { return }
    for i in cells.indices where cells[i].feature == .floor {
      if shaded.contains(i) {
        let guess = CellProfiles.shadedObject(grid, i, rows: rows, cols: cols)
        cells[i].feature = guess.flatMap { rules.blocks($0) ? $0 : nil } ?? .blocked
      } else if checkedObjects?.contains(.horse) == true && checkedObjects?.contains(.chair) != true {
        // A ring on a playable worksheet cell denotes a mount on horse maps.
        let x = (2 * (i % cols) + 1) * 180 / cols
        let y = (2 * (i / cols) + 1) * 180 / rows
        let center = sheet.at(x, y)
        // Look for ink on all four sides, away from the grid lines.
        let ring = [(1,0),(-1,0),(0,1),(0,-1)].allSatisfy { dx, dy in
          (9...16).contains { radius in
            sheet.at(x + dx * radius * 9 / cols, y + dy * radius * 9 / rows) < center - 16
          }
        }
        if ring { cells[i].feature = .horse }
      }
    }
  }
}
