// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import ImageIO
import UniformTypeIdentifiers
import Vision

struct Line {
  var box: CGRect
  var text: String
  var x: CGFloat { box.midX }
  var y: CGFloat { 1 - box.midY }
}
extension ImportPage {
  init(scanning data: Data) throws {
    let scan = try Scan(data)
    let file = UUID().uuidString + ".jpg"
    self.init(
      photo: scan.jpeg,
      page: Page(file: file, text: scan.lines.map(\.text).joined(separator: "\n")),
      title: scan.title, people: scan.people, boards: scan.maps, rules: scan.rules)
  }
}

struct Scan {
  var image: CGImage
  var lines = [Line]()
  var people = [Person]()
  private var clueBoxes = [UUID: CGRect]()
  private var nameplates = [UUID: CGRect]()
  var rules = ""
  var title = ""
  var maps = [MapBoard]()
  private var isTutorial = false
  private var printedSize: Int?
  var jpeg: Data {
    let data = NSMutableData()
    if let d = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) {
      CGImageDestinationAddImage(d, image, nil)
      CGImageDestinationFinalize(d)
    }
    return data as Data
  }
  static func decode(_ data: Data) -> CGImage? {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(
      src, 0,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: 2600, kCGImageSourceCreateThumbnailWithTransform: true,
      ] as CFDictionary)
  }
  static func recognize(_ photo: CGImage, minimumHeight: Float? = nil) throws -> [Line] {
    let text = VNRecognizeTextRequest()
    if let minimumHeight { text.minimumTextHeight = minimumHeight }
    try VNImageRequestHandler(cgImage: photo).perform([text])
    return (text.results ?? []).compactMap { a in
      let candidates = a.topCandidates(3).map(\.string)
      guard var text = candidates.first else { return nil }
      // A curled nameplate end can read as a final S. Require two readings
      // of the shorter name, including one that saw the curl as punctuation.
      if text.count >= 4 && text == text.uppercased() && text.hasSuffix("S")
        && text.allSatisfy(\.isLetter) && candidates.count == 3
      {
        let shorter = String(text.dropLast())
        if candidates.contains(shorter),
          candidates.contains(where: {
            $0.count > shorter.count && $0.trimmingCharacters(in: .punctuationCharacters) == shorter
          })
        {
          text = shorter
        }
      }
      return Line(box: a.boundingBox, text: text)
    }
  }
  static func statedColumns(_ rules: String, people: Int) -> Int? {
    guard people >= 3 else { return nil }
    let words = CaseRules.normalized(rules).split(separator: " ").map(String.init)
    for i in words.indices where words[i] == "columns" && i > 0 {
      guard let total = CaseRules.number(words[i-1]), total > people, total <= keys.count else { continue }
      let rest = words.dropFirst(i+1).prefix(12)
      for j in rest.indices where CaseRules.number(words[j]) == total - people {
        let phrase = rest.dropFirst(j - rest.startIndex + 1)
        if phrase.starts(with: ["columns", "will", "be", "empty"])
          || phrase.starts(with: ["empty", "columns"]) { return total }
      }
    }
    return nil
  }

  // A short caption can explain a board only one column wider than
  // the roster. Require independent agreement from worksheet or ruling counts.
  static func captionWidth(_ lines: [String], people: Int, scene: Double, sheet: Double?) -> Int? {
    guard people >= 5, let sheet else { return nil }
    let widths = Set(lines.compactMap { line -> Int? in
      let text = CaseRules.normalized(line)
      guard let match = text.wholeMatch(of: #/it has (\w+) empty columns?/#),
        let n = CaseRules.number(String(match.1)), n > 0, n <= keys.count - people
      else { return nil }
      return people + n
    })
    guard widths.count == 1, let width = widths.first,
      abs(scene * Double(people) - Double(width)) < 0.45,
      abs(sheet * Double(people) - Double(width)) < 0.50 else { return nil }
    return width
  }

  // Accept a misread row heading only when both axes and the independently
  // printed number of empty rows agree with the roster.
  static func statedRows(_ rules: String, people: Int) -> Int? {
    guard people >= 3 else { return nil }
    let text = CaseRules.normalized(rules)
    guard let match = text.firstMatch(of: #/\b(\w+) (?:rows|rous) and (\w+) columns\b/#),
      let rows = CaseRules.number(String(match.1)), rows > people, rows <= keys.count,
      CaseRules.number(String(match.2)) == people,
      let empty = text[match.range.upperBound...].firstMatch(of: #/\b(\w+) rows (?:will be|are) empty\b/#),
      CaseRules.number(String(empty.1)) == rows - people else { return nil }
    return rows
  }

  init(_ data: Data, prior: Puzzle? = nil) throws {
    guard let photo = Self.decode(data) else { throw CocoaError(.fileReadCorruptFile) }
    image = photo
    lines = try Self.recognize(photo)
    parse()
    let pixels = Pixels(photo)
    defer { try? rereadVictimName() }
    let fullPage = self
    try? rereadCards()
    try? recoverClueEndings()
    if let count = pixels.outlawBadge(in: lines) {
      let caption = CaseRules.outlawCaption(count)
      rules = CaseRules.cleanCaptions(caption + "\n" + rules, pages: [caption], people: people)
    }

    if readTrain(pixels) { return }
    let irregular =
      rules.localizedCaseInsensitiveContains("empty grid")
      || rules.localizedCaseInsensitiveContains("empty or full")
    let spread = lines.contains { $0.text == title && $0.x < 0.5 } && people.count >= 3
    var companion: CGRect?
    var steppedSheet: Outline?
    let overhead = people.isEmpty && title.isEmpty ? pixels.scenesBelowWorksheets() : nil
    let statedColumns = Self.statedColumns(rules, people: people.count)
    let statedRows = Self.statedRows(rules, people: people.count)
    var tallRows: Int?
    let outlines = overhead?.scenes ?? pixels.outlines()
    var candidates = outlines.filter { o in
      if irregular { return o.bounds.midX > 0.5 && o.bounds.minY < 0.5 && o.bounds.maxY < 0.53 }
      return o.bounds.width > 0.135 && o.bounds.height > 0.11 && o.ratio > 0.67 && o.ratio < 1.45
    }
    // A verified caption can identify a rectangular scene even when the
    // normal aspect filter keeps just its inner rooms.
    if (statedColumns != nil || statedRows != nil), !irregular, overhead == nil {
      let aspect = Double(statedColumns ?? people.count) / Double(statedRows ?? people.count)
      func fits(_ o: Outline) -> Bool {
        abs(o.ratio / aspect - 1) < 0.09 && o.bounds.width > 0.20
          && o.bounds.height > 0.10 && o.bounds.minY < 0.5
      }
      if let scene = outlines.first(where: fits)
        ?? pixels.localInk().outlines(thresholds: [220, 230, 238, 244]).first(where: fits) {
        candidates = [scene]
        tallRows = statedRows
      }
    }
    // On a two-page photograph, card panels on the left and small
    // answer sheets below the scene can also have rectangular borders.
    if spread && !irregular
      && !candidates.contains(where: {
        $0.bounds.midX > 0.5 && $0.bounds.minY < 0.42 && $0.bounds.width > 0.20
      })
    {
      let right = { (o: Outline) in
        o.bounds.midX > 0.5 && o.bounds.minY < 0.42 && o.bounds.width > 0.19
          && o.bounds.height > 0.13 && (0.65...1.5).contains(o.ratio)
      }
      let dark = pixels.outlines(thresholds: [45, 60, 70, 95])
      var scenes = dark.filter(right)
      if scenes.isEmpty {
        scenes = pixels.localInk().outlines(thresholds: [230, 235, 240]).filter(right)
      }
      // A cross-shaped board can have short outer arms on all four sides.
      // Prefer a matching miniature. If pencil marks obscure it, require
      // both illustrated axes and at least two printed room names.
      if scenes.isEmpty && people.count >= 5 {
        let sheets = pixels.outlines(light: true, thresholds: [120, 140, 165], stepped: true)
        let stepped = pixels.outlines(thresholds: [80, 100, 120], stepped: true)
          .filter { right($0) && abs($0.ratio - 1) < 0.09 }
        for o in stepped {
          if let sheet = sheets.first(where: {
            $0.bounds.minY > o.bounds.maxY && $0.bounds.midX > 0.5
              && (0.42...0.68).contains($0.width / o.width) && abs($0.ratio - o.ratio) < 0.08
          }) {
            scenes = [o]
            steppedSheet = sheet
            break
          }
        }
        if scenes.isEmpty, stepped.count == 1, let o = stepped.first,
          o.bounds.width > 0.25, GridSample(pixels, o.points).confirmedSize() == people.count,
          lines.filter({ line in
            o.bounds.contains(CGPoint(x: line.x, y: line.y))
              && line.text.filter(\.isUppercase).count >= 4 && !line.text.contains(where: \.isLowercase)
          }).count >= 2 {
          scenes = [o]
        }
      }
      if let main = scenes.first {
        candidates = scenes
        // A small companion can have less than half the ink area of
        // the main board. Require a printed label and matching cell pitch.
        for small in dark
        where small.bounds.minX > 0.48 && small.bounds.minY < main.bounds.minY
          && small.width < main.width * 0.5 && small.bounds.maxX <= main.bounds.midX
        {
          let pitch = (main.width + small.width) / Double(people.count)
          let a = small.width / pitch
          let b = small.height / pitch
          guard a >= 1.8, b >= 1.8, abs(a.rounded() - a) < 0.15, abs(b.rounded() - b) < 0.15,
            lines.contains(where: {
              small.bounds.contains(CGPoint(x: $0.x, y: $0.y))
                && $0.text.count >= 4 && $0.text.allSatisfy(\.isUppercase)
            })
          else { continue }
          companion = small.bounds
          candidates.append(small)
          break
        }
      }
    }
    // An additional floor can be much smaller than the main scene.
    // Keep it when it supplies exactly the missing capacity and the
    // illustration has the same pitch and its own printed heading.
    if let main = candidates.first, !irregular, companion == nil, people.count >= 5,
      abs(main.ratio - 1) < 0.1, let n = GridSample(pixels, main.points).confirmedSize(),
      people.count >= n + 3
    {
      for small in outlines
      where small.width < main.width * 0.7 && abs(small.ratio - 1) < 0.14
        && !main.bounds.intersects(small.bounds)
      {
        let grid = GridSample(pixels, small.points)
        let missing = people.count - n
        guard abs(small.width / main.width * Double(n) - Double(missing)) < 0.5,
          grid.confirmedSize() == missing,
          grid.map(missing, missing).heading(in: lines) != nil
            || lines.contains(where: {
              small.bounds.contains(CGPoint(x: $0.x, y: $0.y)) && $0.text.count >= 4
                && $0.text.allSatisfy { !$0.isLowercase }
            })
        else { continue }
        companion = small.bounds
        if !candidates.contains(where: { $0.bounds == small.bounds }) { candidates.append(small) }
        break
      }
    }
    // On landscape handouts the colored background can merge with the
    // board at ordinary thresholds, leaving only small portrait frames.
    if candidates.isEmpty, landscapeDifficulty != nil, people.count >= 3,
      let board = pixels.outlines(thresholds: [25, 40, 60, 80]).first(where: {
        $0.bounds.minX > 0.45 && $0.bounds.width > 0.3 && abs($0.ratio - 1) < 0.08
      })
    {
      candidates = [board]
    }
    guard let largest = candidates.first else { return }
    let mapsFound = candidates.filter {
      irregular || $0.area * 2 > largest.area || $0.bounds == companion
    }.sorted { a, b in
      if abs(a.bounds.minX - b.bounds.minX) < 0.05 { return a.bounds.minY < b.bounds.minY }
      return a.bounds.minX < b.bounds.minX
    }
    // Worked examples often contain a series of marked-up solutions.
    // They are not blank worksheets and cannot determine occupancy.
    let examples = isTutorial
    let compact = irregular || companion != nil
    var sheets = steppedSheet.map { [$0] } ?? (examples || overhead != nil ? [] : pixels.outlines(light: true, small: compact))
    let grouped = irregular ? Outline.compactSheets(mapsFound, sheets) : nil
    if overhead == nil && !examples && !irregular
      && mapsFound.contains(where: { $0.worksheet(in: sheets, maps: mapsFound) == nil })
    {
      // A cold or underexposed page can merge with the worksheet at the
      // normal paper thresholds. Try fainter ink against the darker paper.
      sheets += pixels.outlines(light: true, thresholds: [120, 140, 150])
      if mapsFound.contains(where: { $0.worksheet(in: sheets, maps: mapsFound) == nil }) {
        let ink = pixels.localInk()
        sheets += ink.outlines(light: true, thresholds: [230, 238, 244], small: compact)
        // Pale lines can disappear into the paper even after local contrast
        // correction. Require a complete ruling count on both axes here.
        if mapsFound.count == 1, let scene = mapsFound.first,
          scene.worksheet(in: sheets, maps: mapsFound) == nil, people.count >= 4 {
          for threshold: UInt8 in [248, 250, 252] {
            let faint = ink.outlines(light: true, thresholds: [threshold], small: compact)
            guard let match = scene.worksheet(in: faint, maps: mapsFound) else { continue }
            let grid = GridSample(pixels, match.points)
            if grid.rulingCount(vertical: true) == (statedColumns ?? people.count),
              grid.rulingCount(vertical: false) == (tallRows ?? people.count) {
              sheets.append(match)
              break
            }
          }
        }
      }
    }
    var references = mapsFound.enumerated().map { i, scene -> Outline? in
      if let overhead { return overhead.sheets[i] }
      if irregular { return grouped?[i] }
      return scene.worksheet(in: sheets, maps: mapsFound)
    }
    // Match by geometry first. In a multi-map spread a worksheet's drop
    // shadow may be the outermost rectangle. Prefer the ruled interior.
    if mapsFound.count > 1 && !irregular && overhead == nil {
      var alternatives: [Outline]?
      for i in references.indices {
        guard let ref = references[i], abs(mapsFound[i].ratio - 1) < 0.10,
          GridSample(pixels, ref.points).confirmedSize() == nil
        else { continue }
        if alternatives == nil {
          alternatives = pixels.localInk().outlines(
            light: true, thresholds: [230, 238, 244], small: compact)
        }
        if let better = alternatives?.first(where: {
          ref.bounds.contains(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY))
            && $0.width > ref.width * 0.75 && $0.width <= ref.width
            && GridSample(pixels, $0.points).confirmedSize() != nil
        }) {
          references[i] = better
        }
      }
    }
    var measured = references.map { ref in ref.map { GridSample(pixels, $0.points) } }
    if !irregular, !examples, mapsFound.count == 1, abs(largest.ratio - 1) < 0.10,
      let sheet = measured[0], let rows = sheet.rulingCount(vertical: false),
      rows == people.count,
      let recovered = sheet.expandedWorksheet(rows, pixels: pixels) {
      measured[0] = recovered
    }
    let checks = measured.map { $0?.confirmedSize() }
    // A consistent worksheet can expose missing cards even when the
    // illustration also looks plausible at half the true pitch.
    if !irregular && !examples && !people.isEmpty && checks.allSatisfy({ $0 != nil }) {
      let target = checks.compactMap { $0 }.reduce(0, +)
      if target > people.count && target <= keys.count {
        mergeMissing(from: fullPage, target: target)
        if people.count < target { try? rereadCards(scale: 3, target: target) }
        if people.count < target { try? rereadSpread(target: target) }
      }
    }
    // A shadow can hide one axis of the worksheet. Treat the other as a
    // reason to retry OCR, never as enough evidence to resize a puzzle.
    if !irregular, !examples, mapsFound.count == 1, largest.bounds.midX > 0.5,
      abs(largest.ratio - 1) < 0.10, let sheet = measured.first ?? nil {
      let axes = [sheet.rulingCount(vertical: true), sheet.rulingCount(vertical: false)]
      if let target = sheet.confirmedSize() ?? axes.compactMap({ $0 }).first(where: {
        $0 == people.count + 1 && people.count >= 5
      }), target > people.count, target >= 5 {
        try? recoverCardPage(target: target)
      }
    }
    // A rescan can yield poorer OCR on another device. Prefer the existing
    // complete roster when a single measured grid confirms its size.
    if let prior, prior.pages.count == 1, prior.boards.count == 1, checks.count == 1,
      checks[0] == prior.people.count, people.count < prior.people.count {
      people = prior.definition.people
      rules = prior.rules
    }
    // On a two-page spread the small badge sits below the cards. Reread
    // that strip separately when the rule mentions outlaws without a count.
    if rules.localizedCaseInsensitiveContains("outlaw"),
      Puzzle(people: people, rules: rules).interpretation.outlawCount == nil,
      mapsFound.count == 1, let sheet = references.first ?? nil, sheet.bounds.minX > 0.45,
      let n = readBadge(beside: sheet.bounds) {
      let caption = CaseRules.outlawCaption(n)
      rules = CaseRules.cleanCaptions(caption + "\n" + rules, pages: [caption], people: people)
    }
    let count = people.count
    let context = Puzzle(people: people, rules: rules)
    let emptyColumns = statedColumns.map { $0 - count } ??
      rules.split(separator: "\n").compactMap { line -> Int? in
        let words = CaseRules.normalized(String(line)).split(separator: " ")
        guard
          words.count == 5 && words.starts(with: ["there", "are"])
            && words.suffix(2).elementsEqual(["empty", "columns"])
        else { return nil }
        return CaseRules.number(String(words[2]))
      }.first ?? 0
    let total = mapsFound.reduce(0.0) { $0 + $1.width }
    for (index, o) in mapsFound.enumerated() {
      let grid = GridSample(pixels, o.points)
      let n = grid.dimension().0
      let unit = irregular ? largest.width / 4 : total / Double(max(1, count))
      let expected = Int((o.width / unit).rounded())
      let reference = references[index]
      var sheet = measured[index]
      let singleSquare = !irregular && mapsFound.count == 1 && abs(o.ratio - 1) < 0.10
      // A drop shadow can connect to a worksheet border. Prefer a tighter
      // outline only when both sets of rulings agree with the printed roster.
      if singleSquare, let reference, count >= 3, checks[index] == nil {
        for threshold: UInt8 in [130, 150, 160, 175, 185] {
          guard
            let inner = pixels.outlines(light: true, thresholds: [threshold]).first(where: {
              abs($0.bounds.midX - reference.bounds.midX) < 0.02
                && abs($0.bounds.midY - reference.bounds.midY) < 0.02
                && abs($0.ratio - 1) < 0.08 && $0.width > reference.width * 0.8
            })
          else { continue }
          let candidate = GridSample(pixels, inner.points)
          if candidate.confirmedSize() == count {
            sheet = candidate
            break
          }
        }
      }
      if singleSquare, let old = sheet {
        if old.confirmedSize() == nil {
          sheet = old.fittedSheet(count, pixels: pixels) ?? old
        } else if let n = old.confirmedSize(), n == count {
          sheet = old.refittedSteps(n, pixels: pixels) ?? old
        }
      }
      let check = !irregular && abs(o.ratio - 1) < 0.12 ? sheet?.confirmedSize() : nil
      var cols = irregular || (count >= 3 && expected >= 2) ? expected : n
      if let check { cols = check }
      // Repeated pencil marks can double or triple the apparent rulings.
      if singleSquare, count >= 5, (cols == 2 * count || cols == 3 * count),
        people.contains(where: { $0.victim == true }) {
        cols = count
      }
      if let overhead { cols = overhead.size }
      if let printed = printedSize, mapsFound.count == 1 { cols = printed }
      // Some books state the number of empty columns. Others give
      // only a rectangular worksheet and clues about empty columns.
      let wide =
        mapsFound.count == 1 && count >= 3 && o.ratio > 1.12
        && (emptyColumns > 0
          || (sheet != nil
            && people.contains {
              let text = $0.clue.lowercased()
              return text.contains("column") && text.contains("empty")
            }))
      if wide {
        let physical = Int((Double(count) * (reference?.ratio ?? o.ratio)).rounded())
        let measured = sheet?.rulingCount(vertical: true)
        cols =
          emptyColumns > 0
          ? count + emptyColumns
          : measured.flatMap { $0 > count && abs($0 - physical) <= 1 ? $0 : nil } ?? physical
      }
      let measuredRows = sheet?.rulingCount(vertical: false)
      let measuredCols = sheet?.rulingCount(vertical: true)
      let rectangle =
        overhead == nil && !irregular && abs(o.ratio - 1) >= 0.10 && measuredRows != nil
        && measuredCols != nil
        && abs(Double(measuredCols!) / Double(measuredRows!) - o.ratio) < 0.14
      var caption: Int?
      if !irregular, !examples, mapsFound.count == 1, printedSize == nil,
        !rectangle, check == nil, tallRows == nil, o.ratio > 1.04 {
        // A worksheet shadow can change its apparent width. In that case
        // require the illustrated rulings to corroborate both dimensions.
        let text = lines.map(\.text)
        caption = Self.captionWidth(text, people: count, scene: o.ratio, sheet: reference?.ratio)
        if caption == nil, let width = grid.rulingCount(vertical: true),
          grid.rulingCount(vertical: false) == count, count >= 5 {
          caption = Self.captionWidth(text, people: count, scene: o.ratio,
                                      sheet: Double(width) / Double(count))
        }
      }
      if let caption { cols = caption }
      else if tallRows != nil { cols = count }
      else if rectangle { cols = measuredCols! }
      let rows =
        tallRows ?? (rectangle
        ? measuredRows!
        : (wide || caption != nil) ? count : abs(o.ratio - 1) < 0.14 ? cols : max(1, Int((o.height / unit).rounded())))
      // Fit only after resolving dimensions. Handwritten Xs can look like
      // extra rulings, but should never resize the grid during this retry.
      if singleSquare, rows == cols, cols == count, check == nil, let old = sheet,
        let inset = old.insetWorksheet(cols, pixels: pixels) {
        sheet = inset
      }
      var m = grid.map(max(1, min(keys.count, rows)), max(1, min(keys.count, cols)))
      m.name = mapsFound.count == 1 ? "Grid 1" : m.heading(in: lines) ?? "Grid \(maps.count+1)"
      if irregular { m.readCapacity(pixels) }
      grid.identify(
        &m, worksheet: sheet, references: context.referencedObjects, rules: context.interpretation,
        vocabulary: (rules + lines.map(\.text).joined(separator: " ")).lowercased())
      if irregular { grid.clipMissing(&m) }
      if !irregular {
        let original = m.cells
        sheet?.clipSteps(&m, illustration: grid)
        grid.reconcilePerimeter(&m, original: original, sheet: sheet)
      }
      if context.interpretation.classes { grid.extendSteps(&m) }
      m.readLabels(photo, lines: lines)
      if let prior, prior.pages.count == 1, prior.boards.indices.contains(index) {
        let old = prior.boards[index]
        if old.corners == m.corners, old.rows == m.rows, old.cols == m.cols,
          (old.labels?.count ?? 0) > (m.labels?.count ?? 0) {
          m.labels = old.labels
        }
      }
      if var labels = m.labels {
        let page = lines.map(\.text).joined(separator: "\n")
        for i in labels.indices { labels[i].complete(from: page, clues: people.map(\.clue)) }
        m.labels = labels
      }
      (sheet ?? grid).partition(
        &m, detectDoors: sheet != nil && context.referencedObjects.contains(.door),
        illustration: sheet == nil ? nil : grid)
      if sheet != nil { grid.readOpenings(&m, references: context.referencedObjects) }
      if context.referencedObjects.contains(.window) { pixels.readWindows(&m) }
      m.readColors(photo, grid: grid, rules: context.interpretation, worksheet: sheet)
      grid.refineFurniture(&m, worksheet: sheet, rules: context.interpretation)
      if context.interpretation.ships, let sheet {
        m.readIslands(photo, worksheet: sheet, lines: lines)
      }
      m.uncertain =
        overhead == nil && printedSize == nil
        && ((count == 0 && check == nil)
          || (singleSquare && check == nil && n != cols && grid.confirmedSize() != cols))
      if irregular { m.name = m.labels?.first?.text ?? m.name }
      m.closePerimeter()
      if !irregular {
        m.refineDividers(photo)
        pixels.recoverWindows(&m)
        let occupancy = m.refineOccupancy(photo, rules: context.interpretation, worksheet: sheet)
        m.refineObjects(photo, rules: context.interpretation, occupancy: occupancy)
      }
      m.filterScannedWater(context.interpretation)
      grid.inferDirections(&m, text: rules + " " + lines.map(\.text).joined(separator: " "))
      maps.append(m)
    }
    recoverTaskCounts()
  }

  // Re-read the short caption below a task badge. Adjacent badges often
  // interleave in page OCR. Never derive a count from the number of markers.
  private mutating func recoverTaskCounts() {
    let parsed = Puzzle(people: people, rules: rules, boards: maps).interpretation
    let missing = parsed.tasks.filter { parsed.totals[$0] == nil && !parsed.ambiguous.contains($0) }
    guard !missing.isEmpty else { return }
    let names = Set(people.map { CaseRules.normalized($0.name) })
    let start = isTutorial ? lines.firstIndex { names.contains(CaseRules.normalized($0.text)) } ?? lines.count : 0
    let w = CGFloat(image.width), h = CGFloat(image.height)
    var found = [Feature: Set<Int>]()
    for line in lines.dropFirst(start) {
      let prefix = CaseRules.normalized(line.text)
      let words = prefix.split(separator: " ").map(String.init)
      guard let first = words.first, let n = CaseRules.number(first), (1...keys.count).contains(n),
        ["person is", "person is a", "people are"].contains(words.dropFirst().joined(separator: " ")),
        line.box.height < 0.06 else { continue }
      let rect = CGRect(x: (line.x - line.box.width * 0.58) * w,
        y: (1 - line.box.maxY - 0.4 * line.box.height) * h,
        width: line.box.width * 1.16 * w, height: line.box.height * 3 * h).integral
      guard let crop = image.cropping(to: rect),
        let ctx = CGContext(data: nil, width: crop.width * 3, height: crop.height * 3,
          bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
      else { continue }
      ctx.draw(crop, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
      guard let zoom = ctx.makeImage(), let read = try? Self.recognize(zoom) else { continue }
      let text = CaseRules.normalized(read.sorted { $0.y < $1.y }.map(\.text).joined(separator: " "))
      guard text.hasPrefix(prefix + " "), let task = CaseRules.object(String(text.dropFirst(prefix.count))),
        missing.contains(task) else { continue }
      found[task, default: []].insert(n)
    }
    for task in Feature.tasks {
      guard let counts = found[task], counts.count == 1, let n = counts.first else { continue }
      let name = task.noun.capitalized
      let caption = n == 1 ? "One person is a \(name)." : "\(n) people are \(name)s."
      rules = [rules, caption].filter { !$0.isEmpty }.joined(separator: "\n")
    }
  }
  // A nearly empty full-page read may have neither a title nor enough
  // names to anchor rereadCards. Isolate the left page on portrait photos.
  private mutating func recoverCardPage(target: Int) throws {
    let w = CGFloat(image.width), h = CGFloat(image.height)
    guard w < h, printedSize == nil, !familyHandout else { return }
    let rect = CGRect(x: 0, y: h * 0.15, width: w * 0.49, height: h * 0.62).integral
    guard let crop = image.cropping(to: rect) else { return }
    var best: Scan?
    for scale in [1, 2] {
      guard let ctx = CGContext(data: nil, width: crop.width * scale, height: crop.height * scale,
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
      else { continue }
      ctx.draw(crop, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
      guard let photo = ctx.makeImage() else { continue }
      var retry = self
      retry.people = []
      retry.rules = ""
      retry.lines = try Self.recognize(photo, minimumHeight: 0.004).map { line in
        Line(box: CGRect(x: line.box.minX * rect.width / w,
          y: (h - rect.maxY + line.box.minY * rect.height) / h,
          width: line.box.width * rect.width / w, height: line.box.height * rect.height / h),
          text: line.text)
      }
      retry.parse()
      guard !retry.title.isEmpty, retry.people.count == target,
        Set(retry.people.map(\.key)).count == target,
        retry.people.filter({ $0.victim == true }).count == 1,
        people.count < 3 || Set(people.map(\.name)).intersection(retry.people.map(\.name)).count * 4 >= people.count * 3
      else { continue }
      if var first = best {
        for i in first.people.indices {
          let key = first.people[i].key
          if !first.people[i].name.hasPrefix(key),
            let match = retry.people.first(where: { $0.key == key && $0.name.hasPrefix(key) }) {
            first.people[i].name = match.name
          }
        }
        best = first
      } else {
        best = retry
      }
    }
    guard let best else { return }
    if title.isEmpty { title = best.title }
    people = best.people
    clueBoxes = best.clueBoxes
    nameplates = best.nameplates
    lines = best.lines + lines.filter { $0.x >= 0.49 }
    rules = best.rules
  }

  private mutating func mergeMissing(from alternate: Scan, target: Int) {
    guard people.count < target else { return }
    let extras = alternate.people.filter { p in
      guard let box = alternate.clueBoxes[p.id], p.name.hasPrefix(p.key),
        !people.contains(where: { $0.key == p.key || $0.name == p.name })
      else { return false }
      return !clueBoxes.values.contains {
        abs($0.midX - box.midX) < 0.035 && abs($0.midY - box.midY) < 0.035
      }
    }
    guard people.count + extras.count == target, Set(extras.map(\.key)).count == extras.count else {
      return
    }
    for p in extras {
      people.append(p)
      clueBoxes[p.id] = alternate.clueBoxes[p.id]
      nameplates[p.id] = alternate.nameplates[p.id]
    }
    people.sort { $0.key < $1.key }
    rules = CaseRules.cleanCaptions(rules, pages: lines.map(\.text), people: people)
  }

  private func readBadge(beside sheet: CGRect) -> Int? {
    let w = CGFloat(image.width), h = CGFloat(image.height)
    let rect = CGRect(x: 0, y: h * (sheet.minY - sheet.height * 0.25),
      width: w * 0.5, height: h * sheet.height * 1.7).integral
    guard let crop = image.cropping(to: rect),
      let context = CGContext(data: nil, width: crop.width * 2, height: crop.height * 2,
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
    else { return nil }
    context.interpolationQuality = .high
    context.draw(crop, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
    guard let enlarged = context.makeImage(), let read = try? Self.recognize(enlarged) else { return nil }
    let badges = read.map { line in
      Line(box: CGRect(x: line.box.minX * rect.width / w,
        y: (h - rect.maxY + line.box.minY * rect.height) / h,
        width: line.box.width * rect.width / w, height: line.box.height * rect.height / h),
        text: line.text)
    }
    // The normal badge matcher deliberately skips digits already read as
    // text. Here those lines are temporary and won't reach caption parsing.
    for line in badges {
      guard let n = Int(line.text), (2...keys.count).contains(n),
        badges.contains(where: { $0.text.uppercased() == "THERE ARE" &&
          abs($0.x - line.x) < 0.012 && (0.002...0.03).contains(line.y - $0.y) }),
        badges.contains(where: { $0.text.uppercased() == "OUTLAWS" &&
          abs($0.x - line.x) < 0.012 && (0.002...0.03).contains($0.y - line.y) })
      else { continue }
      return n
    }
    return Pixels(image).outlawBadge(in: badges)
  }

  // A sideways spread in a portrait photo can leave the card names and
  // small rule badges below Vision's text size threshold. Keep the original
  // image and translate OCR boxes back so grid and page coordinates agree.
  private mutating func rereadSpread(target: Int) throws {
    let w = CGFloat(image.width), h = CGFloat(image.height)
    let content = lines.reduce(CGRect.null) { $0.union($1.box) }
    guard w < h, content.width > 0.4, content.height < 0.72, !content.isNull else { return }
    let rect = CGRect(x: content.minX * w, y: (1 - content.maxY) * h,
      width: content.width * w, height: content.height * h)
      .insetBy(dx: -w * 0.06, dy: -h * 0.035).integral
      .intersection(CGRect(x: 0, y: 0, width: w, height: h))
    guard let crop = image.cropping(to: rect), rect.width > rect.height else { return }
    var retry = self
    retry.image = crop
    retry.lines = try Self.recognize(crop)
    retry.people = []
    retry.rules = ""
    retry.clueBoxes = [:]
    retry.parse()
    try? retry.rereadCards()
    guard retry.people.count == target,
      Set(retry.people.map(\.name)).intersection(people.map(\.name)).count * 4 >= people.count * 3,
      retry.people.filter({ $0.victim == true }).count == 1 else { return }
    if let n = Pixels(crop).outlawBadge(in: retry.lines) {
      let caption = CaseRules.outlawCaption(n)
      retry.rules = CaseRules.cleanCaptions(caption + "\n" + retry.rules, pages: [caption], people: retry.people)
    }
    func original(_ box: CGRect) -> CGRect {
      CGRect(x: (rect.minX + box.minX * rect.width) / w,
        y: (h - rect.maxY + box.minY * rect.height) / h,
        width: box.width * rect.width / w, height: box.height * rect.height / h)
    }
    people = retry.people
    rules = retry.rules
    // Keep the initial map labels. Enlarging the cards can turn a shelf
    // on the opposite page into a spurious word and split a room.
    let enlarged = retry.lines.map { Line(box: original($0.box), text: $0.text) }
    lines = enlarged.filter { $0.x < 0.5 } + lines.filter { $0.x >= 0.5 }
    clueBoxes = retry.clueBoxes.mapValues(original)
    nameplates = retry.nameplates.mapValues(original)
  }

  // Vision can merge a small nameplate with its illustration on a full spread.
  mutating func rereadCards(scale: Int = 2, target: Int? = nil) throws {
    guard printedSize == nil, landscapeDifficulty == nil, !familyHandout,
      people.count >= (target == nil ? 3 : 1),
      image.width > image.height * 2 / 3,
      let heading = lines.first(where: {
        $0.text == title
          || (!title.isEmpty && title.hasPrefix($0.text + " ") && $0.text.last == ".")
      }), heading.x < 0.5,
      heading.y < 0.35, target != nil || people.allSatisfy({ $0.role.isEmpty })
    else { return }
    let w = Double(image.width)
    let h = Double(image.height)
    let rect = CGRect(
      x: Int(w * 0.04), y: Int(h * 0.16), width: Int(w * 0.47),
      height: Int(h * 0.64))
    guard let crop = image.cropping(to: rect),
      let ctx = CGContext(
        data: nil, width: crop.width * scale, height: crop.height * scale,
        bitsPerComponent: 8, bytesPerRow: crop.width * scale, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: 0)
    else { return }
    ctx.interpolationQuality = .high
    ctx.draw(crop, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
    guard let enlarged = ctx.makeImage() else { return }
    let fresh = try Self.recognize(enlarged, minimumHeight: 0.004).map { line in
      Line(
        box: CGRect(
          x: (rect.minX + line.box.minX * rect.width) / w,
          y: 1 - (rect.minY + (1 - line.box.minY) * rect.height) / h,
          width: line.box.width * rect.width / w, height: line.box.height * rect.height / h),
        text: line.text)
    }
    var other = self
    other.lines = fresh + lines.filter { !rect.contains(CGPoint(x: $0.x * w, y: $0.y * h)) }
    other.people = []
    other.rules = ""
    other.parse()
    // Two reads can each miss a different card. Match by location,
    // never by a guessed initial, before merging complementary reads.
    if let target { other.mergeMissing(from: self, target: target) }
    if let target {
      guard other.people.count == target,
        Set(people.map(\.name)).intersection(other.people.map(\.name)).count * 4 >= people.count * 3
      else { return }
    }
    guard other.people.count >= people.count, other.people.count <= (target ?? (people.count + 2)),
      other.people.filter({ $0.victim == true }).count == 1,
      Set(other.people.map(\.key)).count == other.people.count
    else { return }
    for i in other.people.indices {
      let person = other.people[i]
      // The enlarged OCR pass can omit a short role line. Recover it
      // only when both passes agree on the name and remaining clue.
      if let first = people.first(where: { $0.name == person.name }),
        let dot = first.clue.firstIndex(of: "."),
        first.clue[..<dot].split(separator: " ").count <= 3,
        CaseRules.normalized(String(first.clue[first.clue.index(after: dot)...]))
          == CaseRules.normalized(person.clue)
      {
        other.people[i].clue = first.clue
        other.clueBoxes[person.id] = clueBoxes[first.id]
      }
      if !person.name.hasPrefix(person.key),
        let original = people.first(where: {
          $0.key == person.key && $0.name.hasPrefix(person.key) && $0.clue == person.clue
        }
        )
      {
        other.people[i].name = original.name
      }
    }
    if target != nil {
      // A targeted roster retry must not undo unrelated rule recognition.
      other.rules = rules
    }
    // A digit between letters in a word is usually a damaged letterform.
    if !title.drop(while: { $0.isNumber }).contains(where: \.isNumber)
      || other.title.isEmpty || other.title.drop(while: { $0.isNumber }).contains(where: \.isNumber)
    {
      other.title = title
    }
    self = other
  }

  // Retry a visibly truncated caption on a tight crop with room for
  // another line below it. Keep the original unless the prefix agrees.
  mutating func recoverClueEndings() throws {
    for i in people.indices {
      let original = CaseRules.normalized(people[i].clue)
      guard
        [" was", " were", " beside", " with", " the", " in", " of", " on"].contains(
          where: original.hasSuffix),
        let box = clueBoxes[people[i].id]
      else { continue }
      let w = CGFloat(image.width)
      let h = CGFloat(image.height)
      let area = CGRect(
        x: (box.midX - max(0.036, box.width * 0.6)) * w,
        y: (1 - box.maxY - 0.002) * h, width: max(0.072, box.width * 1.2) * w,
        height: (box.height + 0.022) * h)
      guard let cropped = image.cropping(to: area.integral),
        let ctx = CGContext(
          data: nil, width: cropped.width * 3, height: cropped.height * 3,
          bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
      else { continue }
      ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
      guard let enlarged = ctx.makeImage() else { continue }
      let read = try Self.recognize(enlarged).sorted { $0.y < $1.y }
      let text = read.map(\.text).joined(separator: " ")
      if CaseRules.normalized(text).hasPrefix(original + " "), text.hasSuffix(".") {
        people[i].clue = text
        clueBoxes[people[i].id] = CGRect(
          x: area.minX / w, y: 1 - area.maxY / h, width: area.width / w, height: area.height / h)
      }
    }
  }

  // Revisit the card page without rebuilding the map or changing a save.
  init(cardsOn photo: CGImage) throws {
    image = photo
    lines = try Self.recognize(photo)
    parse()
    try? rereadCards()
    try? rereadVictimName()
  }

  // Only revisit an unexpected initial. Preserve the printed spelling unless
  // an isolated, enlarged nameplate independently supports a V reading.
  static func victimHeading(_ lines: [Line], matching person: Person) -> String? {
    let names = lines.compactMap { line -> String? in
      guard line.y < 0.2, let match = line.text.firstMatch(of: #/^(\p{L}+) was murdered[.!]?$/#),
        person.matchesVictimReading(String(match.1)) else { return nil }
      return String(match.1)
    }
    return names.count == 1 ? names[0] : nil
  }

  private mutating func rereadVictimName() throws {
    guard let i = people.firstIndex(where: \.shouldRereadName),
      people.filter({ $0.victim == true }).count == 1 else { return }
    let person = people[i]
    // The introductory sentence independently identifies the victim.
    if landscapeDifficulty != nil, let name = Self.victimHeading(lines, matching: person) {
      people[i].name = name
      return
    }
    let plates = lines.filter { $0.text.caseInsensitiveCompare(person.name) == .orderedSame }
    guard plates.count == 1, let box = plates.first?.box else { return }
    let w = CGFloat(image.width), h = CGFloat(image.height)
    let rect = CGRect(x: box.minX * w, y: (1 - box.maxY) * h,
                      width: box.width * w, height: box.height * h)
    guard let crop = image.cropping(to: rect.insetBy(dx: -rect.height * 0.7, dy: -rect.height * 0.5).integral),
      crop.width <= 1024, crop.height <= 512,
      let context = CGContext(data: nil, width: crop.width * 4, height: crop.height * 4,
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
    else { return }
    context.draw(crop, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
    guard let zoom = context.makeImage() else { return }
    let request = VNRecognizeTextRequest()
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: zoom).perform([request])
    let words = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    let matches = Set(words.filter(person.matchesVictimReading).map(\.capitalized))
    guard matches.count == 1, let name = matches.first,
      !people.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return }
    people[i].name = name
  }

  func clueCrop(_ person: Person) -> CGImage? {
    guard let box = clueBoxes[person.id] else { return nil }
    let w = CGFloat(image.width)
    let h = CGFloat(image.height)
    let rect = CGRect(
      x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h)
    let margin = max(5, w * 0.005)
    return image.cropping(to: rect.insetBy(dx: -margin, dy: -margin).integral)
  }

  // Printed portraits sit directly above the names. Use the spacing of
  // adjacent cards, since the names and the clue text vary greatly in width.
  func portraitCrop(_ person: Person) -> CGImage? {
    guard let plate = nameplates[person.id] else { return nil }
    let w = CGFloat(image.width), h = CGFloat(image.height)
    let gaps = nameplates.values.compactMap { box in
      nameplates.values.compactMap { neighbor -> CGFloat? in
        let dx = (neighbor.midX - box.midX) * w
        guard dx > 0, abs(neighbor.midY - box.midY) * h < dx * 0.4 else { return nil }
        return dx
      }.min()
    }.sorted()
    guard !gaps.isEmpty else { return nil }
    let width = gaps[gaps.count / 2] * 0.77
    guard width > 2.5 * plate.height * h, width < 10 * plate.height * h else { return nil }
    let rect = CGRect(x: plate.midX * w - width / 2, y: (1 - plate.midY) * h - width * 1.12,
      width: width, height: width)
    return image.cropping(to: rect.integral)
  }

  // Count callouts can line up with any card. A separate block often wraps
  // before "person", while a count inside a clue uses normal line spacing.
  static func startsCountCaption(_ line: Line, after previous: Line) -> Bool {
    let text = CaseRules.normalized(line.text)
    if CaseRules.emptyCount(text) != nil { return true }
    guard let count = text.firstMatch(of: #/^(?:there (?:was|were|is|are) )?exactly (\w+)(?: (?:person|people)\b|$)/#),
      CaseRules.number(String(count.1)) != nil else { return false }
    let gap = line.y - previous.y
    let height = max(previous.box.height, line.box.height)
    return gap > 1.5 * height || (text.hasPrefix("exactly ") && previous.text.hasSuffix("."))
  }

  static func tutorialHeading(in lines: [Line]) -> String? {
    guard let i = lines.firstIndex(where: {
      $0.x < 0.46 && CaseRules.normalized($0.text) == "new special rule"
    }), lines.indices.contains(i + 1) else { return nil }
    let heading = lines[i + 1].text.trimmingCharacters(in: .whitespacesAndNewlines)
    return heading.contains(where: \.isLetter) ? heading : nil
  }

  private var familyHandout: Bool {
    image.width > image.height && lines.contains {
      $0.x < 0.3 && $0.y < 0.1 && $0.text.lowercased() == "family"
    }
  }

  private var landscapeDifficulty: Line? {
    guard image.width > image.height else { return nil }
    return lines.first {
      $0.x < 0.3 && $0.y < 0.22 && $0.text.lowercased().hasPrefix("difficulty:")
    }
  }

  static func compoundName(_ name: String) -> Bool {
    let parts = name.split(separator: " ")
    guard parts.count == 2 else { return false }
    if parts[0].lowercased() == "von" {
      return parts[1].first?.isUppercase == true && parts[1].allSatisfy(\.isLetter)
    }
    // Two-letter given names are common. Require a clue below the card as
    // usual, and keep caption fragments from masquerading as nameplates.
    return parts.allSatisfy { $0.count >= 2 && $0.allSatisfy(\.isUppercase) }
      && !["THE", "ONE", "EACH", "EVERY", "ROOM", "CAN", "CANNOT", "IN", "ON", "AT",
           "BY", "TO", "OF", "IS", "HE", "NO", "OR"].contains(parts[0])
  }

  mutating func parse() {
    isTutorial = false
    clueBoxes.removeAll()
    nameplates.removeAll()
    if readHandout() { return }
    let sorted = lines.sorted { $0.y < $1.y }
    title =
      sorted.first { $0.text.range(of: "^[0-9]{1,3}[.] +", options: .regularExpression) != nil }?
      .text ?? ""
    if title.isEmpty,
      let number = sorted.first(where: {
        $0.text.range(of: #"^\d{1,3}\.$"#, options: .regularExpression) != nil
      }),
      let name = sorted.first(where: {
        abs($0.y - number.y) < 0.008 && $0.x > number.x
          && abs($0.box.minX - number.box.maxX) < 0.025
          && $0.text.count > 3 && $0.text.contains(where: \.isLetter)
      })
    {
      title =
        number.text + " "
        + name.text.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
    }
    if title.isEmpty, let heading = sorted.first(where: {
      $0.x < 0.5 && $0.y < 0.4 && $0.text.lowercased().hasPrefix("prelude:")
    }) { title = heading.text }
    if title.isEmpty, let heading = Self.tutorialHeading(in: lines) {
      title = heading
      isTutorial = true
    }
    let difficulty = landscapeDifficulty
    let family = familyHandout
    if family && title.isEmpty {
      title = sorted.first { $0.x < 0.27 && (0.11...0.16).contains($0.y) }?.text ?? ""
    }
    if title.isEmpty, let difficulty,
      let heading = sorted.last(where: {
        $0.x < 0.3 && $0.y < difficulty.y && difficulty.y - $0.y < 0.07
          && $0.text.contains(where: \.isLetter)
      })
    {
      title = heading.text
    }
    // Match role badges against the printed list of possible roles.
    // This also disambiguates a split badge from another suspect card.
    var listedRoles = [String]()
    if lines.contains(where: { CaseRules.normalized($0.text) == "role unknown" }) {
      for line in lines where line.text.contains(",") && line.text.contains("and the ") {
        let roles = line.text.components(separatedBy: ",").map {
          $0.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
            .replacingOccurrences(of: "^(and )?the ", with: "", options: .regularExpression)
        }
        if roles.count >= 2
          && roles.allSatisfy({ role in
            let words = role.split(separator: " ")
            return (1...3).contains(words.count)
              && words.allSatisfy { $0.first?.isUppercase == true }
          })
        {
          listedRoles = roles
        }
      }
    }
    // Alias cards can sit below an independent portrait grid. Their narrow
    // headings align to the left of the clue instead of its center.
    let aliases = lines.contains { CaseRules.normalized($0.text).contains("gamer tags") }
    var used = Set<Int>()
    var anchors = [CGPoint]()
    for (i, l) in sorted.enumerated() where !used.contains(i) {
      // The legend and masthead can also look like names above clues.
      if family && (l.y < 0.3 || l.x >= 0.60) { continue }
      if let difficulty, l.y <= difficulty.y || l.x >= 0.5 { continue }
      if l.text == title || (isTutorial && l.x < 0.45) { continue }
      if let victim = people.firstIndex(where: { $0.victim == true }),
        l.y > anchors[victim].y + 0.065 && people.count >= 4
      {
        continue
      }
      var name = l.text.trimmingCharacters(in: CharacterSet.letters.inverted).replacingOccurrences(
        of: "^x | [A-Z]$", with: "", options: .regularExpression)
      if difficulty != nil {
        // Vision sometimes inserts an apostrophe after a decorative initial.
        if name.dropFirst().first == "'" { name.remove(at: name.index(after: name.startIndex)) }
      }
      if name.unicodeScalars.contains(where: { (0x400...0x4ff).contains($0.value) }) {
        // Visually identical Cyrillic capitals occasionally appear in
        // all-caps Latin nameplates. Convert only exact lookalikes.
        let latin = Dictionary(uniqueKeysWithValues: zip("АВЕКМНОРСТХ", "ABEKMHOPCTX"))
        name = String(name.map { latin[$0] ?? $0 })
      }
      if let rank = sorted[..<i].last(where: {
        ["GOVERNOR", "CAPTAIN", "SHERIFF"].contains($0.text) && abs($0.x - l.x) < 0.02
          && l.y - $0.y < 0.022
      }), name.allSatisfy(\.isUppercase) {
        name = rank.text + " " + name
      }
      // Vision may split the role heading from the rest of a card.
      if listedRoles.contains(where: { role in
        let words = role.split(separator: " ")
        return words.count > 1 && words.first == Substring(name)
          && sorted.dropFirst(i + 1).prefix(3).contains { $0.text.hasSuffix(words.last!) }
      }) {
        continue
      }
      guard name.count >= 2, name.count <= 20, name.allSatisfy(\.isLetter) || Self.compoundName(name),
        ![
          "the", "one", "there", "only", "every", "therefore", "glyph", "objects", "someone",
          "three", "occupied", "unoccupied", "spectator", "outlaw", "outlaws",
        ].contains(name.lowercased())
      else { continue }
      var last = l.y
      var group = [Int]()
      let alias = aliases && l.x < 0.5 && name.allSatisfy(\.isUppercase)
      let clueX = alias ? l.x + 0.03 : l.x
      let tolerance = alias ? 0.034 : max(0.023, min(0.039, l.box.width * 0.65))
      for j in sorted.indices where j > i && !used.contains(j) {
        let a = sorted[j]
        let firstFamilyLine = family && group.isEmpty
        if a.y - last > max(firstFamilyLine ? 0.10 : 0.029, l.box.height * 2.2)
          || a.y - l.y > max(0.065, l.box.height * 5.5)
        {
          break
        }
        if abs(a.x - clueX) < tolerance && a.y - l.y > 0.003 {
          if group.last.map({ Self.startsCountCaption(a, after: sorted[$0]) }) == true
            || a.text.lowercased().hasPrefix("every driver")
            || a.text.lowercased().hasPrefix("no employees")
            || (a.text.filter { $0 == "," }.count >= 2
              && group.last.map { sorted[$0].text.hasSuffix(".") } == true)
            || (a.text == a.text.uppercased() && !group.isEmpty
              && sorted[group.last!].text.hasSuffix(".") && a.text.count >= 3)
            || a.text.lowercased().hasPrefix("drivers were")
          {
            break
          }
          group.append(j)
          last = a.y
        }
      }
      var clue = group.map { sorted[$0].text }.joined(separator: " ")
      // A repeated short label below an uppercase nameplate is a role.
      // Match the clue separately so the label cannot become a suspect.
      var sentence = clue
      if name == name.uppercased(), let first = group.first {
        let badge = sorted[first].text
        if badge.hasSuffix("."), badge.dropLast().allSatisfy(\.isLetter), badge.count >= 4,
          let repeated = sorted.first(where: { candidate in
            candidate.text.count == badge.count && candidate.text.dropFirst() == badge.dropFirst()
              && sorted.filter { $0.text == candidate.text }.count >= 2
          })
        {
          sentence = group.dropFirst().map { sorted[$0].text }.joined(separator: " ")
          clue = repeated.text + " " + sentence
        }
      }
      if family && !["he ", "she ", "his ", "her "].contains(where: sentence.lowercased().hasPrefix) {
        continue
      }
      guard clue.count > 5, CaseRules.normalized(clue) != "the murderer is",
        (alias && sentence.range(of: #"(?i)^(wears|has|isn['’]t wearing)\b"#, options: .regularExpression) != nil) ||
        (difficulty != nil && (sentence.hasPrefix("His ") || sentence.hasPrefix("Her "))) || sentence.range(
          of:
            "(?i)^(at (most|least) |to (her|his) |both (rows|columns)|spectator[.]|[(]?role unknown|s?he|[lt]e |the |an? |there|driver|all |(two|three|four|five|six|seven|eight|nine|ten) (rows|columns) |either |exactly|everyone|someone|only|of |was |no |not |in |one |every |[a-z]+ was)",
          options: .regularExpression) != nil
      else { continue }
      used.insert(i)
      used.formUnion(group)
      if Person.isClassExample(clue) { continue }
      let victim =
        clue.localizedCaseInsensitiveContains("victim")
        || (name.uppercased().hasPrefix("V") && clue.localizedCaseInsensitiveContains("murder"))
      let role = clue.lowercased().hasPrefix("driver") ? "Driver" : ""
      anchors.append(CGPoint(x: l.x, y: l.y))
      people.append(
        Person(
          key: victim && !alias
            ? "V"
            : String(name.prefix(1)).folding(options: .diacriticInsensitive, locale: .current)
              .uppercased(), name: name.capitalized, clue: clue, role: role, victim: victim))
      clueBoxes[people.last!.id] = group.reduce(CGRect.null) { $0.union(sorted[$1].box) }
      if !aliases && !family { nameplates[people.last!.id] = l.box }
    }

    // Printed cards normally run A, B, …, V in reading order. Only infer
    // a damaged letter when the other cards establish that sequence.
    let order = people.indices.sorted { a, b in
      let x = sorted.first { $0.text.localizedCaseInsensitiveContains(people[a].name) }
      let y = sorted.first { $0.text.localizedCaseInsensitiveContains(people[b].name) }
      return (x?.y ?? 0) < (y?.y ?? 0)
    }
    let suspects = keys.filter { $0 != "V" }
    let hasLateInitial = people.contains { $0.key > "V" && $0.name.hasPrefix($0.key) }
    if people.count >= 4 && people.count <= keys.count && !hasLateInitial
      && people.contains(where: { $0.victim == true })
    {
      let target = Array(suspects.prefix(people.count - 1)) + ["V"]
      let missing = target.filter { k in !people.contains { $0.key == k } }
      var seen = Set<String>()
      var bad = [Int]()
      for i in order {
        let k = people[i].key
        if seen.contains(k) || !keys.contains(k) { bad.append(i) }
        seen.insert(k)
      }
      if missing.count <= 3 { for (i, k) in zip(bad, missing) { people[i].key = k } }
    }
    // Multi-page rosters are printed down the left page first. A duplicated
    // initial can otherwise push a correctly read card into the wrong slot.
    let left = people.indices.filter { anchors[$0].x < 0.5 }
    let right = people.indices.filter { anchors[$0].x >= 0.5 }
    if left.count >= 3 && right.count >= 3 && people.count <= keys.count && !hasLateInitial {
      func orderedPage(_ indices: [Int]) -> [Int] {
        var rows = [[Int]]()
        for index in indices {
          if let first = rows.last?.first, anchors[index].y - anchors[first].y < 0.042 {
            rows[rows.count - 1].append(index)
          } else {
            rows.append([index])
          }
        }
        return rows.flatMap { $0.sorted { anchors[$0].x < anchors[$1].x } }
      }
      let reading = orderedPage(left) + orderedPage(right)
      let votes = reading.enumerated().filter { people[$0.element].name.hasPrefix(keys[$0.offset]) }
      if let last = reading.last, people[last].victim == true, votes.count * 3 >= people.count * 2 {
        for (i, index) in reading.dropLast().enumerated() { people[index].key = suspects[i] }
      }
    }
    classes(anchors)
    if people.count > 3, people.allSatisfy({ ["Knight", "Noble", "Villager"].contains($0.role) }) {
      let reading = anchors.indices.sorted { anchors[$0].y < anchors[$1].y }
      var rows = [[Int]]()
      for i in reading {
        if let start = rows.last?.first, anchors[i].y - anchors[start].y < 0.048 {
          rows[rows.count - 1].append(i)
        } else {
          rows.append([i])
        }
      }
      let indices = rows.flatMap { $0.sorted { anchors[$0].x < anchors[$1].x } }
      if indices.count <= keys.count, !hasLateInitial, people[indices.last!].victim == true {
        for (position, index) in indices.dropLast().enumerated() {
          people[index].key = suspects[position]
        }
      }
    }
    people.sort { $0.key < $1.key }

    // Include unassigned captions and marginal rules, which often span several short lines.
    var remaining = sorted.indices.filter {
      !used.contains($0) && sorted[$0].text != title
        && sorted[$0].text.contains(where: { $0.isLetter })
    }
    var blocks = [String]()
    while !remaining.isEmpty {
      let a = sorted[remaining.removeFirst()]
      var phrase = a.text
      var last = a.y
      while let j = remaining.firstIndex(where: {
        abs(sorted[$0].x - a.x) < 0.042 && sorted[$0].y - last < 0.024
      }) {
        let l = sorted[remaining.remove(at: j)]
        phrase += " " + l.text
        last = l.y
      }
      if let heading = sorted.first(where: { $0.text == title }), a.x < 0.5, a.y < heading.y {
        continue
      }
      if phrase.lowercased().hasPrefix("cannot be occupied ") { continue }
      // A role can be broken across lines or misread on its decorative
      // badge. Corroborate the role against the prose and keep the actual clue.
      if let was = phrase.range(of: " was ", options: .caseInsensitive),
        let role = listedRoles.first(where: { role in
          phrase[..<was.lowerBound].hasSuffix(role.split(separator: " ").last!)

        })
      {
        let text = ("The " + role + phrase[was.lowerBound...]).trimmingCharacters(
          in: .punctuationCharacters)
        blocks.append(text + ".")
        continue
      }
      if phrase.range(
        of:
          "(?i)the murderer and the victim|employees|only|every|exactly|are inside|are outside|outlaw|must|cannot|can be|one person|two people|fisher|gatherer|hunter|wolf tamer|toolmaker|empty|alone|glyph|noble|villager|driver|ahead|tracks|beside|each |at least|[0-9] people|no one|there (is|are|was|were)",
        options: .regularExpression) != nil
      {
        if !phrase.contains("...") && !phrase.lowercased().hasPrefix("tip:") { blocks.append(phrase) }
      }
    }
    if lines.contains(where: { $0.text.lowercased().contains("which dock is which") }) {
      let docks = lines.map { $0.text.trimmingCharacters(in: .punctuationCharacters) }
        .filter { $0.hasSuffix(" DOCK") }.map { $0.capitalized }
      if docks.count == 2 {
        blocks.append("Identify the docks (" + docks.joined(separator: ", ") + ").")
      }
    }
    let pages = [lines.map(\.text).joined(separator: "\n")]
    if isTutorial && lines.contains(where: { $0.text.localizedCaseInsensitiveContains("outlaw") }) {
      // Exclude the worked examples on the left and the printed solution
      // below the exercise. Only keep rules next to the actual cards.
      let end = (anchors.map(\.y).max() ?? 0) + 0.08
      let captions = lines.filter { $0.x > 0.48 && $0.y < end }.map(\.text)
      let singular = captions.contains { $0 == "OUTLAW" }
      blocks = blocks.filter { block in
        let clue = CaseRules.normalized(block)
        return clue.hasPrefix("the outlaw was ")
          && CaseRules.normalized(captions.joined(separator: " ")).contains(clue)
      }
      if singular { blocks.insert(CaseRules.outlawCaption(1), at: 0) }
    }
    if isTutorial && rules.contains(CaseRules.shipCaption) {
      rules = CaseRules.shipCaption
      return
    }
    rules = CaseRules.cleanCaptions(
      Self.legendRules(blocks.joined(separator: "\n") + rules, pages: pages),
      pages: pages, people: people)
  }
}

// Sample a quadrilateral on a normalized 360-point lattice, keeping only luminance.
struct Pixels {
  let width: Int, height: Int
  var values: [UInt8]
  init(_ image: CGImage) {
    width = image.width
    height = image.height
    values = Array(repeating: 255, count: width * height)
    let w = width
    let h = height
    values.withUnsafeMutableBytes { buf in
      let ctx = CGContext(
        data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
      ctx?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
  }
  func at(_ x: Double, _ y: Double) -> Int {
    Int(
      values[
        min(height - 1, max(0, Int(y * Double(height)))) * width
          + min(width - 1, max(0, Int(x * Double(width))))])
  }
}
struct GridSample {
  let corners: [CGPoint]
  // Kept by value (shared array storage) so a curved page can be sampled
  // outside these four corners. A resampled grid never retries recursively.
  let originalPixels: Pixels?
  var samples = [Int]()
  init(_ pixels: Pixels, _ points: [CGPoint]) {
    originalPixels = pixels
    corners = points
    let a = points[0]
    let b = points[1]
    let c = points[2]
    let d = points[3]
    for y in 0...360 {
      let v = Double(y) / 360
      let left = a.x + (d.x - a.x) * v
      let right = b.x + (c.x - b.x) * v
      let top = a.y + (d.y - a.y) * v
      let bottom = b.y + (c.y - b.y) * v
      for x in 0...360 {
        let u = Double(x) / 360
        samples.append(pixels.at(left + (right - left) * u, top + (bottom - top) * u))
      }
    }
  }
  init(_ pixels: Pixels, _ points: [CGPoint], source: (Int, Int) -> CGPoint) {
    originalPixels = nil
    corners = points
    samples.reserveCapacity(361 * 361)
    for y in 0...360 {
      for x in 0...360 {
        let point = source(x, y)
        samples.append(pixels.at(point.x, point.y))
      }
    }
  }
  func at(_ x: Int, _ y: Int) -> Int { samples[min(360, max(0, y)) * 361 + min(360, max(0, x))] }
  func line(_ x: Int, _ lo: Int, _ hi: Int, _ vertical: Bool, _ radius: Int) -> Double {
    var hits = 0
    for y in stride(from: lo, to: hi, by: 2) {
      for k in x - radius...x + radius where (vertical ? at(k, y) : at(y, k)) < 105 {
        hits += 1
        break
      }
    }
    return Double(hits * 2) / Double(max(1, hi - lo))
  }
  // Both axes must show regular rulings. A strong half-size harmonic on
  // the illustration alone is insufficient to resize a board.
  func confirmedSize() -> Int? {
    guard let rows = rulingCount(vertical: false), rulingCount(vertical: true) == rows else {
      return nil
    }
    return rows
  }

  func rulingCount(vertical: Bool) -> Int? {
    // Compare with nearby paper so faint lines still count under shadows.
    // Search a short distance around each expected line for page curvature.
    var contrast = Array(repeating: 0, count: 361)
    for x in 7...353 {
      var ink = 0
      for y in stride(from: 8, through: 352, by: 4) {
        func pixel(_ u: Int) -> Int { vertical ? at(u, y) : at(y, u) }
        let depth = min(pixel(x - 6), pixel(x + 6)) - pixel(x)
        ink += min(30, max(0, depth - 4))
      }
      contrast[x] = ink
    }
    var best = 0
    var bestScore = 0.0
    for n in 3...keys.count {
      var hits = 0
      for i in 1..<n {
        let x = i * 360 / n
        let radius = min(6, 70 / n)
        if contrast[(x - radius)...(x + radius)].max()! > 350 { hits += 1 }
      }
      let coverage = Double(hits) / Double(n - 1)
      let score = coverage + Double(n) * 0.012
      // Heavy dividers alone can give a perfect score at half the pitch.
      // Prefer the finer lattice when the intermediate lines are present.
      let subdivision = best > 0 && n % best == 0 && n <= 16 && coverage >= 0.88
      if coverage >= (n > 16 ? 0.94 : 0.8) && (score > bestScore || subdivision) {
        best = n
        bestScore = score
      }
    }
    return best == 0 ? nil : best
  }
  func dimension() -> (Int, Double) {
    var best = (5, 0.0)
    for n in 3...16 {
      var score = 0.0
      for vertical in [true, false] {
        for i in 1..<n {
          let x = 360 * i / n
          let center = line(x, 6, 354, vertical, 4)
          let side =
            (line(x - 110 / n, 6, 354, vertical, 3) + line(x + 110 / n, 6, 354, vertical, 3)) / 2
          score += center - side
        }
      }
      let q = score / Double(2 * n - 2) + 0.009 * Double(n)
      if q > best.1 { best = (n, q) }
    }
    return best
  }
  func map(_ rows: Int, _ cols: Int) -> MapBoard {
    var m = MapBoard("Grid", rows, cols)
    m.corners = corners
    for i in m.cells.indices {
      let x = i % cols * 360 / cols
      let y = i / cols * 360 / rows
      let w = 360 / cols
      let h = 360 / rows
      var dark = 0
      var total = 0
      for v in y + h / 6..<y + h - h / 6 {
        for u in x + w / 6..<x + w - w / 6 {
          total += 1
          if at(u, v) < 105 { dark += 1 }
        }
      }
      if Double(dark) / Double(total) > 0.26 { m.cells[i].feature = .blocked }
    }
    return m
  }
}

extension MapBoard {
  // Printed captions sit just outside either horizontal edge, including on skewed pages.
  func heading(in lines: [Line]) -> String? {
    guard corners.count == 4 else { return nil }
    var closest: (String, CGFloat)?
    for line in lines {
      let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard (3...36).contains(text.count),
        text.first?.isUppercase == true || text.first?.isNumber == true,
        text.contains(where: \.isLowercase), text.split(separator: " ").count <= 5,
        text.allSatisfy({ $0.isLetter || $0.isNumber || " ()-'’".contains($0) })
      else { continue }
      for (a, b, sign) in [(corners[0], corners[1], 1.0), (corners[3], corners[2], -1.0)] {
        let t = (line.x - a.x) / (b.x - a.x)
        guard (0...1).contains(t), line.box.width <= (b.x - a.x) * 1.1 else { continue }
        let distance = (a.y + t * (b.y - a.y) - line.y) * sign
        guard distance >= 0, distance < min(0.03, line.box.height * 1.7) else { continue }
        if distance < closest?.1 ?? .infinity { closest = (text, distance) }
      }
    }
    return closest?.0
  }
}

extension MapBoard {
  // Project the bottom edge into the margin. A printed person has a narrow
  // column of ink about a third of a cell tall, separated from the next.
  mutating func readCapacity(_ pixels: Pixels) {
    guard corners.count == 4 else { return }
    let end = corners[2]
    let dx = (end.x - corners[3].x) / CGFloat(cols)
    let dy = (end.y - corners[3].y) / CGFloat(cols)
    let rise = (corners[1].y - end.y) / CGFloat(rows)
    let skew = (corners[1].x - end.x) / CGFloat(rows)
    var count = 0
    var start: Int?
    var previous = 0
    for x in 4...160 {
      var dark = 0
      for y in -5...31 {
        let u = CGFloat(x) / 64
        let v = CGFloat(y) / 64
        if pixels.at(end.x + dx * u + skew * v, end.y + dy * u + rise * v) < 145 { dark += 1 }
      }
      if dark >= 10 {
        if start == nil { start = x }
      } else if let left = start {
        if (4...13).contains(x - left) {
          guard count == 0 ? left <= 21 : (10...20).contains(left - previous) else { break }
          count += 1
          previous = left
        }
        start = nil
      }
      if x > previous + 22 && start == nil { break }
    }
    if (1...min(rows, cols)).contains(count) { capacity = count }
  }
}

extension Scan {
  // The drawing between the object name and the caption makes the two
  // separate OCR blocks. Read the original page order before grouping rules.
  static func legendRules(_ rules: String, pages: [String]) -> String {
    var captions = [String]()
    var sectionHeadings = Set<String>()
    for page in pages {
      // Handouts use headings above lists of icons. The preceding OCR line
      // may belong to the suspect column on the other side of the page.
      let layout = CaseRules.normalized(page)
      if layout.contains("suspects clues") && layout.contains("crime scene") { continue }
      let lines = page.components(separatedBy: .newlines).map {
        $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      }
      for i in lines.indices where i > 0 {
        let line = lines[i]
        if ["can be occupied", "cannot be occupied"].contains(line),
          lines.prefix(i).contains(where: { $0.hasPrefix("objects:") })
        {
          sectionHeadings.insert(line)
          continue
        }
        let split =
          ["can be", "cannot be"].contains(line) && i + 1 < lines.count
          && lines[i + 1] == "occupied"
        guard split || ["can be occupied", "cannot be occupied"].contains(line) else { continue }
        var subject = lines[i - 1]
        if i > 1, Feature.vocabulary[lines[i - 2] + " " + subject] != nil {
          subject = lines[i - 2] + " " + subject
        } else if i > 1, Feature.vocabulary[lines[i - 2]] != nil, Feature.vocabulary[subject] != nil,
          i < 3 || Feature.vocabulary[lines[i - 3]] == nil
        {
          // Three consecutive names can indicate a missing caption between
          // groups. In that case only the nearest label is safe to use.
          // Side-by-side object labels can share a single printed caption.
          captions.append(lines[i - 2].capitalized + " " + line + (split ? " occupied." : "."))
        }
        guard CaseRules.object(subject) != nil else { continue }
        let name =
          subject.uppercased() == "TV" ? "TV" : subject.prefix(1).uppercased() + subject.dropFirst()
        captions.append(name + " " + line + (split ? " occupied." : "."))
      }
    }
    var result = [String]()
    var inserted = false
    for rule in rules.components(separatedBy: .newlines) {
      // A section heading can get joined to a nearby object from another
      // column. Discard that fragment rather than reversing the object rule.
      if sectionHeadings.contains(where: {
        rule.lowercased().hasSuffix(" " + $0) && rule.split(separator: " ").count <= 5
      })
        || rule.range(
          of: #"(?i)^(?:objects?:? )?can(?:not)? be occupied\.?$"#, options: .regularExpression)
          != nil
      {
        if !inserted {
          result += captions
          inserted = true
        }
      } else if !rule.isEmpty && !["can be", "cannot be"].contains(rule.lowercased()) {
        result.append(rule)
      }
    }
    if !inserted { result += captions }
    var seen = Set<String>()
    return result.filter { seen.insert($0).inserted }.joined(separator: "\n")
  }
}

extension Scan {
  // Connected cars share a silhouette. Use the printed capacity and roster
  // to locate each grid, then read its contents from the illustration.
  mutating func readTrain(_ pixels: Pixels) -> Bool {
    let text = CaseRules.normalized(lines.map(\.text).joined(separator: " "))
    guard text.contains("grid"), text.contains("engine car"),
      text.contains("people per car")
    else { return false }
    let words = text.split(separator: " ")
    guard
      let per = words.indices.first(where: {
        $0 > 0 && $0 + 2 < words.count
          && words[$0...$0 + 2].joined(separator: " ") == "people per car"
      }), let size = CaseRules.number(String(words[per - 1])), (3...8).contains(size)
    else { return false }
    let engine = per + 3 < words.count ? CaseRules.number(String(words[per + 3])) ?? size : size
    guard (1...size).contains(engine) else { return false }
    let roster =
      words.indices.first(where: { $0 > 0 && words[$0] == "suspects" })
      .flatMap { CaseRules.number(String(words[$0 - 1])) }.map { $0 + 1 } ?? people.count
    guard roster >= engine, (roster - engine).isMultiple(of: size) else { return false }
    let count = (roster - engine) / size + 1
    let cars = pixels.trainGrids(count: count)
    guard cars.count == count, !cars.isEmpty else { return false }
    let samples = cars.map { GridSample(pixels, $0) }
    guard samples.filter({ $0.dimension().0 == size }).count * 2 >= count else { return false }

    let puzzle = Puzzle(people: people, rules: rules)
    for (i, grid) in samples.enumerated() {
      var map = grid.map(size, size)
      map.name = i == count - 1 ? "Engine Car" : "Car \(i+1)"
      map.capacity = i == count - 1 ? engine : size
      grid.identify(
        &map, worksheet: nil, references: puzzle.referencedObjects,
        rules: puzzle.interpretation, vocabulary: text)
      // A narrower engine nose leaves matching solid black corners.
      // Require both voids to be flat black across the cell interiors.
      if i == count - 1, engine < size {
        let nose = [size - 1, size * size - 1]
        if nose.allSatisfy({ index in
          (2...8).allSatisfy { dy in
            (2...8).allSatisfy { dx in
              grid.at((10 * (size - 1) + dx) * 36 / size,
                      (10 * (index / size) + dy) * 36 / size) < 50
            }
          }
        }) {
          for index in nose { map.cells[index] = Square(feature: .outside) }
        }
      }
      map.readLabels(image, lines: lines)
      grid.partition(&map)
      map.uncertain = grid.dimension().0 != size
      map.closePerimeter()
      map.refineDividers(image)
      map.filterScannedWater(puzzle.interpretation)
      maps.append(map)
    }
    return true
  }
}

extension GridSample {
  // The pale worksheet may disappear or pencil can interrupt its border.
  // Follow blank paper inward from the illustration's exterior. Sample past
  // the fitted corners so a slight crop cannot erase a real outer wall.
  func reconcilePerimeter(_ board: inout MapBoard, original: [Square], sheet: GridSample?) {
    let rows = board.rows, cols = board.cols
    guard min(rows, cols) >= 5, originalPixels != nil else { return }
    let clipped = board.cells.contains { $0.feature == .outside }
    guard clipped || board.referenceCorners == nil else { return }
    // Both the miniature and the scene can lose a border when a fitted
    // corner falls a few pixels inside the true outline.
    func projected(_ grid: GridSample, _ x: Int, _ y: Int) -> Int {
      guard !(0...360).contains(x) || !(0...360).contains(y),
        let pixels = grid.originalPixels else { return grid.at(x, y) }
      let corners = grid.corners
      let u = Double(x) / 360, v = Double(y) / 360
      let left = corners[0].x + v * (corners[3].x - corners[0].x)
      let right = corners[1].x + v * (corners[2].x - corners[1].x)
      let top = corners[0].y + v * (corners[3].y - corners[0].y)
      let bottom = corners[1].y + v * (corners[2].y - corners[1].y)
      return pixels.at(left + u * (right - left), top + u * (bottom - top))
    }
    func tone(_ i: Int, _ side: Int) -> Int {
      let vertical = side.isMultiple(of: 2) == false
      let line = (vertical ? i % cols : i / cols) + (side == 1 || side == 2 ? 1 : 0)
      let start = vertical ? i / cols : i % cols
      let center = (Double(line * 360) / Double(vertical ? cols : rows)).rounded()
      var minima = [Int]()
      for step in 2...8 {
        let along = (Double(10 * start + step) * 36 / Double(vertical ? rows : cols)).rounded()
        var darkest = 255
        for offset in -10...10 {
          let cross = Int(center) + offset
          let value = vertical ? projected(self, cross, Int(along)) : projected(self, Int(along), cross)
          darkest = min(darkest, value)
        }
        minima.append(darkest)
      }
      return minima.sorted()[3]
    }
    var pending = [Int]()
    var solidFrame = true
    for i in board.cells.indices {
      for side in 0..<4 where board.neighbor(i, side) == nil {
        let value = tone(i, side)
        if value > 110 { pending.append(i) }
        if value >= 65 { solidFrame = false }
      }
    }
    // A continuous black rectangle contradicts a notch in the worksheet.
    if solidFrame {
      board.cells = original
      return
    }
    var visited = Set<Int>(), paper = Set<Int>()
    while let i = pending.popLast() {
      guard visited.insert(i).inserted else { continue }
      var center = [Int]()
      for y in 3...9 {
        for x in 3...9 {
          center.append(at(((i % cols * 12 + x) * 30 + cols / 2) / cols,
                           ((i / cols * 12 + y) * 30 + rows / 2) / rows))
        }
      }
      center.sort()
      guard center[2] >= 110, center[46] - center[2] <= 24 else { continue }
      paper.insert(i)
      for side in 0..<4 {
        if let j = board.neighbor(i, side), !visited.contains(j), tone(i, side) > 110 {
          pending.append(j)
        }
      }
    }
    guard paper.count * 3 < board.cells.count else { return }
    for i in paper {
      let bounded = (0..<4).allSatisfy { side in
        guard let j = board.neighbor(i, side), !paper.contains(j) else { return true }
        return tone(i, side) < 80
      }
      if bounded { board.cells[i] = Square(feature: .outside) }
    }
    if let sheet, clipped {
      // A true recess has no internal rulings and is enclosed by the
      // worksheet's heaviest ink. This also finds enclosed courtyards.
      func strength(_ i: Int, _ side: Int) -> Int {
        let vertical = !side.isMultiple(of: 2)
        let line = (vertical ? i % cols : i / cols) + (side == 1 || side == 2 ? 1 : 0)
        let start = vertical ? i / cols : i % cols
        let center = Int((Double(line * 360) / Double(vertical ? cols : rows)).rounded())
        var values = [Int]()
        for step in 4...12 {
          let pos = Double(start * 16 + step) * 22.5 / Double(vertical ? rows : cols)
          let along = Int(pos.rounded())
          var darkest = 255, lightest = 0
          for cross in center - 7...center + 7 {
            let v = vertical ? projected(sheet, cross, along) : projected(sheet, along, cross)
            darkest = min(darkest, v)
            lightest = max(lightest, v)
          }
          values.append(lightest - darkest)
        }
        return values.sorted()[4]
      }
      let scores = board.cells.indices.map { i in (0..<4).map { strength(i, $0) } }
      let ordered = scores.flatMap { $0 }.sorted()
      let heavy = ordered[ordered.count * 9 / 10]
      guard heavy >= 35 else { return }
      var seen = Set<Int>()
      for start in board.cells.indices where !seen.contains(start) && heavy >= 50 {
        var group = [Int](), todo = [start]
        var exposed = false, weakest = 255
        while let i = todo.popLast() {
          guard seen.insert(i).inserted else { continue }
          group.append(i)
          for side in 0..<4 {
            let score = scores[i][side]
            if score * 5 >= heavy { weakest = min(weakest, score) }
            else if let j = board.neighbor(i, side) { todo.append(j) }
            else { exposed = true }
          }
        }
        if (exposed || group.count >= 3), group.count * 3 < board.cells.count,
          weakest < 255, weakest * 5 > heavy * 3 {
          for i in group { board.cells[i] = Square(feature: .outside) }
        }
      }
      // Missing parallel lines can produce a false cut. Restore only
      // patches with cross rulings, a bold outer stroke and illustrated ink.
      var candidates = Set<Int>()
      var restore = [Int]()
      for i in board.cells.indices where board.cells[i].feature == .outside {
        let s = scores[i]
        guard max(min(s[0], s[2]), min(s[1], s[3])) * 2 >= heavy,
          (0..<4).allSatisfy({ tone(i, $0) < 105 }) else { continue }
        candidates.insert(i)
        if (0..<4).contains(where: { board.neighbor(i, $0) == nil && s[$0] * 5 > heavy * 4 }) {
          restore.append(i)
        }
      }
      while let i = restore.popLast() {
        guard candidates.remove(i) != nil else { continue }
        board.cells[i] = original[i]
        for side in 0..<4 {
          if let j = board.neighbor(i, side), candidates.contains(j) { restore.append(j) }
        }
      }
    }
  }
}

extension Scan {
  // Printed handouts carry an explicit dimension and a column of cards.
  // Use page landmarks so a captured browser toolbar or another window
  // cannot supply names, rules or a bogus case title.
  private mutating func readHandout() -> Bool {
    guard let header = lines.first(where: { CaseRules.normalized($0.text) == "suspects clues" }),
      let scene = lines.first(where: { $0.text == "CRIME SCENE" && abs($0.y - header.y) < 0.02 }),
      let footer = lines.first(where: { $0.text == "HOW TO PLAY" && abs($0.x - header.x) < 0.1 }),
      let size = lines.first(where: {
        $0.y < header.y
          && $0.text.range(of: #"^\d{1,2}\s*[×xX]\s*\d{1,2}$"#, options: .regularExpression) != nil
      }),
      let n = Int(size.text.prefix(while: \.isNumber)), (3...keys.count).contains(n),
      Int(size.text.reversed().prefix(while: \.isNumber).reversed().map(String.init).joined()) == n,
      let heading = lines.filter({ $0.y < size.y && abs($0.x - size.x) < 0.025 }).max(by: {
        $0.y < $1.y
      }),
      footer.y > header.y, scene.x > size.x, size.x > header.x
    else { return false }
    printedSize = n
    title = heading.text
    let left = header.box.minX
    let right = size.x
    let top = header.y
    let bottom = footer.y
    let original = lines.filter { $0.x > left && $0.x < right && $0.y > top && $0.y < bottom }
    let general = lines.filter {
      $0.y > size.y && $0.y < top - 0.012 && $0.x >= left && $0.x < scene.x
        && $0.text != "GENERAL CLUES"
    }
    rules = general.sorted { $0.y < $1.y }.map(\.text).joined(separator: " ")
      .replacingOccurrences(of: #"\s*•\s*"#, with: "\n", options: .regularExpression)
      .replacingOccurrences(
        of: #"\bboth[^\x00-\x7F](the\b)"#, with: "both \"$1", options: .regularExpression)
      .replacingOccurrences(
        of: #"\bboth ("[^"\n]+") or\b"#, with: "either $1 or", options: .regularExpression)
    let w = CGFloat(image.width)
    let h = CGFloat(image.height)
    let rect = CGRect(
      x: left * w, y: top * h, width: (right - left) * w, height: (bottom - top) * h
    ).integral
    var cards = original
    if let crop = image.cropping(to: rect),
      let ctx = CGContext(
        data: nil, width: crop.width * 3, height: crop.height * 3, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
    {
      ctx.interpolationQuality = .high
      ctx.draw(crop, in: CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
      if let enlarged = ctx.makeImage(),
        let read = try? Self.recognize(enlarged, minimumHeight: 0.004)
      {
        cards = read.map { l in
          Line(
            box: CGRect(
              x: (rect.minX + l.box.minX * rect.width) / w,
              y: 1 - (rect.minY + (1 - l.box.minY) * rect.height) / h,
              width: l.box.width * rect.width / w, height: l.box.height * rect.height / h),
            text: l.text)
        }
      }
    }
    let cols = Int(ceil(sqrt(Double(n))))
    let rows = (n + cols - 1) / cols
    let band = (bottom - top) / (CGFloat(rows) + (rows == 2 ? 0.2 : 0.4))
    let width = (right - left) * 0.81 / CGFloat(cols)
    let center = (left + right) / 2
    for i in 0..<n {
      let x = center + (CGFloat(i % cols) - CGFloat(cols - 1) / 2) * width
      let y = top + (CGFloat(i / cols) + 0.60) * band
      let pool = (cards + original).filter {
        abs($0.x - x) < 0.42 * width && abs($0.y - y) < 0.095 * band
      }
      guard
        let name = pool.first(where: {
          $0.text.count >= 2 && $0.text.first?.isUppercase == true && $0.text.allSatisfy(\.isLetter)
        })
      else { continue }
      func below(_ list: [Line]) -> [Line] {
        list.filter {
          abs($0.x - x) < 0.47 * width && $0.y > name.y + band * 0.07 && $0.y < name.y + band * 0.47
        }
        .sorted { $0.y < $1.y }
      }
      var group = below(cards)
      if group.isEmpty { group = below(original) }
      guard !group.isEmpty else { continue }
      let clue = group.map(\.text).joined(separator: " ")
      let victim = clue.localizedCaseInsensitiveContains("victim")
      let p = Person(
        key: victim ? "V" : String(name.text.prefix(1)).uppercased(), name: name.text, clue: clue,
        victim: victim)
      people.append(p)
      clueBoxes[p.id] = group.reduce(CGRect.null) { $0.union($1.box) }
    }
    lines = lines.filter {
      $0.x >= left - 0.01 && $0.x <= scene.box.maxX + 0.01 && $0.y >= heading.y - 0.02
        && $0.y < bottom
    }
    return true
  }
}
