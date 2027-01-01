// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import ImageIO
import SwiftUI

enum MapArtwork {
  static let markedOpacity = 0.47
  static let directory = Bundle.main.resourceURL?.appendingPathComponent("Icons")
  static let images: [String: CGImage] = {
    guard let directory, let files = FileManager.default.enumerator(
      at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    else { return [:] }
    var result = [String: CGImage]()
    for case let url as URL in files where url.pathExtension == "png" {
      if let source = CGImageSourceCreateWithURL(url as CFURL, nil) {
        result[url.deletingPathExtension().lastPathComponent] = CGImageSourceCreateImageAtIndex(source, 0, nil)
      }
    }
    return result
  }()

  static let palette: [String: String] = {
    guard let url = directory?.appendingPathComponent("palette.json"),
      let data = try? Data(contentsOf: url) else { return [:] }
    return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
  }()

  static func color(_ key: String, fallback: Color) -> Color {
    guard let hex = palette[key], hex.count == 7, hex.first == "#",
      let value = UInt32(hex.dropFirst(), radix: 16) else { return fallback }
    return Color(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255,
      blue: Double(value & 255) / 255)
  }

  // Only the silhouette takes the case color. Windows, lights and tires stay readable.
  static func drawCar(_ name: String, paint: Color, in context: inout GraphicsContext, size: CGSize) {
    guard let body = images[name + "-paint"], let trim = images[name + "-trim"] else { return }
    let box = CGRect(origin: .zero, size: size)
    var layer = context
    layer.clipToLayer { mask in mask.draw(Image(decorative: body, scale: 1), in: box) }
    layer.fill(Path(box), with: .color(paint))
    context.draw(Image(decorative: trim, scale: 1), in: box)
  }
}

extension MapArtwork {
  static let paper = color("paper", fallback: .white)
  static let wall = color("wall", fallback: .black)
  static let honey = color("wash", fallback: Color(red: 241/255, green: 189/255, blue: 112/255))
}

extension View {
  // Keep the wash inside the artwork's alpha mask. Composite before fading
  // the artwork for notes or the source-photo slider.
  @ViewBuilder func boardWash(preservePaint: Bool = false) -> some View {
    if preservePaint {
      self
    } else {
      saturation(0.88)
        .overlay { MapArtwork.honey.opacity(0.10).blendMode(.sourceAtop).allowsHitTesting(false) }
        .compositingGroup()
    }
  }
}
