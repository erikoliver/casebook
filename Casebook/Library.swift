// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import ImageIO
import SwiftUI

struct References: View {
  let folder: URL
  let game: Puzzle
  var pages: [Page] { game.pages }
  let apply: (ClueEdits) -> Void
  @State private var reviewing = false
  let add: (PhotoSource) -> Void
  @State var index = 0
  @State var zoom = 1.0
  @State private var photo: PagePhoto?
  @State private var showOriginal = false
  @State private var loading = false
  @Environment(\.dismiss) var dismiss
  var body: some View {
    VStack {
      HStack {
        Picker("Page", selection: $index) {
          ForEach(pages.indices, id: \.self) { i in Text("\(i+1)").tag(i) }
        }.fixedSize()
        Slider(value: $zoom, in: 1...4)
        if photo?.straightened != nil {
          Button { showOriginal.toggle() } label: {
            Label(showOriginal ? "Straighten" : "Original", systemImage: "perspective")
          }
          .fixedSize()
          #if os(iOS)
            .labelStyle(.iconOnly)
          #endif
          .help(showOriginal ? "Show the straightened page" : "Show the original photo")
          .accessibilityLabel(showOriginal ? "Show straightened page" : "Show original photo")
        }
        if !game.people.isEmpty {
          Button {
            reviewing = true
          } label: {
            Label("Review Clues", systemImage: "text.magnifyingglass")
          }
          #if os(iOS)
            .labelStyle(.iconOnly)
          #endif
          .help("Check clues against the printed cards")
        }
        Menu {
          PhotoSources { source in
            add(source)
            dismiss()
          }
        } label: {
          Label("Add Page", systemImage: "plus")
        }.fixedSize().disabled(game.trial != nil)
          .help(game.trial == nil ? "Add a page to this case" : "Finish the trial before adding a page")
        Button("Done") { dismiss() }
      }
      GeometryReader { g in
        ScrollView([.horizontal, .vertical]) {
          VStack(alignment: .leading) {
            if let photo {
              let img = showOriginal ? photo.original : photo.straightened ?? photo.original
              Image(decorative: img, scale: 1).resizable().scaledToFit().frame(
                width: g.size.width * zoom)
            } else if loading {
              ProgressView().frame(width: g.size.width, height: g.size.height)
            }
            DisclosureGroup("Recognized text") {
              Text(pages[index].text).textSelection(.enabled).frame(
                maxWidth: .infinity, alignment: .leading)
            }.frame(width: g.size.width - 12)
          }
        }
      }
    }.padding()
      .task(id: index) {
        photo = nil
        loading = true
        let page = pages[index]
        let boards = game.boards.filter { $0.page == index }
        let work = Task.detached(priority: .userInitiated) {
          loadPage(page, in: folder).map { PagePhoto($0, boards: boards) }
        }
        let result = await withTaskCancellationHandler {
          await work.value
        } onCancel: { work.cancel() }
        guard !Task.isCancelled else { return }
        photo = result
        loading = false
      }
      .sheet(isPresented: $reviewing) {
        CheckClues(folder: folder, game: game, apply: apply)
      }
      #if os(macOS)
        .frame(width: 690, height: 690)
      #endif
  }
}

struct CaseList {
  var saved = [Puzzle]()
  var collapsedGroups = Set<String>()
  var recent = [UUID]()
  var recentCollapsed = false
  var filter = ""
  var scrollReset = UUID()
  var failures = [String]()
  private(set) var warnings = [UUID: String]()

  // Navigation stays in book order even when the sidebar is filtered or collapsed.
  func neighbors(of id: UUID) -> (previous: Puzzle?, next: Puzzle?) {
    let groups = Dictionary(grouping: saved, by: \.groupName)
    let order = groups.keys.filter { !$0.isEmpty }.sorted {
      $0.localizedStandardCompare($1) == .orderedAscending
    } + [""]
    let sorted = order.flatMap { group in
      (groups[group] ?? []).sorted {
        $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending
      }
    }
    guard let i = sorted.firstIndex(where: { $0.id == id }) else { return (nil, nil) }
    return (i > 0 ? sorted[i - 1] : nil, i + 1 < sorted.count ? sorted[i + 1] : nil)
  }

  mutating func update(_ game: Puzzle) {
    guard !game.isEmptyCase && !game.isLegacyDemo else { return }
    if recent.contains(game.id) { warnings[game.id] = game.importWarning }
    if let i = saved.firstIndex(where: { $0.id == game.id }) {
      saved[i] = game
    } else {
      saved.append(game)
    }
  }

  mutating func imported(_ games: [Puzzle], failures: [String]) {
    warnings.removeAll()
    recentCollapsed = false
    recent = games.map(\.id)
    for game in games { update(game) }
    filter = ""
    scrollReset = UUID()
    self.failures = failures
  }

  mutating func forget(_ id: UUID) {
    saved.removeAll { $0.id == id }
    recent.removeAll { $0 == id }
    warnings[id] = nil
  }

  static func read() -> [Puzzle] {
    let files =
      (try? FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: nil)) ?? []
    return files.compactMap { url -> Puzzle? in
      guard url.pathExtension == "json", let data = try? Data(contentsOf: url),
        let game = try? JSONDecoder().decode(Puzzle.self, from: data),
        !game.isLegacyDemo && !game.isEmptyCase
      else { return nil }
      // Keep the case in the list even when its progress needs attention.
      // Opening the case will report the error without overwriting either file.
      return (try? CaseStorage.restoringProgress(game, in: root)) ?? game
    }
  }
}

struct Library: View {
  let current: UUID
  @Binding var list: CaseList
  let close: () -> Void
  let setCollapsed: (Bool, String) -> Void
  let edit: (UUID, String, String) -> Void
  let delete: (UUID) -> Void
  let open: (Puzzle) -> Void
  let review: (Puzzle) -> Void
  @FocusState private var searching: Bool
  @State private var hovered: UUID?
  @State private var highlight: UUID?
  @State private var showFailures = false
  @State private var editing: Puzzle?
  @State private var deleting: Puzzle?
  @State private var recentMatchesCollapsed = false
  @State private var collapsedMatches = Set<String>()
  #if os(macOS) && CASEBOOK_SOLVER_INDICATORS
  @State private var indicators = [UUID: SolverCache.Indicator]()
  @ViewBuilder private func solverDot(_ game: Puzzle) -> some View {
    if game.skipAutomaticSolve {
      Image(systemName: "nosign").resizable().aspectRatio(contentMode: .fit).fontWeight(.bold)
        .frame(width: 9, height: 9)
        .foregroundStyle(Color(red: 0.32, green: 0.12, blue: 0.48))
        .help("Automatic solving skipped").accessibilityLabel("Automatic solving skipped")
    } else {
      let status = indicators[game.id] ?? .waiting
      let color: Color = switch status {
      case .solved: .green
      case .running, .retry: .yellow
      case .failed, .review: .red
      case .waiting, .skipped: .gray
      }
      Circle().fill(color).frame(width: 9, height: 9)
        .help(status.rawValue).accessibilityLabel("Solver, \(status.rawValue)")
    }
  }
  #endif

  private var groups: [String] {
    Set(["Book 1", "Book 2", "Book 3", "Online"] + list.saved.map(\.groupName))
      .filter { !$0.isEmpty }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }

  private func matches(_ game: Puzzle) -> Bool {
    let term = list.filter.trimmingCharacters(in: .whitespacesAndNewlines)
    return term.isEmpty || game.displayTitle.localizedCaseInsensitiveContains(term)
      || game.title.localizedCaseInsensitiveContains(term)
      || (game.groupName.isEmpty ? "Ungrouped" : game.groupName).localizedCaseInsensitiveContains(
        term)
      || game.sourceTitle?.localizedCaseInsensitiveContains(term) == true
      || game.boards.contains { board in
        board.name.localizedCaseInsensitiveContains(term)
          || board.labels?.contains { $0.text.localizedCaseInsensitiveContains(term) } == true
      }
  }

  var body: some View {
    let groups = self.groups
    let latest = list.recent.compactMap { id in list.saved.first { $0.id == id } }
    let recent = latest.filter(matches)
    let rest = list.saved.filter { !list.recent.contains($0.id) && matches($0) }
      .sorted {
        $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending
      }
    let sections = Dictionary(grouping: rest, by: \.groupName)
    let order = (groups + [""]).filter { sections[$0] != nil }
    // Searching temporarily reveals matches even inside a collapsed group.
    let filtering = !list.filter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let collapsed = filtering ? collapsedMatches : list.collapsedGroups
    let recentCollapsed = filtering ? recentMatchesCollapsed : list.recentCollapsed
    let results = (recentCollapsed ? [] : recent)
      + order.filter { !collapsed.contains($0) }.flatMap { sections[$0] ?? [] }
    VStack(spacing: 0) {
      HStack {
        Text("Cases").font(.title3.bold())
        LibraryMenu()
        Text(list.saved.count, format: .number)
          .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
          .fixedSize().accessibilityLabel(list.saved.count == 1 ? "1 case" : "\(list.saved.count) cases")
        Spacer(minLength: 0)
        Button(action: close) {
          Image(systemName: "sidebar.left").font(.title3).foregroundStyle(teal)
            .frame(width: 36, height: 36).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Hide cases").accessibilityLabel("Hide cases")
          .keyboardShortcut("o", modifiers: .command)
      }.padding(.leading, 16).padding(.trailing, 10).frame(height: 58)
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").foregroundStyle(teal)
        TextField("Search cases, groups or rooms", text: $list.filter)
          .textFieldStyle(.plain).focused($searching)
          .onSubmit {
            if let choice = results.first(where: { $0.id == highlight }) ?? results.first {
              open(choice)
            }
          }
          .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard !results.isEmpty else { return .ignored }
            let down = press.key == .downArrow
            let start = highlight ?? (list.filter.isEmpty ? current : nil)
            let index = results.firstIndex { $0.id == start } ?? (down ? -1 : results.count)
            highlight = results[min(results.count - 1, max(0, index + (down ? 1 : -1)))].id
            return .handled
          }
        if !list.filter.isEmpty {
          Button("Clear search", systemImage: "xmark.circle.fill") {
            list.filter = ""
            searching = true
          }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
        }
      }.padding(9).background(ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
        .padding(.horizontal, 12).padding(.bottom, 10)
      Divider()
      if !list.failures.isEmpty && list.filter.isEmpty {
        HStack {
          Button {
            showFailures = true
          } label: {
            Label(
              list.failures.count == 1
                ? "1 import failed" : "\(list.failures.count) imports failed",
              systemImage: "exclamationmark.triangle")
            Image(systemName: "chevron.right").font(.caption)
          }.buttonStyle(.plain)
            .alert("Couldn’t import", isPresented: $showFailures) {
              Button("OK") {}
            } message: {
              Text(list.failures.joined(separator: "\n"))
            }
          Spacer()
          Button("Dismiss", systemImage: "xmark.circle.fill") { list.failures.removeAll() }
            .labelStyle(.iconOnly).buttonStyle(.plain)
        }.font(.callout).padding(10)
      }
      if recent.isEmpty && rest.isEmpty {
        Text(list.saved.isEmpty ? "No saved cases" : "No matching cases")
          .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 1) {
              if !recent.isEmpty {
                let flagged = list.warnings.count
                let detail = filtering ? "\(recent.count)" : flagged == 0
                  ? "\(latest.count) imported" : "\(latest.count) imported · \(flagged) to check"
                sectionHeader("Last import", detail: detail, collapsed: recentCollapsed) {
                  if filtering { recentMatchesCollapsed.toggle() }
                  else { list.recentCollapsed.toggle() }
                }
                if !recentCollapsed {
                  ForEach(recent) { game in row(game, recent: true, groups: groups) }
                }
              }
              ForEach(order, id: \.self) { name in
                let cases = sections[name] ?? []
                let hidden = collapsed.contains(name)
                sectionHeader(name.isEmpty ? "Ungrouped" : name, detail: "\(cases.count)", collapsed: hidden) {
                  if filtering {
                    collapsedMatches.formSymmetricDifference([name])
                  } else {
                    setCollapsed(!hidden, name)
                  }
                }
                if !hidden {
                  ForEach(cases) { game in row(game, recent: false, groups: groups) }
                }
              }
            }
            .padding(.leading, 6).padding(.vertical, 6)
            // Keep the case menu clear of the overlay scroll indicator.
            .padding(.trailing, 20).id("top")
          }
          .onAppear {
            if list.filter.isEmpty, recent.isEmpty, results.contains(where: { $0.id == current }) {
              proxy.scrollTo(current, anchor: .top)
            }
          }
          .onChange(of: list.scrollReset) { _, _ in
            proxy.scrollTo("top", anchor: .top)
          }
          .onChange(of: highlight) { _, id in
            if let id { proxy.scrollTo(id) }
          }
          .onChange(of: list.filter) { _, _ in
            proxy.scrollTo("top", anchor: .top)
          }
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(.white).foregroundStyle(ink).tint(teal).preferredColorScheme(.light)
      #if os(macOS) && CASEBOOK_SOLVER_INDICATORS
      .task {
        while !Task.isCancelled {
          let latest = await SolverCache.shared.indicators()
          if latest != indicators { indicators = latest }
          try? await Task.sleep(for: .seconds(1))
        }
      }
      #endif
      .sheet(item: $editing) { puzzle in
        CaseDetails(puzzle: puzzle, groups: groups, save: edit)
      }
      .alert("Delete “\(deleting?.displayTitle ?? "")”?",
        isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
        presenting: deleting
      ) { puzzle in
        Button("Delete", role: .destructive) {
          if highlight == puzzle.id { highlight = nil }
          delete(puzzle.id)
        }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        Text("This permanently removes the case, your progress and its imported photos from Casebook. Your original photos are unchanged.")
      }
      .onChange(of: searching) { _, focused in
        if !focused { highlight = nil }
      }
      .onKeyPress(.escape) {
        if list.filter.isEmpty { close() } else { list.filter = "" }
        return .handled
      }
      .onChange(of: list.filter) { _, _ in
        collapsedMatches.removeAll()
        recentMatchesCollapsed = false
        highlight = nil
      }
  }

  private func sectionHeader(_ title: String, detail: String, collapsed: Bool,
                             toggle: @escaping () -> Void) -> some View {
    Button {
      highlight = nil
      toggle()
    } label: {
      HStack(spacing: 8) {
        Image(systemName: collapsed ? "chevron.forward" : "chevron.down")
          .frame(width: 13).accessibilityHidden(true)
        Text(title).lineLimit(1)
        Spacer(minLength: 4)
        Text(detail).monospacedDigit()
      }
      .font(.caption.bold()).foregroundStyle(teal).padding(.horizontal, 10)
      #if os(macOS)
        .frame(minHeight: 32)
      #else
        .frame(minHeight: 44)
      #endif
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityValue(collapsed ? "Collapsed" : "Expanded")
    .help((collapsed ? "Expand " : "Collapse ") + title)
  }

  private func row(_ game: Puzzle, recent: Bool, groups: [String]) -> some View {
    let selected = game.id == current
    let issue = recent ? list.warnings[game.id] : nil
    return HStack(spacing: 4) {
      #if os(macOS) && CASEBOOK_SOLVER_INDICATORS
      solverDot(game)
      #endif
      Button {
        open(game)
      } label: {
        HStack(spacing: 8) {
          Image(systemName: "checkmark").font(.callout.bold()).foregroundStyle(teal)
            .opacity(selected ? 1 : 0).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 2) {
            Text(game.displayTitle).lineLimit(2)
            if recent && !game.groupName.isEmpty {
              Text(game.groupName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let issue {
              Label(issue, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Color(red: 0.61, green: 0.32, blue: 0.02)).font(.caption)
            }
          }
          Spacer(minLength: 4)
          if !game.placed.isEmpty {
            Text("\(game.placed.count)/\(game.placementTarget)").monospacedDigit()
              .font(.caption).foregroundStyle(.secondary)
          }
        }.padding(.horizontal, 10).padding(.vertical, issue == nil ? 0 : 5)
          #if os(macOS)
            .frame(minHeight: 32)
          #else
            .frame(minHeight: 44)
          #endif
          .background(
            highlight == game.id
              ? teal.opacity(0.18)
              : selected ? teal.opacity(0.10) : hovered == game.id ? ink.opacity(0.05) : .clear,
            in: RoundedRectangle(cornerRadius: 7)
          )
          .contentShape(Rectangle())
      }.buttonStyle(.plain).accessibilityLabel(game.displayTitle + (issue.map { ", " + $0 } ?? ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
      if issue != nil && game.people.contains(where: { $0.clueIssue != nil }) {
        Button("Review Clues") { review(game) }.controlSize(.small).buttonStyle(.bordered)
      }
      Menu {
        Button("Rename or Edit Group…", systemImage: "pencil") { editing = game }
        Divider()
        Section("Move to Group") {
          ForEach(groups + [""], id: \.self) { name in
            Button {
              edit(game.id, game.displayTitle, name)
            } label: {
              let title = name.isEmpty ? "Ungrouped" : name
              if game.groupName == name {
                Label(title, systemImage: "checkmark")
              } else {
                Text(title)
              }
            }
          }
        }
        Divider()
        Button(role: .destructive) { deleting = game } label: {
          Label("Delete…", systemImage: "trash")
        }
      } label: {
        Image(systemName: "ellipsis.circle").frame(width: 26, height: 28)
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Actions for \(game.displayTitle)").help(
          "Rename, group or delete this case")
    }
    .onHover { inside in hovered = inside ? game.id : nil }
    .id(game.id)
  }
}

struct GroupPages: View {
  @State var plan: ImportPlan
  let save: (ImportPlan) -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Which photos go together?").font(.title2.bold())
      Text("Give pages of the same puzzle the same case number.")
        .font(.callout).foregroundStyle(.secondary)
      HStack {
        Button("One case") { plan.groups = Array(repeating: 0, count: plan.pages.count) }
        Button("One per photo") { plan.groups = Array(plan.pages.indices) }
      }
      Divider()
      ScrollView {
        LazyVStack(spacing: 12) {
          ForEach(plan.pages.indices, id: \.self) { i in
            let page = plan.pages[i]
            HStack {
              ImportThumbnail(data: page.photo)
              VStack(alignment: .leading) {
                Text(page.title.isEmpty ? "Photo \(i + 1)" : page.title).font(.headline)
                if !page.people.isEmpty {
                  Text(page.people.prefix(3).map(\.name).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
                }
                if !page.boards.isEmpty {
                  Text(page.boards.map { "\($0.rows)×\($0.cols)" }.joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
                }
              }
              Spacer()
              Picker("Photo \(i + 1)", selection: $plan.groups[i]) {
                ForEach(plan.pages.indices, id: \.self) { group in
                  Text("Case \(group + 1)").tag(group)
                }
              }.labelsHidden().fixedSize()
            }
          }
        }
      }
      Divider()
      HStack {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        let count = Set(plan.groups).count
        Button(count == 1 ? "Import 1 Case" : "Import \(count) Cases") { save(plan) }
          .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
      }
    }.padding(20)
      #if os(macOS)
        .frame(width: 484, height: min(590, 220 + CGFloat(plan.pages.count) * 90))
      #endif
  }
}

private struct ImportThumbnail: View {
  let data: Data
  @State private var preview: CGImage?
  var body: some View {
    Group {
      if let preview {
        Image(decorative: preview, scale: 1).resizable().scaledToFit()
      } else {
        Image(systemName: "photo")
      }
    }.frame(width: 82, height: 74)
      .task {
        let bytes = data
        preview = await Task.detached {
          guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else {
            return nil as CGImage?
          }
          return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceThumbnailMaxPixelSize: 200,
            ] as CFDictionary)
        }.value
      }
  }
}

struct CheckClues: View {
  let folder: URL
  let game: Puzzle
  let apply: (ClueEdits) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var review: ClueReview?
  @State private var scanned: [ClueCheck]?
  @State private var edits = ClueEdits()
  @State private var addingPerson = false
  private enum Section { case flagged, all, rules }
  @State private var section = Section.all

  private var checks: [ClueCheck] {
    review?.checks ?? scanned ?? game.people.map { ClueCheck(person: $0, reason: $0.clueIssue) }
  }

  private var roster: [Person] {
    (game.people + edits.additions).sorted { $0.key < $1.key }
  }

  private func missingTraits(_ text: String) -> Bool {
    !PortraitReview.isMatching(game) && PortraitReview.traits(text).contains { trait in
      roster.contains { (edits.portraits[$0.id] ?? $0.portraitTraits)?[trait.rawValue] == nil }
    }
  }

  var body: some View {
    let flagged = checks.filter { $0.flagged || missingTraits(edits.clues[$0.id] ?? $0.person.clue) }
    VStack(spacing: 0) {
      HStack {
        Text("Review Clues").font(.headline)
        Spacer()
        if edits.count > 0 {
          Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        }
        Button(edits.count == 0 ? "Done" : "Save Changes (\(edits.count))") {
          if edits.count > 0 { apply(edits) }
          dismiss()
        }.buttonStyle(.borderedProminent).disabled(!edits.valid)
      }.padding()
      Picker("Show", selection: $section) {
        Text("All (\(game.people.count + edits.additions.count))").tag(Section.all)
        if !flagged.isEmpty { Text("Needs Review (\(flagged.count))").tag(Section.flagged) }
        Text(missingTraits(edits.rules ?? game.rules) ? "Case Rules •" : "Case Rules").tag(Section.rules)
      }.pickerStyle(.segmented).labelsHidden().padding(.horizontal).padding(.bottom, 10)
      Divider()
      ScrollView {
        if section == .rules {
          caseRules.padding()
        } else {
          LazyVStack(alignment: .leading, spacing: 14) {
            Button("Add Person", systemImage: "person.badge.plus") { addingPerson = true }
              .disabled(game.people.count + edits.additions.count >= keys.count || game.trial != nil)
              .sheet(isPresented: $addingPerson) {
                AddPerson(people: game.people + edits.additions) { person in
                  edits.additions.append(person)
                  section = .all
                }
              }
            if section == .all {
              ForEach(edits.additions) { person in
                card(ClueCheck(person: person, reason: nil))
                Divider()
              }
            }
            if review == nil && !game.pages.isEmpty {
              ProgressView("Comparing printed cards…").controlSize(.small)
            }
            ForEach(section == .flagged ? flagged : checks) { check in
              card(check)
              Divider()
            }
          }.padding()
        }
      }.id(section)
    }
    #if os(macOS)
      .frame(width: 600, height: 620)
    #endif
    .interactiveDismissDisabled(edits.count > 0)
    .task {
      guard !game.pages.isEmpty else { return }
      review = try? await ClueReview.run(game, in: folder) { scanned = $0 }
    }
  }

  private var caseRules: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Clues for the whole case").font(.headline)
        Spacer()
        if edits.rules != nil { Button("Revert") { edits.rules = nil } }
      }
      Text("Add or correct the printed rules, one per line. Casebook shows them above People. Check any wording the app can’t verify against the page.")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      TextField("Case rules", text: Binding(
        get: { edits.rules ?? game.rules },
        set: { edits.rules = $0 == game.rules ? nil : $0 }), axis: .vertical)
        .lineLimit(6...).textFieldStyle(.roundedBorder)
      portraitFields(edits.rules ?? game.rules)
    }
  }

  private func field(_ path: WritableKeyPath<ClueEdits, [UUID: String]>, _ id: UUID,
                     _ original: String) -> Binding<String> {
    Binding(get: { edits[keyPath: path][id] ?? original },
            set: { edits[keyPath: path][id] = $0 == original ? nil : $0 })
  }

  private func card(_ check: ClueCheck) -> some View {
    let person = check.person
    let id = person.id
    let roles = ["Noble", "Knight", "Villager", "Penguin"]
    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(person.key).font(.headline).foregroundStyle(teal)
        TextField("Name", text: field(\.names, id, person.name)).textFieldStyle(.roundedBorder)
        Picker("Role", selection: field(\.roles, id, person.role)) {
          Text("No role").tag("")
          ForEach(roles, id: \.self) { Text($0).tag($0) }
          if !person.role.isEmpty && !roles.contains(person.role) {
            Text(person.role).tag(person.role)
          }
        }.labelsHidden().pickerStyle(.menu).fixedSize()
        if edits.names[id] != nil || edits.roles[id] != nil || edits.clues[id] != nil {
          Button("Revert") {
            edits.names[id] = nil
            edits.roles[id] = nil
            edits.clues[id] = nil
          }
        }
      }
      if let reason = check.reason { Text(reason).font(.caption.bold()).foregroundStyle(.secondary) }
      HStack {
        if let image = check.portrait {
          Image(decorative: image, scale: 1).resizable().scaledToFit().frame(width: 86, height: 92)
        }
        if let crop = check.crop {
          Image(decorative: crop, scale: 1).resizable().scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: 110, alignment: .leading)
        }
      }
      TextField("Clue", text: field(\.clues, id, person.clue), axis: .vertical)
        .textFieldStyle(.roundedBorder)
      portraitFields(edits.clues[id] ?? person.clue)
      if let reading = check.reading, edits.clues[id] == nil {
        HStack {
          Text("“\(reading)”").font(.callout).fixedSize(horizontal: false, vertical: true)
          Spacer()
          Button("Use Suggestion") { edits.clues[id] = reading }.buttonStyle(.bordered)
        }.padding(10).background(teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
      }
    }
  }
  @ViewBuilder private func portraitFields(_ text: String) -> some View {
    if !PortraitReview.isMatching(game) {
      ForEach(PortraitReview.traits(text)) { trait in
        PortraitChoices(trait: trait, people: roster, cards: checks, edits: $edits)
      }
    }
  }
}

private struct PortraitChoices: View {
  let trait: PortraitReview.Trait
  let people: [Person]
  let cards: [ClueCheck]
  @Binding var edits: ClueEdits

  private func value(_ p: Person) -> Bool? {
    (edits.portraits[p.id] ?? p.portraitTraits)?[trait.rawValue]
  }
  private func set(_ p: Person, _ state: Bool?) {
    var fields = edits.portraits[p.id] ?? p.portraitTraits ?? [:]
    fields[trait.rawValue] = state
    edits.portraits[p.id] = fields == (p.portraitTraits ?? [:]) ? nil : fields
  }

  var body: some View {
    let pending = people.filter { value($0) == nil }
    VStack(alignment: .leading, spacing: 10) {
      Text(trait.question).font(.headline)
      Text(pending.isEmpty ? "All portraits reviewed." : "Select everyone who matches, then mark the rest No. \(pending.count) unchecked.")
        .font(.callout).foregroundStyle(.secondary)
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 10)], spacing: 12) {
        ForEach(people) { p in
          VStack(spacing: 5) {
            Button { set(p, value(p) != true) } label: {
              VStack(spacing: 4) {
                Group {
                  if let image = cards.first(where: { $0.id == p.id })?.portrait {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                  } else {
                    Image(systemName: "person.crop.square.dashed").font(.largeTitle).foregroundStyle(.secondary)
                  }
                }.frame(height: 92)
                Text("\(p.key) · \(edits.names[p.id] ?? p.name)").font(.callout.bold()).lineLimit(1).minimumScaleFactor(0.7)
              }.frame(maxWidth: .infinity).padding(4)
                .background(value(p) == true ? teal.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain)
            Picker("\(p.name) · \(trait.rawValue)", selection: Binding<Bool?>(get: { value(p) }, set: { set(p, $0) })) {
              Text("?").tag(nil as Bool?)
              Text("Yes").tag(true as Bool?)
              Text("No").tag(false as Bool?)
            }.labelsHidden().pickerStyle(.segmented).controlSize(.small)
          }
        }
      }
      Button("Mark remaining No") { for person in pending { set(person, false) } }
        .disabled(pending.isEmpty)
    }.padding(10).background(teal.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
  }
}

private struct CaseDetails: View {
  let puzzle: Puzzle
  let groups: [String]
  let save: (UUID, String, String) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var title: String
  @State private var group: String

  init(puzzle: Puzzle, groups: [String], save: @escaping (UUID, String, String) -> Void) {
    self.puzzle = puzzle
    self.groups = groups
    self.save = save
    _title = State(initialValue: puzzle.displayTitle)
    _group = State(initialValue: puzzle.groupName)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Edit Case").font(.headline)
      Text("Puzzle name").font(.callout)
      TextField("Puzzle name", text: $title)
      Text("Group").font(.callout)
      HStack {
        TextField("Ungrouped", text: $group)
        Menu("Choose…") {
          ForEach(groups, id: \.self) { name in Button(name) { group = name } }
          Divider()
          Button("Ungrouped") { group = "" }
        }.fixedSize()
      }
      Text("Choose a group, type a new name or leave it blank.").font(.caption).foregroundStyle(
        .secondary)
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Save") {
          save(puzzle.id, title, group)
          dismiss()
        }.keyboardShortcut(.defaultAction)
          .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }.padding(.top, 6)
    }.textFieldStyle(.roundedBorder).padding(20)
      #if os(macOS)
        .frame(width: 380)
      #endif
  }
}

struct AddPerson: View {
  let people: [Person]
  let add: (Person) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var clue = ""
  @State private var role = ""
  @State private var victim = false
  @State private var letter = ""

  private var available: [String] { keys.filter { key in !people.contains { $0.key == key } } }
  private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var suggested: String {
    let initial = victim ? "V" : trimmed.prefix(1).uppercased()
    return available.contains(initial) ? initial : available.first ?? ""
  }
  var body: some View {
    NavigationStack {
      Form {
        TextField("Name", text: $name)
        Picker("Letter", selection: $letter) {
          Text("Automatic (\(suggested))").tag("")
          ForEach(available, id: \.self) { Text($0).tag($0) }
        }
        if !people.contains(where: { $0.victim == true }) { Toggle("Victim", isOn: $victim) }
        TextField("Role (optional)", text: $role)
        TextField("Printed clue", text: $clue, axis: .vertical).lineLimit(3...8)
      }.formStyle(.grouped).navigationTitle("Add Person")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Add") {
            add(Person(key: letter.isEmpty ? suggested : letter, name: trimmed,
              clue: clue.trimmingCharacters(in: .whitespacesAndNewlines),
              role: role.trimmingCharacters(in: .whitespacesAndNewlines), victim: victim))
            dismiss()
          }.disabled(trimmed.isEmpty || available.isEmpty ||
            people.contains { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame })
        }
      }
    }
    #if os(macOS)
      .frame(width: 420, height: 360)
    #endif
  }
}
