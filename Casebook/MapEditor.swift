// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

struct MapEditor: View {
  let folder: URL
  let game: Puzzle
  let rules: CaseRules
  @Binding var index: Int
  @Binding var showingCases: Bool
  let overlays: [UUID: CGImage]
  let commit: (MapBoard) -> Void
  let addPerson: (Person) -> Void
  @State private var addingPerson = false
  let undo: () -> Void
  let done: () -> Void

  private enum Mode: String, CaseIterable {
    case objects = "Objects"
    case walls = "Walls"
    case squares = "Squares"
    case regions = "Regions"
  }
  @AppStorage("showMapReference") private var showReference = true
  @State private var previewPhoto: CGImage?
  @State private var enlargePhoto = false
  @State private var mode = Mode.objects
  @AppStorage("recentMapObjects") private var recentObjects = ""
  @State private var objectColumns = 3
  @State private var object = Feature.chair
  @State private var objectTool: MapStroke.Brush?
  @State private var edge = MapStroke.Brush.feature(.wall)
  @State private var square = MapStroke.Brush.feature(.blocked)
  @State private var renaming = false
  @State private var regionIndex: Int?
  @State private var regionCell = 0
  @State private var regionLine = 0
  @State private var displayedPositions = [Int: String]()
  @State private var movingName: String?
  @State private var regionName = ""
  @State private var regionType: AreaKind?
  @State private var showLabels = true
  @State private var filter = ""
  @AppStorage("editorMapOpacity") private var opacity = 0.7
  @State private var stroke: MapStroke?
  @State private var changes = [Int]()
  @State private var message = ""
  @State private var example: Int?
  @State private var picking = false
  @State private var request: Int?
  @State private var reviewingMatches = false
  @State private var candidates = [Int]()
  @State private var selected = Set<Int>()
  @State private var hover: CGPoint?

  private var original: MapBoard { game.boards[index] }
  private var map: MapBoard { stroke?.map ?? original }
  private var image: CGImage? { overlays[original.id] }
  private var brush: MapStroke.Brush {
    switch mode {
    case .objects: return objectTool ?? .feature(object)
    case .walls: return edge
    case .regions: return .feature(.floor)
    case .squares: return square
    }
  }
  private var comparing: Bool { picking || request != nil || reviewingMatches }
  private var instruction: String {
    if picking { return "Choose a printed \(object.label.lowercased()) as the example." }
    if request != nil { return "Comparing the printed squares…" }
    if reviewingMatches {
      if candidates.isEmpty { return "No close matches. Select squares on the photo to add them." }
      return "Select any square on the photo to include it. Select it again to remove it."
    }
    if !message.isEmpty { return message }
    switch mode {
    case .walls:
      if edge == .clearEdge { return "Drag along an edge to remove a wall, door, window or finish line." }
      if edge == .feature(.wall) { return "Tap to toggle a wall or drag along a boundary." }
      if edge == .feature(.finishLine) { return "Draw a finish line along an edge. Both squares stay in the same region." }
      return "Drag to add openings. Use Remove boundary to erase them."
    case .objects:
      if case .place = brush {
        return object == .bed ? "Tap the pillow end to place the bed." : "Tap the front square to place or reorient."
      }
      if brush == .flip { return "Tap an existing object to flip it." }
      if brush == .face(nil) { return "Tap an object to clear its direction." }
      if object == .cat { return "Tap where four squares meet to add a cat. Tap it again to remove it." }
      if object == .carpet { return "Paint carpet under objects. Click again to remove just the carpet." }
      if image == nil { return "Choose an object and paint it on the grid." }
      if let example { return "Find Similar will use the photo at \(coordinate(example))." }
      return "Paint on the grid or choose Find Similar to start with a photo example."
    case .regions:
      if regionType == .noble { return "Select a room on the map to give it a crown and purple shading." }
      if regionType == .common { return "Select a room on the map to remove its crown and purple shading." }
      return "Click a square to add a name below it, or click the top edge. Drag a name to move it. Click it to rename."
    case .squares:
      switch square {
      case .flip: return "Tap a vehicle or bed to reverse its direction."
      case .face(nil): return "Tap an object to clear its direction."
      case .face: return "Tap the front seat, bow or pillow end. The arrow points forward."
      default: return "Open and Blocked replace objects. Corner markers are separate."
      }
    }
  }

  var body: some View {
    GeometryReader { geometry in
      let wide = geometry.size.width >= 720 || geometry.size.width > geometry.size.height * 1.4
      let fitsPhoto = geometry.size.width >= 990
      VStack(spacing: 0) {
        HStack {
          if wide {
            Button { showingCases.toggle() } label: { Image(systemName: "sidebar.left") }
              .help(showingCases ? "Hide cases" : "Show cases")
              .accessibilityLabel("Cases")
          }
          if wide || game.boards.count == 1 { Text("Edit Map").font(.headline) }
          if wide { Text(game.displayTitle).foregroundStyle(.secondary).lineLimit(1) }
          Spacer()
          if game.boards.count > 1 {
            Picker("Grid", selection: $index) {
              ForEach(game.boards.indices, id: \.self) { i in
                Text(game.boards[i].name).tag(i)
              }
            }.labelsHidden().frame(maxWidth: 210).disabled(comparing || stroke != nil)
          }
          if original.labels?.isEmpty == false && !comparing {
            Button { showLabels.toggle() } label: {
              Image(systemName: showLabels ? "tag.fill" : "tag")
            }
            .help(showLabels ? "Hide region labels" : "Show region labels")
            .accessibilityLabel(showLabels ? "Hide region labels" : "Show region labels")
          }
          if original.corners.count == 4, original.page != nil {
            Button {
              if fitsPhoto { showReference.toggle() } else { enlargePhoto = true }
            } label: {
              Image(systemName: fitsPhoto && showReference ? "photo.fill" : "photo")
            }
            .help(fitsPhoto && showReference ? "Hide reference photo" : "Show reference photo")
            .accessibilityLabel("Reference photo")
            .popover(isPresented: $enlargePhoto) {
              referencePhoto.frame(idealWidth: 560, idealHeight: 560).padding(8)
            }
          }
          Button { addingPerson = true } label: {
            Image(systemName: "person.badge.plus")
          }.help("Add Person").accessibilityLabel("Add Person")
            .disabled(game.people.count >= keys.count || comparing || stroke != nil || game.trial != nil)
            .sheet(isPresented: $addingPerson) {
              AddPerson(people: game.people) { person in
                changes.append(index)
                if changes.count > 100 { changes.removeFirst() }
                addPerson(person)
              }
            }
          Button {
            undoEdit()
          } label: {
            Label("Undo", systemImage: "arrow.uturn.backward")
          }
          .keyboardShortcut("z", modifiers: .command).disabled(
            changes.isEmpty || comparing || stroke != nil)
          Button("Done", action: done).buttonStyle(.borderedProminent).disabled(
            comparing || stroke != nil)
        }.padding(.horizontal, 16).frame(height: 52).background(.white)
        Divider()
        if wide {
          HStack(spacing: 0) {
            controls(wide: true).frame(width: min(300, geometry.size.width * 0.36))
            Divider()
            canvas
            if fitsPhoto && showReference && previewPhoto != nil {
              Button { enlargePhoto = true } label: {
                referencePhoto
                  .clipShape(RoundedRectangle(cornerRadius: 6))
                  .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ink.opacity(0.15)))
              }
              .buttonStyle(.plain).help("Enlarge reference photo")
              .frame(width: min(300, geometry.size.width * 0.20))
              .padding(.trailing, 16).padding(.top, 20)
              .frame(maxHeight: .infinity, alignment: .top)
            }
          }
        } else {
          canvas
          Divider()
          controls(wide: false).frame(height: min(278, geometry.size.height * 0.41))
        }
      }
    }.foregroundStyle(ink).tint(teal)
      .alert(regionIndex == nil ? "Add Region Name" : "Rename Region", isPresented: $renaming) {
        TextField("Region name", text: $regionName)
        Button("Cancel", role: .cancel) {}
        Button(regionIndex == nil ? "Add" : "Rename") {
          let name = regionName.trimmingCharacters(in: .whitespacesAndNewlines)
          guard !name.isEmpty else { return }
          var edited = original
          if let i = regionIndex {
            guard edited.labels?[i].text != name else { return }
            edited.labels?[i].assignment = nil
            edited.labels?[i].text = name
            edited.labels?[i].manuallyNamed = true
          } else {
            edited.addRegionName(name, at: regionCell, line: regionLine)
            showLabels = true
          }
          saveMap(edited)
        }.disabled(regionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      } message: {
        if let regionIndex {
          Text(displayedPositions[regionIndex] ?? "No space on the map")
        } else {
          Text(regionPosition(line: regionLine, column: regionCell % original.cols + 1))
        }
      }
      .onChange(of: mode) { _, current in
        objectTool = nil
        showLabels = current != .walls
        resetTool()
      }
      .onChange(of: index) { _, _ in resetTool() }
      .onChange(of: brush) { _, _ in resetTool() }
      .task(id: original.id) {
        previewPhoto = nil
        guard let page = original.page, game.pages.indices.contains(page) else { return }
        let board = original
        let photos = await OverlayCache.shared.images(for: [board], page: game.pages[page], preview: true, in: folder)
        guard !Task.isCancelled else { return }
        previewPhoto = photos[board.id] ?? image
      }
      .task(id: request) {
        guard let seed = request, let image else { return }
        let board = original
        let work = Task.detached(priority: .userInitiated) {
          PhotoMatches.find(image, rows: board.rows, cols: board.cols, example: seed)
        }
        let matches = await withTaskCancellationHandler {
          await work.value
        } onCancel: {
          work.cancel()
        }
        guard !Task.isCancelled, request == seed, original.id == board.id else { return }
        let available = matches.filter { canChange($0.id) }
        candidates = available.map(\.id)
        selected = Set(
          available.filter {
            let cell = board.cells[$0.id]
            return $0.score >= 0.72
              && (object.cornerMarker
                ? cell.corner == nil
                : cell.feature == .floor || cell.feature == .blocked)
          }.map(\.id))
        if canChange(seed) { selected.insert(seed) }
        reviewingMatches = true
        request = nil
      }
  }

  private var capacityPicker: some View {
    HStack {
      Label("Capacity", systemImage: "person.2").font(.callout.bold())
      Spacer()
      Picker("Grid capacity", selection: Binding(
        get: { original.capacity },
        set: { value in
          guard value != original.capacity else { return }
          var edited = original
          edited.capacity = value
          saveMap(edited)
        }
      )) {
        Text("Use grid rules").tag(Int?.none)
        Divider()
        ForEach(1...max(1, min(original.rows, original.cols)), id: \.self) { count in
          Text(count == 1 ? "1 person" : "\(count) people").tag(Int?.some(count))
        }
      }.labelsHidden().pickerStyle(.menu).fixedSize()
    }
    .disabled(stroke != nil)
    .help("Set how many people fit in this grid when full. Use grid rules clears the override.")
  }

  private func controls(wide: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      if comparing {
        HStack {
          MapSymbol(item: object, title: rules.taskNames[object], openWater: rules.openWater, stoneBlock: game.usesStoneBlocks).frame(width: 24, height: 24)
          Text("Find Similar").font(.headline)
          Spacer()
          Button("Cancel") { resetTool() }.keyboardShortcut(.cancelAction)
        }
        Text(instruction).font(.callout).fixedSize(horizontal: false, vertical: true)
        if reviewingMatches {
          Text("\(object.label) · \(selected.count) selected").font(.headline)
          HStack {
            Button("Select All") {
              selected = Set(candidates)
              if let example, canChange(example) { selected.insert(example) }
            }
            Button("Clear") { selected.removeAll() }
          }
          Button {
            var batch = MapStroke(original, brush, rules)
            for i in selected { batch.apply(to: i) }
            resetTool()
            save(batch)
          } label: {
            Text(selected.count == 1 ? "Apply to 1 square" : "Apply to \(selected.count) squares")
              .frame(maxWidth: .infinity)
          }.buttonStyle(.borderedProminent).disabled(selected.isEmpty)
          if wide, let image {
            ScrollView {
              LazyVGrid(columns: [GridItem(.adaptive(minimum: 66))]) {
                ForEach(candidates, id: \.self) { i in
                  preview(image, at: i)
                }
              }.padding(4)
            }
          }
        } else if request != nil {
          ProgressView()
        }
        Spacer(minLength: 0)
      } else {
        capacityPicker
        Picker("Edit", selection: $mode) {
          ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.labelsHidden().pickerStyle(.segmented)
        if mode == .regions {
          Picker("Region tool", selection: $regionType) {
            Text("Names").tag(AreaKind?.none)
            Text("Noble").tag(AreaKind?.some(.noble))
            Text("Common").tag(AreaKind?.some(.common))
          }
          .pickerStyle(.segmented).labelsHidden()
          .tint(regionType == .noble ? nobleInk : teal)
          .help("Edit names, mark a royal room as noble, or make it common.")
        }
        if mode == .objects {
          HStack {
            Text(rules.taskNames[object] ?? object.label).font(.headline).lineLimit(1)
            Spacer()
            Button("Find Similar") {
              message = ""
              if let example { request = example } else { picking = true }
            }.disabled(object == .cat || image == nil || stroke != nil || objectTool != nil)
              .help(
                image == nil
                  ? "Requires a photo of this grid" : "Compare objects in this grid’s photo")
          }
          if object.canSetDirection && !(object == .carriage && game.paradeFloats) {
            directionTools
          }
        }
        if wide || mode != .objects || !object.canSetDirection || objectTool != nil || !message.isEmpty {
          Text(instruction).font(.callout).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
        }
        if mode == .objects {
          HStack {
            TextField("Search objects", text: $filter).textFieldStyle(.roundedBorder)
            if !filter.isEmpty {
              Button {
                filter = ""
              } label: {
                Image(systemName: "xmark.circle.fill")
              }
              .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
          }
        }
        ScrollView {
          if mode == .regions { regionNames }
          else if mode == .objects { objects }
          else { tools }
        }
      }
    }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(.white)
  }

  private func regionPosition(line: Int, column: Int) -> String {
    let edge = line == 0 ? "Top edge" : "Below R\(line)"
    return "\(edge) · C\(column)"
  }

  private func positions(_ layout: RoomTagLayout, step: CGFloat) -> [Int: String] {
    var result = [Int: String]()
    for tag in layout.tags {
      let line = Int((tag.frame.midY / step).rounded())
      let column = min(original.cols, Int(tag.frame.midX / step) + 1)
      result[tag.id] = regionPosition(line: line, column: column)
    }
    return result
  }

  @ViewBuilder private func namePreview(_ point: CGPoint, layout: RoomTagLayout, step: CGFloat) -> some View {
    if let tag = layout.tags.first(where: { $0.frame.insetBy(dx: -2, dy: -3).contains(point) }),
      movingName == nil {
      Capsule().strokeBorder(teal, lineWidth: 2)
        .frame(width: tag.frame.width + 4, height: tag.frame.height + 4)
        .position(x: tag.frame.midX, y: tag.frame.midY)
    } else if let target = regionTarget(point, step: step) {
      let column = target.cell % original.cols
      let text = movingName ?? "New Region"
      let font = layout.fontSize
      let width = min(step * CGFloat(original.cols), CGFloat(text.count) * font * 0.73 + 8)
      let height = min(step * 0.48, ceil(font * 1.3) + 2)
      let x = min(step * CGFloat(original.cols) - width / 2,
                  max(width / 2, (CGFloat(column) + 0.5) * step))
      let frame = CGRect(x: x - width / 2, y: CGFloat(target.line) * step - height / 2,
                         width: width, height: height)
      roomTag(.init(id: -1, label: AreaLabel(text: text, x: 0, y: 0), noble: false, frame: frame),
              fontSize: font)
    }
  }

  private func roomCell(_ point: CGPoint, step: CGFloat) -> Int? {
    let r = Int(floor(point.y / step)), c = Int(floor(point.x / step))
    guard (0..<original.rows).contains(r), (0..<original.cols).contains(c) else { return nil }
    let i = r * original.cols + c
    return original.cells[i].feature == .outside ? nil : i
  }

  private func regionTarget(_ point: CGPoint, step: CGFloat) -> (cell: Int, line: Int)? {
    let col = Int(floor(point.x / step))
    guard (0..<original.cols).contains(col), point.y >= -10,
      point.y <= CGFloat(original.rows) * step + 10 else { return nil }
    // Allow a small hit area on both sides of the line.
    let line = min(original.rows, max(0, Int(ceil((point.y - min(7, step * 0.2)) / step))))
    let cell = (max(1, line) - 1) * original.cols + col
    guard original.cells[cell].feature != .outside else { return nil }
    return (cell, line)
  }

  private func editName(_ i: Int) {
    guard let labels = original.labels, labels.indices.contains(i) else { return }
    regionIndex = i
    regionCell = original.labelCell(labels[i])
    regionName = labels[i].text
    renaming = true
  }

  private var regionNames: some View {
    let labels = original.labels ?? []
    return VStack(spacing: 0) {
      ForEach(labels.indices, id: \.self) { i in
        let label = labels[i]
        HStack {
          Button {
            editName(i)
          } label: {
            HStack {
              VStack(alignment: .leading) {
                HStack(spacing: 4) {
                  if original.isNobleLabel(label) {
                    Image(systemName: "crown.fill").foregroundStyle(nobleInk)
                  }
                  Text(label.text).fontWeight(.medium)
                }
                Text(displayedPositions[i] ?? "No space on the map")
                  .font(.caption).foregroundStyle(.secondary)
              }
              Spacer()
              Image(systemName: "pencil")
            }.contentShape(Rectangle())
          }.buttonStyle(.plain).help("Rename \(label.text)")
          Button {
            var edited = original
            edited.labels?.remove(at: i)
            saveMap(edited)
          } label: {
            Image(systemName: "trash").padding(7)
          }.buttonStyle(.plain).help("Remove name only")
            .accessibilityLabel("Remove name \(label.text)")
        }.padding(.vertical, 6)
          .disabled(game.trial != nil && label.unknown)
        Divider()
      }
    }
  }

  private var objects: some View {
    let recent = ObjectPalette.recent(recentObjects)
    let items = Feature.allCases.filter {
      !$0.edge && ![.blocked, .outside, .floor, .crown, .ship].contains($0)
        && (filter.isEmpty || $0.label.localizedCaseInsensitiveContains(filter))
    }.sorted {
      let a = ObjectPalette.frequency[$0, default: 0]
      let b = ObjectPalette.frequency[$1, default: 0]
      if a != b { return a > b }
      return $0.label < $1.label
    }
    return VStack(alignment: .leading, spacing: 8) {
      if filter.isEmpty, !recent.isEmpty {
        Text("Recently Used").font(.headline)
        objectGrid(Array(recent.prefix(objectColumns))).padding(.bottom, 6)
      }
      if filter.isEmpty {
        Text("All Objects").font(.headline)
      } else if items.isEmpty {
        Text("No matching objects").foregroundStyle(.secondary)
      }
      objectGrid(items)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .onGeometryChange(for: Int.self) { proxy in
      max(1, Int((proxy.size.width + 6) / 80))
    } action: { objectColumns = $0 }
  }

  private var directionTools: some View {
    HStack(spacing: 8) {
      Menu {
        Button("Paint one square", systemImage: "paintbrush") { objectTool = nil }
        Divider()
        ForEach(ObjectDirection.allCases, id: \.self) { direction in
          let arrow = switch direction {
          case .north: "arrow.up"
          case .east: "arrow.right"
          case .south: "arrow.down"
          case .west: "arrow.left"
          }
          Button(direction.rawValue.capitalized, systemImage: arrow) {
            objectTool = .place(object, direction)
          }
        }
        Divider()
        Button("Clear direction", systemImage: "questionmark.circle") { objectTool = .face(nil) }
      } label: {
        let title = switch objectTool {
        case .place(_, let d): (object == .bed ? "Pillow " : "Face ") + d.rawValue.capitalized
        case .face(nil): "Clear direction"
        default: "Direction"
        }
        Label(title, systemImage: "location.north").frame(maxWidth: .infinity)
      }
      Button {
        objectTool = brush == .flip ? nil : .flip
      } label: {
        Label("Flip", systemImage: "arrow.left.arrow.right")
          .padding(.horizontal, 10).frame(minHeight: 32)
          .foregroundStyle(brush == .flip ? Color.white : teal)
          .background(brush == .flip ? teal : teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
      }.buttonStyle(.plain).accessibilityAddTraits(brush == .flip ? .isSelected : [])
    }.disabled(stroke != nil)
  }

  private func objectGrid(_ items: [Feature]) -> some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: objectColumns), spacing: 6) {
      ForEach(items, id: \.self) { item in
        Button {
          objectTool = nil
          object = item
        } label: {
          VStack(spacing: 4) {
            MapSymbol(item: item, title: rules.taskNames[item], openWater: rules.openWater, stoneBlock: game.usesStoneBlocks).frame(width: 23, height: 23)
            Text(rules.taskNames[item] ?? item.mapLabel(openWater: rules.openWater)).font(.caption).lineLimit(2).multilineTextAlignment(.center)
          }.frame(maxWidth: .infinity, minHeight: 62)
            .background(
              item == object ? teal.opacity(0.14) : ink.opacity(0.04),
              in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay {
              if item == object {
                RoundedRectangle(cornerRadius: 8).strokeBorder(teal, lineWidth: 2)
              }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(
          item == .cat ? "Place where four squares meet" : item.cornerMarker
            ? "Corner marker" : rules.blocks(item) ? "Cannot occupy" : "Can occupy")
      }
    }
  }

  private var tools: some View {
    VStack(spacing: 6) {
      if mode == .walls {
        tool("Wall", "line.diagonal", .feature(.wall))
        tool("Door", "door.left.hand.open", .feature(.door))
        tool("Window", "window.vertical.open", .feature(.window))
        tool("Finish line", Feature.finishLine.icon, .feature(.finishLine))
        tool("Remove boundary", "eraser", .clearEdge)
      } else {
        tool("Open", "square", .feature(.floor))
        tool("Blocked", "square.fill", .feature(.blocked))
        tool("Outside grid", "minus.square", .feature(.outside))
        tool("Remove corner marker", "eraser", .clearMarker)
        Divider()
        tool("Flip direction", "arrow.left.arrow.right", .flip)
        tool("Face north", "arrow.up", .face(.north))
        tool("Face east", "arrow.right", .face(.east))
        tool("Face south", "arrow.down", .face(.south))
        tool("Face west", "arrow.left", .face(.west))
        tool("Clear direction", "questionmark.circle", .face(nil))
      }
    }
  }

  private func tool(_ title: String, _ icon: String, _ value: MapStroke.Brush) -> some View {
    Button {
      if mode == .walls { edge = value } else { square = value }
    } label: {
      HStack {
        Label(title, systemImage: icon)
        Spacer()
        if brush == value { Image(systemName: "checkmark") }
      }.padding(10).background(
        brush == value ? teal.opacity(0.12) : ink.opacity(0.04),
        in: RoundedRectangle(cornerRadius: 8)
      )
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
  }

  @ViewBuilder private var referencePhoto: some View {
    if let photo = previewPhoto ?? image {
      Image(decorative: photo, scale: 1).resizable().scaledToFit()
        .accessibilityLabel("Original grid photo")
    } else {
      Text("Photo unavailable").foregroundStyle(.secondary)
    }
  }

  private var canvas: some View {
    VStack(spacing: 8) {
      GeometryReader { g in
        let board = map
        let step = max(
          1,
          min(
            (g.size.width - 32) / CGFloat(board.cols), (g.size.height - 32) / (CGFloat(board.rows) + board.artworkHeadroom)))
        let layout = RoomTagLayout(board, step: step, showLabels: showLabels)
        let spans = board.artworkSpans(parade: game.paradeFloats)
        let factory = game.factoryColors(on: board)
        let carColors = game.raceColors(on: board).merging(factory) { _, color in color }
        let covered = Set(spans.flatMap(\.cells))
        let stoneBlock = game.usesStoneBlocks
        let drawingOpacity = image == nil ? 1 : min(1, 0.54 + opacity)
        let margin = mode == .regions ? 10 : (brush.isEdge ? min(9, step * 0.32) : 0)
        let width = step * CGFloat(board.cols)
        let height = step * CGFloat(board.rows)
        ZStack(alignment: .topLeading) {
          MapArtwork.paper
          if let image {
            Image(decorative: image, scale: 1).resizable().frame(width: width, height: height)
              .opacity(comparing ? 1 : 1 - opacity)
          }
          if !comparing {
            ShipArt(board: board).opacity(drawingOpacity)
            ForEach(spans.indices, id: \.self) { i in
              SpanArt(span: spans[i], board: board, step: step, truckFronts: game.truckFronts(on: board), dragonBoats: game.rules.localizedCaseInsensitiveContains("dragon boat seats"), canalMules: game.rules.localizedCaseInsensitiveContains("mule can be occupied"), carColors: carColors)
                .opacity(drawingOpacity)
            }
            FurnitureArt(board: board, openWater: rules.openWater)
              .opacity(drawingOpacity)
          }
          ForEach(board.cells.indices, id: \.self) { i in
            let x = CGFloat(i % board.cols) * step
            let y = CGFloat(i / board.cols) * step
            let cell = board.cells[i]
            let blocked = rules.blocks(cell.feature)
            ZStack {
              if !comparing {
                if cell.feature == .outside {
                  paper.opacity(image == nil ? 1 : drawingOpacity)
                } else {
                  if blocked { blockedShade }
                  if cell.area == .noble { nobleShade }
                }
                Tile(
                  cell: game.displayCell(cell), dim: false, focus: false, used: [], blocked: blocked,
                  hasArtwork: covered.contains(i) || cell.feature.drawsFootprint(openWater: rules.openWater), clearance: layout.insets[i], size: step,
                  drawingOpacity: drawingOpacity, taskNames: rules.taskNames, raceColor: carColors[i],
                  openWater: rules.openWater, stoneBlock: stoneBlock, track: [.tracks, .conveyorBelt].contains(cell.feature) ? board.trackTile(at: i) : nil)
                if cell.feature == .outside && mode == .squares {
                  Image(systemName: "minus.square").foregroundStyle(ink.opacity(0.32))
                }
              }
              if comparing {
                Rectangle().strokeBorder(ink.opacity(0.3), lineWidth: 0.6)
              } else if cell.feature == .outside && mode == .squares {
                Rectangle().strokeBorder(ink.opacity(0.14), style: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
              }
              if selected.contains(i) || stroke?.painted.contains(i) == true {
                Rectangle().fill(teal.opacity(0.18))
                Rectangle().strokeBorder(teal, lineWidth: 3)
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, teal)
                  .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
              } else if candidates.contains(i) {
                Rectangle().strokeBorder(.orange, lineWidth: 2)
              }
              if example == i && mode == .objects {
                Rectangle().strokeBorder(.blue, lineWidth: 2.5)
              }
            }.frame(width: step, height: step)
              .position(x: x + step / 2, y: y + step / 2)
              .accessibilityElement(children: .ignore)
              .accessibilityLabel("\(coordinate(i)), \(cell.feature.label)\(cell.orientationDescription)\(cell.carpetUnderneath == true ? " on carpet" : "")")
          }
          ForEach(0..<board.cols, id: \.self) { col in
            Text("C\(col+1)").frame(width: step, height: 22)
              .offset(x: CGFloat(col) * step, y: -22)
          }
          ForEach(0..<board.rows, id: \.self) { row in
            Text("R\(row+1)").frame(width: 26, height: step)
              .offset(x: -26, y: CGFloat(row) * step)
          }
          if let point = hover, !comparing, mode != .regions {
            if brush == .feature(.cat) {
              let x = (point.x / step).rounded(), y = (point.y / step).rounded()
              if x > 0, x < CGFloat(board.cols), y > 0, y < CGFloat(board.rows) {
                Circle().stroke(teal, lineWidth: 2).frame(width: step * 0.6, height: step * 0.6)
                  .position(x: x * step, y: y * step).allowsHitTesting(false)
              }
            } else {
              cursor(point, step: step)
            }
          }
        }
        .font(.system(size: min(12, step * 0.36), weight: .semibold, design: .rounded))
        .frame(width: width, height: height)
        .overlay {
          if !comparing {
            gridOutline(board, step: step)
              .stroke(MapArtwork.wall, style: StrokeStyle(lineWidth: max(2, step * 0.043), lineCap: .square))
              .allowsHitTesting(false)
            nobleOutline(board, step: step).stroke(nobleInk, lineWidth: max(2, step * 0.055))
              .allowsHitTesting(false)
            ForEach(layout.tags) { tag in
              roomTag(tag, fontSize: layout.fontSize)
            }
            MapOpenings(map: board, step: step)
            ForEach(board.cats ?? [], id: \.self) { crossing in
              ZStack {
                CatHalo(step: step)
                CatBadge(step: step)
              }.opacity(drawingOpacity)
                .position(x: CGFloat(crossing % board.cols) * step, y: CGFloat(crossing / board.cols) * step)
                .allowsHitTesting(false)
            }
            if mode == .regions, let point = hover {
              if let regionType, let cell = roomCell(point, step: step) {
                let room = board.room(containing: cell)
                Path { path in
                  for i in room {
                    path.addRect(CGRect(x: CGFloat(i % board.cols) * step,
                      y: CGFloat(i / board.cols) * step, width: step, height: step))
                  }
                }.fill((regionType == .noble ? nobleInk : teal).opacity(0.15)).allowsHitTesting(false)
              } else if regionType == nil {
                namePreview(point, layout: layout, step: step).allowsHitTesting(false)
              }
            }
          }
        }
        .onChange(of: mode == .regions ? positions(RoomTagLayout(board, step: step), step: step) : [:], initial: true) {
          _, positions in displayedPositions = positions
        }
        .coordinateSpace(name: "editableGrid")
        .padding(margin)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
          if case .active(let p) = phase { hover = CGPoint(x: p.x - margin, y: p.y - margin) } else { hover = nil }
        }
        .gesture(
          DragGesture(minimumDistance: 0, coordinateSpace: .named("editableGrid"))
            .onChanged { value in
              if mode == .regions {
                if hypot(value.translation.width, value.translation.height) >= 5 {
                  movingName = layout.tags.first {
                    $0.frame.insetBy(dx: -2, dy: -3).contains(value.startLocation)
                  }?.label.text
                }
                hover = value.location
                return
              }
              guard !comparing else { return }
              var draft = stroke ?? MapStroke(original, brush, rules)
              draft.draw(to: CGPoint(x: value.location.x / step, y: value.location.y / step))
              stroke = draft
            }
            .onEnded { value in
              if mode == .regions {
                hover = nil
                movingName = nil
                let point = value.startLocation
                if let regionType {
                  guard let cell = roomCell(point, step: step) else { return }
                  var edited = original
                  edited.setRegionType(regionType, at: cell)
                  if edited != original { saveMap(edited) }
                  return
                }
                if let tag = layout.tags.first(where: { $0.frame.insetBy(dx: -2, dy: -3).contains(point) }) {
                  if hypot(value.translation.width, value.translation.height) < 5 {
                    editName(tag.id)
                  } else if let target = regionTarget(value.location, step: step) {
                    var edited = original
                    edited.moveRegionName(tag.id, to: target.cell, line: target.line)
                    if edited != original { saveMap(edited) }
                  }
                  return
                }
                guard let target = regionTarget(point, step: step) else { return }
                regionIndex = nil
                regionCell = target.cell
                regionLine = target.line
                regionName = ""
                renaming = true
              } else if var draft = stroke {
                draft.draw(to: CGPoint(x: value.location.x / step, y: value.location.y / step))
                if mode == .objects && hypot(value.translation.width, value.translation.height) < 5 {
                  draft.finishObjectClick(on: original)
                }
                stroke = nil
                save(draft)
              } else if comparing {
                let x = Int(floor(value.startLocation.x / step))
                let y = Int(floor(value.startLocation.y / step))
                guard (0..<board.cols).contains(x), (0..<board.rows).contains(y) else { return }
                let i = y * board.cols + x
                if picking {
                  guard board.cells[i].feature != .outside else { return }
                  example = i
                  picking = false
                  request = i
                } else if reviewingMatches && canChange(i) {
                  if i != example && !candidates.contains(i) { candidates.append(i) }
                  toggle(i)
                }
              }
            }
        )
        .padding(-margin)
        .padding(.leading, 24).padding(.top, 20 + step * board.artworkHeadroom)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      if image != nil && !comparing {
        HStack {
          Text("Photo")
          Slider(value: $opacity, in: 0...1).accessibilityLabel("Editor map opacity")
          Text("Map")
        }.font(.caption).frame(maxWidth: 350)
      }
    }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func cursor(_ p: CGPoint, step: CGFloat) -> some View {
    let x = p.x / step
    let y = p.y / step
    let vertical = abs(x - x.rounded()) < abs(y - y.rounded())
    let edge = brush.isEdge
    return Rectangle().strokeBorder(teal, lineWidth: 2)
      .frame(width: edge && vertical ? 4 : step, height: edge && !vertical ? 4 : step)
      .position(
        x: (edge && vertical ? x.rounded() : floor(x) + 0.5) * step,
        y: (edge && !vertical ? y.rounded() : floor(y) + 0.5) * step
      )
      .allowsHitTesting(false)
  }

  private func coordinate(_ i: Int) -> String {
    "R\(i / original.cols + 1)C\(i % original.cols + 1)"
  }

  private func preview(_ image: CGImage, at i: Int) -> some View {
    let w = CGFloat(image.width) / CGFloat(original.cols)
    let h = CGFloat(image.height) / CGFloat(original.rows)
    let rect = CGRect(
      x: CGFloat(i % original.cols) * w, y: CGFloat(i / original.cols) * h,
      width: w, height: h)
    return Button {
      toggle(i)
    } label: {
      VStack(spacing: 3) {
        if let crop = image.cropping(to: rect.integral) {
          Image(decorative: crop, scale: 1).resizable().scaledToFit().frame(height: 54)
        }
        Label(coordinate(i), systemImage: selected.contains(i) ? "checkmark.circle.fill" : "circle")
          .font(.caption)
      }.padding(4).foregroundStyle(selected.contains(i) ? teal : ink)
        .background(
          selected.contains(i) ? teal.opacity(0.12) : Color.clear,
          in: RoundedRectangle(cornerRadius: 6))
    }.buttonStyle(.plain)
  }

  private func canChange(_ i: Int) -> Bool {
    let cell = original.cells[i]
    guard cell.feature != .outside else { return false }
    if object.cornerMarker { return cell.corner != object }
    if object == .carpet { return !cell.hasCarpet }
    return cell.feature != object
      && (!rules.blocks(object)
        || (!cell.hasPlayMarks))
  }

  private func toggle(_ i: Int) {
    if !selected.insert(i).inserted { selected.remove(i) }
  }

  private func resetTool() {
    message = ""
    example = nil
    picking = false
    request = nil
    reviewingMatches = false
    candidates = []
    selected = []
    stroke = nil
    movingName = nil
    regionType = nil
    hover = nil
  }

  private func save(_ draft: MapStroke) {
    message = draft.skipped.isEmpty ? "" : "Skipped marked squares. Erase their play marks first."
    if mode == .objects, objectTool != nil, draft.painted.isEmpty {
      message = brush == .flip || brush == .face(nil)
        ? "Tap a multi-square object." : "Choose a front square with room behind it."
    }
    if mode == .objects { example = draft.lastCell }
    guard draft.map != original else { return }
    if mode == .objects, draft.lastCell != nil {
      recentObjects = ObjectPalette.recent(recentObjects, adding: object)
        .map(\.rawValue).joined(separator: ",")
    }
    saveMap(draft.map)
  }

  private func saveMap(_ board: MapBoard) {
    var edited = board
    edited.manuallyEdited = true
    changes.append(index)
    if changes.count > 100 { changes.removeFirst() }
    commit(edited)
  }

  private func undoEdit() {
    guard let previous = changes.popLast() else { return }
    resetTool()
    index = previous
    undo()
  }
}
