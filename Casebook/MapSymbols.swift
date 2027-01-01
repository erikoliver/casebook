// SPDX-FileCopyrightText: (C) 2026 Erik Oliver
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

let ink = Color(red: 0.10, green: 0.19, blue: 0.22)
let teal = Color(red: 0.03, green: 0.39, blue: 0.36)
let paper = Color(red: 0.97, green: 0.96, blue: 0.93)
let blockedShade = Color(red: 0.255, green: 0.337, blue: 0.337).opacity(0.07)

extension Feature {
  var label: String {
    switch self {
    case .water: return "Puddle"
    case .finishLine: return "Finish line"
    case .punchingBag: return "Punching bag"
    case .redContainer: return "Red container"
    case .blueContainer: return "Blue container"
    case .solarPanel: return "Solar panel"
    case .waterTank: return "Water tank"
    case .telescope: return "Radio telescope"
    case .oilDerrick: return "Oil derrick"
    case .babyGorilla: return "Baby gorilla"
    case .guitarCase: return "Guitar case"
    case .lighthouseLamp: return "Lighthouse lamp"
    case .driveInScreen: return "Drive-in screen"
    case .zooPenguin: return "Zoo penguin"
    case .clockTower: return "Clock tower"
    case .eiffelTower: return "Eiffel tower"
    case .conveyorBelt: return "Conveyor belt"
    case .shrimpRoll: return "Shrimp roll"
    case .roboticArm: return "Robotic arm"
    case .skiRack: return "Ski rack"
    case .dragonCostume: return "Dragon costume"
    case .mineCart: return "Mine cart"
    case .goldOre: return "Gold ore"
    case .timeMachine: return "Time machine"
    case .gasPump: return "Gas pump"
    case .tomatoSplatter: return "Tomato splatter"
    case .wineSpill: return "Wine spill"
    case .iceHole: return "Ice hole"
    case .oilSlick: return "Oil slick"
    case .framedPainting: return "Framed painting"
    case .lilyPad: return "Lily pad"
    case .teddyBear: return "Teddy bear"
    case .weaponsRack: return "Weapons rack"
    case .trashcan: return "Trash can"
    case .register: return "Cash register"
    case .golfCart: return "Golf cart"
    case .sand: return "Sand"
    case .wolfTamer: return "Wolf Tamer"
    case .plant: return "Potted plant"
    case .tv: return "TV"
    case .chest: return "Storage chest"
    case .treasure: return "Treasure chest"
    case .blocked: return "Unknown obstacle"
    case .shelf: return "Bookshelf"
    default: return rawValue.capitalized
    }
  }
}

extension Feature {
  func mapLabel(openWater: Bool) -> String { self == .water && openWater ? "Water" : label }

  var tint: Color {
    switch self {
    case .ra: return .yellow
    case .anubis: return .indigo
    case .hunter: return .orange
    case .fisher: return .blue
    case .toolmaker: return .brown
    case .gatherer: return .purple
    default: return ink
    }
  }
}

struct CatHalo: View {
  let step: CGFloat
  var body: some View {
    Circle().fill(Color.brown.opacity(0.20))
      .overlay { Circle().strokeBorder(Color.brown.opacity(0.48), lineWidth: max(1, step * 0.018)) }
      .frame(width: step * 1.18, height: step * 1.18)
      .allowsHitTesting(false).accessibilityHidden(true)
  }
}

struct CatBadge: View {
  let step: CGFloat
  var body: some View {
    MapSymbol(item: .cat)
      .foregroundStyle(Color.brown)
      .frame(width: step * 0.35, height: step * 0.35)
      .padding(step * 0.06).background(.white, in: Circle())
      .overlay { Circle().strokeBorder(.black, lineWidth: max(1, step * 0.025)) }
  }
}

struct GenreSymbol {
  let icon: String
  let color: Color
  init?(_ title: String?) {
    switch title?.lowercased() {
    case "romance": icon = "heart.fill"; color = .red
    case "crime": icon = "magnifyingglass"; color = Color(red: 1, green: 0.8, blue: 0.05)
    case "sci-fi": icon = "globe.americas.fill"; color = .blue
    default: return nil
    }
  }
}

extension Puzzle {
  // Older imports also used Block for equipment and shipping containers.
  var usesStoneBlocks: Bool {
    ([rules] + people.map(\.clue)).contains { text in
      text.lowercased().contains(#/\bblocks?\b/#)
    }
  }
}

struct MapSymbol: View {
  let item: Feature
  var title: String? = nil
  var carPaint: Color? = nil
  var openWater = false
  var stoneBlock = true
  private var imageName: String { item == .zooPenguin ? "penguin" : item == .water && openWater ? "waves" : item.rawValue }
  var body: some View {
    if let symbol = GenreSymbol(title) {
      ZStack {
        RoundedRectangle(cornerRadius: 2).fill(symbol.color)
        Image(systemName: symbol.icon).resizable().scaledToFit().bold()
          .foregroundStyle(title == "Crime" ? ink : .white).scaleEffect(0.78)
      }.aspectRatio(1, contentMode: .fit).accessibilityLabel(title ?? item.label)
    } else if item == .car {
      Canvas { context, size in
        MapArtwork.drawCar("car", paint: carPaint ?? MapArtwork.color("car", fallback: .blue), in: &context, size: size)
      }.aspectRatio(1, contentMode: .fit).accessibilityLabel(item.label)
        .boardWash(preservePaint: carPaint != nil)
    } else if item == .block && !stoneBlock {
      Image(systemName: item.icon).resizable().scaledToFit()
    } else if item.drawsFootprint(openWater: openWater) {
      FurnitureArt.icon(item, openWater: openWater)
    } else if let image = MapArtwork.images[imageName] ?? MapArtwork.images[item.rawValue + (item == .bus || item == .jet ? "-3" : "-2")] {
      Image(decorative: image, scale: 1).resizable().interpolation(.high)
        .scaledToFit().boardWash().accessibilityLabel(item.mapLabel(openWater: openWater))
    } else if item == .blocked {
      Rectangle().fill(blockedShade)
    } else if item.icon.first?.isASCII == false {
      GeometryReader { g in
        Text(item.icon).font(.system(size: min(g.size.width, g.size.height) * 0.86))
          .fixedSize().position(x: g.size.width / 2, y: g.size.height / 2)
          .accessibilityLabel(item.label)
      }.aspectRatio(1, contentMode: .fit)
    } else {
      Image(systemName: item.icon).resizable().scaledToFit()
    }
  }
}

struct ParadeFloat: View {
  let span: ObjectSpan
  let board: MapBoard
  let step: CGFloat

  var body: some View {
    let name = span.paradeIndex.isMultiple(of: 2) ? "float-bird" : "float-turtle"
    ZStack {
      if let image = MapArtwork.images[name] {
        Image(decorative: image, scale: 1).resizable().boardWash()
      } else {
        RoundedRectangle(cornerRadius: step * 0.28).fill(teal.opacity(0.2))
      }
      ForEach([0, 1, 4, 5], id: \.self) { offset in
        let i = span.cells[offset]
        if board.cells[i].hasPlayMarks || board.excludes(i) || MapArtwork.images[name] == nil {
          RoundedRectangle(cornerRadius: step * 0.19).fill(.white.opacity(0.84))
            .frame(width: step * 0.88, height: step * 0.88)
            .position(x: (CGFloat(offset % 4) + 0.5) * step, y: (CGFloat(offset / 4) + 0.5) * step)
        }
      }
    }
  }
}
