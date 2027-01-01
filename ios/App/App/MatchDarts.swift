import SwiftUI

private let green = Color(red: 0.39, green: 0.97, blue: 0.83)
private let pale = Color(red: 0.81, green: 0.87, blue: 1)
private let navy = Color(red: 0.055, green: 0.106, blue: 0.238)

private struct DartScore: View {
  let score: String
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @ViewBuilder var body: some View {
    if #available(iOS 17, *), !reduceMotion {
      Text(score).contentTransition(.numericText()).animation(.easeOut(duration: 0.18), value: score)
    } else {
      Text(score)
    }
  }
}

enum CricketDisplay {
  static let targets = ["20", "19", "18", "17", "16", "15", "25"]

  static func symbol(for marks: Int) -> String {
    ["–", "/", "×", "⊗"][min(3, max(0, marks))]
  }
}

struct DartEntryHeader: View {
  let match: Match
  let theme: GameTheme
  @Environment(\.dynamicTypeSize) private var textSize
  @ScaledMetric(relativeTo: .title) private var pointsSize = 32.0

  var body: some View {
    if let player = match.thrower {
      let layout = textSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(spacing: 12))
      layout {
        HStack(spacing: 8) {
          Avatar(name: player.name, photo: player.photo, size: 28, avatar: player.avatar,
            color: player.color)
          VStack(alignment: .leading, spacing: 1) {
            Text(player.name).font(.subheadline.bold())
            DartScore(score: player.score)
              .font(.system(size: pointsSize, weight: .heavy, design: .rounded))
              .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            if let member = player.member { Text(member).font(.caption.bold()) }
            if !match.hint.isEmpty { Text(match.hint).font(.caption.bold()) }
          }.lineLimit(2)
        }.frame(maxWidth: .infinity, alignment: .leading)
        DartSlots(match: match)
      }
      .padding(.horizontal, 12).padding(.vertical, 7).foregroundStyle(.white)
      .background(theme.gradient, in: RoundedRectangle(cornerRadius: 16))
    }
  }
}

private struct DartSlots: View {
  let match: Match
  @State private var editing: HistoryEntry?
  private var suggestion: [String] { match.lastThrower == nil ? match.bestCheckout ?? [] : [] }
  var body: some View {
    VStack(spacing: 4) {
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
          let entries = match.dartCorrections ?? []
          let entry = entries.indices.contains(index) ? entries[index] : nil
          let label = HStack(spacing: 4) {
            Text(value).lineLimit(1).minimumScaleFactor(0.7)
            if entry?.correction != nil { Image(systemName: "pencil").font(.caption) }
          }
            .font(.subheadline.bold()).foregroundStyle(past ? green : .white)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
              past || value == "—" ? navy : Color(red: 0.20, green: 0.34, blue: 0.67),
              in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay(
              RoundedRectangle(cornerRadius: 8).strokeBorder(
                match.lastThrower == nil && offset == 0 ? green : pale.opacity(0.24)))
          if let entry, entry.correction != nil {
            Button { editing = entry } label: { label }
              .buttonStyle(.plain)
              .accessibilityLabel(String(format: L("Correct dart %d"), index + 1))
              .accessibilityValue(value)
              .accessibilityIdentifier("darts.correct.\(index + 1)")
          } else {
            label
          }
        }
      }
    }
    .onChange(of: match.revision) { _ in editing = nil }
    .sheet(item: $editing) { entry in
      CorrectionEditor(match: match, entry: entry)
    }
  }
}

struct DartsBoard: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.horizontalSizeClass) private var size
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var lastRevision: String?
  @State private var highlight = ""
  let match: Match
  let connected: Bool
  let manual: Bool
  let theme: GameTheme
  @State private var expandedRevision: String?
  private var waiting: Bool { match.pendingOwner != nil }
  private var active: Participant? { match.thrower }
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
        let rows = match.scoreRows
        if !manual, size == .regular, rows.count == 2 {
          HStack(alignment: .top, spacing: 14) {
            side(rows[0])
            focus.frame(maxWidth: .infinity)
            side(rows[1])
          }
        } else {
          if !manual { focus }
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 8)], spacing: 8) {
            ForEach(rows) { side($0) }
          }
        }
        if match.gameId == "cricket" { cricket(rows) }
      }.foregroundStyle(.white).padding(13).background(
        theme.gradient,
        in: RoundedRectangle(cornerRadius: 19)
      )
      .overlay {
        if !highlight.isEmpty {
          Label(highlight, systemImage: "sparkles")
            .font(.title2.bold()).minimumScaleFactor(0.65)
            .foregroundStyle(navy).padding().background(green, in: Capsule())
            .padding(8).shadow(radius: 12)
            .allowsHitTesting(false)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
        }
      }
      .task(id: match.draftRevision) {
        let changed = lastRevision != nil
        lastRevision = match.draftRevision
        highlight = ""
        guard changed, let award = match.celebration else { return }
        let text =
          switch award {
          case "ton80": "180 !"
          case "hatTrick": L("Hat Trick")
          case "whiteHorse": L("White Horse")
          default: L("Big checkout") + " · " + award
          }
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.65)) {
          highlight = text
        }
        do { try await Task.sleep(nanoseconds: 1_850_000_000) } catch { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { highlight = "" }
      }
      if !waiting && match.checkoutTotal > 1 {
        let expanded = Binding(
          get: { expandedRevision == match.entryRevision },
          set: { expandedRevision = $0 ? match.entryRevision : nil })
        DisclosureGroup(isExpanded: expanded) {
          checkouts
        } label: {
          Label(L("Other checkouts") + " · \(match.checkoutTotal - 1)", systemImage: "scope")
            .font(.subheadline.bold()).frame(minHeight: 44)
        }
        .padding(.horizontal, 6)
      }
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
          DartScore(score: player.score).font(.system(size: connected ? (size == .regular ? 114 : 82) : 56,
            weight: .heavy, design: .rounded))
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
          DartSlots(match: match)
        }
      }
    }
  }

  private func side(_ player: Participant) -> some View {
    let current = active?.id == player.id
    let compact = match.status == "in_progress" && match.players.count >= 3 && !current
    return VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 5) {
        if !compact {
          Avatar(
            name: player.name, photo: player.photo, size: 23, avatar: player.avatar,
            color: player.color
          )
        }
        Text(player.rankedName).font(.footnote.bold()).lineLimit(2).minimumScaleFactor(0.8)
      }
      TeamLineup(names: player.memberNames).foregroundStyle(pale)
      HStack(spacing: 4) {
        DartScore(score: player.score).font(.title2.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(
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
      if !compact, let visits = player.visits, !visits.isEmpty {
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

  private func cricket(_ rows: [Participant]) -> some View {
    VStack(spacing: 6) {
      HStack(spacing: 2) {
        Text(L("Target")).frame(width: 82, alignment: .leading)
        ForEach(CricketDisplay.targets, id: \.self) { n in
          Text(n).frame(maxWidth: .infinity)
        }
      }.font(.caption.bold()).foregroundStyle(pale)
      ForEach(rows) { player in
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
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 7) {
        ForEach(match.checkouts.indices.dropFirst(match.checkoutPage == 0 ? 1 : 0), id: \.self) { i in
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
  @EnvironmentObject private var store: ScoreStore
  @AppStorage("leftHanded") private var leftHanded = false
  let sector: Field
  let multiplier: Field
  @Binding var values: FormValues
  @Binding var quick: Bool
  var record: ((String, String) -> Void)?
  // The pad is keyed by entry revision. A new dart always starts on single.
  @State private var quickFactor = "1"
  @Environment(\.dynamicTypeSize) private var textSize

  private var columns: Int {
    textSize.isAccessibilitySize ? 3 : 5
  }

  var body: some View {
    let choices = sector.choices ?? []
    VStack(alignment: .leading, spacing: 10) {
      if record != nil {
        Toggle(isOn: $quick) {
          Label(L("Quick entry"), systemImage: "bolt.fill").font(.subheadline.bold())
        }
        .tint(.ocean)
        .frame(minHeight: 44)
        .accessibilityIdentifier("darts.quickEntry")
        .onChange(of: quick) { _ in
          quickFactor = "1"
          store.selectionFeedback()
        }
      }
      if quick {
        factors
        Text(L("Tap a sector to record the dart.")).font(.subheadline.bold())
      } else {
        Text(sector.label).font(.headline)
      }
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: columns), spacing: 7
      ) {
        let numbers = choices.filter { $0.id != "25" && $0.id != "0" }
        ForEach(leftHanded ? numbers.leftHandedRows(columns: columns) : numbers) { option in
          sectorButton(option)
        }
      }
      ScoreRow(spacing: 7) {
        ForEach(choices.filter { $0.id == "25" || $0.id == "0" }) { option in
          sectorButton(option)
        }
      }
      if !quick {
        Text(multiplier.label).font(.subheadline.bold()).padding(.top, 4)
        factors
      }
    }
  }

  private var factors: some View {
    let options = multiplier.choices ?? []
    let factor = quick ? quickFactor : values[multiplier.id] ?? multiplier.value
    let layout = textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: 7)) : AnyLayout(HStackLayout(spacing: 7))
    return layout {
      ForEach(leftHanded && !textSize.isAccessibilitySize ? Array(options.reversed()) : options) {
        option in
        padButton(option.name, active: factor == option.id) {
          if option.id != factor { store.selectionFeedback() }
          if quick {
            quickFactor = option.id
          } else {
            values[multiplier.id] = option.id
          }
        }
        .disabled(!quick && !DartSelection.allows(option.id, for: values[sector.id]))
      }
    }
  }

  private func sectorButton(_ choice: Choice) -> some View {
    padButton(choice.name, active: !quick && values[sector.id] == choice.id) {
      if quick {
        record?(choice.id, quickFactor)
        return
      }
      if values[sector.id] != choice.id { store.selectionFeedback() }
      values[sector.id] = choice.id
      if let factor = values[multiplier.id], !DartSelection.allows(factor, for: choice.id) {
        values[multiplier.id] = "1"
      }
    }
    .disabled(quick && !DartSelection.allows(quickFactor, for: choice.id))
    .accessibilityHint(quick ? L("Tap a sector to record the dart.") : "")
  }

  private func padButton(_ name: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(name).font(.body.bold().monospacedDigit()).minimumScaleFactor(0.75)
    }
    .buttonStyle(ScoreButton(primary: active, compact: true))
    .accessibilityAddTraits(active ? .isSelected : [])
  }
}
