import SwiftUI

enum CricketDisplay {
  static let targets = ["20", "19", "18", "17", "16", "15", "25"]

  static func symbol(for marks: Int) -> String {
    ["–", "/", "×", "⊗"][min(3, max(0, marks))]
  }
}

struct DartsBoard: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.horizontalSizeClass) private var size
  let match: Match
  let connected: Bool
  let theme: GameTheme
  private var waiting: Bool { match.pendingOwner != nil }
  private var active: Participant? { match.thrower }
  private var suggestion: [String] { match.lastThrower == nil ? match.checkouts.first ?? [] : [] }
  private let green = Color(red: 0.39, green: 0.97, blue: 0.83)
  private let pale = Color(red: 0.81, green: 0.87, blue: 1)
  private let navy = Color(red: 0.055, green: 0.106, blue: 0.238)

  var body: some View {
    VStack(spacing: 11) {
      VStack(alignment: .leading, spacing: 10) {
        if !match.tags.isEmpty {
          TagFlow(gap: 5) {
            ForEach(match.tags.indices, id: \.self) { i in chip(match.tags[i]) }
          }.foregroundStyle(pale)
        }
        if match.status == "in_progress" {
          HStack(spacing: 8) {
            if let visit = match.visit, !match.actions.contains(where: { $0.id == "nextLeg" }) {
              Text(L("Visit") + " \(visit)")
            }
            Spacer(minLength: 0)
            Text(match.round).multilineTextAlignment(.trailing)
          }.font(.subheadline.bold()).monospacedDigit()
        }
        if size == .regular, match.players.count == 2 {
          HStack(alignment: .top, spacing: 14) {
            side(match.players[0])
            focus.frame(maxWidth: .infinity)
            side(match.players[1])
          }
        } else {
          focus
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 8)], spacing: 8) {
            ForEach(match.players) { side($0) }
          }
        }
        if match.gameId == "cricket" { cricket }
      }.foregroundStyle(.white).padding(13).background(
        theme.gradient,
        in: RoundedRectangle(cornerRadius: 19))
      if !waiting && !match.checkouts.isEmpty { checkouts }
    }
  }

  private func chip(_ text: String) -> some View {
    Text(text).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 3)
      .background(.white.opacity(0.11), in: Capsule())
  }

  @ViewBuilder private var focus: some View {
    if let player = active {
      VStack(spacing: 8) {
        let arrangement =
          size == .regular
          ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(spacing: 14))
        arrangement {
          Text(player.score).font(.system(size: 56, weight: .heavy, design: .rounded))
            .monospacedDigit().minimumScaleFactor(0.52).lineLimit(1)
          VStack(alignment: size == .regular ? .center : .leading, spacing: 3) {
            Text(player.name).font(.headline).lineLimit(2)
            if let member = player.member {
              Text(member).font(.subheadline.bold()).foregroundStyle(green)
            }
            if !match.hint.isEmpty && !match.actions.contains(where: { $0.id == "nextLeg" }) {
              Text(match.hint).font(.caption.bold()).foregroundStyle(green)
            }
            if connected, waiting, let wait = match.waitForButton {
              Text(wait).font(.caption.bold()).foregroundStyle(green)
            }
          }
        }.frame(maxWidth: .infinity)
        if !match.dartsThrown.isEmpty
          || match.actions.contains(where: { ["dart", "visit"].contains($0.id) })
        {
          Text(suggestion.isEmpty ? L("Darts") : L("Suggested checkout"))
            .font(.caption.weight(.medium)).foregroundStyle(pale)
          HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { index in
              let past = match.dartsThrown.indices.contains(index)
              let offset = index - match.dartsThrown.count
              let value =
                past
                ? match.dartsThrown[index]
                : suggestion.indices.contains(offset) ? suggestion[offset] : "—"
              Text(value).font(.subheadline.bold()).foregroundStyle(past ? green : .white)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(
                  past || value == "—" ? navy : Color(red: 0.20, green: 0.34, blue: 0.67),
                  in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay(
                  RoundedRectangle(cornerRadius: 8).strokeBorder(
                    match.lastThrower == nil && offset == 0 ? green : pale.opacity(0.24)))
            }
          }
        }
      }
    }
  }

  private func side(_ player: Participant) -> some View {
    let current = active?.id == player.id
    return VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 5) {
        Avatar(
          name: player.name, photo: player.photo, size: 23, avatar: player.avatar,
          color: player.color
        )
        Text(player.name).font(.footnote.bold()).lineLimit(2).minimumScaleFactor(0.8)
      }
      HStack(spacing: 4) {
        Text(player.score).font(.title2.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(
          0.65)
        Spacer(minLength: 0)
        if player.winner {
          Image(systemName: "trophy.fill").foregroundStyle(.yellow)
        } else if match.nextThrower?.id == player.id {
          Text(L("Next")).font(.caption2.bold()).foregroundStyle(pale)
        } else if current {
          Text(match.lastThrower == nil ? L("Throwing") : L("Waiting")).font(.caption2.bold())
            .foregroundStyle(green).lineLimit(2)
        }
      }
      if player.legs != nil || player.sets != nil {
        HStack(spacing: 4) {
          if let sets = player.sets { chip(L("Sets") + " \(sets)") }
          if let legs = player.legs { chip(L("Legs") + " \(legs)") }
        }
      }
      HStack {
        Text(L("Avg / visit")).foregroundStyle(pale)
        Spacer(minLength: 0)
        Text(player.average ?? "—")
      }.font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.72)
      if let visits = player.visits, !visits.isEmpty {
        Rectangle().fill(.white.opacity(0.16)).frame(height: 1)
        ForEach(visits.indices, id: \.self) { i in
          HStack {
            Text(
              L("Visit")
                + " \(max(1, (player.visitCount ?? visits.count) - visits.count + i + 1))"
            ).foregroundStyle(pale)
            Spacer()
            Text(visits[i]).bold()
          }.font(.caption2)
        }
      }
    }.matchBox(
      current ? green.opacity(0.075) : navy.opacity(0.6),
      edge: current ? green.opacity(0.75) : pale.opacity(0.15), padding: 9)
  }

  private var cricket: some View {
    VStack(spacing: 6) {
      HStack(spacing: 2) {
        Text(L("Target")).frame(width: 82, alignment: .leading)
        ForEach(CricketDisplay.targets, id: \.self) { n in
          Text(n).frame(maxWidth: .infinity)
        }
      }.font(.caption.bold()).foregroundStyle(pale)
      ForEach(match.players) { player in
        HStack(spacing: 2) {
          Text(player.name).font(.caption.bold()).lineLimit(1).frame(width: 82, alignment: .leading)
          ForEach(CricketDisplay.targets.indices, id: \.self) { i in
            let mark = player.marks.flatMap { $0.indices.contains(i) ? $0[i] : nil } ?? 0
            Text(CricketDisplay.symbol(for: mark)).font(.body.bold())
              .foregroundStyle(mark >= 3 ? green : .white).frame(maxWidth: .infinity)
              .accessibilityLabel("\(mark)")
          }
        }.padding(.vertical, 3)
          .background(player.id == active?.id ? .white.opacity(0.11) : .clear)
      }
    }.monospacedDigit()
  }

  private var checkouts: some View {
    VStack(alignment: .leading, spacing: 9) {
      Label(L("Possible checkouts") + " · \(match.checkoutTotal)", systemImage: "scope")
        .font(.subheadline.bold())
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 7) {
        ForEach(match.checkouts.indices, id: \.self) { i in
          let route = match.checkouts[i]
          HStack(spacing: 4) {
            ForEach(route.indices, id: \.self) { j in
              if j > 0 {
                Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
              }
              Text(route[j]).foregroundStyle(j == route.count - 1 ? Color.ocean : .primary)
            }
          }.font(.footnote.bold()).lineLimit(1).minimumScaleFactor(0.65)
            .frame(maxWidth: .infinity, minHeight: 33)
            .background(Color.paper, in: RoundedRectangle(cornerRadius: 9))
        }
      }
      if match.checkoutTotal > 6 {
        Pages(index: match.checkoutPage, count: (match.checkoutTotal + 5) / 6) { index in
          store.run("match", ["id": match.id, "checkoutPage": index])
        }
      }
    }.matchBox(Color.ocean.opacity(0.055))
  }
}

struct DartPad: View {
  let sector: Field
  let multiplier: Field
  @Binding var values: FormValues
  @Environment(\.horizontalSizeClass) private var size
  @Environment(\.dynamicTypeSize) private var textSize

  private var columns: Int {
    if textSize.isAccessibilitySize { return 4 }
    return size == .regular ? 10 : 5
  }

  var body: some View {
    let choices = sector.choices ?? []
    let current = values[sector.id]
    let factor = values[multiplier.id] ?? multiplier.value
    VStack(alignment: .leading, spacing: 10) {
      Text(sector.label).font(.headline)
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: columns), spacing: 7
      ) {
        ForEach(choices.filter { $0.id != "25" && $0.id != "0" }) { option in
          sectorButton(option)
        }
      }
      HStack(spacing: 7) {
        ForEach(choices.filter { $0.id == "25" || $0.id == "0" }) { option in
          sectorButton(option)
        }
      }
      Text(multiplier.label).font(.subheadline.bold()).padding(.top, 4)
      let layout =
        textSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 7))
      layout {
        ForEach(multiplier.choices ?? []) { option in
          padButton(option.name, active: factor == option.id) {
            values[multiplier.id] = option.id
          }.disabled(!DartSelection.allows(option.id, for: current))
        }
      }
    }
  }

  private func sectorButton(_ choice: Choice) -> some View {
    padButton(choice.name, active: values[sector.id] == choice.id) {
      values[sector.id] = choice.id
      if let factor = values[multiplier.id], !DartSelection.allows(factor, for: choice.id) {
        values[multiplier.id] = multiplier.value
      }
    }
  }

  private func padButton(_ name: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(name).font(.body.bold().monospacedDigit()).minimumScaleFactor(0.75)
    }
    .buttonStyle(ScoreButton(primary: active, compact: true))
    .accessibilityAddTraits(active ? .isSelected : [])
  }
}
