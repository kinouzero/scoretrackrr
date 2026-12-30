import SwiftUI

struct CorrectionEditor: View {
  @EnvironmentObject private var store: ScoreStore
  @EnvironmentObject private var board: GranBoard
  @Environment(\.dismiss) private var dismiss
  let match: Match
  let entry: HistoryEntry
  @State private var values: FormValues = [:]
  @State private var preview: (draft: FormValues, text: String)?

  private var fields: [Field] { entry.correction ?? [] }
  private var changed: Bool {
    fields.contains { (values[$0.id] ?? $0.value) != $0.value }
  }
  private var result: String? { preview?.draft == values ? preview?.text : nil }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          Text(entry.label).font(.subheadline.bold()).matchBox()
          VStack(alignment: .leading, spacing: 12) {
            if let sector = fields.first(where: { $0.id == "sector" }),
              let multiplier = fields.first(where: { $0.id == "multiplier" })
            {
              DartPad(sector: sector, multiplier: multiplier, values: $values, quick: .constant(false))
                .onAppear {
                  if values.isEmpty {
                    values = ["sector": sector.value, "multiplier": multiplier.value]
                  }
                }
            } else if match.gameId == "flip-7", let bust = fields.first {
              MatchField(field: bust, values: $values)
              if (values[bust.id] ?? bust.value) != "true" {
                let count = fields.filter {
                  $0.id.hasPrefix("card") && (values[$0.id] ?? $0.value) == "true"
                }.count
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135))], spacing: 8) {
                  ForEach(fields.dropFirst()) { field in
                    MatchField(field: field, values: $values)
                      .disabled(
                        count >= 7 && field.id.hasPrefix("card")
                          && (values[field.id] ?? field.value) != "true")
                  }
                }
                if count == 7 && !match.hint.isEmpty {
                  Label(match.hint, systemImage: "sparkles").foregroundStyle(Color.positive)
                }
              }
            } else {
              ForEach(fields) { field in
                if field.type == "text" {
                  HStack {
                    Text(field.label).font(.subheadline.bold()).frame(
                      maxWidth: .infinity, alignment: .leading)
                    TextField(field.label, text: field.binding($values))
                      .textFieldStyle(.roundedBorder).keyboardType(.numbersAndPunctuation)
                      .multilineTextAlignment(.center).frame(maxWidth: 130)
                  }
                } else {
                  MatchField(field: field, values: $values)
                }
              }
            }
          }.matchBox()
          feedback
        }.padding(16)
      }
      .scrollDismissesKeyboard(.interactively)
      .onChange(of: values["sector"]) { sector in
        let multiplier = fields.first { $0.id == "multiplier" }
        if let factor = values["multiplier"] ?? multiplier?.value,
          !DartSelection.allows(factor, for: sector)
        {
          values["multiplier"] = "1"
        }
      }
      .background(Color.canvas)
      .navigationTitle(String(format: L("Correct action %d"), entry.sequence))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button {
            dismiss()
          } label: {
            Label(L("Cancel"), systemImage: "xmark")
          }
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        Button(action: save) {
          Label(L("Save correction"), systemImage: "checkmark")
        }
        .buttonStyle(ScoreButton(primary: true))
        .disabled(!changed || result?.isEmpty != false)
        .accessibilityIdentifier("history.save")
        .padding(.horizontal, 16).padding(.vertical, 8).background(.bar)
      }
      .task(id: values) {
        guard changed else { return }
        let draft = values
        try? await Task.sleep(nanoseconds: 200_000_000)
        guard !Task.isCancelled, draft == values else { return }
        var input = draft
        input["sequence"] = String(entry.sequence)
        input["revision"] = match.revision
        let text = store.preview(
          match.id, entryRevision: match.entryRevision, action: "correct", values: input)
        preview = (draft, text ?? "")
      }
    }
  }

  @ViewBuilder private var feedback: some View {
    if !changed {
      Text(L("Edit the entry to preview the new scores. Later actions will be kept."))
        .font(.footnote).foregroundStyle(.secondary)
    } else if let result {
      if result.isEmpty {
        Label(
          L("Check the values and the following actions. This correction cannot be applied."),
          systemImage: "exclamationmark.triangle"
        ).font(.footnote).foregroundStyle(Color.negative)
      } else {
        VStack(alignment: .leading, spacing: 4) {
          Text(L("Updated scores")).font(.caption.bold()).foregroundStyle(.secondary)
          Text(result).font(.headline.monospacedDigit())
        }.matchBox(Color.ocean.opacity(0.09))
      }
    } else {
      ProgressView(L("Calculating…"))
    }
  }

  private func save() {
    guard store.openMatch == match.id, changed, result?.isEmpty == false,
      let reply = store.run(
        "correct",
        [
          "id": match.id, "revision": match.revision, "sequence": entry.sequence,
          "values": values,
        ])
    else { return }
    if board.matchID == match.id { board.feedback(reply) }
    dismiss()
  }
}
