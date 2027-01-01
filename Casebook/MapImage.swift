// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import CoreImage
import CoreML
import Vision

extension MapBoard {
  // Expand the preview only. Keep the cell overlay and recognition geometry exact.
  var referencePreview: MapBoard {
    guard corners.count == 4 else { return self }
    var expanded = self
    let center = CGPoint(x: corners.map(\.x).reduce(0, +) / 4,
                         y: corners.map(\.y).reduce(0, +) / 4)
    expanded.corners = corners.map { point in
      CGPoint(x: min(1, max(0, point.x + (point.x - center.x) * 0.08)),
              y: min(1, max(0, point.y + (point.y - center.y) * 0.08)))
    }
    return expanded
  }

  func alignedImage(_ image: CGImage, margin: Double = 0) -> CGImage? {
    if let mesh = BoardAlignment(Pixels(image), self), let raster = PhotoRaster(image) {
      let side = max(1, (corners[1].x - corners[0].x) * Double(image.width) / Double(cols),
                     (corners[3].y - corners[0].y) * Double(image.height) / Double(rows))
      let scale = 1 + margin * 2
      if let crop = raster.render(Int((side * Double(cols) * scale).rounded()),
                                  Int((side * Double(rows) * scale).rounded()), source: { u, v in
        mesh.source(u * scale - margin, v * scale - margin)
      }) { return crop }
    }
    return (margin == 0 ? self : referencePreview).perspectiveImage(image)
  }
  private func perspectiveImage(_ image: CGImage) -> CGImage? {
    guard corners.count == 4 else { return nil }
    let source = CIImage(cgImage: image)
    func point(_ i: Int) -> CIVector {
      CIVector(x: corners[i].x * source.extent.width, y: (1 - corners[i].y) * source.extent.height)
    }
    let output = source.applyingFilter(
      "CIPerspectiveCorrection",
      parameters: [
        "inputTopLeft": point(0), "inputTopRight": point(1), "inputBottomRight": point(2),
        "inputBottomLeft": point(3),
      ])
    guard output.extent.width > 4, output.extent.height > 4, output.extent.width < 8000,
      output.extent.height < 8000
    else { return nil }
    return CIContext().createCGImage(output, from: output.extent)
  }
  mutating func readLabels(_ photo: CGImage, lines: [Line]) {
    guard let image = alignedImage(photo) else { return }
    let request = VNRecognizeTextRequest()
    request.usesLanguageCorrection = false
    request.minimumTextHeight = 0.009
    try? VNImageRequestHandler(cgImage: image).perform([request])
    var result = [AreaLabel]()
    func add(_ text: String, _ x: Double, _ y: Double) {
      var name = text.trimmingCharacters(
        in: CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: ")"))
          .inverted)
      if name.hasSuffix(")") && !name.contains("(") { name.removeLast() }
      guard name.count >= 3, Set(name).count > 1,
        !result.contains(where: { $0.text == name && abs($0.x - x) < 0.16 && abs($0.y - y) < 0.16 }
        ), name.count < 32, name.filter(\.isLetter).count >= 3,
        name.uppercased() == name,
        !result.contains(where: { abs($0.x - x) < 0.10 && abs($0.y - y) < 0.045 })
      else { return }
      result.append(AreaLabel(text: name, x: x, y: y))
    }
    for r in request.results ?? [] {
      if let t = r.topCandidates(1).first {
        add(t.string, r.boundingBox.midX, 1 - r.boundingBox.midY)
      }
    }
    // Small room names sometimes disappear at the edge of a bent page.
    if cols >= 10,
      let context = CGContext(
        data: nil, width: image.width * 2, height: image.height * 2,
        bitsPerComponent: 8, bytesPerRow: image.width * 2, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: 0)
    {
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
      if let large = context.makeImage(), let captions = try? Scan.recognize(large) {
        for caption in captions where caption.text.count >= 5 {
          add(caption.text, caption.x, caption.y)
        }
      }
    }
    let left = corners.map(\.x).min()!
    let right = corners.map(\.x).max()!
    let top = corners.map(\.y).min()!
    let bottom = corners.map(\.y).max()!
    for l in lines where l.x > left && l.x < right && l.y > top && l.y < bottom {
      add(l.text, (l.x - left) / (right - left), (l.y - top) / (bottom - top))
    }
    for i in result.indices where result[i].text.hasSuffix(" I") {
      let base = String(result[i].text.dropLast())
      if result.contains(where: { $0.text == base + "2" }) { result[i].text = base + "1" }
    }
    if lines.contains(where: { $0.text.lowercased().contains("which dock is which") }) {
      // These labels are deliberately anonymous. The player deduces the
      // names, so keep separate regions without assigning either answer.
      for y in [0.11, 0.96] where !result.contains(where: { abs($0.y - y) < 0.09 }) {
        result.append(AreaLabel(text: "DOCK ?", x: 0.5, y: y))
      }
    }
    labels = result
  }
}

extension Puzzle {
  // Use the page layout before the rules. A web handout can use the same
  // special rules as a book, and a travel puzzle can have just one grid.
  func suggestedGroup(in folder: URL = root) -> String? {
    if let grouping { return grouping }
    let texts = pages.map { CaseRules.normalized($0.text) }
    if texts.contains(where: { $0.contains("suspects clues") && $0.contains("crime scene") }) {
      return "Online"
    }
    if title.lowercased().hasPrefix("prelude:"), referencedObjects.contains(.crate),
      texts.contains(where: { $0.contains("rubble") }) { return "Book 2" }
    let r = interpretation
    if r.classes || r.hasOutlaws || r.ships || !r.glyphs.isEmpty || !r.tasks.isEmpty {
      return "Book 2"
    }
    if boards.count > 1 && !pages.isEmpty { return "Book 3" }
    guard let board = boards.first, let i = board.page, pages.indices.contains(i),
      let corners = board.referenceCorners, corners.count == 4,
      board.rows > 0, board.cols > 0 else { return nil }
    let header = pages[i].text.split(separator: "\n").prefix(7)
    if let number = header.firstIndex(where: {
      $0.range(of: #"^\d{1,3}\.\s+"#, options: .regularExpression) != nil
    }), header[..<number].contains(where: {
      $0.filter(\.isLetter).count >= 4 && $0 == $0.uppercased()
    }) { return "Book 3" }
    guard let image = loadPage(pages[i], in: folder) else { return nil }
    let sheet = GridSample(Pixels(image), corners)
    return sheet.occupancyMask(board.rows, board.cols) == nil ? "Book 1" : nil
  }

  // Jointly consider the roster and both grids when the clues and the boards
  // were photographed separately. Never resize a grid with player moves.
  mutating func reconcile(in folder: URL = root) {
    defer {
      refreshMaps(in: folder)
      if mapRevision != nil { mapRevision = Self.currentMapRevision }
      if grouping == nil { grouping = suggestedGroup(in: folder) }
    }
    completeLabels()
    // Separate clue spreads only learn the true roster size after the
    // map page has been paired. Never invent a person to fill a gap.
    if pages.count > 1, let target = rosterRange?.lowerBound, target > people.count,
      target <= keys.count, !boards.contains(where: \.hasMarks)
    {
      for p in pages.indices where !boards.contains(where: { $0.page == p }) {
        guard let photo = loadPage(pages[p], in: folder), var scan = try? Scan(cardsOn: photo) else { continue }
        if scan.people.count < target { try? scan.rereadCards(scale: 3, target: target) }
        let before = Set(people.map(\.name))
        let extra = scan.people.filter { !before.contains($0.name) }
        guard !extra.isEmpty, scan.people.count == target, people.count + extra.count == target,
          Set(people.map(\.key) + extra.map(\.key)).count == target
        else { continue }
        for person in extra { add(person) }
        break
      }
    }
    guard !people.isEmpty else { return }
    // Keep independently measured grids, including unequal pairs, when
    // the combined capacity already agrees with the separate clue page.
    if let range = rosterRange, range.contains(people.count),
      boards.allSatisfy({ $0.referenceCorners != nil && $0.uncertain == true })
    {
      for i in boards.indices { boards[i].uncertain = false }
      return
    }
    if boards.count == 2 && people.count % 2 == 0
      && boards.allSatisfy({
        $0.manuallyEdited != true && $0.uncertain == true && $0.corners.count == 4 && !$0.hasMarks && $0.capacity == nil
      })
    {
      let n = people.count / 2
      for i in boards.indices {
        let old = boards[i]
        guard let p = old.page, let img = loadPage(pages[p], in: folder) else { continue }
        let pixels = Pixels(img)
        let sampled = GridSample(pixels, old.corners)
        let measured = old.referenceCorners.flatMap { GridSample(pixels, $0).confirmedSize() }
        let size = measured ?? n
        var m = sampled.map(size, size)
        let x = old.corners.map(\.x).reduce(0, +) / 4
        let width = abs(old.corners[1].x - old.corners[0].x)
        let fallback = pixels.outlines(light: true).first {
          abs($0.bounds.midX - x) < width * 0.46 && $0.bounds.minY > old.corners[2].y - 0.02
            && $0.bounds.width > width * 0.45 && $0.bounds.width < width * 0.75
        }
        let sheet = (old.referenceCorners ?? fallback?.points).map { GridSample(pixels, $0) }
        sampled.identify(
          &m, worksheet: sheet, references: referencedObjects,
          rules: interpretation,
          vocabulary: pages[p].text.lowercased()
        )
        m.labels = old.labels
        (sheet ?? sampled).partition(
          &m, detectDoors: sheet != nil && referencedObjects.contains(.door))
        if referencedObjects.contains(.window) { pixels.readWindows(&m) }
        m.closePerimeter()
        m.name = old.name
        m.page = p
        m.filterScannedWater(interpretation)
        boards[i] = m
      }
    }
  }
}

func loadPage(_ p: Page, in folder: URL = root) -> CGImage? {
  guard let data = try? Data(contentsOf: folder.appending(path: p.file)) else { return nil }
  return Scan.decode(data)
}

extension Puzzle {
  static let currentMapRevision = 14
  static let automaticMapRevision = 6
  var needsMapMigration: Bool { (mapRevision ?? 0) < Self.automaticMapRevision }
  var newerScannerAvailable: Bool {
    !pages.isEmpty && (mapRevision ?? 0) < Self.currentMapRevision
  }

  mutating func refreshMaps(in folder: URL = root) {
    var complete = true
    defer { mapRevision = complete ? max(mapRevision ?? 0, Self.automaticMapRevision) : nil }
    if mapRevision == nil || mapRevision == 3 { crossCheckVictimName() }
    rules = Scan.legendRules(rules, pages: pages.map(\.text))
    let caseRules = interpretation
    let checkAreas = caseRules.classes
    var rebuiltLegendGrid = false
    // Older scans counted the class legend as extra players. Only rebuild
    // an untouched grid whose dimensions came from that inflated roster.
    if checkAreas, boards.count == 1, let old = boards.first, old.manuallyEdited != true,
      old.rows == people.count, old.cols == people.count, old.corners.count == 4,
      old.cells.allSatisfy({ !$0.hasPlayMarks }),
      let p = old.page, pages.indices.contains(p)
    {
      let roster = people.filter { !Person.isClassExample($0.clue) }
      if roster.count >= 3, roster.count < people.count, let photo = loadPage(pages[p], in: folder) {
        var map = GridSample(Pixels(photo), old.corners).map(roster.count, roster.count)
        map.id = old.id
        map.page = p
        map.name = old.name
        map.labels = old.labels
        boards[0] = map
        people = roster
        rebuiltLegendGrid = true
      }
    }
    let references = referencedObjects
    let hasMarkers = references.contains(where: { $0.cornerMarker })
    for p in pages.indices {
      let indices = boards.indices.filter {
        boards[$0].page == p && boards[$0].corners.count == 4 && boards[$0].manuallyEdited != true
      }
      guard !indices.isEmpty else { continue }
      let checkCats =
        references.contains(.cat)
        || pages[p].text.range(of: #"(?i)\bcats?\b"#, options: .regularExpression) != nil
      let checkEdges = mapRevision == 2 && !references.isDisjoint(with: [.window, .door])
      // Some earlier scans kept almost nothing on outline-only worksheets.
      // Retry untouched, sparse boards once from their saved illustration.
      let sparse = indices.filter { i in
        let b = boards[i]
        return (mapRevision == 3 || mapRevision == 4) && !b.hasMarks && b.needsObjectReview
      }
      // Recheck old rectangular outline worksheets with the local stroke estimator.
      let recheckRooms = indices.filter { i in
        let b = boards[i]
        return (mapRevision ?? 0) < 6 && b.partitioned == true && b.referenceCorners?.count == 4
          && ((b.rows != b.cols && max(b.rows, b.cols) >= 10)
            || (b.labels ?? []).contains { label in
              let row = label.y * Double(b.rows)
              return row >= 1 && row - floor(row) < 0.08 && label.line == nil
            })
      }
      let recheckShape = indices.filter { i in
        let b = boards[i]
        return (mapRevision ?? 0) < 6 && !b.hasMarks && b.referenceCorners?.count == 4
          && b.rows == b.cols && b.rows >= 5 && b.cells.contains { $0.feature == .outside }
      }
      let needsGeometry =
        checkEdges || !sparse.isEmpty || !recheckRooms.isEmpty || !recheckShape.isEmpty
        || indices.contains(where: {
          boards[$0].partitioned != true || boards[$0].checkedObjects != references
            || (hasMarkers && boards[$0].checkedMarkers != true)
            || (checkCats && boards[$0].cats == nil)
        })
      let uncolored = indices.filter {
        (checkAreas && boards[$0].cells.allSatisfy { $0.area == nil })
          || ((mapRevision ?? 0) < 2 && boards[$0].needsObjectColors)
      }
      guard needsGeometry || !uncolored.isEmpty else { continue }
      guard let image = loadPage(pages[p], in: folder) else {
        complete = false
        continue
      }
      let pixels = Pixels(image)
      if !needsGeometry {
        for i in uncolored {
          let grid = GridSample(pixels, boards[i].corners)
          boards[i].readColors(image, grid: grid, rules: caseRules)
        }
        continue
      }
      if boards.count > 1
        && indices.contains(where: {
          boards[$0].checkedObjects == nil && boards[$0].name.hasPrefix("Grid ")
        }),
        let lines = try? Scan.recognize(image)
      {
        for i in indices where boards[i].name.hasPrefix("Grid ") {
          if let heading = boards[i].heading(in: lines) { boards[i].name = heading }
        }
      }
      let sheets = indices.count > 2 || rebuiltLegendGrid ? [] : pixels.outlines(light: true)
      let regions = indices.map { i in
        let points = boards[i].corners
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        let box = CGRect(
          x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        return Outline(
          points: points, bounds: box, area: 0, width: box.width * Double(image.width),
          height: box.height * Double(image.height))
      }
      for (index, o) in zip(indices, regions) {
        let existingWater = Set(boards[index].cells.indices.filter { boards[index].cells[$0].feature == .water })
        if checkCats && boards[index].cats == nil { boards[index].readCats(image) }
        let sheetPoints =
          boards[index].referenceCorners ?? o.worksheet(in: sheets, maps: regions)?.points
        var worksheet = sheetPoints.flatMap { $0.count == 4 ? GridSample(pixels, $0) : nil }
        if recheckShape.contains(index), let old = worksheet,
          let fitted = old.refittedSteps(boards[index].rows, pixels: pixels) {
          let grid = GridSample(pixels, o.points)
          var scanned = grid.map(boards[index].rows, boards[index].cols)
          grid.identify(&scanned, worksheet: fitted, references: references, rules: caseRules,
                        vocabulary: pages[p].text.lowercased())
          fitted.clipSteps(&scanned, illustration: grid)
          for i in scanned.cells.indices where boards[index].cells[i].feature == .outside
            || scanned.cells[i].feature == .outside {
            boards[index].cells[i] = scanned.cells[i]
          }
          boards[index].referenceCorners = fitted.corners
          boards[index].partitioned = false
          worksheet = fitted
        }
        if sparse.contains(index), mapRevision == 4 {
          let grid = GridSample(pixels, o.points)
          var candidate = boards[index]
          // Repeat recognition without changing existing walls, openings,
          // region names, markers or outside cells.
          if worksheet != nil {
            for i in candidate.cells.indices where candidate.cells[i].feature != .outside
              && !candidate.cells[i].feature.cornerMarker {
              candidate.cells[i].paintObject(.floor)
            }
          }
          grid.identify(&candidate, worksheet: worksheet, references: references,
                        rules: caseRules, vocabulary: pages[p].text.lowercased())
          if candidate.recoveredObjects == true {
            for i in candidate.cells.indices where boards[index].cells[i].feature != .outside {
              boards[index].cells[i].feature = candidate.cells[i].feature
              boards[index].cells[i].carpetUnderneath = candidate.cells[i].carpetUnderneath
            }
            boards[index].recoveredObjects = true
          }
        } else if sparse.contains(index), let worksheet,
          worksheet.occupancyMask(boards[index].rows, boards[index].cols) == nil {
          let grid = GridSample(pixels, o.points)
          var candidate = boards[index]
          candidate.cells = Array(repeating: Square(), count: candidate.cells.count)
          grid.identify(&candidate, worksheet: worksheet, references: references,
                        rules: caseRules, vocabulary: pages[p].text.lowercased())
          worksheet.clipSteps(&candidate, illustration: grid)
          let matches = candidate.cells.filter { references.contains($0.feature) }
          if matches.count >= max(6, candidate.cells.count / 5),
            Set(matches.map(\.feature)).count >= 2 {
            worksheet.partition(&candidate, detectDoors: references.contains(.door))
            grid.readOpenings(&candidate, references: references)
            boards[index] = candidate
          }
        }
        if indices.count > 2 || rules.localizedCaseInsensitiveContains("empty or full") {
          boards[index].readCapacity(pixels)
        }
        if boards[index].checkedObjects != references
          || (hasMarkers && boards[index].checkedMarkers != true)
        {
          let grid = GridSample(pixels, o.points)

          var scan = grid.map(boards[index].rows, boards[index].cols)
          scan.capacity = boards[index].capacity
          grid.identify(
            &scan, worksheet: worksheet,
            references: references, rules: interpretation, vocabulary: pages[p].text.lowercased())
          for i in scan.cells.indices {
            let cell = boards[index].cells[i]
            if scan.cells[i].feature.cornerMarker && !cell.feature.solid {
              boards[index].cells[i].marker = scan.cells[i].feature
              continue
            }
            guard cell.feature != .outside, !cell.hasPlayMarks
            else { continue }
            if scan.cells[i].feature == .blocked && !cell.feature.solid { continue }
            boards[index].cells[i].feature = scan.cells[i].feature
            boards[index].cells[i].carpetUnderneath = scan.cells[i].carpetUnderneath
          }
          boards[index].checkedObjects = references
          boards[index].referenceCorners = worksheet?.corners
          boards[index].checkedMarkers = true
        }
        let updateRooms = recheckRooms.contains(index)
          && (boards[index].rows == boards[index].cols
            || worksheet?.occupancyMask(boards[index].rows, boards[index].cols) == nil)
        let rechecked = updateRooms || boards[index].partitioned != true || (checkEdges && references.contains(.door))
        if rechecked {
          (worksheet ?? GridSample(pixels, o.points)).partition(
            &boards[index], detectDoors: worksheet != nil && references.contains(.door))
        }
        if references.contains(.window) { pixels.readWindows(&boards[index]) }
        let sample = GridSample(pixels, o.points)
        boards[index].readColors(image, grid: sample, rules: caseRules, worksheet: worksheet)
        boards[index].closePerimeter()
        if mapRevision == nil, rechecked, boards[index].capacity == nil, !boards[index].hasMarks {
          boards[index].refineDividers(image)
          pixels.recoverWindows(&boards[index])
        }
        boards[index].filterScannedWater(caseRules, preserving: existingWater)
        sample.inferDirections(&boards[index], text: rules + " " + pages[p].text)
      }
    }
  }
}

extension AreaLabel {
  // The page often includes the ends of room tags that extend past the
  // rectified map. Only complete the last word when the evidence is unique.
  mutating func complete(from page: String, clues: [String]) {
    guard manuallyNamed != true else { return }
    // The ends of a nameplate often merge into its border. Match either
    // end against the full spread before trying clue-based completions.
    let rooms = [
      "BREAK ROOM", "KITCHEN", "BATHROOM", "NORTH HUT", "SOUTH HUT", "DINING ROOM", "BEDROOM",
      "STORAGE", "GARDEN", "LIVING ROOM", "OFFICE", "RECEPTION",
    ]
    if let room = rooms.first(where: {
      $0.count == text.count + 1 && ($0.hasPrefix(text) || $0.hasSuffix(text))
    }) {
      text = room
    }
    let options = Set(
      page.components(separatedBy: .newlines).map {
        $0.trimmingCharacters(in: .punctuationCharacters)
      }.filter {
        $0 == $0.uppercased() && $0.count == text.count + 1
          && ($0.hasSuffix(text) || $0.hasPrefix(text))
      })
    if text.count >= 4, options.count == 1, let full = options.first { text = full }
    guard text.count >= 4, let last = text.split(separator: " ").last, last.count >= 3 else {
      return
    }
    let printed = page.components(separatedBy: .newlines).map {
      $0.trimmingCharacters(in: .punctuationCharacters)
    }
    if printed.contains(text) { return }
    let candidates = Set(
      printed.filter { value in
        value == value.uppercased() && value.hasPrefix(text) && value.count > text.count
          && value.count <= text.count + 4 && value.dropFirst(text.count).allSatisfy(\.isLetter)
      })
    if candidates.count == 1, let value = candidates.first {
      text = value
      return
    }
    let phrase = "\\b" + NSRegularExpression.escapedPattern(for: text) + "[A-Z]{1,3}\\b"
    let completions = Set(
      clues.compactMap { clue -> String? in
        let upper = clue.uppercased()
        guard let match = upper.range(of: phrase, options: .regularExpression) else { return nil }
        return String(upper[match])
      })
    if completions.count == 1, let value = completions.first { text = value }
  }
}
extension Puzzle {
  mutating func completeLabels() {
    let clues = people.map(\.clue)
    for i in boards.indices {
      guard let page = boards[i].page, pages.indices.contains(page), var labels = boards[i].labels
      else { continue }
      for j in labels.indices { labels[j].complete(from: pages[page].text, clues: clues) }
      boards[i].labels = labels
    }
  }
}

extension MapBoard {
  // A cat straddles a crossing. Sample the orange body and shadow separately
  // from the surrounding grid, independently of the four cell contents.
  mutating func readCats(_ photo: CGImage) {
    guard rows > 1, cols > 1, let image = alignedImage(photo) else { return }
    let unit = 48
    let width = unit * cols
    let height = unit * rows
    var rgba = [UInt8](repeating: 0, count: width * height * 4)
    rgba.withUnsafeMutableBytes { bytes in
      let context = CGContext(
        data: bytes.baseAddress, width: width, height: height,
        bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    var matches = [Int]()
    for row in 1..<rows {
      for col in 1..<cols {
        var orange = 0
        var left = 0
        var base = 0
        for y in -16..<12 {
          for x in -15..<15 {
            let i = ((row * unit + y) * width + col * unit + x) * 4
            let r = Int(rgba[i])
            let g = Int(rgba[i + 1])
            let b = Int(rgba[i + 2])
            if r - g > 38 && g - b > 12 && g < 180 {
              orange += 1
              if x < 0 { left += 1 }
              if y >= 0 { base += 1 }
            }
          }
        }
        if orange > 135 && min(left, orange - left) > 24 && base > 50 {
          matches.append(row * cols + col)
        }
      }
    }
    cats = matches
  }
}

// Imported pages are immutable and each has its own UUID filename. A change
// to any corner produces a different crop even if the board ID is retained.
actor OverlayCache {
  static let shared = OverlayCache()
  private let memory = NSCache<NSString, CGImage>()
  private let directory: URL

  init(directory: URL = URL.cachesDirectory.appending(path: "Casebook/Overlays-v1")) {
    self.directory = directory
    memory.totalCostLimit = 64 * 1024 * 1024
  }

  func removePages(_ files: Set<String>, from folder: URL) throws {
    guard !files.isEmpty else { return }
    memory.removeAllObjects()
    let fm = FileManager.default
    var failure: Error?
    func removeFile(_ url: URL) {
      var isDirectory: ObjCBool = false
      guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
        return
      }
      do { try fm.removeItem(at: url) } catch { failure = error }
    }
    for file in files { removeFile(folder.appending(path: file)) }
    if fm.fileExists(atPath: directory.path) {
      for url in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
      where url.pathExtension == "png" && files.contains(where: { url.lastPathComponent.hasPrefix($0 + "-") }) {
        removeFile(url)
      }
    }
    if let failure { throw failure }
  }

  func images(for boards: [MapBoard], page: Page, preview: Bool = false, in folder: URL = root) -> [UUID: CGImage] {
    var source: CGImage?
    var images = [UUID: CGImage]()
    for board in boards where board.corners.count == 4 {
      if Task.isCancelled { break }
      let geometry = board.corners.flatMap { [$0.x, $0.y] }
        .map { String(Double($0).bitPattern, radix: 16) }.joined(separator: "-")
      let key = URL(fileURLWithPath: page.file).lastPathComponent
        + "-mesh1-\(board.rows)x\(board.cols)-\(preview ? "preview" : "grid")-" + geometry
      if let hit = memory.object(forKey: key as NSString) {
        images[board.id] = hit
        continue
      }
      let file = directory.appending(path: key + ".png")
      let image: CGImage
      if let data = try? Data(contentsOf: file),
        let src = CGImageSourceCreateWithData(data as CFData, nil),
        let cached = CGImageSourceCreateImageAtIndex(
          src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
      {
        image = cached
      } else {
        if source == nil { source = loadPage(page, in: folder) }
        guard let source, let crop = board.alignedImage(source, margin: preview ? 0.04 : 0) else { continue }
        image = crop
        let data = NSMutableData()
        if let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) {
          CGImageDestinationAddImage(dest, image, nil)
          if CGImageDestinationFinalize(dest) {
            try? FileManager.default.createDirectory(
              at: directory, withIntermediateDirectories: true)
            try? (data as Data).write(to: file, options: .atomic)
          }
        }
      }
      memory.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
      images[board.id] = image
    }
    return images
  }
}

// The corner quadrilateral removes most of the camera angle. A bound page
// can still bow by more than a whole row. First follow the outside frame,
// then fit the remaining drift of the interior rules. All coordinates map
// back to the original photograph, even above/below the initial crop.
struct BoardAlignment {
  private let corners: [CGPoint]
  private let rows, cols: Int
  private let nodes: [CGPoint]
  private let width, height: Int

  static func project(_ corners: [CGPoint], _ u: Double, _ v: Double) -> CGPoint {
    let a = corners[0], b = corners[1], c = corners[2], d = corners[3]
    return CGPoint(
      x: (a.x + (b.x - a.x) * u) * (1 - v) + (d.x + (c.x - d.x) * u) * v,
      y: (a.y + (b.y - a.y) * u) * (1 - v) + (d.y + (c.y - d.y) * u) * v)
  }

  // The strongest continuous ink stroke with light paper on its outside
  // wins over isolated dark objects, labels and interior room dividers.
  private static func border(_ padded: GridSample, vertical: Bool, far: Bool) -> [Double] {
    let nominal = far ? 324 : 36
    let sign = far ? 1 : -1
    let shifts = Array(-32...32)
    let centers = Array(stride(from: 40, through: 320, by: 4))
    var scores = shifts.map { -abs($0) * 26 }
    var paths = [[Int]]()
    var evidence = [[Int]]()
    for t in centers {
      var parent = scores, next = scores, ink = scores
      for k in shifts.indices {
        let offset = nominal + shifts[k]
        var strength = 0
        for q in t - 2...t + 1 {
          func sample(_ p: Int) -> Int { vertical ? padded.at(p, q) : padded.at(q, p) }
          let outside = (sample(offset + sign * 3) + sample(offset + sign * 5)) / 2
          let line = (2 * sample(offset) + min(sample(offset - 1), sample(offset + 1))) / 3
          strength += min(160, max(0, outside - line - 16))
        }
        ink[k] = strength / 4
        var best = k
        for j in max(0, k - 2)...min(k + 2, shifts.count - 1)
          where scores[j] - 16 * abs(j - k) > scores[best] - 16 * abs(best - k) { best = j }
        next[k] = scores[best] - 16 * abs(best - k) + ink[k] - abs(shifts[k])
        parent[k] = best
      }
      paths.append(parent)
      evidence.append(ink)
      scores = next
    }
    for k in shifts.indices { scores[k] -= abs(shifts[k]) * 26 }
    var index = scores.indices.max { scores[$0] < scores[$1] }!
    var offsets = [Double](repeating: 0, count: centers.count)
    var reliable = 0
    for j in centers.indices.reversed() {
      offsets[j] = Double(shifts[index]) / 288
      if evidence[j][index] >= 36 { reliable += 1 }
      index = paths[j][index]
    }
    guard reliable * 4 >= centers.count * 3 else { return offsets.map { _ in 0 } }
    return offsets
  }

  init?(_ pixels: Pixels, _ board: MapBoard) {
    let corners = board.corners, rows = board.rows, cols = board.cols
    guard corners.count == 4, (4...26).contains(rows), (4...26).contains(cols),
      corners.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }) else { return nil }
    self.corners = corners
    self.rows = rows
    self.cols = cols
    let padded = GridSample(pixels, corners.indices.map {
      Self.project(corners, $0 == 0 || $0 == 3 ? -0.125 : 1.125, $0 < 2 ? -0.125 : 1.125)
    })
    let top = Self.border(padded, vertical: false, far: false)
    let bottom = Self.border(padded, vertical: false, far: true)
    let left = Self.border(padded, vertical: true, far: false)
    let right = Self.border(padded, vertical: true, far: true)
    func smooth(_ a: [Double], _ t: Double) -> Double {
      let index = Int((t * Double(a.count + 1)).rounded()) - 1
      let range = max(0, index - 3)...min(a.count - 1, index + 3)
      return a[range].reduce(0, +) / Double(range.count)
    }
    func frame(_ u: Double, _ v: Double) -> CGPoint {
      CGPoint(x: u + (1 - u) * smooth(left, v) + u * smooth(right, v),
              y: v + (1 - v) * smooth(top, u) + v * smooth(bottom, u))
    }
    let xs = (0...360).map { frame(0, Double($0) / 360).x }
    let xe = (0...360).map { frame(1, Double($0) / 360).x }
    let ys = (0...360).map { frame(Double($0) / 360, 0).y }
    let ye = (0...360).map { frame(Double($0) / 360, 1).y }
    let straight = GridSample(pixels, corners) { x, y in
      let u = xs[y] + Double(x) * (xe[y] - xs[y]) / 360
      let v = ys[x] + Double(y) * (ye[x] - ys[x]) / 360
      return Self.project(corners, u, v)
    }
    let lattice = InteriorLattice(straight, rows: rows, cols: cols)
    // A ruling is shared by many cells. Pool the adjacent observations so
    // object edges cannot independently pull a corner away from its row.
    func offsets(_ lines: [[Int]], _ count: Int, _ across: Int) -> [[Double]] {
      var output = Array(repeating: [Double](repeating: 0, count: across + 1), count: count + 1)
      for line in 1..<count {
        for i in 0...across {
          let range = max(0, i - 2)...min(across - 1, i + 1)
          let values = lines[line][range].sorted()
          let center = Double(values[(values.count - 1) / 2] + values[values.count / 2]) / 2
          output[line][i] = center / 360 - Double(line) / Double(count)
        }
      }
      return output
    }
    let horizontal = offsets(lattice.horizontal, rows, cols)
    let vertical = offsets(lattice.vertical, cols, rows)
    let width = cols * 2, height = rows * 2
    self.width = width
    self.height = height
    var result = [CGPoint]()
    for y in 0...height {
      for x in 0...width {
        let u = Double(x) / Double(width), v = Double(y) / Double(height)
        let r = y / 2, c = x / 2
        let p = frame(u, v)
        var dx = 0.0, dy = 0.0
        for a in [r, (y + 1) / 2] {
          for b in [c, (x + 1) / 2] {
            dx += vertical[b][a] / 4
            dy += horizontal[a][b] / 4
          }
        }
        result.append(Self.project(corners, p.x + dx, p.y + dy))
      }
    }
    nodes = result
    // Demand actual line evidence in both directions. Straight pages,
    // texture, and a wrong grid size must not trigger a speculative warp.
    let before = alignmentScore(pixels, corrected: false)
    let after = alignmentScore(pixels, corrected: true)
    guard min(after.x, after.y) > 0.24,
      after.x + after.y > before.x + before.y + (min(rows, cols) < 7 ? 0.32 : 0.09),
      min(after.x - before.x, after.y - before.y) > -0.09 else { return nil }
  }

  private func alignmentScore(_ pixels: Pixels, corrected: Bool) -> CGPoint {
    func score(_ vertical: Bool, _ count: Int, _ across: Int) -> Double {
      var total = 0.0
      for line in 1..<count {
        for step in 0..<(across * 5) {
          let along = (Double(step) + 0.5) / Double(across * 5)
          func value(_ delta: Double) -> Int {
            let normal = (Double(line) + delta) / Double(count)
            let u = vertical ? normal : along, v = vertical ? along : normal
            let p = corrected ? source(u, v) : Self.project(corners, u, v)
            return pixels.at(p.x, p.y)
          }
          let paper = min(value(-0.17), value(0.17))
          let ink = min(value(-0.04), value(-0.02), value(0), value(0.02), value(0.04))
          total += min(1, max(0, Double(paper - ink) / 60))
        }
      }
      return total / Double((count - 1) * across * 5)
    }
    return CGPoint(x: score(true, cols, rows), y: score(false, rows, cols))
  }

  func source(_ u: Double, _ v: Double) -> CGPoint {
    let x = u * Double(width), y = v * Double(height)
    let i = min(width - 1, max(0, Int(x))), j = min(height - 1, max(0, Int(y)))
    let k = j * (width + 1) + i
    let a = nodes[k], b = nodes[k + 1], c = nodes[k + width + 2], d = nodes[k + width + 1]
    let dx = x - Double(i), dy = y - Double(j)
    return CGPoint(
      x: (a.x + dx * (b.x - a.x)) * (1 - dy) + (d.x + dx * (c.x - d.x)) * dy,
      y: (a.y + dx * (b.y - a.y)) * (1 - dy) + (d.y + dx * (c.y - d.y)) * dy)
  }

  func sample(_ pixels: Pixels) -> GridSample {
    GridSample(pixels, corners) { x, y in source(Double(x) / 360, Double(y) / 360) }
  }
}

private struct PhotoRaster {
  let image: CGImage
  fileprivate let bytes: CGContext

  init?(_ image: CGImage) {
    self.image = image
    guard let source = Self.context(image.width, image.height) else { return nil }
    source.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    bytes = source
  }

  private static func context(_ width: Int, _ height: Int) -> CGContext? {
    guard (2...6000).contains(width), (2...6000).contains(height) else { return nil }
    return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  }

  // Interpolate the geometry in short strips. Resample the original RGBA
  // pixels exactly once, including where the detected frame crosses the crop.
  func render(_ width: Int, _ height: Int, source: (Double, Double) -> CGPoint) -> CGImage? {
    guard let output = Self.context(width, height),
      let src = bytes.data?.assumingMemoryBound(to: UInt8.self),
      let dst = output.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    let w = image.width, h = image.height
    for y in 0..<height {
      if Task.isCancelled { return nil }
      let v = (Double(y) + 0.5) / Double(height)
      var a = source(0, v)
      for x in stride(from: 0, to: width, by: 8) {
        let end = min(x + 8, width)
        let b = source(Double(end) / Double(width), v)
        let dx = (b.x - a.x) * Double(w) / Double(end - x)
        let dy = (b.y - a.y) * Double(h) / Double(end - x)
        var px = a.x * Double(w) + (dx - 1) / 2, py = a.y * Double(h) + (dy - 1) / 2
        for i in x..<end {
          if px < -0.5 || py < -0.5 || px > Double(w) - 0.5 || py > Double(h) - 0.5 {
            let index = (y * width + i) * 4
            for channel in 0..<4 { dst[index + channel] = 255 }
            px += dx
            py += dy
            continue
          }
          let sx = min(Double(w - 1), max(0, px)), sy = min(Double(h - 1), max(0, py))
          let col = min(w - 2, Int(sx)), row = min(h - 2, Int(sy))
          let fx = Int((sx - Double(col)) * 256), fy = Int((sy - Double(row)) * 256)
          let input = 4 * (row * w + col), target = 4 * (y * width + i)
          for channel in 0..<4 {
            let j = input + channel, k = j + 4 * w
            let top = Int(src[j]) * (256 - fx) + Int(src[j + 4]) * fx
            let bottom = Int(src[k]) * (256 - fx) + Int(src[k + 4]) * fx
            dst[target + channel] = UInt8((top * (256 - fy) + bottom * fy + 32768) >> 16)
          }
          px += dx
          py += dy
        }
        a = b
      }
    }
    return output.makeImage()
  }
}

// Keep the full spread intact. Straighten each detected board in place and
// feather its displacement out through the surrounding paper. A nearby
// board always owns its own interior, including on multi-map spreads.
struct PagePhoto {
  let original: CGImage
  let straightened: CGImage?

  init(_ image: CGImage, boards: [MapBoard]) {
    original = image
    straightened = Self.render(image, boards: boards)
  }

  private struct Patch {
    let area: CGRect
    let warp: BoardAlignment
  }

  // Correct overall camera roll across the entire spread, including clues.
  // On a clue-only page estimate it from the text baselines instead.
  private static func tilt(_ image: CGImage, boards: [MapBoard]) -> Double {
    let w = Double(image.width), h = Double(image.height)
    var angles = [Double]()
    func measure(_ a: CGPoint, _ b: CGPoint, upright: Bool) {
      let dx = (b.x - a.x) * w, dy = (b.y - a.y) * h
      let angle = upright ? atan2(-dx, dy) : atan2(dy, dx)
      if abs(angle) < 0.30 { angles.append(angle) }
    }
    for b in boards where b.corners.count == 4 {
      let p = b.corners
      measure(p[0], p[1], upright: false)
      measure(p[3], p[2], upright: false)
      measure(p[0], p[3], upright: true)
      measure(p[1], p[2], upright: true)
    }
    if angles.isEmpty {
      let text = VNDetectTextRectanglesRequest()
      try? VNImageRequestHandler(cgImage: image).perform([text])
      for line in text.results ?? [] where line.boundingBox.width > 0.05 {
        let a = line.bottomLeft, b = line.bottomRight
        measure(CGPoint(x: a.x, y: 1 - a.y), CGPoint(x: b.x, y: 1 - b.y), upright: false)
      }
    }
    guard angles.count >= 3 else { return 0 }
    angles.sort()
    let theta = (angles[(angles.count - 1) / 2] + angles[angles.count / 2]) / 2
    return abs(theta) > 0.009 ? theta : 0
  }

  private static func render(_ image: CGImage, boards: [MapBoard]) -> CGImage? {
    let pixels = Pixels(image)
    let angle = tilt(image, boards: boards)
    let turn = CGAffineTransform(rotationAngle: -angle)
    let extent = CGRect(x: 0, y: 0, width: image.width, height: image.height).applying(turn).integral
    let forward = CGAffineTransform(scaleX: CGFloat(image.width), y: CGFloat(image.height))
      .concatenating(turn)
      .concatenating(CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
      .concatenating(CGAffineTransform(scaleX: 1 / extent.width, y: 1 / extent.height))
    let inverse = forward.inverted()
    var patches = [Patch]()
    for board in boards {
      if Task.isCancelled { return nil }
      for points in [board.corners, board.referenceCorners ?? []] where points.count == 4 {
        var region = board
        region.corners = points
        guard let warp = BoardAlignment(pixels, region) else { continue }
        let a = warp.source(0, 0).applying(forward), b = warp.source(1, 0).applying(forward)
        let c = warp.source(1, 1).applying(forward), d = warp.source(0, 1).applying(forward)
        let area = CGRect(x: (a.x + d.x) / 2, y: (a.y + b.y) / 2,
                          width: (b.x + c.x - a.x - d.x) / 2, height: (c.y + d.y - a.y - b.y) / 2)
        if area.width > 0.04, area.height > 0.04 { patches.append(Patch(area: area, warp: warp)) }
      }
    }
    guard !patches.isEmpty || angle != 0, let raster = PhotoRaster(image) else { return nil }
    return raster.render(Int(extent.width), Int(extent.height)) { x, y in
      let base = CGPoint(x: x, y: y).applying(inverse)
      var dx = 0.0, dy = 0.0, weight = 1.0
      for patch in patches {
        let area = patch.area
        let u = (x - area.minX) / area.width, v = (y - area.minY) / area.height
        let a = min(1, max(0, u)), b = min(1, max(0, v))
        let distance = hypot(a - u, b - v)
        guard distance < 0.40 else { continue }
        let point = patch.warp.source(a, b)
        if distance == 0 { return point }
        let t = distance / 0.40
        let influence = (1 - t) * (1 - t) / (t * t)
        let anchor = CGPoint(x: area.minX + area.width * a, y: area.minY + area.height * b)
          .applying(inverse)
        dx += (point.x - anchor.x) * influence
        dy += (point.y - anchor.y) * influence
        weight += influence
      }
      return CGPoint(x: base.x + dx / weight, y: base.y + dy / weight)
    }
  }
}

// Outputs are logits for dividers, occupancy or the object vocabulary. Training and conversion
// run offline. If the resource is unavailable the geometric scan stands.
private final class PatchPredictor {
  static let divider = load("RoomDivider")
  static let occupancy = load("CellOccupancy")
  static let objects = load("CellObject")

  private static func load(_ name: String) -> PatchPredictor? {
    var url = Bundle.main.url(forResource: name, withExtension: "mlmodelc")
    #if os(macOS)
      // The standalone review tools run without Xcode's compiled resources.
      if url == nil && Bundle.main.bundleURL.pathExtension != "app" {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
          .appending(path: name + ".mlpackage")
        url = try? MLModel.compileModel(at: source)
      }
    #endif
    guard let url else { return nil }
    let config = MLModelConfiguration()
    config.computeUnits = .cpuOnly
    return try? PatchPredictor(MLModel(contentsOf: url, configuration: config))
  }

  private let model: MLModel
  private let lock = NSLock()
  private init(_ model: MLModel) { self.model = model }

  func scores(_ batch: MLMultiArray) throws -> MLMultiArray? {
    let input = try MLDictionaryFeatureProvider(dictionary: ["patch": batch])
    // Review tools scan several pages concurrently. Serialize only inference.
    lock.lock()
    defer { lock.unlock() }
    return try model.prediction(from: input).featureValue(for: "scores")?.multiArrayValue
  }
}

extension MapBoard {
  // A faint gap can invalidate a whole wall when edges are thresholded
  // independently. Resolve the strongest evidence first. An open edge joins
  // two rooms unless a stronger divider already separates them. Conversely,
  // a single dark stroke cannot split cells joined by a stronger open path.
  mutating func applyDividers(_ margins: [Int: [Int: Double]]) {
    guard manuallyEdited != true else { return }
    struct Link {
      let i, j, side: Int
      let score: Double
    }
    var links = [Link]()
    for side in [1, 2] {
      for i in cells.indices where cells[i].feature != .outside {
        guard let j = neighbor(i, side), cells[j].feature != .outside else { continue }
        let edge = cells[i].edges[side]
        guard edge == cells[j].edges[(side + 2) % 4] else { return }
        let score: Double
        if let margin = margins[i]?[side], edge == nil || edge == .wall {
          guard margin.isFinite else { return }
          // Give geometry a one-logit advantage on ambiguous strips.
          score = margin + (edge == .wall ? 1 : -1)
        } else {
          // Keep doors, windows, finish lines and unscored edges fixed.
          score = cells[i].dividesRoom(side) ? .infinity : -.infinity
        }
        links.append(Link(i: i, j: j, side: side, score: score))
      }
    }
    var room = Array(cells.indices)
    var separate = Array(repeating: Set<Int>(), count: cells.count)
    for link in links.sorted(by: { abs($0.score) > abs($1.score) }) {
      let a = room[link.i], b = room[link.j]
      guard a != b, !separate[a].contains(b) else { continue }
      if link.score > 0 {
        separate[a].insert(b)
        separate[b].insert(a)
      } else {
        for i in room.indices where room[i] == b { room[i] = a }
        for other in separate[b] {
          separate[other].remove(b)
          separate[other].insert(a)
          separate[a].insert(other)
        }
      }
    }
    for link in links where link.score.isFinite {
      let wall = room[link.i] != room[link.j]
      if wall != (cells[link.i].edges[link.side] == .wall) {
        paint(.wall, link.i, link.side)
      }
    }
  }

  mutating func refineDividers(_ image: CGImage) {
    guard corners.count == 4, let model = PatchPredictor.divider,
      let raster = PhotoRaster(image), let rgba = raster.bytes.data?.assumingMemoryBound(to: UInt8.self),
      let batch = try? MLMultiArray(shape: [64, 4, 32, 32], dataType: .float32)
    else { return }
    let data = batch.dataPointer.assumingMemoryBound(to: Float.self)
    var edges = [(Int, Int)]()
    for side in [1, 2] {
      for i in cells.indices where cells[i].feature != .outside {
        if let j = neighbor(i, side), cells[j].feature != .outside,
          cells[i].edges[side] == nil || cells[i].edges[side] == .wall {
          edges.append((i, side))
        }
      }
    }
    var margins = [Int: [Int: Double]]()
    for start in stride(from: 0, to: edges.count, by: 64) {
      if Task.isCancelled { return }
      let chunk = edges[start..<min(edges.count, start + 64)]
      data.update(repeating: 0, count: batch.count)
      for (index, edge) in chunk.enumerated() {
        for (channel, points) in [corners, referenceCorners ?? []].enumerated() {
          let base = data.advanced(by: 4096 * index + 2048 * channel)
          guard points.count == 4 else {
            base.update(repeating: -1 / 255, count: 2048)
            continue
          }
          dividerPatch(edge, points, image, rgba, base)
        }
      }
      guard let scores = try? model.scores(batch), scores.shape == [64, 2] else { return }
      for (index, edge) in chunk.enumerated() {
        let margin = scores[index*2+1].doubleValue - scores[index*2].doubleValue
        margins[edge.0, default: [:]][edge.1] = margin
      }
    }
    applyDividers(margins)
  }

  // Match boundaries() in scripts/coreml_pilot.py. Normalize the edge to a
  // vertical strip with one brightness channel and one local contrast channel.
  private func dividerPatch(_ edge: (Int, Int), _ points: [CGPoint], _ image: CGImage,
                            _ rgba: UnsafePointer<UInt8>, _ out: UnsafeMutablePointer<Float>) {
    let (i, side) = edge
    let a = points[0], b = points[1], c = points[2], d = points[3]
    let width = image.width, height = image.height
    var sum = 0.0, squares = 0.0
    for y in 0..<32 {
      let along = (Double(y) - 15.5) * 0.90 / 32
      for x in 0..<32 {
        let across = (Double(x) - 15.5) * 0.72 / 32
        let u = (Double(i % cols) + (side == 1 ? 1 + across : 0.5 + along)) / Double(cols)
        let v = (Double(i / cols) + (side == 1 ? 0.5 + along : 1 + across)) / Double(rows)
        func axis(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ size: Int) -> Int {
          let left = a + v * (d - a), right = b + v * (c - b)
          return max(0, min(size - 1, Int((left + u * (right - left)) * Double(size))))
        }
        let px = axis(a.x, b.x, c.x, d.x, width), py = axis(a.y, b.y, c.y, d.y, height)
        let offset = (py * width + px) * 4
        let gray = Double(Int(rgba[offset]) + Int(rgba[offset+1]) + Int(rgba[offset+2])) / 3
        out[y*32+x] = Float(gray)
        sum += gray
        squares += gray * gray
      }
    }
    let mean = sum / 1024, scale = max(12, sqrt(max(0, squares / 1024 - mean * mean)))
    for index in 0..<1024 {
      let value = Double(out[index])
      let contrast = min(255, max(0, 127.5 + 48 * (value - mean) / scale))
      out[index] = Float(Int(value)) / 127.5 - 1
      out[index + 1024] = Float(Int(contrast)) / 127.5 - 1
    }
  }
}

// Match coreml_pilot.occupancy. Only new scans reach this path. A named
// obstacle requires stronger evidence than a generic blocked square.
extension MapBoard {
  private func cellOffset(_ points: [CGPoint], _ i: Int, _ x: Int, _ y: Int, _ image: CGImage) -> Int {
    let u = (Double(i % cols) + (Double(x) + 0.5)/32) / Double(cols)
    let v = (Double(i / cols) + (Double(y) + 0.5)/32) / Double(rows)
    func axis(_ a: Double, _ b: Double, _ c: Double, _ d: Double, _ size: Int) -> Int {
      let left = a + v * (d-a), right = b + v * (c-b)
      return max(0, min(size-1, Int((left + u * (right-left)) * Double(size))))
    }
    let px = axis(points[0].x, points[1].x, points[2].x, points[3].x, image.width)
    let py = axis(points[0].y, points[1].y, points[2].y, points[3].y, image.height)
    return 4 * (py * image.width + px)
  }

  // Positive logit differences favor a blocked square. Tables and screens
  // inferred from rectangular artwork require very strong contrary evidence.
  static func placementGuess(_ margin: Double, for cell: Square, rules: CaseRules) -> Feature? {
    guard margin.isFinite, cell.marker == nil, !cell.hasCarpet, cell.prototypeFeature == nil,
      rules.playable[cell.feature] == nil, !rules.blocks(.floor), rules.blocks(.blocked)
    else { return nil }
    switch cell.feature {
    case .floor where margin >= 3: return .blocked
    case .blocked where margin <= -4.6: return .floor
    case .table, .tv: return margin <= -7 ? .floor : nil
    default: return nil
    }
  }

  mutating func refineOccupancy(_ image: CGImage, rules: CaseRules, worksheet: GridSample?) -> [Int: Double] {
    guard corners.count == 4, rows > 0, cols > 0, rows * cols == cells.count,
      manuallyEdited != true, !hasMarks, let model = PatchPredictor.occupancy,
      let raster = PhotoRaster(image), let rgba = raster.bytes.data?.assumingMemoryBound(to: UInt8.self),
      let batch = try? MLMultiArray(shape: [64, 5, 32, 32], dataType: .float32)
    else { return [:] }
    func percentile(_ values: [Double], _ quantile: Double) -> Double {
      let sorted = values.sorted()
      let pos = Double(sorted.count - 1) * quantile
      let lo = Int(pos), hi = Int(ceil(pos))
      return sorted[lo] + (pos - Double(lo)) * (sorted[hi] - sorted[lo])
    }
    var gray = [Double]()
    var center = [Double]()
    var paper = [Double]()
    if let sheet = referenceCorners, sheet.count == 4 {
      gray.reserveCapacity(cells.count * 1024)
      for i in cells.indices {
        if Task.isCancelled { return [:] }
        var middle = [Double]()
        for y in 0..<32 {
          for x in 0..<32 {
            let j = cellOffset(sheet, i, x, y, image)
            let value = Double(Int(rgba[j]) + Int(rgba[j+1]) + Int(rgba[j+2])) / 3
            gray.append(value)
            if (6..<26).contains(x) && (6..<26).contains(y) { middle.append(value) }
          }
        }
        center.append(percentile(middle, 0.7))
      }
      for x in 0..<cols {
        paper.append(percentile((0..<rows).map { center[$0 * cols + x] }, 0.9))
      }
    }
    let candidates = cells.indices.filter { i in
      [.floor, .blocked, .table, .tv].contains(cells[i].feature) && cells[i].prototypeFeature == nil
        && cells[i].marker == nil && !cells[i].hasCarpet
    }
    let data = batch.dataPointer.assumingMemoryBound(to: Float.self)
    var margins = [Int: Double]()
    for start in stride(from: 0, to: candidates.count, by: 64) {
      if Task.isCancelled { return [:] }
      let chunk = candidates[start..<min(start + 64, candidates.count)]
      data.update(repeating: 0, count: batch.count)
      for (index,i) in chunk.enumerated() {
        let tile = data.advanced(by: index * 5120)
        for y in 0..<32 {
          for x in 0..<32 {
            let pos = y * 32 + x
            let j = cellOffset(corners, i, x, y, image)
            for c in 0..<3 { tile[pos+c*1024] = Float(rgba[j+c])/127.5 - 1 }
            func normalized(_ value: Double) -> Float { Float(UInt8(clamping: Int(value)))/127.5 - 1 }
            if gray.isEmpty {
              tile[pos+3072] = normalized(128)
              tile[pos+4096] = normalized(128)
            } else {
              let value = gray[1024*i+pos]
              tile[pos+3072] = normalized(192 + 5 * (value - paper[i % cols]))
              tile[pos+4096] = normalized(128 + 2 * (value - center[i]))
            }
          }
        }
      }
      guard let scores = try? model.scores(batch), scores.shape == [64, 2] else { return [:] }
      for (index,i) in chunk.enumerated() {
        let margin = scores[index*2].doubleValue - scores[index*2+1].doubleValue
        guard margin.isFinite else { return [:] }
        margins[i] = margin
      }
    }
    // Apply only after every batch succeeds so failures leave the board untouched.
    let shaded = worksheet?.occupancyMask(rows, cols)
    for (i, margin) in margins {
      // Texture on the illustrated floor can resemble an obstacle. A bright
      // cell on a worksheet with distinct shading is stronger evidence here.
      if cells[i].feature == .floor, shaded?[i] == false,
        !paper.isEmpty, paper[i % cols] - center[i] < 6 { continue }
      if let feature = Self.placementGuess(margin, for: cells[i], rules: rules) {
        cells[i].feature = feature
      }
    }
    return margins
  }
}

// Model order matches OBJECTS in scripts/coreml_pilot.py. Rare objects
// share a rejection class. Never treat that class as a generic obstacle.
extension MapBoard {
  static let objectClasses: [Feature?] = [
    nil, .floor, .chair, .table, .carpet, .bed, .plant, .shelf, .tv, .tree,
    .shrub, .car, .crate, .barrel, .boulder, .horse, .boat, .palm, .statue,
    .basket, .flowers, .pillar, .weaponsRack, .trashcan, .sack,
    .mud, .path, .water, .rubble, .hammock, .lamppost, .rope, .bus, .chest,
    .carriage, .block, .computer, .grain, .register, .jar, .bicycle, .cow,
    .cannon, .fire, .camel, .cactus, .boar, .crocodile, .shark, .mammoth, .pig,
  ]

  static func objectGuess(_ logits: [Double], for cell: Square, rules: CaseRules,
                          occupancy: Double? = nil) -> Feature? {
    guard logits.count == objectClasses.count, logits.allSatisfy(\.isFinite),
      cell.marker == nil, !cell.hasCarpet, cell.prototypeFeature == nil,
      [.floor, .blocked, .table, .tv].contains(cell.feature),
      let best = logits.indices.max(by: { logits[$0] < logits[$1] }),
      let object = objectClasses[best], object != .water || rules.waterUse != .regionOnly
    else { return nil }
    let confidence = 1 / logits.reduce(0.0) { $0 + exp($1 - logits[best]) }
    // Carpet borders can resemble tables. Recheck only unmarked obstacles
    // with default playability, preserving credible solid-object evidence.
    if cell.feature != .floor, let occupancy, occupancy.isFinite,
      rules.playable[cell.feature] == nil, rules.blocks(cell.feature),
      !rules.blocks(.floor), rules.playable[object] == nil {
      if object == .carpet, !rules.blocks(.carpet),
        confidence >= (cell.feature == .blocked && occupancy > 0 ? 0.99 : 0.95) {
        return .carpet
      }
      if occupancy <= -2.5, !rules.blocks(object) || confidence < 0.5 {
        if object == .chair && confidence >= 0.99 { return .chair }
        return .floor
      }
    }
    guard cell.feature == .floor || cell.feature == .blocked, object != .floor else { return nil }
    let guess = object
    if rules.blocks(guess) == rules.blocks(cell.feature) {
      return confidence >= 0.8 ? guess : nil
    }
    // A positive margin favors a blocked square. Only resolve weak or
    // supporting evidence, and preserve explicit playability exceptions.
    guard let occupancy, occupancy.isFinite, rules.playable[guess] == nil else { return nil }
    if cell.feature == .floor && guess.solid && occupancy > -3 {
      return confidence >= (guess == .table ? 0.90 : 0.99) ? guess : nil
    }
    // Only a chair may reopen an obstacle. Beds and vehicles can span
    // multiple cells and depend on the rules of the individual puzzle.
    return guess == .chair && occupancy < 3 && confidence >= 0.99 ? guess : nil
  }

  // Match objects() in the trainer. Input is planar RGB and one local
  // contrast channel. The occupancy pass has already used worksheet shading.
  mutating func refineObjects(_ image: CGImage, rules: CaseRules, occupancy: [Int: Double] = [:]) {
    guard corners.count == 4, rows > 0, cols > 0, rows * cols == cells.count,
      manuallyEdited != true, !hasMarks, let model = PatchPredictor.objects,
      let raster = PhotoRaster(image), let rgba = raster.bytes.data?.assumingMemoryBound(to: UInt8.self),
      let batch = try? MLMultiArray(shape: [64, 4, 32, 32], dataType: .float32)
    else { return }
    let candidates = cells.indices.filter { i in
      [.floor, .blocked, .table, .tv].contains(cells[i].feature)
        && cells[i].marker == nil && !cells[i].hasCarpet
    }
    let data = batch.dataPointer.assumingMemoryBound(to: Float.self)
    let count = Self.objectClasses.count
    var changes = [(Int, Feature)]()
    for start in stride(from: 0, to: candidates.count, by: 64) {
      if Task.isCancelled { return }
      let chunk = candidates[start..<min(candidates.count, start + 64)]
      data.update(repeating: 0, count: batch.count)
      for (index, i) in chunk.enumerated() {
        let tile = data.advanced(by: index * 4096)
        var sum = 0.0, squares = 0.0
        for y in 0..<32 {
          for x in 0..<32 {
            let pos = y * 32 + x
            let j = cellOffset(corners, i, x, y, image)
            for c in 0..<3 { tile[pos+c*1024] = Float(rgba[j+c])/127.5 - 1 }
            let gray = Double(Int(rgba[j]) + Int(rgba[j+1]) + Int(rgba[j+2])) / 3
            tile[pos+3072] = Float(gray)
            sum += gray
            squares += gray * gray
          }
        }
        let mean = sum / 1024, scale = max(12, sqrt(max(0, squares / 1024 - mean * mean)))
        for pos in 3072..<4096 {
          let value = 127.5 + 48 * (Double(tile[pos]) - mean) / scale
          tile[pos] = Float(UInt8(clamping: Int(value)))/127.5 - 1
        }
      }
      guard let scores = try? model.scores(batch), scores.shape == [64, NSNumber(value: count)]
      else { return }
      for (index, i) in chunk.enumerated() {
        let logits = (0..<count).map { scores[index*count + $0].doubleValue }
        if let guess = Self.objectGuess(logits, for: cells[i], rules: rules, occupancy: occupancy[i]) {
          changes.append((i, guess))
        }
      }
    }
    applyObjectGuesses(changes, rules: rules)
  }

  // A ship's hull can resemble a bed end. On seafaring maps require the
  // adjacent half of the bed in the same area, including simultaneous guesses.
  mutating func applyObjectGuesses(_ changes: [(Int, Feature)], rules: CaseRules) {
    guard manuallyEdited != true, !hasMarks else { return }
    let regions = changes.contains { $0.1 == .water } ? namedWaterCells : []
    let beds = Set(changes.compactMap { $0.1 == .bed ? $0.0 : nil })
    for (i, feature) in changes {
      if feature == .water && (rules.waterUse == .regionOnly || regions.contains(i)) { continue }
      if rules.ships && feature == .bed {
        let paired = (0..<4).contains { side in
          guard let j = neighbor(i, side), !cells[i].dividesRoom(side),
            !cells[j].dividesRoom((side + 2) % 4) else { return false }
          return beds.contains(j) || cells[j].feature == .bed
        }
        if !paired { continue }
      }
      cells[i].feature = feature
    }
  }
}
