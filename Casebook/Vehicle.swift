// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

extension RaceColor {
  var paint: Color {
    switch self {
    case .green: return Color(red: 0.59, green: 0.81, blue: 0.16)
    case .mint: return Color(red: 0.27, green: 0.79, blue: 0.61)
    case .orange: return .orange
    case .brown: return .brown
    case .blue: return .blue
    case .red: return .red
    case .purple: return .purple
    case .black: return .black
    case .white: return .white
    case .yellow: return .yellow
    }
  }
}

extension Square {
  var orientationDescription: String {
    guard let orientation else { return "" }
    return feature == .bed ? ", pillow at the \(orientation.rawValue) end" : ", facing \(orientation.rawValue)"
  }
}

extension ObjectDirection {
  // SF Symbols' airplane and our car, bus and boat art point right by default.
  var artworkAngle: Angle {
    switch self {
    case .east: .zero
    case .south: .degrees(90)
    case .west: .degrees(180)
    case .north: .degrees(-90)
    }
  }
}

// Cars and buses show direction with their headlights and brake lights.
extension Feature {
  var showsFrontMarker: Bool {
    ![.truck, .car, .bus, .bed, .jet, .blocked].contains(self)
  }
}

struct FrontMarker: View {
  let size: CGFloat
  var body: some View {
    Image(systemName: "chevron.right")
      .font(.system(size: size * 0.62, weight: .black))
      .foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(ink, in: Circle())
      .overlay { Circle().strokeBorder(.white, lineWidth: size * 0.055) }
  }
}

// The reviewed legend pairs each truck color with the square at its front.
extension Puzzle {
  func truckFronts(on board: MapBoard) -> [Int: Color] {
    guard rules.localizedCaseInsensitiveContains("truck fronts") else { return [:] }
    let colors: [String: Color] = ["red": .red, "blue": .blue, "yellow": .yellow, "green": .green,
                                   "purple": .purple, "orange": .orange, "white": .white]
    var result = [Int: Color]()
    for pair in rules.matches(of: #/(?i)\b(\w+)\s+R(\d+)C(\d+)\b/#) {
      guard let color = colors[pair.1.lowercased()], let r = Int(pair.2), let c = Int(pair.3),
        r > 0, r <= board.rows, c > 0, c <= board.cols else { continue }
      let index = (r-1)*board.cols + c-1
      if board.cells[index].feature == .car { result[index] = color }
    }
    return result
  }
}

// Draw in the board's coordinate system, below all candidate and placement text.
extension MapBoard {
  func jetDirection(_ i: Int) -> Angle {
    guard cells[i].feature == .jet else { return .zero }
    for side in 0..<4 {
      if let middle = neighbor(i, side), let end = neighbor(middle, side),
        cells[middle].feature == .blocked && cells[end].feature == .blocked {
        return .degrees(Double(side+1)*90)
      }
    }
    return .zero
  }
}

struct SpanArt: View {
  let span: ObjectSpan
  let board: MapBoard
  let step: CGFloat
  var truckFronts: [Int: Color] = [:]
  var dragonBoats = false
  var canalMules = false
  var carColors: [Int: RaceColor] = [:]
  var body: some View {
    let start = span.cells[0]
    if span.kind == .jet, let image = MapArtwork.images["jet-3"] {
      let nose = board.cells[start].feature == .jet ? start : span.cells[2]
      let center = span.cells[1]
      let angle: Angle = span.vertical
        ? .degrees(nose < center ? -90 : 90) : .degrees(nose < center ? 180 : 0)
      Image(decorative: image, scale: 1).resizable()
        .frame(width: step * 3, height: step * 1.5)
        .boardWash()
        .opacity(board.cells[nose].hasPlayMarks || board.excludes(nose) ? 0.36 : 0.94)
        .rotationEffect(angle)
        .position(x: (CGFloat(center % board.cols) + 0.5) * step,
                  y: (CGFloat(center / board.cols) + 0.5) * step)
        .allowsHitTesting(false).accessibilityHidden(true)
    } else if span.kind == .carriage && span.cells.count == 8 {
      ParadeFloat(span: span, board: board, step: step)
        .frame(width: step * 4, height: step * 2)
        .overlay(alignment: .trailing) {
          if board.cells[start].orientation == .east {
            FrontMarker(size: step * 0.3).padding(.trailing, step * 0.06)
          }
        }
        .position(x: CGFloat(start % board.cols + 2) * step, y: CGFloat(start / board.cols + 1) * step)
        .allowsHitTesting(false).accessibilityHidden(true)
    } else if span.kind == .waterwheel && MapArtwork.images["waterwheel-2"] == nil {
      MapSymbol(item: .waterwheel)
        .frame(width: step * 0.9, height: step * 0.9)
        .position(x: CGFloat(start % board.cols) * step + (span.vertical ? 0.5 : 1) * step,
                  y: CGFloat(start / board.cols) * step + (span.vertical ? 1 : 0.5) * step)
        .allowsHitTesting(false).accessibilityHidden(true)
    } else if [.rocket, .clockTower, .eiffelTower, .sphinx, .driveInScreen].contains(span.kind) {
      let width: CGFloat = span.kind == .driveInScreen ? 1 : span.kind == .eiffelTower ? 4 : 2
      let height: CGFloat = span.kind == .sphinx ? 4 : 3
      let rise = MapBoard.rise(for: span.kind)
      MapSymbol(item: span.kind).frame(width: step * width, height: step * (height + rise))
        .position(x: (CGFloat(start % board.cols) + width / 2) * step,
                  y: (CGFloat(start / board.cols) + (height - rise) / 2) * step)
        .allowsHitTesting(false).accessibilityHidden(true)
    } else if [.mammoth, .windmill, .telescope, .well, .elephant, .oilDerrick].contains(span.kind) {
      MapSymbol(item: span.kind)
        .frame(width: step * 2, height: step * 2)
        .position(x: CGFloat(start % board.cols + 1) * step, y: CGFloat(start / board.cols + 1) * step)
        .allowsHitTesting(false).accessibilityHidden(true)
    } else {
      linearSpan
    }
  }

  private var linearSpan: some View {
    let start = span.cells[0]
    let length = CGFloat(span.cells.count)
    let paint = span.kind == .car ? span.cells.compactMap { truckFronts[$0] }.first : nil
    let bodyColor = span.cells.compactMap { carColors[$0]?.paint }.first
    let front = span.front(on: board)
    // Rotate the long axis after mirroring. The bed's pillow is drawn on the left.
    let reversed = front.map {
      ($0 == start) != (span.kind == .bed)
    } ?? (paint != nil && truckFronts[start] != nil)
    let busy = span.cells.contains { i in
      let c = board.cells[i]
      return c.hasPlayMarks || board.excludes(i)
    }
    return Canvas { context, size in
      if span.kind == .car && paint == nil {
        MapArtwork.drawCar("car-2",
          paint: bodyColor ?? MapArtwork.color("car", fallback: .blue), in: &context, size: size)
        return
      }
      let name = (canalMules && span.kind == .carriage ? "mule" : span.kind.rawValue) + "-" + String(span.cells.count)
      if paint == nil, let image = MapArtwork.images[name] {
        let ratio = CGFloat(image.width) / CGFloat(image.height)
        let height = min(size.height, size.width / ratio)
        let width = height * ratio
        let fit = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
        context.draw(Image(decorative: image, scale: 1), in: fit)
        return
      }
      let w = size.width
      let h = size.height
      func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat)
        -> Path
      {
        Path(
          roundedRect: CGRect(x: x * w, y: y * h, width: width * w, height: height * h),
          cornerRadius: radius * h)
      }
      if span.kind == .boat {
        let prefix = dragonBoats && length > 2 && MapArtwork.images["dragon-bow"] != nil ? "dragon" : "boat"
        let tile = w / length
        for i in span.cells.indices {
          let part = i == 0 ? "stern" : i == span.cells.count - 1 ? "bow" : "middle"
          guard let image = MapArtwork.images[prefix + "-" + part] else { continue }
          let rect = CGRect(x: CGFloat(i) * tile, y: 0, width: tile, height: h)
          context.draw(Image(decorative: image, scale: 1), in: rect)
        }
        return
      }
      if let paint {
        // Draw the cab over the front square and the cargo bed over the rear.
        let body = box(0.04, 0.24, 0.92, 0.53, 0.08)
        context.fill(body, with: .color(paint))
        context.stroke(body, with: .color(ink), lineWidth: 0.045*h)
        let bed = box(0.09, 0.32, 0.34, 0.37, 0.045)
        context.stroke(bed, with: .color(ink.opacity(0.7)), lineWidth: 0.03*h)
        let windshield = box(0.76, 0.31, 0.11, 0.39, 0.04)
        context.fill(windshield, with: .color(ink))
        for x in [0.15, 0.70] {
          for y in [0.15, 0.76] {
            context.fill(box(x, y, 0.15, 0.10, 0.045), with: .color(ink))
          }
        }
        return
      }
    }.frame(width: step * length,
            height: step)
      .boardWash(preservePaint: paint != nil || bodyColor != nil)
      .opacity(busy ? MapArtwork.markedOpacity : 0.94)
      .overlay(alignment: .trailing) {
        if front != nil && span.kind.showsFrontMarker {
          FrontMarker(size: step * 0.29).padding(.trailing, step * 0.025)
        }
      }
      .scaleEffect(x: reversed ? -1 : 1, y: 1)
      .rotationEffect(.degrees(span.vertical ? 90 : 0))
      .position(
        x: (CGFloat(start % board.cols) + (span.vertical ? 0.5 : length / 2)) * step,
        y: (CGFloat(start / board.cols) + (span.vertical ? length / 2 : 0.5)) * step
      )
      .allowsHitTesting(false).accessibilityHidden(true)
  }
}
