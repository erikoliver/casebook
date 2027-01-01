// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

private let trialBlue = Color(red: 0.08, green: 0.24, blue: 0.68)

private extension TaskNote {
  func title(in rules: CaseRules) -> String {
    if let feature { return rules.taskNames[feature] ?? feature.label }
    return self == .anyRole ? "Any role" : "No role"
  }
}

private struct RoleIcon: View {
  let mark: TaskNote?
  let tasks: Set<Feature>
  let names: [Feature: String]
  let conflict: Bool
  var compact = false

  var body: some View {
    let side: CGFloat = compact ? 18 : 28
    let icons = Feature.tasks.filter(tasks.contains).prefix(4)
    ZStack {
      if mark == .anyRole && icons.count > 1 {
        ForEach(Array(icons.enumerated()), id: \.offset) { index, task in
          let centered = icons.count == 3 && index == 2
          MapSymbol(item: task, title: names[task]).frame(width: side * 0.42, height: side * 0.42)
            .font(.system(size: side * 0.39, weight: .bold))
            .foregroundStyle(conflict ? Color.red : task.tint)
            .offset(x: centered ? 0 : (index.isMultiple(of: 2) ? -side : side) * 0.25,
                    y: icons.count == 2 ? 0 : (index < 2 ? -side : side) * 0.23)
        }
      } else if let f = mark?.feature, GenreSymbol(names[f]) != nil {
        MapSymbol(item: f, title: names[f]).frame(width: side * 0.8, height: side * 0.8)
      } else {
        let fallback = mark == nil ? "questionmark.circle" : (mark == .anyRole ? "asterisk.circle" : "nosign")
        Image(systemName: mark?.feature?.icon ?? fallback)
          .font(.system(size: compact ? 11 : 17, weight: .medium))
          .foregroundStyle(conflict ? Color.red : (mark?.feature?.tint ?? ink.opacity(mark == nil ? 0.55 : 1)))
      }
    }
    .frame(width: side, height: side)
    .background(conflict ? Color.red.opacity(0.1) : Color.clear, in: Circle())
    .overlay { if conflict { Circle().stroke(Color.red, lineWidth: 1.5) } }
  }
}

// Native macOS menus replace custom labels with a template image.
private struct RoleOptions<Label: View, Options: View>: View {
  let icon: Label
  let savedNote: TaskNote?
  @ViewBuilder let options: () -> Options
  @State private var showing = false

  var body: some View {
    Button { showing = true } label: { icon }
      .buttonStyle(.plain)
      .onChange(of: savedNote) { _, _ in showing = false }
      .popover(isPresented: $showing) {
        VStack(alignment: .leading, spacing: 10) { options() }
          .buttonStyle(.borderless)
          .padding()
          .presentationCompactAdaptation(.popover)
      }
  }
}

private struct RankSlot: View {
  let rank: Int
  let person: Person?
  let fixed: Bool
  let choices: [Person]
  let assign: (String?) -> Void
  @State private var showing = false

  var body: some View {
    Button { showing = true } label: {
      VStack(spacing: 2) {
        HStack(spacing: 3) {
          Text("#\(rank)")
          if fixed { Image(systemName: "lock.fill") }
        }.font(.caption.bold())
        Text(person?.name ?? "—").lineLimit(1).minimumScaleFactor(0.6)
      }.frame(minWidth: 40, maxWidth: 86, minHeight: 44)
        .foregroundStyle(fixed ? ink : teal)
        .background(teal.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(fixed)
      .accessibilityLabel("Rank \(rank), \(person?.name ?? "unassigned")")
      .popover(isPresented: $showing) {
        ScrollView {
          VStack(spacing: 4) {
            Text("Rank \(rank)").font(.headline)
            if person != nil {
              Button("Clear rank") { showing = false; assign(nil) }.frame(minHeight: 36)
            }
            ForEach(choices) { p in
              Button { showing = false; assign(p.key) } label: {
                Text(p.name).frame(maxWidth: .infinity, minHeight: 40).contentShape(Rectangle())
              }
            }
          }.buttonStyle(.borderless).padding(10)
        }.frame(width: 180, height: min(340, 92 + CGFloat(choices.count) * 44))
          .presentationCompactAdaptation(.popover)
      }
  }
}

enum PhotoSource { case camera, photos, files }

struct PhotoSources: View {
  let choose: (PhotoSource) -> Void
  var body: some View {
    Button("Photos…", systemImage: "photo.on.rectangle") { choose(.photos) }
    Button("Image Files…", systemImage: "folder") { choose(.files) }
    #if os(iOS)
      if UIImagePickerController.isSourceTypeAvailable(.camera) {
        Button("Camera", systemImage: "camera") { choose(.camera) }
      }
    #endif
  }
}

extension Workspace {
  func chooseSource(_ source: PhotoSource, adding: Bool) {
    append = adding
    switch source {
    case .camera: panel = .camera
    case .photos: picker = true
    case .files: files = true
    }
  }
  func sources(_ adding: Bool) -> some View {
    PhotoSources { chooseSource($0, adding: adding) }
  }
  private func stepButton(_ puzzle: Puzzle?, forward: Bool, compact: Bool) -> some View {
    let label = forward ? "Next puzzle" : "Previous puzzle"
    return Button {
      if let puzzle { openCase(puzzle) }
    } label: {
      Image(systemName: forward ? "chevron.forward" : "chevron.backward")
        .font(.headline).frame(width: compact ? 44 : 34, height: 44).contentShape(Rectangle())
    }
    .disabled(puzzle == nil)
    .opacity(puzzle == nil ? 0.3 : 1)
    .accessibilityLabel(label)
    .accessibilityHint(puzzle?.displayTitle ?? "")
    .help(puzzle.map { label + " · " + $0.displayTitle } ?? label)
  }

  var header: some View {
    GeometryReader { geometry in
      let compact = geometry.size.width < 620
      HStack(spacing: compact ? 0 : 10) {
        if !showingCases {
          Button { showingCases = true } label: {
            HStack(spacing: 6) {
              Image(systemName: "sidebar.left")
              if !compact { Text("Cases") }
            }.font(.headline)
              .padding(.horizontal, compact ? 0 : 12)
              .frame(minWidth: 44, minHeight: compact ? 44 : 36)
              .foregroundStyle(teal).background(teal.opacity(compact ? 0 : 0.1), in: Capsule())
              .contentShape(Rectangle())
          }.fixedSize().keyboardShortcut("o", modifiers: .command)
            .accessibilityLabel("Cases").help("Show cases")
        }
        if !game.isEmptyCase {
          if caseList.saved.count > 1 {
            let pair = caseList.neighbors(of: game.id)
            HStack(spacing: 0) {
              stepButton(pair.previous, forward: false, compact: compact)
              stepButton(pair.next, forward: true, compact: compact)
            }.fixedSize().foregroundStyle(teal)
          }
          VStack(alignment: .leading, spacing: 1) {
            if !game.groupName.isEmpty {
              Text(game.groupName).font(.caption).foregroundStyle(teal).lineLimit(1)
            }
            Text(game.displayTitle).font(.system(compact ? .subheadline : .title3, design: .serif, weight: .bold))
              .lineLimit(compact ? 2 : 1).minimumScaleFactor(0.85)
          }
          if compact { Spacer(minLength: 0) }
        }
        if !compact || game.isEmptyCase { Spacer(minLength: 0) }
        ZStack {
          Button { showingKey.toggle() } label: {
            Image(systemName: "list.bullet.rectangle")
              .frame(width: compact ? 44 : 30, height: 44).contentShape(Rectangle())
          }.disabled(game.boards.isEmpty).accessibilityLabel("Map key")
            .popover(isPresented: $showingKey, arrowEdge: .bottom) { MapKey(game: game) }
        }.contentShape(Rectangle())
          .help(game.boards.isEmpty ? "Map key — open a puzzle to see its symbols" : "Show the map key and which squares can be occupied")
        if compact {
          Menu {
            if !game.pages.isEmpty {
              Button("Puzzle pages", systemImage: "doc.text.image") { panel = .reference }
            }
            Menu("Import", systemImage: "plus") { sources(false) }
          } label: {
            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44).contentShape(Rectangle())
          }.menuIndicator(.hidden).accessibilityLabel("Puzzle pages and import")
        } else {
          if !game.pages.isEmpty {
            Button { panel = .reference } label: {
              Image(systemName: "doc.text.image").frame(width: 30, height: 44).contentShape(Rectangle())
            }.help("View the straightened page, original photo and recognized text").accessibilityLabel("Puzzle pages")
          }
          Menu { sources(false) } label: {
            Label("Import", systemImage: "plus").font(.headline).padding(.horizontal, 10).padding(
              .vertical, 7
            ).background(teal, in: Capsule()).foregroundStyle(.white)
          }.menuStyle(.borderlessButton).fixedSize()
        }
      }.buttonStyle(.plain).padding(.horizontal, compact ? 4 : 16).frame(height: 58)
    }.frame(height: 58).background(.white)
  }
  var clues: some View {
    GeometryReader { g in
      VStack(spacing: 0) {
        let rules = game.interpretation
        if game.requiresPortraitMatching { PortraitNotice() }
        if !game.requiresPortraitMatching && (rules.hasDetails || !rules.conflicts(in: game).isEmpty) {
          HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 8) {
              if let label = rules.outlawLabel {
                Label(label, systemImage: "star.fill")
                  .font(.callout.bold()).foregroundStyle(.white)
                  .padding(.horizontal, 9).padding(.vertical, 4).background(ink, in: Capsule())
              }
              ViewThatFits(in: .vertical) {
                ruleDetails(rules).fixedSize(horizontal: false, vertical: true)
                ScrollView { ruleDetails(rules) }
              }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !game.rules.isEmpty {
              Button {
                showingSource.toggle()
              } label: {
                Image(systemName: "info.circle").font(.title3).frame(width: 28, height: 24)
              }.buttonStyle(.plain).foregroundStyle(teal).help("Source wording")
                .accessibilityLabel("Source wording")
                .popover(isPresented: $showingSource) {
                  VStack(alignment: .leading, spacing: 10) {
                    HStack {
                      Text("Source wording").bold()
                      Spacer()
                      Button("Close", systemImage: "xmark.circle.fill") { showingSource = false }
                        .labelStyle(.iconOnly).buttonStyle(.plain).keyboardShortcut(.cancelAction)
                    }
                    ScrollView {
                      Text(game.rules).font(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                  }.padding().frame(idealWidth: 360, idealHeight: 280)
                    .presentationCompactAdaptation(.popover)
                }
            }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(12).background(
            Color.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 12)
          )
          .padding(.horizontal, 14).padding(.top, 10)
          .frame(maxHeight: g.size.height * 0.42, alignment: .top)
          .fixedSize(horizontal: false, vertical: true)
        }
        HStack {
          Text("PEOPLE").tracking(1.5).font(.caption.bold())
          Text("\(game.placed.count)/\(game.placementTarget) placed").font(.caption)
          Spacer()
          if !game.people.isEmpty {
            Button {
              reviewingClues = true
            } label: {
              Label("Review Clues", systemImage: "text.magnifyingglass")
            }.buttonStyle(.bordered).controlSize(.small)
          }
        }.foregroundStyle(teal).padding(.horizontal, 16).padding(.top, 12)
        peopleList
      }.background(ink.opacity(0.035))
        .sheet(isPresented: $reviewingClues, onDismiss: { active = true }) {
          CheckClues(folder: root, game: game, apply: applyClues)
        }
    }
  }
  private func ruleDetails(_ rules: CaseRules) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      if !rules.roleClues.isEmpty {
        Text("Match the roles to " + rules.unknownRoles.formatted(.list(type: .and)) + ".")
          .font(.headline).fixedSize(horizontal: false, vertical: true)
        ForEach(rules.roleClues, id: \.self) { clue in
          Text(clue + ".").font(.callout).fixedSize(horizontal: false, vertical: true)
        }
      }
      ForEach(rules.clues, id: \.self) { clue in
        Text(clue + ".").font(.headline).fixedSize(horizontal: false, vertical: true)
      }
      if !rules.tasks.isEmpty {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), alignment: .leading)], spacing: 6) {
          ForEach(Feature.tasks.filter { rules.tasks.contains($0) }, id: \.self) { task in
            HStack(spacing: 6) {
              MapSymbol(item: task, title: rules.taskNames[task]).frame(width: 20, height: 20)
              Text(rules.taskNames[task] ?? task.label)
              if let count = rules.totals[task] { Text("× \(count)") }
              else { Text("× ?").foregroundStyle(.orange).help("Check the printed task count.") }
            }.font(.callout.bold())
          }
        }
      }
      ForEach(rules.summary, id: \.self) { rule in
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          Text("•")
          Text(rule).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }.font(.callout)
      }
      ForEach(rules.conflicts(in: game), id: \.self) {
        Text($0).font(.callout.bold()).foregroundStyle(.red)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  private func glyphBadge(_ note: GlyphNote?, fixed: Bool, size: CGFloat) -> some View {
    Group {
      if let note, note != .neither {
        MapSymbol(item: note == .ra ? .ra : .anubis)
      } else {
        Image(systemName: note == nil ? "questionmark.circle" : "nosign")
          .font(.system(size: size * 0.72)).foregroundStyle(ink.opacity(note == nil ? 0.55 : 1))
      }
    }.frame(width: size, height: size)
      .background(.white, in: Circle())
      .overlay { if fixed { Circle().strokeBorder(teal, lineWidth: 1.5) } }
  }

  @ViewBuilder private func glyphButton(_ p: Person) -> some View {
    if let printed = p.printedGlyph {
      glyphBadge(printed, fixed: true, size: 28)
        .frame(width: 44, height: 44).help("From the clue · " + printed.title)
        .accessibilityLabel("\(p.name)’s clue specifies \(printed.title)")
    } else {
      let next = p.nextGlyphNote
      Button {
        guard let i = game.people.firstIndex(where: { $0.id == p.id }) else { return }
        remember()
        game.people[i].glyphNote = next
        active = true
      } label: {
        glyphBadge(p.glyphNote, fixed: false, size: 26)
          .frame(width: 44, height: 44).contentShape(Rectangle())
      }.buttonStyle(.plain)
        .help("\(p.name) · \(p.glyphNote?.title ?? "Unknown") → \(next?.title ?? "Unknown")")
        .accessibilityLabel("Glyph for \(p.name)").accessibilityValue(p.glyphNote?.title ?? "Unknown")
        .accessibilityHint("Change to \(next?.title ?? "Unknown")")
    }
  }

  private func decisionButton(_ person: Person, presence: Bool) -> some View {
    let (mark, fixed) = presence ? game.presenceMark(person) : (person.outlawMark, person.victim == true)
    let state = switch mark {
    case nil: "Unmarked"
    case true: presence ? "In puzzle" : "Outlaw"
    case false: presence ? "Out of puzzle" : "Not an outlaw"
    }
    let action = switch mark {
    case nil: presence ? "Mark \(person.name) as present" : "Mark \(person.name) as an outlaw"
    case true: fixed ? "\(person.name) is present" : presence ? "Rule out \(person.name)" : "Rule out \(person.name) as an outlaw"
    case false: fixed ? "The victim cannot be an outlaw" : "Clear \(person.name)’s note"
    }
    let icon = presence
      ? (mark == nil ? "person" : mark == true ? "person.fill.checkmark" : "person.fill.xmark")
      : (mark == nil ? "star" : mark == true ? "star.fill" : "star.slash")
    return Button {
      guard let i = game.people.firstIndex(where: { $0.id == person.id }) else { return }
      remember()
      if presence { game.cyclePresenceNote(i) } else { game.people[i].cycleOutlawNote() }
      active = true
    } label: {
      Image(systemName: icon)
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(mark == true ? Color.white : ink.opacity(mark == nil ? 0.56 : 1))
        .frame(width: 26, height: 26)
        .background(mark == true ? ink : Color.clear, in: Circle())
        .frame(width: 44, height: 44).contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(fixed).help(action)
      .accessibilityLabel(action).accessibilityValue(state)
  }

  private func cycleRole<Icon: View>(_ icon: Icon, person: Person, state: String,
                                     next: String, action: @escaping () -> Void) -> some View {
    Button(action: action) { icon }
      .buttonStyle(.plain).help("\(person.name) · \(state) → \(next)")
      .accessibilityLabel("Role for \(person.name)").accessibilityValue(state)
      .accessibilityHint("Change to \(next)")
  }

  private func taskButton(_ person: Person, rules: CaseRules) -> some View {
    let mark = rules.taskMark(for: person)
    let next = rules.nextTaskMark(for: person)
    let state = mark?.title(in: rules) ?? "Unknown"
    let automatic = rules.placedTasks[person.key]
    let nextName = next?.title(in: rules) ?? "Unknown"
    let fixed = rules.assignments[person.key] != nil
    let source = fixed ? " (from clue)" : (automatic != nil ? " (from square)" : "")
    func setNote(_ note: TaskNote?) {
      guard let i = game.people.firstIndex(where: { $0.id == person.id }) else { return }
      remember()
      game.people[i].taskNote = note
      active = true
    }
    let mismatch = rules.taskMismatches[person.key]
    let warning = mismatch.map { " · Expected \($0.title(in: rules)), square has \(automatic?.title(in: rules) ?? "No role")" } ?? ""
    let icon = RoleIcon(mark: mark, tasks: rules.tasks, names: rules.taskNames, conflict: mismatch != nil)
      .frame(width: 44, height: 44).contentShape(Rectangle())
    return Group {
      if let mismatch, game.pendingRoleChange(since: history.last, rules: rules) == person.key {
        RoleOptions(icon: icon, savedNote: person.taskNote) {
          Text("\(mismatch.title(in: rules)) → \(automatic?.title(in: rules) ?? "No role")").font(.headline)
          Button("Accept new role") { game.acceptPendingRole(since: history.last) }
          Button("Undo") { undo() }
        }
        .help("\(person.name) · \(state)\(source)\(warning)")
      } else if fixed || automatic != nil || game.placed.contains(person.key) {
        icon.help("\(person.name) · \(state)\(source)\(warning)")
      } else {
        cycleRole(icon, person: person, state: state, next: nextName) { setNote(next) }
      }
    }
    .accessibilityLabel("Role for \(person.name)").accessibilityValue(state + source + warning)
  }

  private func mysteryRoleIcon(_ person: Person, choices: [String]) -> some View {
    let index = person.mysteryRoleNote.flatMap { choices.firstIndex(of: $0) }
    return Image(systemName: index.map { String($0 + 1) + ".circle.fill" } ?? "questionmark.circle")
      .foregroundStyle(index == nil ? ink.opacity(0.55) : teal)
  }

  private func mysteryRoleButton(_ person: Person, choices: [String]) -> some View {
    let next = CaseRules.nextRole(person.mysteryRoleNote, in: choices)
    let icon = mysteryRoleIcon(person, choices: choices)
      .font(.system(size: 17, weight: .medium))
      .frame(width: 44, height: 44).contentShape(Rectangle())
    return cycleRole(icon, person: person, state: person.mysteryRoleNote ?? "Unknown",
                     next: next ?? "Unknown") {
      guard let i = game.people.firstIndex(where: { $0.id == person.id }) else { return }
      remember()
      game.people[i].mysteryRoleNote = next
      active = true
    }
  }

  private var peopleList: some View {
    let rules = game.interpretation
    let pool = game.suspectPool
    let portraits = GamerPortraits(game)
    let outlaws = rules.hasOutlaws
    let hints = PencilHints(game, rules: rules)
    return ScrollView {
      VStack(alignment: .leading, spacing: 9) {
        ForEach(game.people) { p in
          let active = p.key == selected
          let exhausted = hints.exhausted.contains(p.key)
          let lastPerson = hints.finalSquare?.key == p.key
          let mystery = p.mysteryHeading != nil && !rules.mysteryRoles.isEmpty
          let optional = pool.map { !$0.required.contains(p.key) } ?? false
          Button {
            togglePerson(p.key)
            showClues = false
          } label: {
            HStack(alignment: .top, spacing: 12) {
              Text(game.playKey(p.key)).font(.title3.bold()).frame(width: 34, height: 36).background(
                active ? teal : paper, in: RoundedRectangle(cornerRadius: 9)
              ).foregroundStyle(active ? Color.white : ink)
              VStack(alignment: .leading, spacing: 4) {
                HStack {
                  Text(game.clueName(p) + (p.victim == true ? " · Victim" : "")).bold().strikethrough(
                    p.struck || game.markedAbsent(p))
                  if let issue = p.clueIssue {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                      .help(issue).accessibilityLabel(issue)
                  }
                  if !p.role.isEmpty {
                    Text(CaseRules.object(p.role).flatMap { rules.taskNames[$0] } ?? p.role)
                      .font(.caption.bold()).foregroundStyle(teal)
                  }
                  Spacer()
                  if exhausted {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                      .help("All marked squares are ruled out").accessibilityLabel("All marked squares are ruled out")
                  } else if game.placed.contains(p.key) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(teal)
                  }
                }.padding(.trailing, (outlaws ? 31 : 0) + (rules.tasks.isEmpty ? 0 : (outlaws ? 44 : 31)) + (mystery || pool != nil ? 44 : 0) + (rules.glyphs.isEmpty ? 0 : 44))
                if let portraits, let letter = game.portraitLetters[p.key], let traits = portraits.traits[letter] {
                  if !traits.isEmpty {
                    Text(traits.sorted().joined(separator: " · ").capitalized).font(.caption.bold()).foregroundStyle(teal)
                  }
                  if portraits.mismatch(p, letter: letter) {
                    Label("Check portrait " + letter, systemImage: "exclamationmark.triangle.fill")
                      .font(.caption.bold()).foregroundStyle(.red)
                  }
                }
                if let pool, pool.required.contains(p.key) {
                  Text("Confirmed present").font(.caption.bold()).foregroundStyle(teal)
                } else if optional, let present = p.presenceNote {
                  Text(present ? "In puzzle" : "Out of puzzle").font(.caption.bold()).foregroundStyle(teal)
                }
                if let heading = p.printedRole {
                  Text(mystery ? (p.mysteryRoleNote ?? heading) : heading)
                    .font(.callout.bold()).foregroundStyle(teal)
                  Text(String(p.clue.dropFirst(heading.count)).trimmingCharacters(in: .whitespaces))
                    .fixedSize(horizontal: false, vertical: true).font(.callout)
                } else {
                  Text(p.clue).fixedSize(horizontal: false, vertical: true).font(.callout)
                }
              }
            }.padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
              if lastPerson {
                RoundedRectangle(cornerRadius: 12).fill(Color.yellow.opacity(0.2))
                  .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.orange, lineWidth: 3) }
                  .accessibilityLabel("Only person remaining with one square available")
              }
            }.overlay(
              RoundedRectangle(cornerRadius: 12).stroke(
                exhausted ? Color.red : (active ? teal : ink.opacity(0.09)), lineWidth: active || exhausted ? 2 : 1))
          }.buttonStyle(.plain)
          .accessibilityAddTraits(active ? .isSelected : [])
          .accessibilityHint(active ? "Tap again to deselect" : "Select this person")
          .contextMenu {
            Button("Toggle strike-through") {
              if let i = game.people.firstIndex(where: { $0.id == p.id }) {
                game.people[i].struck.toggle()
              }
            }
          }.overlay(alignment: .topTrailing) {
            HStack(spacing: 0) {
              if pool != nil { decisionButton(p, presence: true) }
              if !rules.glyphs.isEmpty { glyphButton(p) }
              if mystery { mysteryRoleButton(p, choices: rules.mysteryRoles) }
              if !rules.tasks.isEmpty { taskButton(p, rules: rules) }
              if outlaws { decisionButton(p, presence: false) }
            }
          }
        }
      }.padding(16)
    }
  }
  var compactClue: some View {
    let rules = game.interpretation
    let outlaws = rules.hasOutlaws
    let hints = PencilHints(game, rules: rules)
    return VStack(spacing: 6) {
      HStack {
        Button {
          showClues = true
        } label: {
          Image(systemName: "list.bullet.rectangle").font(.title2).frame(width: 38, height: 40)
        }.accessibilityLabel("All clues and rules").help("Show all clues and case rules")
        ScrollView(.horizontal, showsIndicators: false) {
          HStack {
            ForEach(game.people) { p in
              Button {
                togglePerson(p.key)
              } label: {
                Text(game.requiresPortraitMatching && game.playKey(p.key).isEmpty ? p.name : game.playKey(p.key)).lineLimit(1).minimumScaleFactor(0.5).bold().strikethrough(game.placed.contains(p.key) || game.markedAbsent(p)).frame(
                  width: 40, height: 40
                ).background(selected == p.key ? teal : Color.white, in: Circle()).foregroundStyle(
                  selected == p.key ? Color.white : ink)
                  .overlay {
                    if hints.exhausted.contains(p.key) {
                      Circle().strokeBorder(Color.red, lineWidth: 2)
                        .accessibilityLabel("All marked squares are ruled out")
                    } else if hints.finalSquare?.key == p.key {
                      Circle().strokeBorder(Color.orange, lineWidth: 3)
                        .accessibilityLabel("Only person remaining with one square available")
                    }
                  }
                  .overlay(alignment: .topTrailing) {
                    if !rules.glyphs.isEmpty, let glyph = p.printedGlyph ?? p.glyphNote {
                      glyphBadge(glyph, fixed: p.printedGlyph != nil, size: 18)
                        .accessibilityLabel(glyph.title)
                    } else if outlaws, let mark = p.outlawMark {
                      Image(systemName: mark ? "star.fill" : "star.slash").font(.caption2).foregroundStyle(.white)
                        .frame(width: 16, height: 16).background(ink, in: Circle())
                        .accessibilityLabel(mark ? "Outlaw" : "Not an outlaw")
                    } else if let mark = game.presenceMark(p).mark {
                      Image(systemName: mark ? "person.fill.checkmark" : "person.fill.xmark")
                        .font(.caption2).foregroundStyle(.white)
                        .frame(width: 16, height: 16).background(ink, in: Circle())
                        .accessibilityLabel(mark ? "In puzzle" : "Out of puzzle")
                    } else if let name = p.mysteryRoleNote, p.mysteryHeading != nil {
                      mysteryRoleIcon(p, choices: rules.mysteryRoles)
                        .background(.white, in: Circle()).accessibilityLabel(name)
                    } else if let task = rules.taskMark(for: p) {
                      let conflict = rules.taskMismatches[p.key] != nil
                      RoleIcon(mark: task, tasks: rules.tasks, names: rules.taskNames, conflict: conflict, compact: true)
                        .background(.white, in: Circle())
                        .accessibilityLabel(task.title(in: rules) + (conflict ? ", role conflict" : ""))
                    }
                  }
              }.accessibilityAddTraits(selected == p.key ? .isSelected : [])
                .accessibilityHint(selected == p.key ? "Tap again to deselect" : "Select this person")
            }
          }
        }
      }
      HStack(spacing: 4) {
        Button {
          showClues = true
        } label: {
          Text(person.map { "\(game.clueName($0))  \($0.role)  ·  \($0.clue)" } ?? "View people and case rules")
            .font(.callout).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
        }
        if !rules.glyphs.isEmpty, let person { glyphButton(person) }
      }
    }.buttonStyle(.plain).padding(.horizontal, 12).padding(.vertical, 6)
  }

  func panelForMap(_ index: Int, compact: Bool, sizing: BoardLayout) -> some View {
    Group {
      let map = game.displayBoard(index).forPlay
      let baseline = game.trial?.original(game.boards[index])
      let overlay = overlays[map.id]
      let drawingOpacity = overlay == nil ? 1 : gridOpacity
      let current = board == index
      let gutter = sizing.gutter
      let step = sizing.step
      let layout = RoomTagLayout(map, step: step)
      let placed = game.placements
      let width = step * CGFloat(map.cols)
      let height = step * CGFloat(map.rows)
      let rules = game.interpretation
      let hints = PencilHints(game, rules: rules)
      let openings = BoundaryClue.openingRings(game, selected: selected, on: map)
      let rings = ObjectConstraint.rings(game, selected: selected, on: map, rules: rules)
      let objectSpans = map.artworkSpans(parade: game.paradeFloats)
      let trucks = game.truckFronts(on: map)
      let factory = game.factoryColors(on: map)
      let carColors = game.raceColors(on: map).merging(factory) { _, color in color }
      let stoneBlock = game.usesStoneBlocks
      let covered = Set(objectSpans.flatMap(\.cells))
      ZStack {
        if let overlay {
          Image(decorative: overlay, scale: 1).resizable().frame(width: width, height: height)
        }
        // Blend the entire board background once so all squares reveal
        // the same amount of the source photo at each slider position.
        Canvas { context, size in
          context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(MapArtwork.paper))
          for i in map.cells.indices {
            let cell = map.cells[i]
            let rect = CGRect(
              x: CGFloat(i % map.cols) * step, y: CGFloat(i / map.cols) * step,
              width: step, height: step)
            if cell.feature == .outside {
              context.fill(Path(rect), with: .color(paper))
              continue
            }
            if rules.blocks(cell.feature) {
              context.fill(Path(rect), with: .color(blockedShade))
            }
            if cell.area == .noble {
              context.fill(Path(rect), with: .color(nobleShade))
            }
          }
        }.opacity(drawingOpacity).allowsHitTesting(false)
        ShipArt(board: map, frigate: Frigate(game)).opacity(drawingOpacity)
        FurnitureArt(board: map, openWater: rules.openWater)
          .opacity(drawingOpacity)
        ForEach(objectSpans.indices, id: \.self) { i in
          SpanArt(span: objectSpans[i], board: map, step: step, truckFronts: trucks, dragonBoats: game.rules.localizedCaseInsensitiveContains("dragon boat seats"), canalMules: game.rules.localizedCaseInsensitiveContains("mule can be occupied"), carColors: carColors).opacity(
            drawingOpacity)
        }
        ClueOutlines(board: map, marks: rings, spans: objectSpans, step: step, openWater: rules.openWater)
        ForEach(map.cats ?? [], id: \.self) { crossing in
          CatHalo(step: step).opacity(drawingOpacity)
            .position(x: CGFloat(crossing % map.cols) * step, y: CGFloat(crossing / map.cols) * step)
        }
        VStack(spacing: 0) {
          ForEach(0..<map.rows, id: \.self) { r in
            HStack(spacing: 0) {
              ForEach(0..<map.cols, id: \.self) { c in
                let i = r * map.cols + c
                let conflict = map.cells[i].placed.flatMap { rules.taskMismatches[$0] } != nil
                let mismatches = map.excludes(i) && map.cells[i].placed == nil ? Set<String>()
                  : hints.genderConflicts(in: map.cells[i], used: placed)
                Tile(
                  cell: map.cells[i], dim: map.excludes(i),
                  focus: keyboardCursor && current && i == focus,
                  used: placed, blocked: rules.blocks(map.cells[i].feature),
                  hasArtwork: covered.contains(i) || map.cells[i].feature.drawsFootprint(openWater: rules.openWater),
                  clearance: layout.insets[i],
                  size: step, drawingOpacity: drawingOpacity, genderConflicts: mismatches, hints: hints,
                  finalSquare: hints.isFinalSquare(on: map.id, at: i), roleConflict: conflict,
                  trial: baseline.map { TrialInk(original: $0.cells[i], wasDim: $0.excludes(i)) },
                  catAtTopLeft: map.cats?.contains(i) == true, taskNames: rules.taskNames,
                  jetAngle: map.jetDirection(i), raceColor: carColors[i],
                  openWater: rules.openWater, stoneBlock: stoneBlock, track: [.tracks, .conveyorBelt].contains(map.cells[i].feature) ? map.trackTile(at: i) : nil
                )
                .accessibilityLabel(
                  "Row \(r+1), column \(c+1), \(map.cells[i].area?.rawValue ?? "") \(carColors[i].map { $0.rawValue + " " } ?? "")\(map.cells[i].feature.rawValue)\(map.cells[i].orientationDescription)\(map.cells[i].carpetUnderneath == true ? " on carpet" : "") \(map.cells[i].corner.map { rules.taskNames[$0] ?? $0.label } ?? ""), \(map.cells[i].placed ?? map.cells[i].notes.joined())"
                )
                .accessibilityValue([markerDescription(map.cells[i], labels: game.markerGenders), rings[i]?.ring.label,
                  openings[.door].flatMap { map.cells[i].edges.values.contains(.door) ? $0.label : nil },
                  openings[.window].flatMap { map.cells[i].edges.values.contains(.window) ? $0.label : nil }]
                  .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". "))
                .accessibilityHint(!mismatches.isEmpty ? "Marker gender conflict" : conflict ? "Role conflict" : hints.isFinalSquare(on: map.id, at: i) ? "Last available square" : "")
                .overlay { if current && pulse == i { HoldRing() } }
              }
            }
          }
        }.overlay {
          gridOutline(map, step: step).stroke(MapArtwork.wall, style: StrokeStyle(lineWidth: max(2, step * 0.043), lineCap: .square))
            .opacity(drawingOpacity)
            .allowsHitTesting(false)
        }
        nobleOutline(map, step: step).stroke(
          nobleInk, style: StrokeStyle(lineWidth: max(3, step * 0.065), lineCap: .square)
        ).opacity(drawingOpacity).allowsHitTesting(false)
        ForEach(map.cats ?? [], id: \.self) { crossing in
          CatBadge(step: step)
            .opacity(drawingOpacity)
            .position(
              x: CGFloat(crossing % map.cols) * step, y: CGFloat(crossing / map.cols) * step
            )
            .accessibilityLabel(
              "Cat between rows \(crossing / map.cols) and \(crossing / map.cols + 1), columns \(crossing % map.cols) and \(crossing % map.cols + 1)"
            )
            .allowsHitTesting(false)
        }
        ForEach(layout.tags) { tag in
          if game.boards[index].labels?[tag.id].unknown != true {
            roomTag(tag, fontSize: layout.fontSize)
          }
        }
      }.frame(width: width, height: height)
        .overlay { MapOpenings(map: map, step: step, rings: openings).opacity(drawingOpacity) }
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0).onChanged { v in touch(v.location, step, on: index) }
            .onEnded {
              _ in if index == board { release() }
            }
        )
        #if os(macOS)
          .background(
            BoardClick(commandEnabled: person != nil) { point, exclusive in
              let x = Int(point.x / step)
              let y = Int(point.y / step)
              if x >= 0 && x < map.cols && y >= 0 && y < map.rows {
                guard origin == nil else { return }
                board = index
                modifiedClick(y * map.cols + x, exclusive: exclusive)
              }
            })
        #endif
        .overlay(alignment: .topLeading) {
          ZStack(alignment: .topLeading) {
            ForEach(0..<map.cols, id: \.self) { i in
              Text("C\(i+1)").foregroundStyle(ink.opacity(0.65))
                .frame(width: step, height: gutter).offset(x: CGFloat(i) * step, y: -gutter)
            }
            ForEach(0..<map.rows, id: \.self) { i in
              Text("R\(i+1)").foregroundStyle(ink.opacity(0.65))
                .lineLimit(1).minimumScaleFactor(0.65)
                .frame(width: gutter, height: step).offset(x: -gutter, y: CGFloat(i) * step)
            }
          }.font(
            .system(size: min(step * 0.38, compact ? 10 : 13), weight: .bold, design: .rounded)
          ).allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) {
          ForEach(layout.tags) { tag in
            if let original = game.boards[index].labels?[tag.id], original.unknown {
              RegionGuess(label: original, choices: game.regionChoices,
                used: (map.labels ?? []).compactMap(\.assignment), fontSize: layout.fontSize,
                frame: tag.frame) { name in
                  guard original.assignment != name else { return }
                  remember()
                  game.boards[index].labels?[tag.id].assignment = name
                }
                .position(x: tag.frame.midX, y: tag.frame.midY)
            }
          }
        }
        .padding(.bottom, map.labels?.isEmpty == false ? 10 : 0)
        .padding(.top, gutter + map.artworkHeadroom * step).padding(.leading, gutter).frame(
          maxWidth: .infinity, maxHeight: .infinity)
    }

  }
  func allMaps(compact: Bool) -> some View {
    GeometryReader { g in
      let layout = BoardLayout(boards: game.boards, size: g.size, compact: compact)
      ForEach(game.boards.indices, id: \.self) { index in
        let grid = game.boards[index]
        let slot = layout.frame(index)
        VStack(spacing: 0) {
          if game.boards.count > 1 {
            HStack(spacing: 4) {
              Text(grid.name)
              if let capacity = grid.capacity, capacity > 4 {
                Label("\(capacity)", systemImage: "person.fill")
                  .accessibilityLabel("Capacity \(capacity) people")
              } else if let capacity = grid.capacity {
                HStack(spacing: 0) {
                  ForEach(0..<capacity, id: \.self) { _ in Image(systemName: "person.fill") }
                }.font(.caption2).accessibilityElement(children: .ignore)
                  .accessibilityLabel("Capacity \(capacity) people")
              } else {
                Text("· \(grid.rows)×\(grid.cols)")
              }
            }.font(.caption.bold()).lineLimit(1)
              .minimumScaleFactor(0.65).foregroundStyle(index == board ? teal : ink).frame(
                height: layout.heading)
          }
          panelForMap(index, compact: compact, sizing: layout)
        }.frame(width: slot.width, height: slot.height).position(x: slot.midX, y: slot.midY)
      }
    }
    .padding(compact ? .top : .trailing, scratchMode == .compact ? 92 : 0)
    .overlay(alignment: .topTrailing) {
      if scratchMode != .hidden {
        ScratchGrid(puzzleID: game.id, focus: $scratchCell, compact: scratchMode == .compact) {
          if scratchMode == .editing {
            scratchCell = nil
            scratchMode = .compact
            active = true
          } else {
            scratchMode = .editing
          }
        }.id(game.id)
      }
    }
  }
  private func finishTrial(commit: Bool) {
    eraseTarget = nil
    game.finishTrial(commit: commit, history: &history)
    board = min(board, max(0, game.boards.count - 1))
    focus = 0
    keyboardCursor = false
    active = true
  }

  private var trialControls: some View {
    let running = game.trial != nil
    let color = running ? trialBlue : teal
    return HStack(spacing: 7) {
      HStack(spacing: 5) {
        if running { Circle().fill(trialBlue).frame(width: 7, height: 7) }
        Text("Trial mode").font(.callout.bold())
      }.foregroundStyle(color).padding(.leading, 2)
      Divider().frame(height: 16)
      Button("Start") {
        eraseTarget = nil
        game.startTrial(previous: history.last)
        active = true
      }.disabled(running).help("Try moves in blue from this point")
      Divider().frame(height: 16)
      Button("Rollback") { finishTrial(commit: false) }
        .disabled(!running).help("Discard trial changes and leave trial mode")
      Divider().frame(height: 16)
      Button("Commit") { finishTrial(commit: true) }
        .disabled(!running).help("Keep trial changes and leave trial mode")
    }
    .buttonStyle(.borderless).tint(color)
    .padding(.vertical, 4).padding(.horizontal, 7)
    .background(color.opacity(running ? 0.11 : 0.05), in: RoundedRectangle(cornerRadius: 7))
    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(color.opacity(running ? 0.6 : 0.22)) }
    .fixedSize()
    .accessibilityElement(children: .contain)
    .accessibilityLabel(running ? "Trial mode active" : "Trial mode")
  }

  private var trialAndUndo: some View {
    HStack {
      trialControls
      Button { undo() } label: {
        Image(systemName: "arrow.uturn.backward")
      }.disabled(!game.canUndo(history)).help("Undo").accessibilityLabel("Undo")
      Button {
        scratchMode = scratchMode == .hidden ? .editing : .hidden
        if scratchMode == .hidden { scratchCell = nil; active = true }
      } label: {
        Image(systemName: "square.and.pencil.circle").foregroundStyle(scratchMode == .hidden ? teal : .white)
          .frame(width: 26, height: 26)
          .background(scratchMode == .hidden ? teal.opacity(0.07) : teal, in: RoundedRectangle(cornerRadius: 6))
      }.buttonStyle(.plain).help(scratchMode == .hidden ? "Open scratch grid" : "Hide scratch grid")
        .accessibilityLabel(scratchMode == .hidden ? "Open scratch grid" : "Hide scratch grid")
    }
  }

  @ViewBuilder private func playTools(compact: Bool) -> some View {
    Text(
      game.boards.count == 1
        ? "\(map.rows) × \(map.cols)"
        : keyboardCursor
          ? "\(map.name)  ·  \(board + 1) of \(game.boards.count)"
          : "\(game.boards.count) grids"
    ).bold()
    if game.boards.count == 1, let capacity = map.capacity {
      Label("\(capacity)", systemImage: "person.fill")
        .help("Grid capacity").accessibilityLabel("Capacity \(capacity) people")
    }
    if map.uncertain == true && map.rows == map.cols && !map.hasMarks && game.trial == nil
    {
      Button("Check grid size") {
        guess = map.rows
        question = true
      }.buttonStyle(.borderless)
    }
    Spacer()
    HintButton(game: game, compact: compact, history: history, solutions: solved?.definition == game.solverInput ? solved?.solutions : nil)
    SolutionButton(game: game, compact: compact)
    let review = game.boards.firstIndex(where: { $0.needsObjectReview })
    Button {
      eraseTarget = nil
      if let review, !map.needsObjectReview { board = review }
      editingMap = true
    } label: {
      if review != nil {
        Label("Check objects", systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.orange)
      } else {
        Label("Edit Map", systemImage: "square.and.pencil")
      }
    }.fixedSize().help(review == nil
      ? "Correct region names, objects, boundaries and blocked squares"
      : "Few objects were recognized. Open Edit Map to compare the photo.")
  }

  private func prototypes(_ options: RoomPrototypes) -> some View {
    let selected = game.prototypeChoice
    return HStack(spacing: 8) {
      ForEach(options.layouts.indices, id: \.self) { index in
        let layout = options.layouts[index]
        let choice = selected == index ? nil : Optional(index)
        let conflict = options.cells.enumerated().contains { offset, cell in
          game.boards[0].cells[cell].placed != nil && game.interpretation.blocks(layout[offset])
        }
        Button {
          remember()
          game.choosePrototype(choice)
          active = true
        } label: {
          VStack(spacing: 2) {
            HStack(spacing: 2) {
              if selected == index { Image(systemName: "checkmark") }
              Text("P\(index + 1)").bold()
            }.font(.caption)
            Grid(horizontalSpacing: 1, verticalSpacing: 1) {
              ForEach(0..<3, id: \.self) { row in
                GridRow {
                  ForEach(0..<3, id: \.self) { column in
                    let item = layout[row*3+column]
                    ZStack {
                      Color.white
                      if item != .floor { MapSymbol(item: item).padding(1).foregroundStyle(ink) }
                    }.frame(width: 16, height: 16)
                  }
                }
              }
            }.background(ink.opacity(0.35)).overlay { Rectangle().stroke(ink.opacity(0.5)) }
          }.padding(5).foregroundStyle(selected == index ? .white : teal)
            .background(selected == index ? teal : ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).disabled(conflict && choice != nil)
          .accessibilityLabel("Prototype \(index + 1), " + layout.map(\.label).joined(separator: ", "))
          .accessibilityAddTraits(selected == index ? .isSelected : [])
          .help(conflict ? "Move the person on the blocked square first" : "Try this layout in \(options.name)")
      }
    }
  }

  private func ranking(_ ranks: PlayerRanks) -> some View {
    HStack(spacing: 4) {
      ForEach(1...ranks.count, id: \.self) { rank in
        let fixed = ranks.known[rank]
        let person = game.people.first { fixed == nil ? $0.rankNote == rank : $0.key == fixed }
        RankSlot(rank: rank, person: person, fixed: fixed != nil,
                 choices: game.people.filter { ranks.accepts($0, at: rank) }) { key in
          assignRank(rank, to: key)
        }
      }
    }
  }

  private func assignRank(_ rank: Int, to key: String?) {
    remember()
    for i in game.people.indices {
      if game.people[i].rankNote == rank { game.people[i].rankNote = nil }
      if game.people[i].key == key { game.people[i].rankNote = rank }
    }
    active = true
  }

  // This second grid is a view onto the sea, not six extra places.
  private func frigatePanel(_ ship: Frigate, compact: Bool) -> some View {
    let start = game.frigateOrigin
    let step = min(compact ? CGFloat(32) : 42, 160 / CGFloat(ship.width), 96 / CGFloat(ship.height))
    let sea = game.boards[0]
    return HStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Ghost Frigate").font(.headline)
        Menu {
          ForEach(ship.origins, id: \.self) { origin in
            Button(ship.label(origin)) {
              remember()
              game.moveFrigate(to: origin)
              active = true
            }
          }
          if game.frigateOrigin != nil {
            Button("Remove frigate") {
              remember()
              game.moveFrigate(to: nil)
              active = true
            }
          }
        } label: {
          Label(game.frigateOrigin.map { ship.label($0) } ?? "Choose position", systemImage: "ferry")
        }
        if start == nil {
          Text("Choose the top-left square on the water.").font(.caption).foregroundStyle(.secondary)
        }
      }
      Grid(horizontalSpacing: 0, verticalSpacing: 0) {
        ForEach(0..<ship.height, id: \.self) { row in
          GridRow {
            ForEach(0..<ship.width, id: \.self) { column in
              ZStack {
                Rectangle().strokeBorder(ink.opacity(0.32), lineWidth: 0.6)
                if let start {
                  let i = start + row * ship.cols + column
                  Tile(cell: sea.cells[i], dim: sea.excludes(i), focus: keyboardCursor && focus == i,
                    used: game.placed, blocked: false, hasArtwork: true, clearance: .init(),
                    size: step, drawingOpacity: 1)
                    .accessibilityLabel("Deck row \(row + 1), column \(column + 1), map R\(i / ship.cols + 1)C\(i % ship.cols + 1)")
                    .accessibilityValue(sea.cells[i].placed ?? sea.cells[i].notes.joined())
                  if pulse == i { HoldRing() }
                }
              }.frame(width: step, height: step)
            }
          }
        }
      }
      .background {
        ShipArt(board: sea, preview: CGSize(width: ship.width, height: ship.height))
      }
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0).onChanged { value in
        guard let start, value.location.x >= 0, value.location.y >= 0,
          value.location.x < CGFloat(ship.width) * step, value.location.y < CGFloat(ship.height) * step else { return }
        let point = CGPoint(x: CGFloat(start % ship.cols) * step + value.location.x,
                            y: CGFloat(start / ship.cols) * step + value.location.y)
        touch(point, step, on: 0)
      }.onEnded { _ in if start != nil { release() } })
    }
  }

  func play(compact: Bool) -> some View {
    VStack(spacing: 10) {
      ViewThatFits(in: .horizontal) {
        HStack {
          playTools(compact: compact)
          trialAndUndo
        }
        VStack(spacing: 5) {
          HStack { playTools(compact: true) }
          HStack { Spacer(minLength: 0); trialAndUndo.font(.caption) }
        }
      }
      CaseHints(game: game, compact: compact)
      if let ship = Frigate(game) { frigatePanel(ship, compact: compact) }
      if let options = RoomPrototypes(game) { prototypes(options) }
      if let ranks = PlayerRanks(game) { ranking(ranks) }
      if game.requiresPortraitMatching {
        GeometryReader { space in
          let size = space.size
          let beside = size.width >= 600 && size.width > size.height * 0.96
          let layout = beside ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 6))
          let width = beside ? min(132, size.width * 0.115) : min(104, size.width * 0.28)
          let height = size.height * (beside ? 0.95 : 0.52)
          let tileHeight = min(ceil(width * 0.82) + 48, max(76, floor((height - 8) / 3)))
          layout {
            PortraitMatrix(game: game, folder: root, tileWidth: width, tileHeight: tileHeight) { letter, key in
              remember()
              game.matchPortrait(letter, to: key)
              if let key { selected = key }
              active = true
            }.id(game.id)
            allMaps(compact: compact)
          }.frame(width: size.width, height: size.height)
        }
      } else {
        allMaps(compact: compact)
      }
      if game.boards.contains(where: { $0.page != nil && $0.corners.count == 4 }) {
        HStack {
          Image(systemName: "photo").help("Original photo")
          Slider(value: $gridOpacity, in: 0...1).accessibilityLabel("Grid opacity")
          Image(systemName: "square.grid.3x3").help("Drawn grid")
        }.frame(maxWidth: 370)
      }
      Group {
        HStack(spacing: 7) {
          ForEach(symbols + [nobodyElseTool, exclusionTool, "Erase"], id: \.self) { t in
            let select = {
              eraseTarget = nil
              active = true
              selected = t
            }
            let label =
              VStack(spacing: 1) {
                Group {
                  if t == "Erase" {
                    Image(systemName: "eraser.fill")
                  } else if t == nobodyElseTool {
                    Image(systemName: "nosign").foregroundStyle(.black)
                  } else {
                    markerText(t, gender: game.markerGenders[t], size: 16)
                      .foregroundStyle(noteColor(t)).strikethrough(game.placements.contains(t))
                      .lineLimit(1).minimumScaleFactor(0.7)
                  }
                }
                if !compact {
                  Text(t == "Erase" ? "0" : t == nobodyElseTool ? "5" : symbols.firstIndex(of: t).map { String($0 + 1) } ?? "−")
                    .font(.caption2).foregroundStyle(.secondary)
                }
              }
              .font(.title3.bold()).frame(maxWidth: 60, minHeight: 42).background(
                .white, in: RoundedRectangle(cornerRadius: 10)
              ).overlay(
                RoundedRectangle(cornerRadius: 10).stroke(
                  selected == t ? teal : ink.opacity(0.1), lineWidth: 2))
            let tool = Button(action: select) { label }
            if t == "Erase" {
              eraser(tool, grid: map)
            } else if t == nobodyElseTool {
              tool.accessibilityLabel("Nobody else").help("Nobody else (5) · Only the marked person can use this square")
            } else if let index = symbols.firstIndex(of: t) {
              MarkerTool(label: label, number: index + 1, gender: game.markerGenders[t], select: select) { gender in
                select()
                guard game.markerGenders[t] != gender else { return }
                remember()
                game.markerGenders[t] = gender
              }.id(game.id)
            } else {
              tool.help("Exclude a square (−)")
            }
          }
        }.buttonStyle(.plain)
      }
      if eraseCountdown && eraseTarget == map.id {
        Text("Clearing \(map.name)… Move away to cancel").font(.caption.bold()).foregroundStyle(
          .red)
      } else {
        #if os(macOS)
          Text("Click to note  ·  Hold to place  ·  ⌘-click for nobody else").font(.caption).foregroundStyle(.secondary)
        #else
          Text("Tap to note  ·  Double-tap for ×  ·  Hold to place").font(.caption).foregroundStyle(.secondary)
        #endif
      }
    }.padding(compact ? 10 : 22)
  }

  private func eraser(_ button: some View, grid: MapBoard) -> some View {
    button
      .accessibilityLabel("Eraser")
      .accessibilityAction(named: "Clear active grid") { clearGrid(grid.id) }
      .overlay {
        if eraseCountdown && eraseTarget == grid.id {
          HoldRing(seconds: 0.5, color: .red).frame(width: 44, height: 44)
        }
      }
      .onHover { inside in
        eraseCountdown = false
        eraseTarget =
          inside && grid.hasMarks && origin == nil && scenePhase == .active ? grid.id : nil
      }
      .onChange(of: grid.id) { eraseTarget = nil }
      .onChange(of: scenePhase) { eraseTarget = nil }
      .onDisappear { eraseTarget = nil }
      .task(id: eraseTarget) {
        guard eraseTarget == grid.id else { return }
        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        guard !Task.isCancelled, eraseTarget == grid.id else { return }
        eraseCountdown = true
        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        guard !Task.isCancelled, eraseTarget == grid.id else { return }
        clearGrid(grid.id)
      }
      #if os(iOS)
        .simultaneousGesture(
          LongPressGesture(minimumDuration: 1).onEnded { _ in clearGrid(grid.id) })
      #endif
      .help("Click to erase individual squares. Hover for one second to clear this grid.")
  }
}
private func markerText(_ key: String, gender: MarkerGender?, size: CGFloat) -> Text {
  guard let gender else { return Text(key) }
  let suffix = Text(gender.rawValue).font(.system(size: size * 0.65, weight: .bold))
    .baselineOffset(-size * 0.16)
  return Text("\(Text(key))\(suffix)")
}

private func markerDescription(_ cell: Square, labels: [String: MarkerGender]) -> String {
  let keys = cell.placed.map { [$0] } ?? cell.notes
  let descriptions = keys.compactMap { key in labels[key].map { "\(key) \($0.rawValue)" } }
  return ([cell.restrictionLabel] + descriptions).filter { !$0.isEmpty }.joined(separator: ", ")
}

private struct MarkerTool<Label: View>: View {
  let label: Label
  let number: Int
  let gender: MarkerGender?
  let select: () -> Void
  let assign: (MarkerGender?) -> Void
  @State private var showing = false

  var body: some View {
    label.contentShape(Rectangle())
      .gesture(LongPressGesture(minimumDuration: 0.45).exclusively(before: TapGesture()).onEnded { gesture in
        switch gesture {
        case .first: showing = true
        case .second: select()
        }
      })
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Marker \(number)")
      .accessibilityValue(gender?.rawValue ?? "Unassigned")
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { select() }
      .accessibilityAction(named: "Set marker gender") { showing = true }
      .help("Select marker \(number) · Hold to label it M or F")
      .popover(isPresented: $showing) {
        VStack(spacing: 10) {
          Text("Marker \(number)").font(.headline)
          HStack {
            ForEach(MarkerGender.allCases, id: \.self) { choice in
              Button(choice.rawValue) { showing = false; assign(choice) }
                .buttonStyle(.borderedProminent).tint(choice == gender ? teal : ink)
            }
            Button("Clear label") { showing = false; assign(nil) }
              .buttonStyle(.bordered).disabled(gender == nil)
          }
        }.padding().presentationCompactAdaptation(.popover)
      }
  }
}

func noteColor(_ t: String) -> Color {
  switch t {
  case "▲": return .red
  case "●": return .blue
  case "■": return .green
  case "★": return .orange
  default: return ink
  }
}
private struct RegionGuess: View {
  let label: AreaLabel
  let choices: [String]
  let used: [String]
  let fontSize: CGFloat
  let frame: CGRect
  let assign: (String?) -> Void
  @State private var showing = false
  @State private var draft = ""

  var body: some View {
    Button {
      draft = label.assignment ?? ""
      showing = true
    } label: {
      Text(label.assignment ?? label.text).font(.system(size: fontSize, weight: .bold, design: .rounded))
        .lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(.white).padding(.horizontal, 3)
        .frame(width: frame.width, height: frame.height)
        .background(teal, in: Capsule()).contentShape(Rectangle())
    }.buttonStyle(.plain).help("Assign a region name")
      .accessibilityLabel("Name region, " + (label.assignment ?? label.text))
      .popover(isPresented: $showing) {
        VStack(alignment: .leading, spacing: 12) {
          Text("Region name").font(.headline)
          ForEach(choices, id: \.self) { name in
            let taken = used.contains(name) && name != label.assignment
            Button {
              showing = false
              assign(name)
            } label: {
              HStack {
                Text(name)
                Spacer()
                if taken { Text("In use").font(.caption) }
                if name == label.assignment { Image(systemName: "checkmark") }
              }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(taken)
          }
          Divider()
          HStack {
            TextField("Other name", text: $draft).textFieldStyle(.roundedBorder)
            let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            Button("Set") { showing = false; assign(name) }
              .disabled(name.isEmpty || name.contains("?") || used.contains {
                CaseRules.normalized($0) == CaseRules.normalized(name)
              })
          }
          if label.assignment != nil {
            Button("Clear name") { showing = false; assign(nil) }
          }
        }.padding().frame(width: 245).presentationCompactAdaptation(.popover)
      }
  }
}

func roomTag(_ tag: RoomTagLayout.Tag, fontSize: CGFloat) -> some View {
  return HStack(spacing: 2) {
    if tag.noble { Image(systemName: "crown.fill").accessibilityLabel("Noble area") }
    Text(tag.label.text)
  }.font(.system(size: fontSize, weight: .bold, design: .rounded)).lineLimit(1)
    .minimumScaleFactor(0.5).foregroundStyle(.white).padding(.horizontal, 3)
    .frame(width: tag.frame.width, height: tag.frame.height)
    .background((tag.noble ? nobleInk : ink).opacity(0.96), in: Capsule())
    .position(x: tag.frame.midX, y: tag.frame.midY).allowsHitTesting(false)
}

let nobleShade = Color.purple.opacity(0.19)
let nobleInk = Color(red: 0.40, green: 0.20, blue: 0.54)

func gridOutline(_ map: MapBoard, step: CGFloat) -> Path {
  Path { path in
    for i in map.cells.indices where map.cells[i].feature != .outside {
      let x = CGFloat(i % map.cols) * step
      let y = CGFloat(i / map.cols) * step
      let corners = [CGPoint(x: x, y: y), CGPoint(x: x + step, y: y),
        CGPoint(x: x + step, y: y + step), CGPoint(x: x, y: y + step)]
      for side in 0..<4 where map.exposed(i, side) {
        path.move(to: corners[side])
        path.addLine(to: corners[(side + 1) % 4])
      }
    }
  }
}

func nobleOutline(_ map: MapBoard, step: CGFloat) -> Path {
  Path { path in
    for i in map.cells.indices where map.cells[i].area == .noble {
      let x = i % map.cols
      let y = i / map.cols
      let a = CGFloat(x) * step
      let b = CGFloat(y) * step
      let corners = [
        CGPoint(x: a, y: b), CGPoint(x: a + step, y: b),
        CGPoint(x: a + step, y: b + step), CGPoint(x: a, y: b + step),
      ]
      let boundary = [y == 0, x == map.cols - 1, y == map.rows - 1, x == 0]
      for (side, j) in [i - map.cols, i + 1, i + map.cols, i - 1].enumerated() {
        if boundary[side] || map.cells[j].area != .noble {
          path.move(to: corners[side])
          path.addLine(to: corners[(side + 1) % 4])
        }
      }
    }
  }
}

struct Tile: View {
  let cell: Square
  let dim: Bool
  let focus: Bool
  let used: Set<String>
  let blocked: Bool
  let hasArtwork: Bool
  let clearance: RoomTagLayout.Clearance
  let size: CGFloat
  let drawingOpacity: Double
  var genderConflicts = Set<String>()
  var hints = PencilHints()
  var finalSquare = false
  var roleConflict = false
  var trial: TrialInk?
  var catAtTopLeft = false
  var taskNames: [Feature: String] = [:]
  var jetAngle: Angle = .zero
  var raceColor: RaceColor?
  var openWater = false
  var stoneBlock = true
  var track: (curved: Bool, turns: Int)?
  private var symbolColor: Color {
    if let raceColor { return raceColor.paint }
    switch cell.feature {
    case .grass: return .green
    case .wineSpill: return .purple
    case .iceHole: return .blue
    default: return blocked ? ink.opacity(0.7) : teal.opacity(0.6)
    }
  }
  var body: some View {
    let notes = cell.notes.filter { !used.contains($0) }
    let cornerMarker = cell.corner != nil || catAtTopLeft || (cell.onlyPerson != nil && notes.count > 2)
    ZStack {
      // Track tiles meet at cell edges, outside the inset used for clue icons.
      if let track, let art = MapArtwork.images[cell.feature.rawValue + (track.curved ? "-turn" : "")] {
        Image(decorative: art, scale: 1).resizable().frame(width: size, height: size)
          .boardWash()
          .rotationEffect(.degrees(Double(track.turns) * 90))
          .opacity(drawingOpacity * (cell.hasPlayMarks || (dim && !blocked) ? 0.26 : 0.86))
      }
      if finalSquare {
        let highlight = RoundedRectangle(cornerRadius: size * 0.08)
        highlight.fill(Color.yellow.opacity(0.25))
          .overlay { highlight.strokeBorder(Color.orange, lineWidth: max(2, size * 0.035)) }
          .padding(max(3, size * 0.055))
      }
      contents(notes)
        .frame(width: size, height: size)
      if cell.placed == nil && !blocked && !dim && !cell.excluded && !notes.isEmpty {
        pencilMarks(notes, cornerMarker: cornerMarker)
      }
      if cell.feature != .outside {
        Rectangle().strokeBorder(ink.opacity(0.21 * drawingOpacity), lineWidth: 0.5)
      }
      if focus { Rectangle().inset(by: 2).stroke(teal, lineWidth: 2) }
      // Keep the restriction for undo, but hide it once its person is placed.
      if let only = cell.onlyPerson, cell.placed != only, !dim && !cell.excluded {
        Image(systemName: "nosign").resizable().scaledToFit().bold()
          .foregroundStyle(cell.onlyPersonConflict ? Color.red : .black)
          .frame(width: size * 0.28, height: size * 0.28)
          .background(.white, in: Circle())
          .padding(.top, clearance.top + size * 0.06).padding(.trailing, size * 0.06)
          .frame(width: size, height: size, alignment: .topTrailing)
      }
      if roleConflict || cell.onlyPersonConflict || !genderConflicts.isEmpty {
        RoundedRectangle(cornerRadius: size * 0.08)
          .strokeBorder(Color.red, lineWidth: max(2, size * 0.035))
          .padding(max(3, size * 0.055))
      }
      boundaries
    }.frame(width: size, height: size).clipped().contentShape(Rectangle())
  }
  private func placedColor(_ key: String) -> Color {
    if symbols.contains(key) { return noteColor(key) }
    if let trial, trial.original.placed != key { return trialBlue }
    return teal
  }

  private var crossColor: Color {
    let color = trial?.newCross(manual: cell.excluded) == true ? trialBlue : ink
    return color.opacity(cell.excluded ? 0.96 : 0.52)
  }

  private func contents(_ notes: [String]) -> some View {
    ZStack {
      if let plate = cell.corner, plate.isSushi {
        MapSymbol(item: plate).frame(width: size * 0.69, height: size * 0.69).opacity(drawingOpacity)
      } else if let marker = cell.corner, cell.feature != .outside {
        let side = size * (GenreSymbol(taskNames[marker]) == nil ? 0.26 : 0.36)
        MapSymbol(item: marker, title: taskNames[marker]).foregroundStyle(marker.tint)
          .frame(width: side, height: side)
          .background {
            if cell.feature.drawsFootprint(openWater: openWater) { Circle().fill(.white).padding(-size * 0.03) }
          }
          .offset(x: -size * 0.30, y: -size * 0.30).opacity(drawingOpacity)
      }
      // Older scans stored a ship icon on each square of a deck.
      if cell.feature != .ship && track == nil && !hasArtwork && !cell.feature.cornerMarker && cell.feature != .floor
        && cell.feature != .outside && cell.feature != .blocked
      {
        let busy = cell.hasPlayMarks || (!blocked && dim)
        let angle = cell.feature == .jet ? (cell.orientation?.artworkAngle ?? jetAngle) : .zero
        let carDirection = cell.feature == .car ? cell.orientation : nil
        let carAngle = carDirection == .west ? Angle.zero : (carDirection?.artworkAngle ?? .zero)
        MapSymbol(item: cell.feature, carPaint: raceColor?.paint, openWater: openWater, stoneBlock: stoneBlock)
        .scaleEffect(x: carDirection == .west ? -1 : 1, y: 1)
        .rotationEffect(cell.feature == .car ? carAngle : angle).foregroundStyle(symbolColor)
        .shadow(color: raceColor == nil ? .clear : .black.opacity(0.9), radius: size * 0.015)
        .frame(width: size * 0.51, height: size * 0.51)
        .opacity(drawingOpacity * (busy ? MapArtwork.markedOpacity : 1))
      }
      if let t = cell.placed {
        let fontSize = size * (hints.markerGenders[t] == nil ? 0.52 : 0.45)
        markerText(hints.label(t), gender: hints.markerGenders[t], size: fontSize)
          .font(.system(size: fontSize, weight: .bold, design: .rounded)).foregroundStyle(
          (roleConflict || cell.onlyPersonConflict || genderConflicts.contains(t)) ? Color.red : placedColor(t))
        if symbols.contains(t) {
          let remaining = notes.filter { !symbols.contains($0) && hints.last.contains($0) }
          if !remaining.isEmpty {
            Text(remaining.map(hints.label).joined()).font(.system(size: size * 0.21, weight: .bold))
              .foregroundStyle(ink).padding(2).background(Color.yellow, in: Capsule())
              .offset(x: size * 0.28, y: -size * 0.29)
          }
        }
      } else if !blocked && (dim || cell.excluded) {
        let lost = notes.filter(hints.exhausted.contains)
        Image(systemName: "xmark").font(.system(size: size * 0.55, weight: .bold))
          .foregroundStyle(lost.isEmpty ? crossColor : Color.red)
        if !lost.isEmpty {
          Text(lost.map(hints.label).joined()).font(.system(size: size * 0.21, weight: .bold))
            .foregroundStyle(.red).lineLimit(1).minimumScaleFactor(0.5)
            .frame(width: size * 0.55, alignment: .trailing)
            .offset(x: size * 0.14, y: -size * 0.34)
            .help("All marked squares ruled out for \(lost.map(hints.label).joined(separator: ", "))")
        }
      }
    }
  }

  private func pencilMarks(_ notes: [String], cornerMarker: Bool) -> some View {
    let n = max(3, Int(ceil(sqrt(Double(notes.count)))))
    let rows = (notes.count + n - 1) / n
    // Reserve the same margin on every tile, even away from walls and openings.
    let inset = size * 0.14
    let top = cornerMarker ? size * 0.27 : 0
    let available = max(1, size - 2 * inset - top)
    let noteScale = min(0.75 / CGFloat(n), available / (size * CGFloat(rows) * 1.2))
    return VStack(alignment: .leading, spacing: 0) {
      ForEach(0..<rows, id: \.self) { row in
        HStack(spacing: 1) {
          ForEach(Array(notes.dropFirst(row * n).prefix(n)), id: \.self) { t in
            let last = hints.last.contains(t) && (symbols.contains(t) || cell.allowsPerson(t))
            markerText(hints.label(t), gender: hints.markerGenders[t], size: size * noteScale)
              .lineLimit(1).minimumScaleFactor(0.5)
              .foregroundStyle(genderConflicts.contains(t) ? Color.red : trial?.newNote(t) == true ? trialBlue : (last ? ink : noteColor(t)))
              .background {
                if last {
                  RoundedRectangle(cornerRadius: size * 0.05)
                    .fill(Color.yellow).padding(-size * 0.025)
                } else if cell.feature.drawsFootprint(openWater: openWater) {
                  RoundedRectangle(cornerRadius: size * 0.025).fill(.white.opacity(0.9))
                }
              }
          }
        }
      }
    }.font(.system(size: size * noteScale, weight: .bold))
      .padding(.top, top).padding(inset).frame(
        width: size, height: size, alignment: .topLeading)
  }
  private var boundaries: some View {
    ZStack {
      ForEach(0..<4) { e in
        if cell.dividesRoom(e) {
          ZStack {
            Rectangle().fill(MapArtwork.wall).frame(width: size, height: max(2, size * 0.04))
          }.offset(y: -size / 2).rotationEffect(.degrees(Double(e) * 90))
            .opacity(drawingOpacity)
        }
      }
    }
  }
}


func drawFinishLine(_ context: inout GraphicsContext, x: CGFloat, y: CGFloat, step: CGFloat, vertical: Bool) {
  let unit = step / 12
  let width = vertical ? 2 * unit : step
  let height = vertical ? step : 2 * unit
  let rect = CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
  context.fill(Path(rect), with: .color(.white))
  for i in 0..<12 {
    let along = CGFloat(i) * unit
    let across = CGFloat(i % 2) * unit
    let tile = CGRect(x: rect.minX + (vertical ? across : along),
                      y: rect.minY + (vertical ? along : across), width: unit, height: unit)
    context.fill(Path(tile), with: .color(.black))
  }
  context.stroke(Path(rect), with: .color(.black), lineWidth: 0.8)
}

// Draw edge symbols once, after clipped tiles, outside outlines and room labels.
// Centering the symbol on its shared edge keeps both halves visible.
struct MapOpenings: View {
  let map: MapBoard
  let step: CGFloat
  var rings: [Feature: ObjectConstraint.Ring] = [:]

  var body: some View {
    Canvas { context, _ in
      for (i, cell) in map.cells.enumerated() where cell.feature != .outside {
        let row = i / map.cols, col = i % map.cols
        for (side, kind) in cell.edges where kind == .window || kind == .door || kind == .finishLine {
          if side == 0 && row > 0 && map.cells[i - map.cols].edges[2] == kind
            && map.cells[i - map.cols].feature != .outside { continue }
          if side == 3 && col > 0 && map.cells[i - 1].edges[1] == kind
            && map.cells[i - 1].feature != .outside { continue }
          let vertical = side == 1 || side == 3
          let x = (CGFloat(col) + (vertical ? (side == 1 ? 1 : 0) : 0.5)) * step
          let y = (CGFloat(row) + (vertical ? 0.5 : (side == 2 ? 1 : 0))) * step
          if kind == .finishLine {
            drawFinishLine(&context, x: x, y: y, step: step, vertical: vertical)
            continue
          }
          let length = step * 0.66
          let depth = min(10, max(5, step * 0.16))
          let w = vertical ? depth : length, h = vertical ? length : depth
          let rect = CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h)
          if let ring = rings[kind] {
            let gap = min(5, max(3, step * 0.08))
            let outline = Path(roundedRect: rect.insetBy(dx: -gap, dy: -gap), cornerRadius: depth * 0.32 + gap)
            switch ring {
            case .required: ClueOutlines.stroke(&context, (outline, Path()), step: step)
            case .forbidden: ClueOutlines.stroke(&context, (Path(), outline), step: step)
            }
          }
          let path = Path(roundedRect: rect, cornerRadius: depth * 0.32)
          context.fill(path, with: .color(kind == .window ? .cyan : .orange))
          context.stroke(path, with: .color(ink), lineWidth: 1.2)
          if kind == .window {
            let bar = CGRect(x: x - (vertical ? w / 2 : 0.7), y: y - (vertical ? 0.7 : h / 2),
              width: vertical ? w : 1.4, height: vertical ? 1.4 : h)
            context.fill(Path(bar), with: .color(ink))
          }
        }
      }
    }.allowsHitTesting(false)
  }
}

// Free-form working notes live on this device. They never enter a board,
// the solver input, the trial snapshot, or the progress undo stack.
enum ScratchMode { case hidden, editing, compact }

private struct ScratchGrid: View {
  let puzzleID: UUID
  let focus: FocusState<Int?>.Binding
  let compact: Bool
  let toggleSize: () -> Void
  @State private var cells: [String]
  @State private var confirmClear = false

  init(puzzleID: UUID, focus: FocusState<Int?>.Binding, compact: Bool, toggleSize: @escaping () -> Void) {
    self.puzzleID = puzzleID
    self.focus = focus
    self.compact = compact
    self.toggleSize = toggleSize
    let saved = UserDefaults.standard.stringArray(forKey: "scratch-\(puzzleID.uuidString)") ?? []
    _cells = State(initialValue: saved.count == 25 ? saved : Array(repeating: "", count: 25))
  }

  var body: some View {
    Group {
      if compact {
        Button(action: toggleSize) {
          Grid(horizontalSpacing: 1, verticalSpacing: 1) {
            ForEach(0..<5, id: \.self) { row in
              GridRow {
                ForEach(0..<5, id: \.self) { col in
                  Text(cells[row * 5 + col])
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(ink).frame(width: 16, height: 16).background(.white)
                }
              }
            }
          }.padding(1).background(teal.opacity(0.4)).clipShape(RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help("Expand scratch grid").accessibilityLabel("Expand scratch grid")
      } else {
        editor
      }
    }
    .onChange(of: cells) { _, updated in
      UserDefaults.standard.set(updated, forKey: "scratch-\(puzzleID.uuidString)")
    }
  }

  private var editor: some View {
    VStack(spacing: 8) {
      HStack {
        Text("Scratch grid").font(.headline).foregroundStyle(ink)
        Spacer()
        Button { confirmClear = true } label: {
          Image(systemName: "trash").frame(width: 28, height: 28)
        }.disabled(cells.allSatisfy(\.isEmpty)).help("Clear notes").accessibilityLabel("Clear scratch grid")
        Button(action: toggleSize) {
          Image(systemName: "minus").frame(width: 28, height: 28)
        }.help("Minimize").accessibilityLabel("Minimize scratch grid")
      }
      Grid(horizontalSpacing: 1, verticalSpacing: 1) {
        ForEach(0..<5, id: \.self) { row in
          GridRow {
            ForEach(0..<5, id: \.self) { col in
              let i = row * 5 + col
              TextField("", text: $cells[i])
                .textFieldStyle(.plain).multilineTextAlignment(.center)
                .font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(ink)
                .focused(focus, equals: i)
                .autocorrectionDisabled()
                .frame(width: 43, height: 40)
                .background(focus.wrappedValue == i ? Color(red: 0.89, green: 0.96, blue: 0.94) : .white)
                .contentShape(Rectangle()).onTapGesture { focus.wrappedValue = i }
                .onSubmit { focus.wrappedValue = (i + 1) % 25 }
                .accessibilityLabel("Note row \(row + 1), column \(col + 1)")
            }
          }
        }
      }.padding(1).background(teal.opacity(0.24)).clipShape(RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain).foregroundStyle(teal)
    .frame(width: 224).padding(12)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
    .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(teal.opacity(0.28)) }
    .shadow(color: .black.opacity(0.14), radius: 8, y: 4)
    .onAppear { focus.wrappedValue = 0 }
    .confirmationDialog("Clear these notes?", isPresented: $confirmClear) {
      Button("Clear scratch grid", role: .destructive) { cells = Array(repeating: "", count: 25) }
    }
  }
}
