// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

@main struct CasebookApp: App {
  var body: some Scene {
    WindowGroup { LibraryWindow() }
      #if os(macOS)
        .defaultSize(width: 1080, height: 760)
      #endif
  }
}
let root: URL = {
  #if DEBUG && os(macOS)
    if CommandLine.arguments.contains("--temporary-library") {
      return URL(fileURLWithPath: "/tmp", isDirectory: true).appending(path: "Casebook-\(UUID())")
    }
  #endif
  return URL.applicationSupportDirectory.appending(path: "Casebook", directoryHint: .isDirectory)
}()
private let caseDeleted = Notification.Name("Casebook.caseDeleted")
enum Panel { case reference, camera }
struct Workspace: View {
  let root: URL
  @EnvironmentObject private var session: LibrarySession
  @State private var solverPower = SolverCache.Power.current
  @State var solved: (definition: Puzzle, solutions: PuzzleSolver.Solutions)?
  private struct SolveRequest: Equatable {
    let game: Puzzle
    let power: SolverCache.Power
  }
  init(root: URL) {
    self.root = root
    let key = LibraryPackage.isDocument(root) ? "gridOpacity-\(root.path)" : "gridOpacity"
    let initial = UserDefaults.standard.object(forKey: "gridOpacity") as? Double ?? 0.8
    _gridOpacity = AppStorage(wrappedValue: initial, key)
  }
  private var currentKey: String {
    root.lastPathComponent == "Casebook" ? "current" : "current-\(root.path)"
  }
  @State private var unsaved = false
  @State private var syncFailure = ""

  @State var game = Puzzle()
  @State var board = 0
  @State var selected: String? = "A"
  @State var focus = 0
  @State var keyboardCursor = false
  @State var scratchMode: ScratchMode = .hidden
  @FocusState var scratchCell: Int?
  @State var history = [Puzzle]()
  @State var eraseTarget: UUID?
  @State var eraseCountdown = false
  @Environment(\.scenePhase) var scenePhase
  @State var panel: Panel?
  private func presenting(_ target: Panel) -> Binding<Bool> {
    Binding(get: { panel == target }, set: { visible in
      if !visible && panel == target { panel = nil }
    })
  }
  @State var reviewingClues = false
  @State private var comparingScan = false
  @State var editingMap = false
  @State var showingCases = false
  @State private var sidebarFits = false
  @State private var hasShownCases = false
  @State var droppingPhotos = false
  @State var caseList = CaseList()
  @State var failures = [String]()
  @State var scanProgress = 0.0
  @State var importTask: Task<Void, Never>?
  @State var showingKey = false
  @State var showingSource = false
  @State var files = false
  @State var photos = [PhotosPickerItem]()
  @State var picker = false
  @State var append = false
  @State var pendingSource: PhotoSource?
  @State var importPlan: ImportPlan?
  @State var overlays = [UUID: CGImage]()
  @AppStorage var gridOpacity: Double
  @State var question = false
  @State var guess = 5
  @State var progress = ""
  @State var error = ""
  @State var fold = CGRect.zero
  @State var showClues = false
  @State var ready = false
  @State var touched = Set<Int>()
  @State var pending: Task<Void, Never>?
  @State var held = false
  @State var origin: Int?
  @State private var lastGridTap: GridTap?
  @State var pulse: Int?
  @State var stroke = false
  @FocusState var active: Bool
  var map: MapBoard { game.boards[board] }
  var person: Person? { game.people.first { $0.key == selected } }
  private var puzzleContent: some View {
    VStack(spacing: 0) {
      header
      if game.newerScannerAvailable && game.trial == nil {
        Button {
          comparingScan = true
        } label: {
          Label("New scanner available · Compare scans", systemImage: "arrow.triangle.2.circlepath")
            .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity).padding(.vertical, 8)
        }.buttonStyle(.plain).foregroundStyle(teal).background(teal.opacity(0.08))
          .sheet(isPresented: $comparingScan) {
            ScannerUpdate(game: game, folder: root) { updated in
              guard updated.id == game.id else { return }
              remember()
              game = updated
              board = 0
              focus = 0
              if selected != nil && person == nil { selected = game.people.first?.key ?? exclusionTool }
            }
          }
      }
      GeometryReader { g in
        let split =
          fold.height > g.size.height * 0.5 && fold.midX > 150 && fold.midX < g.size.width - 150
        let wide = g.size.width >= 680 || split
        let left = split ? fold.minX - 8 : min(410, g.size.width * 0.38)
        if game.boards.indices.contains(board) {
          if wide {
            HStack(spacing: split ? fold.width + 16 : 0) {
              clues.frame(width: left)
              Divider()
              play(compact: false)
            }
          } else {
            VStack(spacing: 0) {
              compactClue
              play(compact: true)
            }
          }
        } else if game.pages.isEmpty {
          ContentUnavailableView {
            Label("Open a case", systemImage: "books.vertical")
          } description: {
            #if os(macOS)
              Text("Drop puzzle photos here or choose a saved case.")
            #else
              Text("Choose a saved case or import a puzzle photo.")
            #endif
          } actions: {
            if !caseList.saved.isEmpty {
              if !showingCases { Button("Browse cases") { showingCases = true } }
            }
            Menu("Import photos") { sources(false) }.fixedSize()
          }
        } else {
          VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle").font(.largeTitle)
            Text("Where is the map?").font(.title2.bold())
            Text("Your pages are saved. Add a photo showing the grid and its outer border.")
            Menu("Add map photo") { sources(true) }
          }.multilineTextAlignment(.center).padding().frame(
            maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .background(FoldReader(rect: $fold))
    }
    .focusable().focusEffectDisabled().focused($active)
  }

  private var caseSidebar: some View {
    Library(current: game.id, list: $caseList, close: { showingCases = false },
      setCollapsed: setGroupCollapsed,
      edit: editCase, delete: deleteCase, open: { openCase($0) }) { saved in
      openCase(saved, review: true)
    }
  }

  var body: some View {
    GeometryReader { window in
      let fits = window.size.width >= 1000
      let width = fits ? min(350, window.size.width * 0.29) : min(350, window.size.width)
      ZStack(alignment: .leading) {
        Group {
          if editingMap && game.boards.indices.contains(board) {
            MapEditor(folder: root, game: game, rules: game.interpretation, index: $board,
              showingCases: $showingCases, overlays: overlays, commit: { correction in
                guard correction.id == map.id else { return }
                remember()
                var edited = correction
                if game.interpretation.classes { edited.reconcileCrownedRooms() }
                game.boards[board] = edited
              }, addPerson: { person in
                remember()
                game.add(person)
              }, undo: undo, done: {
                editingMap = false
                active = true
              }).id(game.id)
          } else {
            puzzleContent
          }
        }
        .padding(.leading, fits && showingCases ? width : 0)
        .accessibilityHidden(!fits && showingCases)
        if showingCases && !fits {
          Color.black.opacity(0.18).ignoresSafeArea()
            .onTapGesture { showingCases = false }
        }
        // Keep the native scroll offset, including partially visible rows.
        if showingCases || hasShownCases {
          caseSidebar.frame(width: width)
            .overlay(alignment: .trailing) {
              Rectangle().fill(ink.opacity(0.14)).frame(width: 1).allowsHitTesting(false)
            }
            .offset(x: showingCases ? 0 : -width)
            .disabled(!showingCases)
            .allowsHitTesting(showingCases)
            .accessibilityHidden(!showingCases)
            .transition(.move(edge: .leading))
            .onAppear { hasShownCases = true }
        }
      }
      .animation(.easeOut(duration: 0.18), value: showingCases)
      .onChange(of: fits, initial: true) { previous, current in
        sidebarFits = current
        if previous && !current && !game.boards.isEmpty { showingCases = false }
      }
    }
    .disabled(!progress.isEmpty)
    .background(paper).foregroundStyle(ink).tint(teal)
    #if os(macOS)
      .overlay {
        if droppingPhotos && progress.isEmpty {
          RoundedRectangle(cornerRadius: 16).strokeBorder(teal, lineWidth: 3)
          .background(teal.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
          .padding(8).allowsHitTesting(false)
        }
      }
      .dropDestination(for: URL.self) { urls, _ in
        guard !editingMap, progress.isEmpty, !urls.isEmpty,
          urls.allSatisfy({
            $0.isFileURL
              && UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true
          })
        else { return false }
        append = false
        if !sidebarFits { showingCases = false }
        importFiles(urls)
        return true
      } isTargeted: {
        droppingPhotos = $0
      }
    #endif
    .preferredColorScheme(.light)
    .onChange(of: showingKey || showingSource) { _, visible in
      if !visible { active = true }
    }
    .onChange(of: showingCases) { _, visible in
      if !visible { active = true }
    }
    .onChange(of: game.id) { _, _ in scratchMode = .hidden; scratchCell = nil }
    .onKeyPress { p in
      guard
        active && scratchCell == nil && !editingMap && panel == nil && !reviewingClues && (!showingCases || sidebarFits)
          && !showingKey && !showingSource && progress.isEmpty
          && !game.boards.isEmpty
      else { return .ignored }
      let k = p.characters.uppercased()
      if p.modifiers.contains(.command) {
        if k == "Z" {
          undo()
          return .handled
        }
        return .ignored
      }
      if p.key == .escape {
        if showingCases && !keyboardCursor { showingCases = false }
        keyboardCursor = false
        eraseTarget = nil
        return .handled
      }
      if p.key == .tab || p.characters == "\u{19}" {
        guard game.boards.count > 1, origin == nil, !p.modifiers.contains(.control),
          !p.modifiers.contains(.option)
        else { return .ignored }
        let backward = p.modifiers.contains(.shift) || p.characters == "\u{19}"
        eraseTarget = nil
        board = (board + (backward ? -1 : 1) + game.boards.count) % game.boards.count
        focus =
          map.cells.firstIndex { $0.feature != .outside && !game.interpretation.blocks($0.feature) }
          ?? 0
        keyboardCursor = true
        return .handled
      }
      let backtick = k == "`" && !p.modifiers.contains(.option) && !p.modifiers.contains(.control)
      if k == "0" || k == "~" || (backtick && p.modifiers.contains(.shift)) {
        selected = "Erase"
      } else if let player = game.people.first(where: { game.playKey($0.key) == k }) {
        selected = player.key
      } else if k == "-" || k == "−" || backtick {
        selected = exclusionTool
      } else if k == "5" {
        selected = nobodyElseTool
      } else if let n = Int(k), (1...4).contains(n) {
        selected = symbols[n - 1]
      } else if p.key == .leftArrow {
        keyboardCursor = true
        focus = max(0, focus - 1)
      } else if p.key == .rightArrow {
        keyboardCursor = true
        focus = min(map.cells.count - 1, focus + 1)
      } else if p.key == .upArrow {
        keyboardCursor = true
        focus = max(0, focus - map.cols)
      } else if p.key == .downArrow {
        keyboardCursor = true
        focus = min(map.cells.count - 1, focus + map.cols)
      } else if p.key == .space || p.key == .return {
        keyboardCursor = true
        act(focus, p.key == .return)
      } else if p.key == .delete || p.key == .deleteForward {
        keyboardCursor = true
        remember()
        game.mark("Erase", board, focus)
      } else {
        return .ignored
      }
      return .handled
    }
    .overlay {
      if !progress.isEmpty {
        ZStack {
          Color.black.opacity(0.2).ignoresSafeArea()
          VStack(spacing: 14) {
            if let task = importTask {
              HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(progress).font(.headline).monospacedDigit()
              }
              if scanProgress > 0 {
                ProgressView(value: scanProgress).frame(width: 228)
              }
              Button("Cancel", role: .cancel) {
                task.cancel()
                importTask = nil
                progress = ""
              }.keyboardShortcut(.cancelAction)
            } else {
              ProgressView(progress)
            }
          }.padding(28).background(
            .regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        }
      }
    }
    .onAppear {
      guard !ready else { return }
      do {
        if !LibraryPackage.isDocument(root) {
          try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        readLibrary()
        if let filename = UserDefaults.standard.string(forKey: currentKey),
          let id = UUID(uuidString: (filename as NSString).deletingPathExtension) {
          let file = root.appending(path: id.uuidString + ".json")
          if caseList.saved.contains(where: { $0.id == id }) || FileManager.default.fileExists(atPath: file.path) {
            display(try Self.refreshed(load(file), in: root))
          }
        }
      } catch { self.error = error.localizedDescription }
      ready = true
      active = true
      if game.isEmptyCase && !caseList.saved.isEmpty { showingCases = true }
      #if os(macOS) && DEBUG
        if let index = CommandLine.arguments.firstIndex(of: "--case-photos") {
          importFiles(CommandLine.arguments.dropFirst(index + 1).map { URL(fileURLWithPath: $0) })
        }
      #endif
    }

    .task(id: ready && !session.busy && solverPower == .library) {
      guard ready, !session.busy, solverPower == .library, !Task.isCancelled else { return }
      await SolverCache.shared.prepareLibrary(current: game, library: caseList.saved, folder: root)
    }
    .task(id: ready && !session.busy ?
      SolveRequest(game: game.readyToCheck ? game : game.solverInput, power: solverPower) : nil) {
      guard ready, !session.busy, !Task.isCancelled else { return }
      let definition = game.solverInput
      solved = nil
      guard let result = await SolverCache.shared.solutions(for: game, power: solverPower, folder: root),
        !Task.isCancelled else { return }
      solved = (definition, result)
    }
    .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
      solverPower = .current
    }
    #if os(iOS)
    .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in
      solverPower = .current
    }
    #endif
    .task(id: session.refresh) {
      guard LibraryPackage.isDocument(root) else { return }
      for await _ in LibraryChanges.observe(root) {
        if Task.isCancelled { return }
        await refreshLibrary()
      }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active && LibraryPackage.isDocument(root) {
        session.refresh = UUID()
      }
    }
    .task(id: overlayBoards.map(\.id)) {
      let snapshot = game
      let missing = overlayBoards.filter { overlays[$0.id] == nil }
      guard !missing.isEmpty else { return }
      for p in snapshot.pages.indices {
        let boards = missing.filter { $0.page == p }
        guard !boards.isEmpty else { continue }
        let images = await OverlayCache.shared.images(for: boards, page: snapshot.pages[p], in: root)
        guard !Task.isCancelled, game.id == snapshot.id else { return }
        overlays.merge(images) { _, new in new }
      }
    }
    .sheet(isPresented: $question) {
      VStack(spacing: 16) {
        Text("How many rows are in this grid?").font(.title2.bold())
        if let overlay = overlays[map.id] {
          Image(decorative: overlay, scale: 1).resizable().scaledToFit().frame(maxHeight: 310)
        }
        Stepper("\(guess) rows and columns", value: $guess, in: 2...keys.count)
        if guess != map.rows && map.manuallyEdited == true {
          Text("Changing the size will replace your map edits.").foregroundStyle(.orange)
        }
        Button("Play this size") {
          if guess != map.rows, let p = map.page, let img = loadPage(game.pages[p], in: root),
            map.corners.count == 4
          {
            remember()
            let pixels = Pixels(img)
            let grid = GridSample(pixels, map.corners)
            let sheet = map.referenceCorners.flatMap {
              $0.count == 4 ? GridSample(pixels, $0) : nil
            }
            var replacement = grid.map(guess, guess)
            replacement.referenceCorners = sheet?.corners
            replacement.page = p
            replacement.name = map.name
            replacement.labels = map.labels
            grid.identify(
              &replacement, worksheet: sheet, references: game.referencedObjects,
              rules: game.interpretation, vocabulary: game.pages[p].text.lowercased())
            sheet?.clipSteps(&replacement, illustration: grid)
            (sheet ?? grid).partition(
              &replacement, detectDoors: game.referencedObjects.contains(.door), illustration: sheet == nil ? nil : grid)
            grid.readOpenings(&replacement, references: game.referencedObjects)
            if game.referencedObjects.contains(.window) { pixels.readWindows(&replacement) }
            replacement.readColors(img, grid: grid, rules: game.interpretation, worksheet: sheet)
            grid.refineFurniture(&replacement, worksheet: sheet, rules: game.interpretation)
            replacement.filterScannedWater(game.interpretation)
            game.boards[board] = replacement
            focus = 0
            game.refreshMaps(in: root)
          }
          game.boards[board].uncertain = false
          question = false
        }.buttonStyle(.borderedProminent)
        Button("Cancel") { question = false }
      }.padding(24).frame(minWidth: 300)
    }
    .onReceive(NotificationCenter.default.publisher(for: caseDeleted)) { notification in
      guard (notification.userInfo?["folder"] as? URL) == root, let id = notification.object as? UUID else { return }
      caseList.forget(id)
      if game.id == id {
        pending?.cancel()
        origin = nil
        pulse = nil
        editingMap = false
        panel = nil
        reviewingClues = false
        game = Puzzle()
        normalize()
        showingCases = true
      }
    }
    .onChange(of: game) { _, _ in if ready { save() } }
    .sheet(item: $importPlan) { plan in
      GroupPages(plan: plan) { reviewed in
        importPlan = nil
        finishImport(reviewed, adding: false)
      }
    }
    .sheet(
      isPresented: presenting(.reference),
      onDismiss: {
        active = true
        if let source = pendingSource {
          pendingSource = nil
          chooseSource(source, adding: true)
        }
      }
    ) {
      References(folder: root, game: game, apply: applyClues) { pendingSource = $0 }
    }
    #if os(iOS)
      .fullScreenCover(isPresented: presenting(.camera), onDismiss: { active = true }) {
        PageCamera { data in
          panel = nil
          if let data { scan([data]) }
        }
      }
    #endif
    .sheet(isPresented: $showClues) {
      VStack {
        Button("Done") { showClues = false }.padding()
        clues
      }.presentationDetents([.medium, .large])
    }
    .photosPicker(
      isPresented: $picker, selection: $photos, maxSelectionCount: nil, selectionBehavior: .ordered,
      matching: .images
    )
    .onChange(of: photos) { _, items in
      guard !items.isEmpty else { return }
      photos = []
      scan(count: items.count) { index in
        guard let photo = try await items[index].loadTransferable(type: Data.self) else {
          throw CocoaError(.fileReadUnknown)
        }
        return photo
      }
    }
    .fileImporter(isPresented: $files, allowedContentTypes: [.image], allowsMultipleSelection: true)
    { result in
      do {
        importFiles(try result.get())
      } catch { self.error = error.localizedDescription }
    }
    .alert(
      "Casebook", isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })
    ) {
      Button("OK") { error = "" }
    } message: {
      Text(error)
    }
    #if os(macOS)
      .frame(minWidth: 730, minHeight: 540)
    #endif
  }

  private var overlayBoards: [MapBoard] {
    gridOpacity < 1 || question || editingMap ? game.boards : []
  }
  @MainActor private func refreshLibrary() async {
    guard ready, !unsaved, progress.isEmpty, !editingMap, !reviewingClues, panel == nil,
      origin == nil, scenePhase == .active else { return }
    let before = caseList.saved
    let oldGroups = caseList.collapsedGroups
    let snapshot = game
    let folder = root
    do {
      let (updated, groups) = try await Task.detached(priority: .utility) {
        let records = try LibraryPackage.records(in: folder)
        return (records, try? LibraryPackage.collapsedGroups(in: folder))
      }.value
      guard !Task.isCancelled, before == caseList.saved, snapshot == game, !unsaved,
        progress.isEmpty, !editingMap, !reviewingClues, panel == nil, origin == nil else { return }
      syncFailure = ""
      caseList.saved = updated
      if let groups, caseList.collapsedGroups == oldGroups { caseList.collapsedGroups = groups }
      guard !game.isEmptyCase else { return }
      if let next = updated.first(where: { $0.id == game.id }) {
        if next != game { game = next; normalize() }
      } else {
        game = Puzzle()
        normalize()
        showingCases = true
      }
    } catch {
      if syncFailure != error.localizedDescription {
        syncFailure = error.localizedDescription
        self.error = syncFailure
      }
    }
  }

  func setGroupCollapsed(_ collapsed: Bool, _ name: String) {
    do {
      caseList.collapsedGroups = try LibraryPackage.setCollapsed(collapsed, group: name, in: root)
    } catch {
      self.error = "Couldn’t save the group display. " + error.localizedDescription
    }
  }

  func readLibrary() {
    // Missing or unreadable sidebar preferences must not block access to cases.
    caseList.collapsedGroups = (try? LibraryPackage.collapsedGroups(in: root)) ?? []
    if LibraryPackage.isDocument(root) {
      do { caseList.saved = try LibraryPackage.records(in: root) }
      catch { self.error = error.localizedDescription }
      return
    }
    caseList.saved = CaseList.read()
    let pending = caseList.saved.filter { $0.grouping == nil && !$0.pages.isEmpty }
    guard !pending.isEmpty else { return }
    Task {
      let guesses = await Task.detached(priority: .utility) {
        pending.compactMap { item in
          autoreleasepool { item.suggestedGroup().map { (item.id, $0) } }
        }
      }.value
      for (id, group) in guesses {
        guard let item = caseList.saved.first(where: { $0.id == id }), item.grouping == nil
        else { continue }
        editCase(id, item.displayTitle, group)
      }
    }
  }

  func deleteCase(_ id: UUID) {
    do {
      let files = try LibraryPackage.coordinate(root, writing: true) { folder in
        if LibraryPackage.isDocument(root) {
          let current = try CaseStorage.load(folder.appending(path: id.uuidString + ".json"))
          guard current == caseList.saved.first(where: { $0.id == id }) else { throw LibraryPackage.Issue.changed }
        }
        return try CaseStorage.delete(id, in: folder)
      }
      if UserDefaults.standard.string(forKey: currentKey) == id.uuidString + ".json" {
        UserDefaults.standard.removeObject(forKey: currentKey)
      }
      NotificationCenter.default.post(name: caseDeleted, object: id, userInfo: ["folder": root])
      Task {
        do { try await OverlayCache.shared.removePages(files, from: root) }
        catch { self.error = "Case deleted, but some local images could not be removed. " + error.localizedDescription }
      }
    } catch { self.error = error.localizedDescription }
  }
  func editCase(_ id: UUID, _ title: String, _ group: String) {
    guard var item = caseList.saved.first(where: { $0.id == id }) else { return }
    if id == game.id { item = game }
    let previous = item
    item.editDetails(title: title, group: group)
    do {
      item = try LibraryPackage.save(item, replacing: previous, in: root)
      caseList.update(item)
      if id == game.id {
        game = item
        for i in history.indices { history[i].editDetails(title: title, group: group) }
      }
    } catch { self.error = error.localizedDescription }
  }

  func openCase(_ item: Puzzle, review: Bool = false) {
    if !sidebarFits { showingCases = false }
    active = true
    guard item.id != game.id else {
      if review { reviewingClues = true }
      return
    }
    let saved: Puzzle
    do {
      saved = try load(root.appending(path: item.id.uuidString + ".json"))
    } catch {
      self.error = error.localizedDescription
      return
    }
    if !saved.needsMapMigration {
      display(saved)
      reviewingClues = review
      return
    }
    progress = "Updating saved map…"
    Task {
      do {
        let updated = try await Task.detached(priority: .userInitiated) {
          try Self.refreshed(saved, in: root)
        }.value
        if caseList.saved.contains(where: { $0.id == updated.id }) {
          display(updated)
          reviewingClues = review
        }
      } catch { self.error = error.localizedDescription }
      progress = ""
    }
  }
  func save() {
    guard !game.isEmptyCase else { return }
    do {
      let previous = caseList.saved.first { $0.id == game.id }
      if previous != game {
        let saved = try LibraryPackage.save(game, replacing: previous, in: root)
        if saved != game { game = saved; normalize() }
      }
      unsaved = false
      caseList.update(game)
    } catch {
      unsaved = true
      self.error = error.localizedDescription
    }
  }
  func load(_ url: URL) throws -> Puzzle {
    let saved = try LibraryPackage.coordinate(root, writing: false) { folder in
      try CaseStorage.load(folder.appending(path: url.lastPathComponent))
    }
    caseList.update(saved)
    return saved
  }
  nonisolated static func refreshed(_ saved: Puzzle, in folder: URL) throws -> Puzzle {
    guard saved.needsMapMigration else { return saved }
    var updated = saved
    updated.refreshMaps(in: folder)
    let solve = try SolveProgress(saved)
    return solve.isEmpty ? updated : try solve.applying(to: updated)
  }
  func display(_ new: Puzzle) {
    // Selection is a device preference, independent of writes to shared progress.
    UserDefaults.standard.set(new.id.uuidString + ".json", forKey: currentKey)
    board = 0
    game = new
    if new.rulesEdited != true {
      game.rules = CaseRules.cleanCaptions(
        new.rules, pages: new.pages.map(\.text), people: new.people)
    }
    game.completeLabels()
    if game.interpretation.classes {
      for i in game.boards.indices where game.boards[i].manuallyEdited == true {
        game.boards[i].reconcileCrownedRooms()
      }
    }
    normalize()
  }
  func normalize() {
    lastGridTap = nil
    keyboardCursor = false
    eraseTarget = nil
    overlays = [:]
    board = min(board, max(0, game.boards.count - 1))
    focus = 0
    history = []
    if selected != nil && person == nil { selected = game.people.first?.key ?? exclusionTool }
  }
  func applyClues(_ changes: ClueEdits) {
    guard changes.valid, changes.count > 0 else { return }
    remember()
    changes.apply(to: &game)
  }
  func remember() {
    lastGridTap = nil
    // Accept before taking the next snapshot so undoing that move keeps the role.
    game.acceptPendingRole(since: history.last)
    history.append(game)
    if history.count > 100 { history.removeFirst() }
  }
  func undo() {
    lastGridTap = nil
    guard game.canUndo(history) else { return }
    eraseTarget = nil
    if let prev = history.popLast() { game = prev }
  }
  func clearGrid(_ id: UUID) {
    eraseTarget = nil
    guard !editingMap, game.boards.indices.contains(board), map.id == id, map.hasMarks,
      origin == nil, scenePhase == .active, panel == nil, !showingCases || sidebarFits, !showingKey,
      progress.isEmpty
    else { return }
    remember()
    game.boards[board].clearMarks()
    keyboardCursor = false
    active = true
  }
  func togglePerson(_ key: String) {
    guard origin == nil else { return }
    active = true
    eraseTarget = nil
    lastGridTap = nil
    selected = selected == key ? nil : key
  }
  func act(_ i: Int, _ commit: Bool) {
    focus = i
    guard let selected else { return }
    guard selected == "Erase" || !game.interpretation.blocks(map.cells[i].feature) else { return }
    remember()
    game.mark(selected, board, i, commit: commit)
  }
  func modifiedClick(_ i: Int, exclusive: Bool) {
    keyboardCursor = false
    active = true
    focus = i
    let tool = exclusive ? selected : exclusionTool
    guard let tool, !game.interpretation.blocks(map.cells[i].feature) else { return }
    remember()
    game.mark(tool, board, i, exclusive: exclusive)
  }
  func touch(_ pt: CGPoint, _ step: CGFloat, on index: Int) {
    keyboardCursor = false
    if board != index {
      guard origin == nil else { return }
      board = index
    }
    guard let selected else { return }
    let c = Int(floor(pt.x / step))
    let r = Int(floor(pt.y / step))
    guard (0..<map.cols).contains(c), (0..<map.rows).contains(r), !held else { return }
    let i = r * map.cols + c
    if origin == nil {
      active = true
      focus = i
      origin = i
      if (person != nil || symbols.contains(selected))
        && !game.interpretation.blocks(map.cells[i].feature) && !map.excludes(i) {
        pending = Task { @MainActor in
          try? await Task.sleep(for: .milliseconds(600))
          guard !Task.isCancelled, origin == i, !stroke, board == index else { return }
          pulse = i
          try? await Task.sleep(for: .seconds(HoldRing.duration))
          guard !Task.isCancelled, origin == i, !stroke, board == index else { return }
          held = true
          pulse = nil
          act(i, true)
        }
      }
    } else if let start = origin, i != start, !stroke {
      pending?.cancel()
      pulse = nil
      stroke = true
      remember()
      game.mark(selected, board, start)
      touched.insert(start)
    }
    if stroke && touched.insert(i).inserted {
      game.mark(selected, board, i)
      focus = i
    }
  }
  func release() {
    pending?.cancel()
    pending = nil
    pulse = nil
    if let i = origin, let selected, !held && !stroke {
      #if os(iOS)
        let tap = GridTap(boardID: map.id, cell: i, tool: selected, time: .now)
        if let updated = tap.exclusion(after: lastGridTap, on: board, current: game, previous: history.last) {
          game = updated
          lastGridTap = nil
        } else {
          act(i, false)
          lastGridTap = tap
        }
      #else
        act(i, false)
      #endif
    } else {
      lastGridTap = nil
    }
    origin = nil
    held = false
    stroke = false
    touched = []
  }
  func importFiles(_ urls: [URL]) {
    scan(count: urls.count, filenames: urls.map(\.lastPathComponent)) { index in
      let url = urls[index]
      return try await Task.detached(priority: .userInitiated) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
      }.value
    }
  }

  func scan(_ data: [Data]) {
    scan(count: data.count) { data[$0] }
  }

  // Fetch only the current original. A failed iCloud download or corrupt
  // file should not stop the remaining photos or change their numbering.
  func scan(count: Int, filenames: [String] = [], load: @escaping (Int) async throws -> Data) {
    guard count > 0, importTask == nil else { return }
    let adding = append
    append = false
    failures = []
    scanProgress = 0
    importTask = Task {
      var pages = [ImportPage]()
      for index in 0..<count {
        guard !Task.isCancelled else { return }
        progress = count == 1 ? "Reading photo…" : "Reading photo \(index + 1) of \(count)…"
        do {
          let image = try await load(index)
          try Task.checkCancellation()
          let page = try await Task.detached(priority: .userInitiated) {
            try ImportPage(scanning: image)
          }.value
          guard !Task.isCancelled else { return }
          pages.append(page)
        } catch {
          guard !Task.isCancelled else { return }
          let item = filenames.indices.contains(index) ? filenames[index] : "photo \(index + 1)"
          failures.append("Couldn’t read \(item).")
        }
        scanProgress = Double(index + 1) / Double(count)
      }
      importTask = nil
      guard !pages.isEmpty else {
        progress = ""
        error = failures.prefix(5).joined(separator: "\n")
        return
      }
      var plan = ImportPlan(pages)
      if adding {
        plan.groups = Array(repeating: 0, count: pages.count)
      } else if plan.needsReview {
        progress = ""
        importPlan = plan
        return
      }
      finishImport(plan, adding: adding)
    }
  }

  func finishImport(_ plan: ImportPlan, adding: Bool) {
    let existing = adding ? game : nil
    let groups = plan.cases
    progress = groups.count > 1 ? "Saving cases…" : "Saving case…"
    Task {
      let (result, skipped) = await Task.detached(priority: .userInitiated) {
        var saved = [Puzzle]()
        var skipped = [String]()
        for pages in groups {
          var draft = existing ?? Puzzle()
          var written = [URL]()
          do {
            for page in pages {
              let url = root.appending(path: page.page.file)
              try page.photo.write(to: url, options: .atomic)
              written.append(url)
              page.add(to: &draft)
            }
            if adding && draft.boards.contains(where: \.hasMarks) {
              draft.refreshMaps(in: root)
            } else {
              draft.reconcile(in: root)
            }
            saved.append(try LibraryPackage.save(draft, replacing: existing, in: root))
          } catch {
            for url in written { try? FileManager.default.removeItem(at: url) }
            skipped.append("Couldn’t save \(draft.displayTitle). \(error.localizedDescription)")
          }
        }
        return (saved, skipped)
      }.value
      failures.append(contentsOf: skipped)
      guard let first = result.first else {
        progress = ""
        error = failures.prefix(5).joined(separator: "\n")
        return
      }
      if !adding { caseList.imported(result, failures: failures) }
      else { caseList.update(first) }
      display(first)
      selected = game.people.first?.key ?? exclusionTool
      progress = ""
      active = true
      if adding && !failures.isEmpty {
        error = failures.prefix(5).joined(separator: "\n")
      } else if groups.count > 1 || !failures.isEmpty
        || (!adding && !game.people.isEmpty && game.importWarning != nil)
      {
        showingCases = true
      } else if !game.boards.isEmpty && map.uncertain == true && map.rows == map.cols && !adding
        && game.people.isEmpty
      {
        guess = map.rows
        question = true
      }
    }
  }
}
