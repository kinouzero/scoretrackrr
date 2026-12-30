import CoreMotion
import SwiftUI

struct PartySetup: View {
  @EnvironmentObject private var store: ScoreStore
  let selected: PartyDeck?
  let select: (PartyDeck?) -> Void
  @State private var creating = false
  @State private var deleting = false

  private var decks: [PartyDeck] { store.library.partyDecks ?? [] }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      OptionPicker(
        title: L("Cards"),
        choices: [Choice(id: "", name: L("Physical cards"))]
          + decks.map { Choice(id: $0.id, name: $0.name + " · " + String($0.count)) },
        value: Binding(
          get: { selected?.id ?? "" },
          set: { id in select(decks.first { $0.id == id }) }
        )
      )
      if let selected {
        Text(
          String(format: L("Random draw · Maximum number of cards %d"), selected.count)
        )
        .font(.footnote).foregroundStyle(.secondary)
      }
      HStack {
        Button {
          creating = true
        } label: {
          Label(L("New deck"), systemImage: "plus")
        }.buttonStyle(ScoreButton()).disabled(decks.count >= 64)
        if let selected {
          Button {
            deleting = true
          } label: {
            Label(L("Delete") + " · " + selected.name, systemImage: "trash").labelStyle(.iconOnly)
          }.buttonStyle(ScoreButton(color: .negative)).frame(width: 46)
            .confirmationDialog(
              L("Remove this deck? Games already started keep their cards."),
              isPresented: $deleting, titleVisibility: .visible
            ) {
              Button(L("Delete"), role: .destructive) {
                if store.run("partyDeck", ["action": "delete", "id": selected.id]) != nil {
                  select(nil)
                }
              }
            }
        }
      }
      if decks.count >= 64 {
        Text(L("64 decks saved. Remove a deck to create another.")).font(.footnote)
      }
    }
    .sheet(isPresented: $creating) {
      NewPartyDeck(decks: decks, select: select)
    }
  }
}

private struct NewPartyDeck: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dismiss) private var dismiss
  let decks: [PartyDeck]
  let select: (PartyDeck?) -> Void
  @State private var title = ""
  @State private var content = ""

  private func clean(_ input: String) -> String {
    input.split(whereSeparator: { $0.isWhitespace || $0 == "\u{FEFF}" })
      .joined(separator: " ").precomposedStringWithCanonicalMapping
  }

  var body: some View {
    let name = clean(title)
    let words = content.split(whereSeparator: \.isNewline).map { clean(String($0)) }
      .filter { !$0.isEmpty }
    let valid =
      !name.isEmpty && name.utf16.count <= 60
      && !decks.contains(where: { clean($0.name).lowercased() == name.lowercased() })
      && (1...1000).contains(words.count) && words.allSatisfy { $0.utf16.count <= 100 }
      && Set(words.map { $0.lowercased() }).count == words.count
    NavigationStack {
      Form {
        Section {
          TextField(L("Deck name"), text: $title)
          TextEditor(text: $content).frame(minHeight: 160).privacySensitive()
            .accessibilityLabel(L("One word or phrase per line"))
        } header: {
          Text(L("One word or phrase per line"))
        } footer: {
          VStack(alignment: .leading, spacing: 8) {
            Text(L("Cards") + " · " + String(words.count))
            if !valid && !content.isEmpty {
              Text(L("Check the name, length and duplicate cards.")).foregroundStyle(Color.negative)
            }
            Text(
              L(
                "Use your own words. Enter up to 1,000 different cards, 100 characters each. Decks stay on this device."
              ))
          }
        }
        Button {
          let reply = store.run("partyDeck", ["action": "save", "name": name, "members": words])
          if let id = reply?.savedId,
            let deck = reply?.view?.partyDecks?.first(where: { $0.id == id })
          {
            select(deck)
            dismiss()
          }
        } label: {
          Label(L("Save deck"), systemImage: "checkmark")
        }.disabled(!valid)
      }
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle(L("New deck")).navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            dismiss()
          } label: {
            Label(L("Cancel"), systemImage: "xmark")
          }
        }
      }
      .overlay(alignment: .top) { ProblemBanner() }
    }
  }
}

// Re-arm only near vertical so holding the phone flat cannot count multiple cards.
private struct TiltGate {
  var armed = false
  var previous = 0

  mutating func sample(_ z: Double) -> String? {
    guard z.isFinite, abs(z) <= 1.5 else {
      armed = false
      previous = 0
      return nil
    }
    let direction = z > 0.72 ? 1 : z < -0.72 ? -1 : 0
    let fired = armed && direction != 0 && previous == direction
    previous = direction
    if abs(z) < 0.3 { armed = true }
    guard fired else { return nil }
    armed = false
    return direction < 0 ? "guess" : "skip"
  }
}

struct PartySubmit: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.scenePhase) private var phase
  let match: Match
  let draw: PartyDraw
  let score: ScoreAction

  var body: some View {
    Button {
      guard phase == .active, store.foreground, store.openMatch == match.id else { return }
      store.run(
        "score",
        [
          "id": match.id, "revision": match.revision, "entryRevision": match.entryRevision,
          "cardRevision": draw.revision, "action": "score",
          "values": ["points": String(draw.points)],
        ])
    } label: {
      Label(score.label, systemImage: "checkmark.circle")
    }.buttonStyle(ScoreButton(primary: true))
  }
}

struct PartyTurn: View {
  @EnvironmentObject private var store: ScoreStore
  @Environment(\.scenePhase) private var phase
  @AppStorage("partyTilt") private var tilt = false
  let match: Match
  let draw: PartyDraw
  let canSubmit: Bool
  @State private var unavailable = false

  private var active: Bool { phase == .active && store.foreground && store.openMatch == match.id }
  private var showing: Bool {
    guard active, draw.card != nil, let end = match.deadline else { return false }
    return end > Int64(Date().timeIntervalSince1970 * 1000)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if !showing { Text(draw.name).font(.headline) }
      if let card = draw.card, showing {
        Text(card).font(.largeTitle.bold()).multilineTextAlignment(.center)
          .privacySensitive().frame(maxWidth: .infinity, minHeight: 92)
          .matchBox(Color.ocean.opacity(0.1))
        ScoreRow {
          Button {
            move("skip")
          } label: {
            Label(L("Pass"), systemImage: "arrow.right").font(.headline).frame(minHeight: 66)
          }.buttonStyle(ScoreButton()).disabled(draw.remaining < 2)
          Button {
            move("guess")
          } label: {
            Label(L("Got it"), systemImage: "checkmark").font(.headline).frame(minHeight: 66)
          }.buttonStyle(ScoreButton(primary: true))
        }
      } else {
        Text(draw.remaining == 0 ? L("All cards guessed") : L("Card hidden"))
          .font(.subheadline).foregroundStyle(.secondary)
      }
      if canSubmit && draw.undo {
        Button {
          move("undo")
        } label: {
          Label(L("Undo last card"), systemImage: "arrow.uturn.backward")
        }.buttonStyle(ScoreButton())
      }
      if !showing || tilt {
        Toggle(L("Use tilt controls"), isOn: $tilt).font(.subheadline.bold()).tint(.ocean)
      }
      if tilt && (!showing || unavailable) {
        Text(
          unavailable
            ? L("Tilt controls unavailable. Use the buttons.")
            : L(
              "Hold the phone upright, tilt the screen down for a correct answer or up to pass, then return to upright."
            )
        )
        .font(.footnote).foregroundStyle(.secondary)
      }
    }
    .task(id: showing && tilt ? match.revision : nil) {
      guard showing, tilt else { return }
      let sensor = CMMotionManager()
      unavailable = !sensor.isAccelerometerAvailable
      guard !unavailable else { return }
      sensor.accelerometerUpdateInterval = 0.06
      sensor.startAccelerometerUpdates()
      defer { sensor.stopAccelerometerUpdates() }
      var gate = TiltGate()
      var revision = draw.revision
      var lastSample = 0.0
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 80_000_000)
        guard !Task.isCancelled, tilt, showing, store.library.match?.revision == match.revision,
          let current = store.library.match?.party, current.card != nil
        else { break }
        if revision != current.revision {
          revision = current.revision
          gate = TiltGate()
        }
        guard let sample = sensor.accelerometerData, sample.timestamp > lastSample else { continue }
        lastSample = sample.timestamp
        // iOS reports acceleration with the opposite sign of Android gravity.
        if let command = gate.sample(-sample.acceleration.z) {
          move(command, card: current)
        }
      }
    }
  }

  private func move(_ action: String, card: PartyDraw? = nil) {
    let current = card ?? draw
    guard active, store.library.match?.revision == match.revision,
      store.library.match?.party?.revision == current.revision,
      action != "skip" || current.remaining > 1,
      action == "undo" || showing
    else { return }
    store.run(
      "partyCard",
      [
        "id": match.id, "revision": match.revision, "cardRevision": current.revision,
        "action": action,
      ])
  }
}
