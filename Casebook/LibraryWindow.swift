// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import UniformTypeIdentifiers

extension UTType {
  static let casebook = UTType(exportedAs: "net.valdemar.casebook.library", conformingTo: .package)
}

// The exporter builds a package once. Subsequent saves update individual files.
// Construct the wrapper once, then transfer it to the exporter without mutation.
private struct LibraryExport: FileDocument, @unchecked Sendable {
  static let readableContentTypes = [UTType.casebook]
  let wrapper: FileWrapper
  init(wrapper: FileWrapper) { self.wrapper = wrapper }
  init(configuration: ReadConfiguration) throws { wrapper = configuration.file }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { wrapper }
}

private final class DocumentAccess {
  let url: URL
  private let scoped: Bool
  init(_ url: URL) {
    self.url = url
    scoped = url.startAccessingSecurityScopedResource()
  }
  deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

@MainActor final class LibrarySession: ObservableObject {
  @Published private(set) var folder = root
  @Published var picking = false
  @Published var exporting = false
  @Published var busy = false
  @Published private(set) var ready = false
  @Published var error = ""
  @Published var refresh = UUID()
  fileprivate var export: LibraryExport?
  private var access: DocumentAccess?
  private let bookmarkKey = "lastLibraryBookmark"
  private var opening: UUID?
  private let preferences: UserDefaults

  init(preferences: UserDefaults = .standard) {
    self.preferences = preferences
  }

  var title: String {
    folder == root ? "On This Device" : folder.deletingPathExtension().lastPathComponent
  }

  func restore() {
    // A document-open event may have arrived before the launch task.
    guard !ready, opening == nil else { return }
    defer { if opening == nil { ready = true } }
    guard root.lastPathComponent == "Casebook",
      let data = preferences.data(forKey: bookmarkKey) else { return }
    do {
      var stale = false
      #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
      #else
        let options: URL.BookmarkResolutionOptions = [.withoutUI]
      #endif
      open(try URL(resolvingBookmarkData: data, options: options, relativeTo: nil,
                   bookmarkDataIsStale: &stale))
    } catch { self.error = "Open your last library again to restore access. " + error.localizedDescription }
  }

  func local() {
    opening = nil
    busy = false
    preferences.removeObject(forKey: bookmarkKey)
    access = nil
    folder = root
    ready = true
  }

  func open(_ url: URL) {
    guard url.isFileURL, LibraryPackage.isDocument(url) else { return }
    let request = UUID()
    opening = request
    busy = true
    let lease = DocumentAccess(url)
    Task {
      // Mount the first workspace only after validation succeeds or fails.
      // An explicit open supersedes an in-flight bookmark restoration.
      defer {
        if opening == request {
          opening = nil
          busy = false
          ready = true
        }
      }
      do {
        try await Task.detached(priority: .userInitiated) {
          _ = try LibraryPackage.records(in: lease.url)
        }.value
        guard opening == request else { return }
        access = lease
        folder = url
        preferences.removeObject(forKey: bookmarkKey)
        #if os(macOS)
          let options: URL.BookmarkCreationOptions = [.withSecurityScope]
        #else
          let options: URL.BookmarkCreationOptions = [.minimalBookmark]
        #endif
        let data = try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
        preferences.set(data, forKey: bookmarkKey)
      } catch {
        guard opening == request else { return }
        self.error = "Couldn’t open or remember this library. " + error.localizedDescription
      }
    }
  }

  func prepareExport(empty: Bool) {
    busy = true
    let source = folder
    Task {
      defer { busy = false }
      do {
        let document = try await Task.detached(priority: .userInitiated) {
          if empty {
            return LibraryExport(wrapper: FileWrapper(directoryWithFileWrappers: [
              LibraryPackage.marker: FileWrapper(regularFileWithContents: LibraryPackage.version),
              "Progress": FileWrapper(directoryWithFileWrappers: [:])
            ]))
          }
          return try LibraryExport(wrapper: LibraryPackage.snapshot(of: source))
        }.value
        export = document
        exporting = true
      } catch { self.error = error.localizedDescription }
    }
  }
}

struct LibraryWindow: View {
  @StateObject private var session = LibrarySession()
  var body: some View {
    Group {
      if session.ready {
        Workspace(root: session.folder)
          .id(session.folder)
      } else {
        ProgressView("Opening library…").task { session.restore() }
      }
    }
      .environmentObject(session)
      .disabled(session.busy)
      .overlay { if session.ready && session.busy { ProgressView().padding().background(.regularMaterial) } }
      .onOpenURL { session.open($0) }
      .fileImporter(isPresented: $session.picking, allowedContentTypes: [.casebook]) { result in
        do { session.open(try result.get()) }
        catch { session.error = error.localizedDescription }
      }
      .fileExporter(isPresented: $session.exporting, document: session.export,
                    contentType: .casebook, defaultFilename: "Library") { result in
        session.export = nil
        do { session.open(try result.get()) }
        catch { session.error = error.localizedDescription }
      }
      .onChange(of: session.exporting) { _, visible in
        if !visible { session.export = nil }
      }
      .alert("Library", isPresented: Binding(get: { !session.error.isEmpty },
              set: { if !$0 { session.error = "" } })) {
        Button("OK") { session.error = "" }
      } message: { Text(session.error) }
  }
}

struct LibraryMenu: View {
  @EnvironmentObject private var session: LibrarySession

  private var version: String {
    let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    return "\(app)-p\(Puzzle.currentMapRevision)"
  }

  var body: some View {
    Menu {
      Button("Open Library…", systemImage: "folder") { session.picking = true }
      Button("New Library…", systemImage: "doc.badge.plus") { session.prepareExport(empty: true) }
      Button("Save Library As…", systemImage: "square.and.arrow.up") { session.prepareExport(empty: false) }
      if session.folder != root {
        Divider()
        Button("Refresh Library", systemImage: "arrow.clockwise") { session.refresh = UUID() }
        Button("On This Device", systemImage: "internaldrive") { session.local() }
      }
      Divider()
      Text("Casebook \(version)")
    } label: {
      Label(session.title, systemImage: "books.vertical").lineLimit(1)
    }
    .menuStyle(.borderlessButton)
    .fixedSize(horizontal: false, vertical: true)
    .help("Switch libraries or save a copy in iCloud Drive")
  }
}
