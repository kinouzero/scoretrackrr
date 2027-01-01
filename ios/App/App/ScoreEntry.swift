import SwiftUI

extension Field {
  func binding(_ values: Binding<FormValues>) -> Binding<String> {
    Binding(get: { values.wrappedValue[id] ?? value }, set: { values.wrappedValue[id] = $0 })
  }
}

struct OptionPicker: View {
  let title: String
  let choices: [Choice]
  @Binding var value: String
  var inline = false
  var hideLabel = false
  @EnvironmentObject private var store: ScoreStore

  var body: some View {
    let layout =
      inline
      ? AnyLayout(HStackLayout(spacing: 10))
      : AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
    layout {
      if !hideLabel {
        Text(title).font(.subheadline.bold()).frame(maxWidth: .infinity, alignment: .leading)
      }
      ChoiceMenu(
        title: title, choices: choices,
        selected: Binding(
          get: { value },
          set: { choice in
            if value != choice { store.selectionFeedback() }
            value = choice
          }),
        showsTitle: false, fallback: value)
    }
  }
}

private struct NumberInput: View {
  let field: Field
  @Binding var value: String
  var compact = false
  var placeholder: String?
  var category: String?
  var sequence: FocusState<String?>.Binding?
  @FocusState private var ownFocus: String?
  var body: some View {
    let focus = sequence ?? $ownFocus
    let valid = value.isEmpty || field.accepts(value, category: category)
    // Keep an untouched zero valid, regardless of which side of the digit was tapped.
    let zero = focus.wrappedValue == field.id && value == "0"
    TextField(
      zero ? "0" : placeholder ?? field.label,
      text: Binding(
        get: { zero ? "" : value }, set: { value = $0 }
      )
    )
    .focused(focus, equals: field.id)
    .keyboardType((field.min ?? 0) < 0 ? .numbersAndPunctuation : .numberPad)
    .multilineTextAlignment(.center).font(.body.bold().monospacedDigit())
    .frame(minHeight: 44).padding(.horizontal, 4)
    .frame(maxWidth: compact ? 84 : 130)
    .background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
    .overlay(
      RoundedRectangle(cornerRadius: 10).strokeBorder(
        valid ? Color.secondary.opacity(0.42) : .red)
    )
    .accessibilityLabel(field.label)
  }
}

// Move the controls, keeping text, number glyphs and the scoring order unchanged.
struct ScoreRow<Content: View>: View {
  @AppStorage("leftHanded") private var leftHanded = false
  @Environment(\.layoutDirection) private var direction
  var spacing: CGFloat = 8
  @ViewBuilder let content: () -> Content

  var body: some View {
    HStack(spacing: spacing) { content().environment(\.layoutDirection, direction) }
      .environment(\.layoutDirection, leftHanded ? .rightToLeft : direction)
  }
}

struct MatchField: View {
  let field: Field
  @Binding var values: FormValues
  var inline = false
  var body: some View {
    let current = field.binding($values)
    switch field.type {
    case "toggle":
      Toggle(
        isOn: Binding(
          get: { current.wrappedValue == "true" },
          set: { current.wrappedValue = String($0) })
      ) {
        Text(field.label).font(.subheadline.bold())
      }.tint(.ocean).matchBox(Color.ocean.opacity(0.055))
    case "select":
      OptionPicker(title: field.label, choices: field.choices ?? [], value: current, inline: inline)
    case "number":
      ScoreRow {
        Text(field.label).font(.subheadline.bold()).frame(maxWidth: .infinity, alignment: .leading)
        NumberInput(field: field, value: current)
      }
    default:
      TextField(field.label, text: current).textFieldStyle(.roundedBorder)
    }
  }
}

struct ScoreEntry<Content: View>: View {
  let match: Match
  let entries: [ScoreAction]
  let submit: (ScoreAction, FormValues) -> Void
  let content: (AnyView) -> Content
  @AppStorage("dartsQuickEntry") private var quickEntry = false
  @FocusState private var focusedScore: String?
  @State private var values: FormValues = [:]
  @State private var mode = ""
  @State private var showBonuses = false
  @State private var editingYams = false
  private var gridEntry: Bool { match.gameId == "yams" && !match.categories.isEmpty }
  @State private var collapsed = Set<Int>()

  private var primary: ScoreAction? {
    if let choice = entries.first(where: { $0.id == mode }) { return choice }
    if match.gameId == "times-up" { return entries.first { $0.id == "score" } }
    if match.gameId == "yams" { return entries.first { $0.id == "score" } ?? entries.first }
    return entries.first
  }

  @EnvironmentObject private var store: ScoreStore
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.verticalSizeClass) private var height
  @State private var preview: (draft: ScoreDraft, text: String)?
  @State private var loadedRevision: String?
  @State private var restored: ScoreDraft?

  var body: some View {
    // Both the form and the fixed bar use the same draft. Keep the parent scroll
    // position when the engine advances to a new turn.
    VStack(spacing: 0) {
      content(AnyView(editor.id(match.entryRevision)))
      if !gridEntry, let action = primary, !(action.id == "dart" && quickEntry) {
        VStack(spacing: 6) {
          if let draw = match.party {
            Text(String(format: L("Correct answers · %d"), draw.points)).font(.subheadline.bold())
            PartySubmit(match: match, draw: draw, score: action)
          } else {
            submissionBar(action)
          }
        }
          .id(match.entryRevision)
          .padding(.horizontal, 14).padding(.vertical, 7)
          .frame(maxWidth: 1120).frame(maxWidth: .infinity)
          .background(.regularMaterial)
      }
    }
  }

  @ViewBuilder private var editor: some View {
    if !entries.isEmpty {
      fields.frame(maxWidth: .infinity)
    }
  }

  private var fields: some View {
    VStack(alignment: .leading, spacing: 12) {
      if match.gameId == "times-up" {
        timerControls
      }
      if let party = match.party {
        PartyTurn(match: match, draw: party, canSubmit: primary != nil)
      }
      if restored != nil && match.party == nil {
        HStack(spacing: 8) {
          Label(L("Entry restored"), systemImage: "clock.arrow.circlepath").font(.subheadline)
          Spacer(minLength: 0)
          Button {
            mode = ""
            values = [:]
            restored = nil
          } label: {
            Label(L("Clear entry"), systemImage: "eraser")
          }.buttonStyle(ActionStyle(expand: false))
        }
      }
      if match.party == nil, let action = primary {
        if entries.count > 1 && ["petanque", "yams", "scrabble", "poker"].contains(match.gameId) {
          actionPicker(action)
        }
        if match.gameId == "petanque" {
          CameraTool(count: 0)
        } else if ["yams", "421", "5000-10000"].contains(match.gameId),
          let roll = entries.first(where: { $0.id == "roll" || $0.id == "dice" })
        {
          let count = roll.fields.filter { $0.id.first == "d" && Int($0.id.dropFirst()) != nil }
            .count
          CameraTool(count: count) { faces in
            guard store.library.match?.id == match.id,
              store.library.match?.entryRevision == match.entryRevision,
              let scanned = CameraReading.merged(faces, expected: count, into: values)
            else { return }
            mode = roll.id
            values = scanned
            if gridEntry { editingYams = scanned["category"] != nil }
          }
        }
        if match.gameId == "skull-king" && action.id == "bids" && !action.fields.isEmpty {
          SecretBids(fields: action.fields, values: $values)
        }
        inputs(action)
      }
    }
    .sheet(isPresented: $editingYams) {
      if gridEntry, let action = primary, values["category"] != nil {
        VStack(spacing: 8) {
          HStack {
            YamsTotals(match: match)
            Button { editingYams = false } label: {
              Label(L("Close"), systemImage: "xmark").labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
            }
          }
          ScrollView {
            VStack(alignment: .leading, spacing: 12) { yamsValues(action) }
          }.scrollDismissesKeyboard(.interactively)
          submissionBar(action)
        }
        .padding(16)
        .presentationDetents(textSize.isAccessibilitySize ? [.large] : [.height(410), .large])
        .presentationDragIndicator(.visible)
      }
    }
    .onAppear {
      guard loadedRevision != match.entryRevision else { return }
      loadedRevision = match.entryRevision
      values = [:]
      mode = ""
      showBonuses = false
      editingYams = false
      collapsed.removeAll()
      focusedScore = nil
      preview = nil
      restored = nil
      guard match.party == nil else { return }
      guard let draft = store.draft(for: match), entries.contains(where: { $0.id == draft.action })
      else { return }
      mode = draft.action
      values = draft.values
      restored = draft
    }
    .onChange(of: ScoreDraft(action: primary?.id ?? "", values: values)) { draft in
      guard loadedRevision == match.entryRevision, restored != draft else { return }
      restored = nil
      store.saveDraft(draft, for: match)
    }
  }

  private func submissionBar(_ action: ScoreAction) -> some View {
    let order = focusedScore == nil ? [] : action.scoreFields(excluding: collapsed)
    // Keep room for the focused row above a landscape keyboard.
    let layout = height == .compact && !textSize.isAccessibilitySize
      ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 6))
    return layout {
      if let focusedScore, let index = order.firstIndex(of: focusedScore) {
        HStack(spacing: 8) {
          Text("\(index + 1) / \(order.count)").font(.subheadline.bold()).monospacedDigit()
          Spacer(minLength: 0)
          if index > 0 {
            Button {
              self.focusedScore = order[index - 1]
            } label: {
              Label(L("Previous field"), systemImage: "chevron.up").labelStyle(.iconOnly)
            }.frame(width: 44).accessibilityIdentifier("score.previousField")
          }
          if order.indices.contains(index + 1) {
            Button {
              self.focusedScore = order[index + 1]
            } label: {
              Label(L("Next field"), systemImage: "chevron.down")
            }
            .accessibilityIdentifier("score.nextField")
          }
          Button {
            self.focusedScore = nil
          } label: {
            Label(L("Done"), systemImage: "keyboard.chevron.compact.down")
          }
          .accessibilityIdentifier("score.finishFields")
        }
        .buttonStyle(ScoreButton(compact: true))
      }
      if order.isEmpty || !textSize.isAccessibilitySize {
        submission(action)
      }
    }
  }

  @ViewBuilder private func submission(_ action: ScoreAction) -> some View {
    let draft = ScoreDraft(action: action.id, values: values)
    let result = preview?.draft == draft ? preview?.text : nil
    let ready = action.isReady(values)
    if !action.fields.isEmpty {
      PreviewBox(
        action: action, values: values, preview: result, validationError: cardError(action)
      )
      .task(id: draft) {
        guard ready else { return }
        try? await Task.sleep(nanoseconds: 120_000_000)
        guard !Task.isCancelled else { return }
        let text = store.preview(
          match.id, entryRevision: match.entryRevision,
          action: draft.action, values: draft.values)
        preview = (draft, text ?? "")
      }
    }
    let secondary = entries.first { ["bust", "bank"].contains($0.id) }
    let layout = textSize.isAccessibilitySize && secondary != nil
      ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
    layout {
      Group {
        if match.gameId == "yams" {
          button(action, primary: true).accessibilityIdentifier("yams.submit")
        } else {
          button(action, primary: true)
        }
      }.disabled(!ready || result == "" || loadedRevision != match.entryRevision)
      if let secondary { button(secondary) }
    }.groupedControls()
  }

  @ViewBuilder private func yamsValues(_ action: ScoreAction) -> some View {
    if let category = action.fields.first(where: { $0.id == "category" }),
      let choice = category.choices?.first(where: { $0.id == action.selectedCategory(values) })
    {
      if action.id == "dice" {
        Text(choice.name).font(.headline)
        dice(action.fields)
      } else if let points = action.fields.first(where: { $0.id == "points" }),
        let scores = points.scoresByCategory?[choice.id], !scores.isEmpty
      {
        YamsPoints(field: points, category: choice, scores: scores, value: points.binding($values))
          .id(choice.id)
      }
    }
  }

  private func cardError(_ action: ScoreAction) -> String? {
    guard match.gameId == "times-up",
      let points = action.fields.first(where: { $0.id == "points" }),
      let maximum = points.max, let count = values[points.id], !count.isEmpty,
      !points.accepts(count)
    else { return nil }
    return String(format: L("Enter a number from 0 to %d."), maximum)
  }

  private var timerControls: some View {
    let layout =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
    return layout {
      ForEach(entries.filter { $0.id != "score" }) { action in
        let reset = action.id == "resetTimer"
        let label =
          primary == nil
          ? action.label
          : reset ? L("Reset") : action.id == "pauseTimer" ? L("Pause timer") : L("Resume")
        button(action, primary: !reset, title: label).accessibilityLabel(action.label)
      }
    }.groupedControls()
  }

  private func button(_ action: ScoreAction, primary: Bool = false, title: String? = nil)
    -> some View
  {
    let icons = [
      "bust": "exclamationmark.triangle", "bank": "tray.and.arrow.down",
      "startTimer": "play.fill", "pauseTimer": "pause.fill", "resetTimer": "arrow.counterclockwise",
      "handoff": "arrow.right", "nextLeg": "arrow.right", "nextRound": "arrow.right",
    ]
    return Button {
      if match.gameId == "yams" && !action.isReady(values) { return }
      // Only a new entry revision clears drafts. Rejected saves and timer pauses keep them.
      submit(action, primary && !action.fields.isEmpty ? values : [:])
    } label: {
      Label(title ?? action.label, systemImage: icons[action.id] ?? "checkmark")
    }.buttonStyle(ScoreButton(primary: primary, color: action.id == "bust" ? .negative : .ocean))
  }

  private func actionPicker(_ selected: ScoreAction) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      if match.gameId == "petanque" { Text(L("End result")).font(.headline) }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], spacing: 8) {
        ForEach(entries) { item in
          radio(item.label, selected: selected.id == item.id) { mode = item.id }
        }
      }
    }
  }

  private func radio(_ title: String, selected: Bool, perform: @escaping () -> Void) -> some View {
    Button {
      if !selected { store.selectionFeedback() }
      perform()
    } label: {
      HStack(spacing: 7) {
        Image(systemName: selected ? "largecircle.fill.circle" : "circle")
        Text(title).font(.footnote.bold()).multilineTextAlignment(.leading)
      }
      .foregroundStyle(selected ? Color.ocean : Color.primary)
      .frame(minHeight: 26).matchBox(
        selected ? Color.ocean.opacity(0.09) : .paper,
        edge: selected ? .ocean : .secondary.opacity(0.2), padding: 9)
    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
  }

  @ViewBuilder private func inputs(_ action: ScoreAction) -> some View {
    switch (match.gameId, action.id) {
    case ("times-up", "score"):
      if let points = action.fields.first(where: { $0.id == "points" }) {
        CardCountInput(field: points, value: points.binding($values))
      }
    case ("darts", "dart"), ("cricket", "dart"):
      if let sector = action.fields.first(where: { $0.id == "sector" }),
        let factor = action.fields.first(where: { $0.id == "multiplier" })
      {
        DartPad(sector: sector, multiplier: factor, values: $values, quick: $quickEntry) {
          hit, multiplier in
          guard let values = action.quickDart(sector: hit, multiplier: multiplier) else { return }
          submit(action, values)
        }
      }
    case ("darts", "visit"):
      ForEach(action.fields) { field in
        if field.id == "total" {
          ScoreRow {
            Text(field.label).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
            NumberInput(
              field: field,
              value: Binding(
                get: { values[field.id] ?? "" }, set: { values[field.id] = $0 }))
          }
        } else {
          MatchField(field: field, values: $values)
        }
      }
    case ("flip-7", "hand"):
      flipCards(action.fields)
    case ("skull-king", "result"):
      skullFields(action.fields)
    case ("5000-10000", "roll"), ("421", "roll"):
      dice(action.fields)
    case ("yams", _):
      if let category = action.fields.first(where: { $0.id == "category" }) {
        let selection = Binding(
          get: { gridEntry ? values["category"] ?? "" : action.selectedCategory(values) ?? category.value },
          set: { id in
            action.selectCategory(id, in: &values)
            if gridEntry { editingYams = true }
          })
        if gridEntry {
          if action.id == "dice", values["category"] == nil {
            let faces = (1...5).compactMap { values["d" + String($0)] }
            if faces.count == 5 {
              Text(L("Dice detected") + " · " + faces.joined(separator: " · "))
                .font(.subheadline.bold()).monospacedDigit()
            }
          }
          YamsGrid(match: match, category: category, selection: selection)
        } else {
          OptionPicker(title: category.label, choices: category.choices ?? [], value: selection)
          yamsValues(action)
        }
      }
    case ("petanque", "points"), ("molkky", "score"):
      forPoints(action.fields)
    case ("seven-wonders", _), ("qwixx", _), ("clever", _), ("carcassonne", _),
      ("ticket-to-ride", _), ("azul", _), ("splendor", _):
      scoreSheet(action.fields)
    default:
      basicFields(action.fields)
    }
  }

  @ViewBuilder private func basicFields(_ fields: [Field]) -> some View {
    let individual = fields.filter {
      $0.type == "number" && $0.id.first == "p" && Int($0.id.dropFirst()) != nil
    }
    ForEach(fields.filter { field in !individual.contains { $0.id == field.id } }) { field in
      MatchField(field: field, values: $values)
    }
    if !individual.isEmpty {
      // Keep all fields mounted while the keyboard resizes the scoring area.
      AdaptiveGridLayout(minimum: 210) {
        ForEach(individual) { field in
          ScoreRow(spacing: 8) {
            if let i = Int(field.id.dropFirst()), match.players.indices.contains(i) {
              let player = match.players[i]
              Avatar(
                name: player.name, photo: player.photo, size: 25, avatar: player.avatar,
                color: player.color)
            }
            Text(field.label).font(.subheadline.bold()).frame(
              maxWidth: .infinity, alignment: .leading)
            if match.gameId == "skull-king" {
              counter(field)
            } else {
              collectiveInput(field)
            }
          }.matchBox(padding: 9)
        }
      }
    }
  }

  @ViewBuilder private func forPoints(_ fields: [Field]) -> some View {
    ForEach(fields) { field in
      Text(field.label).font(.subheadline.bold())
      let binding = field.binding($values)
      if let choices = field.choices {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 7)], spacing: 7) {
          ForEach(choices) { option in
            radio(option.name, selected: option.id == binding.wrappedValue) {
              binding.wrappedValue = option.id
            }
          }
        }
      } else if let min = field.min, let max = field.max {
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: match.gameId == "molkky" ? 48 : 86), spacing: 7)],
          spacing: 7
        ) {
          ForEach(min...max, id: \.self) { number in
            let selected = binding.wrappedValue == String(number)
            Button {
              if !selected { store.selectionFeedback() }
              binding.wrappedValue = String(number)
            } label: {
              Text(number > 0 ? "+ \(number)" : "0").monospacedDigit()
            }.buttonStyle(ScoreButton(primary: selected, compact: true))
              .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }
      }
    }
  }

  private func counter(_ field: Field) -> some View {
    let amount = Int(values[field.id] ?? field.value) ?? 0
    let min = field.min ?? 0
    let max = field.max ?? 0
    return ScoreRow(spacing: 4) {
      Button {
        values[field.id] = String(amount - 1)
      } label: {
        Image(systemName: "minus")
      }
      .disabled(amount <= min).frame(width: 44).accessibilityLabel("− " + field.label)
      Text("\(amount) / \(max)").monospacedDigit().font(.footnote.bold()).fixedSize()
      Button {
        values[field.id] = String(amount + 1)
      } label: {
        Image(systemName: "plus")
      }
      .disabled(amount >= max).frame(width: 44).accessibilityLabel("+ " + field.label)
    }.buttonStyle(ScoreButton(compact: true))
  }

  @ViewBuilder private func skullFields(_ fields: [Field]) -> some View {
    if let won = fields.first {
      ScoreRow {
        Text(won.label).font(.subheadline.bold())
        Spacer()
        counter(won)
      }
    }
    if fields.count > 1 {
      Button {
        withAnimation { showBonuses.toggle() }
      } label: {
        Label(L("Bonuses and captures"), systemImage: showBonuses ? "chevron.up" : "sparkles")
      }.buttonStyle(ScoreButton(primary: true, color: .positive))
      if showBonuses {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 226), spacing: 9)], spacing: 9) {
          ForEach(Array(fields.dropFirst())) { field in
            let opposite = ["pirates": "king", "king": "pirates"][field.id]
            let blocked = opposite.map { (Int(values[$0] ?? "0") ?? 0) > 0 } ?? false
            ScoreRow(spacing: 8) {
              Text(field.label).font(.footnote.bold()).frame(
                maxWidth: .infinity, alignment: .leading)
              counter(field).disabled(blocked)
            }.matchBox(Color.ocean.opacity(0.06), padding: 9)
          }
        }
      }
    }
  }

  @ViewBuilder private func flipCards(_ fields: [Field]) -> some View {
    let selection = fields.filter { $0.id.hasPrefix("card") && values[$0.id] == "true" }.count
    HStack {
      Text(L("Number cards")).font(.headline)
      Spacer()
      Text("\(selection) / 7").font(.subheadline.bold()).foregroundStyle(Color.ocean)
    }
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 5), spacing: 7) {
      ForEach(0...12, id: \.self) { number in
        let key = "card" + String(number)
        let picked = values[key] == "true"
        let unavailable = !fields.contains { $0.id == key } || (selection >= 7 && !picked)
        flipButton(key, label: String(number)).disabled(unavailable)
      }
    }
    if selection == 7 {
      Label(match.hint, systemImage: "sparkles").font(.subheadline.bold())
        .foregroundStyle(Color.positive).matchBox(.positive.opacity(0.10))
    }
    let modifiers = fields.filter { !$0.id.hasPrefix("card") }
    if !modifiers.isEmpty {
      Text(L("Modifiers")).font(.subheadline.bold())
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 43), spacing: 6)], spacing: 6) {
        ForEach(modifiers) { field in
          flipButton(field.id, label: field.id == "double" ? "×2" : field.label)
        }
      }
    }
  }

  private func flipButton(_ key: String, label: String) -> some View {
    let selected = values[key] == "true"
    return Button {
      store.selectionFeedback()
      values[key] = String(!selected)
    } label: {
      Text(label).font(.body.bold().monospacedDigit())
    }.buttonStyle(ScoreButton(primary: selected, compact: true))
      .accessibilityAddTraits(selected ? .isSelected : [])
  }

  @ViewBuilder private func dice(_ fields: [Field]) -> some View {
    let diceFields = fields.filter { $0.id.first == "d" && Int($0.id.dropFirst()) != nil }
    let keeps = fields.filter { $0.id.hasPrefix("keep") }
    HStack {
      Text(L("Your roll")).font(.headline)
      Spacer()
      if !keeps.isEmpty {
        Text("\(keeps.filter { values[$0.id] == "true" }.count) / \(keeps.count)")
          .font(.subheadline.bold()).foregroundStyle(Color.ocean)
      }
    }
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 7)], spacing: 9) {
      ForEach(diceFields.indices, id: \.self) { i in
        let field = diceFields[i]
        let choice = field.binding($values)
        VStack(spacing: 6) {
          Text(field.label).font(.caption.bold()).foregroundStyle(.secondary)
          let face = Image(systemName: "die.face.\(choice.wrappedValue).fill")
            .resizable().scaledToFit().frame(width: 36, height: 36)
          if keeps.indices.contains(i) {
            let keep = keeps[i]
            let selected = values[keep.id] == "true"
            Button {
              values[keep.id] = String(!selected)
            } label: {
              VStack(spacing: 4) {
                face
                Text(selected ? L("Kept") : L("Keep")).font(.caption.bold())
              }
            }.buttonStyle(ScoreButton(primary: selected, compact: true))
              .accessibilityLabel(keep.label).accessibilityAddTraits(selected ? .isSelected : [])
            OptionPicker(
              title: field.label, choices: field.choices ?? [], value: choice, hideLabel: true)
          } else {
            Menu {
              Picker(field.label, selection: choice) {
                ForEach(field.choices ?? []) { option in Text(option.name).tag(option.id) }
              }
            } label: {
              VStack(spacing: 5) {
                face
                Text(choice.wrappedValue)
              }
            }.buttonStyle(ScoreButton(compact: true)).accessibilityLabel(field.label)
              .accessibilityValue(choice.wrappedValue)
          }
        }
      }
    }
    if let count = fields.first(where: { $0.id == "throws" }) {
      MatchField(field: count, values: $values)
    }
  }

  private func collectiveInput(_ field: Field) -> some View {
    NumberInput(
      field: field, value: field.binding($values), compact: true, sequence: $focusedScore
    )
    .onSubmit {
      let order = primary?.scoreFields(excluding: collapsed) ?? []
      if let index = order.firstIndex(of: field.id), order.indices.contains(index + 1) {
        focusedScore = order[index + 1]
      } else {
        focusedScore = nil
      }
    }
  }

  private func scoreSheet(_ fields: [Field]) -> some View {
    VStack(spacing: 12) {
      ForEach(match.players.indices, id: \.self) { index in
        let player = match.players[index]
        let prefix = "p\(index)_"
        DisclosureGroup(
          isExpanded: Binding(
            get: { !collapsed.contains(index) },
            set: { expanded in
              if expanded { collapsed.remove(index) } else { collapsed.insert(index) }
            })
        ) {
          AdaptiveGridLayout(minimum: 208) {
            ForEach(fields.filter { $0.id.hasPrefix(prefix) }) { field in
              let key = String(field.id.dropFirst(prefix.count))
              let color = [
                "yellow": Color.yellow, "blue": .blue, "green": .green, "red": .red,
                "purple": .purple, "orange": .orange,
              ][key]
              HStack {
                if let color { Circle().fill(color).frame(width: 10, height: 10) }
                Text(field.label.components(separatedBy: " · ").last ?? field.label)
                  .font(.subheadline.weight(.medium))
                Spacer()
                if field.type == "toggle" {
                  let choice = field.binding($values)
                  Toggle(
                    field.label,
                    isOn: Binding(
                      get: { choice.wrappedValue == "true" },
                      set: { choice.wrappedValue = String($0) })
                  ).labelsHidden().tint(.ocean)
                } else {
                  collectiveInput(field)
                }
              }
            }
          }.padding(.top, 12)
        } label: {
          HStack {
            Avatar(
              name: player.name, photo: player.photo, size: 28, avatar: player.avatar,
              color: player.color)
            Text(player.name).font(.headline)
          }
        }.matchBox()
      }
    }
  }
}

private struct CardCountInput: View {
  let field: Field
  @Binding var value: String
  @Environment(\.dynamicTypeSize) private var textSize
  @FocusState private var typing: Bool

  var body: some View {
    let count = Int(value)
    let maximum = field.max ?? 0
    let layout =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 6))
    VStack(alignment: .leading, spacing: 7) {
      Text(field.label).font(.subheadline.bold())
      layout {
        shortcut("0", number: 0).accessibilityLabel(L("No cards guessed"))
        HStack(spacing: 6) {
          Button {
            value = String(min(maximum, (count ?? 0) - 1))
          } label: {
            Image(systemName: "minus")
          }.frame(width: 44).disabled((count ?? 0) <= 0).accessibilityLabel(L("Remove one card"))
          NumberInput(field: field, value: $value, compact: true, placeholder: "0–\(maximum)")
            .frame(width: 84).focused($typing)
          Button {
            value = String(max(0, (count ?? 0) + 1))
          } label: {
            Image(systemName: "plus")
          }.frame(width: 44).disabled((count ?? 0) >= maximum).accessibilityLabel(L("Add one card"))
        }.buttonStyle(ScoreButton(compact: true))
        shortcut(L("All"), number: maximum).accessibilityLabel(L("All remaining cards"))
      }
    }.frame(maxWidth: 500)
  }

  private func shortcut(_ label: String, number: Int) -> some View {
    let selected = Int(value) == number
    return Button {
      value = String(number)
      typing = false
    } label: {
      Text(label)
    }.buttonStyle(ScoreButton(primary: selected, compact: true))
      .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct PreviewBox: View {
  let action: ScoreAction
  let values: FormValues
  let preview: String?
  let validationError: String?

  private var message: String {
    if let validationError { return validationError }
    if action.id == "dart", values["sector"] == nil { return L("Choose a sector, bull or miss.") }
    if action.id == "visit", values["total", default: ""].isEmpty {
      return L("Enter the visit total.")
    }
    if !action.isReady(values) { return L("Complete the entry to preview the score.") }
    guard let preview else { return L("Calculating…") }
    return preview.isEmpty ? L("Check the entry before saving.") : preview
  }

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        if preview?.isEmpty == false {
          Text(L("Before saving")).font(.caption.bold()).foregroundStyle(Color.ocean)
        }
        Text(message).font(.subheadline.weight(.medium)).monospacedDigit()
          .foregroundStyle(validationError != nil || preview == "" ? Color.negative : Color.ink)
      }
      .accessibilityElement(children: .combine)
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

private struct YamsPoints: View {
  let field: Field
  let category: Choice
  let scores: [Int]
  @Binding var value: String
  @FocusState private var editing: Bool
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(category.name).font(.headline)
      if scores.count <= 6 {
        let columns = min(scores.count, textSize.isAccessibilitySize ? 2 : 3)
        LazyVGrid(
          columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8
        ) {
          ForEach(scores, id: \.self) { score in scoreButton(score) }
        }
      } else if let minimum = scores.filter({ $0 > 0 }).min(), let maximum = scores.max() {
        let hint = String(format: L("0 or %d–%d points"), minimum, maximum)
        let valid = value.isEmpty || field.accepts(value, category: category.id)
        HStack(spacing: 10) {
          if scores.contains(0) { scoreButton(0).frame(width: 64) }
          NumberInput(field: field, value: $value, placeholder: "—", category: category.id)
            .focused($editing)
            .accessibilityIdentifier("yams.points.input")
            .accessibilityHint(hint)
          if !textSize.isAccessibilitySize { help(hint, valid: valid) }
        }
        if textSize.isAccessibilitySize { help(hint, valid: valid) }
      }
    }
  }

  private func help(_ hint: String, valid: Bool) -> some View {
    Text(hint).font(.footnote.weight(.medium)).fixedSize(horizontal: false, vertical: true)
      .foregroundStyle(valid ? Color.secondary : Color.negative)
  }

  private func scoreButton(_ score: Int) -> some View {
    let selected = Int(value) == score
    return Button {
      editing = false
      value = String(score)
    } label: {
      Text(verbatim: String(score)).monospacedDigit()
    }
    .buttonStyle(ScoreButton(primary: selected, compact: true))
    .accessibilityIdentifier("yams.points.\(score)")
    .accessibilityLabel(
      String(format: score == 0 ? L("0 points") : score == 1 ? L("1 point") : L("%d points"), score)
    )
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

struct YamsTotals: View {
  let match: Match

  var body: some View {
    let active = match.players.first(where: \.active)?.id
    ScrollViewReader { reader in
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 7) {
          ForEach(match.players) { player in
            HStack(spacing: 6) {
              if player.active {
                Avatar(name: player.name, photo: player.photo, size: 24, avatar: player.avatar,
                  color: player.color)
              }
              Text(player.name).lineLimit(1).frame(maxWidth: 140)
              Text(player.score).monospacedDigit()
            }
            .font(.subheadline.bold()).padding(.horizontal, 10).frame(minHeight: 40)
            .foregroundStyle(player.active ? Color.onOcean : Color.primary)
            .background(player.active ? Color.ocean : Color.paper, in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(player.active ? .isSelected : [])
            .id(player.id)
          }
        }
      }
      .task(id: active) { if let active { reader.scrollTo(active, anchor: .center) } }
    }
  }
}

struct YamsGrid: View {
  let match: Match
  let category: Field?
  @Binding var selection: String

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      grid
      if match.players.contains(where: { $0.detail?.isEmpty == false }) {
        DisclosureGroup(L("Show more")) {
          ForEach(match.players) { player in
            if let detail = player.detail, !detail.isEmpty {
              VStack(alignment: .leading, spacing: 4) {
                Text(player.name).font(.subheadline.bold())
                Text(detail).font(.footnote).foregroundStyle(.secondary)
              }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
            }
          }
        }.font(.subheadline.bold()).matchBox()
      }
    }
  }

  @ScaledMetric(relativeTo: .caption) private var rowHeight: CGFloat = 48
  @State private var columnWidth: CGFloat = 88

  private var grid: some View {
    let active = match.players.first(where: \.active)?.id
    let height = max(44, rowHeight)
    return HStack(alignment: .top, spacing: 4) {
      VStack(alignment: .leading, spacing: 3) {
        Text(category?.label ?? L("Category")).bold().frame(height: height)
        ForEach(match.categories.indices, id: \.self) { index in
          Text(match.categories[index]).frame(height: height)
        }
        Text(L("Total")).bold().frame(height: height)
      }
      .font(.caption.weight(.medium)).lineLimit(3).minimumScaleFactor(0.75)
      .frame(width: 104, alignment: .leading)
      ScrollViewReader { reader in
        ScrollView(.horizontal) {
          HStack(spacing: 3) {
            ForEach(match.players) { player in
              VStack(spacing: 3) {
                Text(player.name).font(.caption.bold()).lineLimit(2)
                  .frame(width: columnWidth, height: height)
                  .foregroundStyle(player.active ? Color.onOcean : Color.primary)
                  .background(player.active ? Color.ocean : Color.paper, in: RoundedRectangle(cornerRadius: 7))
                ForEach(match.categories.indices, id: \.self) { index in
                  cell(player, index).frame(height: height)
                }
                Text(player.score).font(.body.bold()).frame(width: columnWidth, height: height)
              }.id(player.id)
            }
          }
        }
        .onGeometryChange(for: CGFloat.self) { geometry in
          geometry.size.width
        } action: { width in
          let count = CGFloat(max(1, match.players.count))
          columnWidth = max(88, floor((width - 3 * (count - 1)) / count))
        }
        .task(id: active) { if let active { reader.scrollTo(active, anchor: .center) } }
      }
    }
  }

  @ViewBuilder private func cell(_ player: Participant, _ index: Int) -> some View {
    let selected = selection == String(index)
    let valid = player.active && (category?.choices?.contains { $0.id == String(index) } ?? false)
    let points = player.grid.flatMap { $0.indices.contains(index) ? $0[index] : nil }
    if valid {
      Button {
        selection = String(index)
      } label: {
        Image(systemName: selected ? "checkmark" : "pencil").frame(width: columnWidth, height: 44)
          .foregroundStyle(selected ? .onOcean : Color.ocean)
          .background(
            selected ? Color.ocean : Color.ocean.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 7))
      }.buttonStyle(.plain).accessibilityLabel(player.name + " · " + match.categories[index])
        .accessibilityAddTraits(selected ? .isSelected : [])
    } else {
      Text(points.map(String.init) ?? "·").font(.subheadline.bold().monospacedDigit())
        .frame(width: columnWidth, height: 44).background(Color.paper, in: RoundedRectangle(cornerRadius: 7))
    }
  }
}
