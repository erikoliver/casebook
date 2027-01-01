// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

#if os(iOS)
  struct FoldReader: UIViewRepresentable {
    @Binding var rect: CGRect
    class Probe: UIView {
      var report: ((CGRect) -> Void)?
      override func layoutSubviews() {
        super.layoutSubviews()
        if #available(iOS 27.1, *) {
          let r = reservedRegions(kind: .division).first?.frame ?? .zero
          DispatchQueue.main.async { self.report?(r) }
        }
      }
    }
    func makeUIView(context: Context) -> Probe {
      let p = Probe()
      p.isUserInteractionEnabled = false
      p.report = { v in if rect != v { rect = v } }
      return p
    }
    func updateUIView(_ v: Probe, context: Context) {}
  }
#else
  struct FoldReader: View {
    @Binding var rect: CGRect
    var body: some View { Color.clear }
  }
#endif

struct HoldRing: View {
  static let duration = 0.4
  var seconds = HoldRing.duration
  var color = teal
  @State var full = false
  var body: some View {
    Circle().trim(from: 0, to: full ? 1 : 0).stroke(color, lineWidth: 3).rotationEffect(
      .degrees(-90)
    ).padding(4).allowsHitTesting(false).onAppear {
      withAnimation(.linear(duration: seconds)) { full = true }
    }
  }
}
#if os(macOS)
  struct BoardClick: NSViewRepresentable {
    var commandEnabled: Bool
    var handle: (CGPoint, Bool) -> Void
    final class Surface: NSView {
      var commandEnabled = false
      var handle: ((CGPoint, Bool) -> Void)?
      var monitor: Any?
      override var isFlipped: Bool { true }
      override func hitTest(_ point: NSPoint) -> NSView? { nil }
      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor {
          NSEvent.removeMonitor(monitor)
          self.monitor = nil
        }
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) {
          [weak self] event in
          guard let self, event.window === self.window else { return event }
          let secondary = event.type == .rightMouseDown || event.modifierFlags.contains(.control)
          guard secondary || (self.commandEnabled && event.modifierFlags.contains(.command)) else { return event }
          let p = self.convert(event.locationInWindow, from: nil)
          guard self.bounds.contains(p) else { return event }
          self.handle?(p, !secondary)
          return nil
        }
      }
    }
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ v: Surface, context: Context) {
      v.commandEnabled = commandEnabled
      v.handle = handle
    }
  }
#endif
