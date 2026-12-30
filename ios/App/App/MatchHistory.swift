import SwiftUI

struct MatchHistory: View {
  @EnvironmentObject private var store: ScoreStore
  @AccessibilityFocusState private var headingFocused: Bool
  @State private var expanded = false
  @State private var older: HistoryPage?
  @State private var failedPage: Int?
  @State private var editing: HistoryEntry?
  let match: Match
  let scrollToHeading: () -> Void

  private var current: HistoryPage { expanded ? (older ?? match.history) : match.history }
  private var visible: ArraySlice<HistoryEntry> {
    current.entries.prefix(expanded ? current.entries.count : 1)
  }

  @ViewBuilder var body: some View {
    if !current.entries.isEmpty {
      VStack(alignment: .leading, spacing: 12) {
        Group {
          if current.total > 1 {
            Button {
              expanded.toggle()
              if !expanded {
                older = nil
                failedPage = nil
              }
            } label: {
              HStack(spacing: 8) {
                title
                Spacer()
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                  .foregroundStyle(Color.ocean)
              }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? L("Collapse history") : L("Expand history"))
            .accessibilityValue(expanded && current.pages > 1 ? pageTitle : String(current.total))
            .accessibilityIdentifier("history.toggle")
          } else {
            title.accessibilityElement(children: .combine)
          }
        }
        .accessibilityAddTraits(.isHeader)
        .accessibilityFocused($headingFocused)
        .id("history-heading")
        if let failedPage {
          VStack(alignment: .leading, spacing: 8) {
            Label(
              L("Could not load this page of the action history."),
              systemImage: "exclamationmark.circle"
            )
            .font(.footnote.weight(.medium)).foregroundStyle(Color.negative)
            Button {
              navigate(failedPage)
            } label: {
              Label(L("Try again"), systemImage: "arrow.clockwise")
            }.buttonStyle(ScoreButton())
          }
        }
        if expanded && current.pages > 1 { pager }
        VStack(alignment: .leading, spacing: 0) {
          ForEach(visible) { entry in
            HStack(alignment: .top, spacing: 4) {
              HistoryRow(entry: entry, last: entry.sequence == visible.last?.sequence)
              if entry.correction != nil {
                Spacer(minLength: 0)
                Button {
                  editing = entry
                } label: {
                  Image(systemName: "pencil").font(.body.bold()).foregroundStyle(Color.ocean)
                    .frame(width: 44, height: 44)
                    .background(Color.ocean.opacity(0.09), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(format: L("Correct action %d"), entry.sequence))
                .accessibilityIdentifier("history.correct.\(entry.sequence)")
              }
            }
          }
        }
        if expanded && current.pages > 1 { pager }
      }
      .onChange(of: current.page) { _ in
        scrollToHeading()
        headingFocused = true
      }
      .sheet(item: $editing) { entry in
        CorrectionEditor(match: match, entry: entry)
      }
    }
  }

  private var title: some View {
    HStack(spacing: 8) {
      Text(L("Action history")).font(.headline)
      Text(verbatim: String(current.total))
        .font(.caption.bold().monospacedDigit()).foregroundStyle(Color.ocean)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Color.ocean.opacity(0.1), in: Capsule())
    }
  }

  private var pageTitle: String {
    String(format: L("Page %d of %d"), current.page + 1, current.pages)
  }

  private var pageIndicator: some View {
    Text("\(current.page + 1) / \(current.pages)")
      .font(.subheadline.monospacedDigit().bold()).foregroundStyle(.secondary)
      .accessibilityLabel(pageTitle)
  }

  private var pager: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 6) {
        previous
        Spacer(minLength: 0)
        pageIndicator.fixedSize()
        Spacer(minLength: 0)
        next
      }
      VStack(spacing: 4) {
        pageIndicator
        HStack(spacing: 6) {
          previous
          Spacer(minLength: 4)
          next
        }
      }
    }.buttonStyle(ScoreButton())
  }

  @ViewBuilder private var previous: some View {
    if current.pages > 3 { link(0, "backward.end.fill", L("Most recent actions")) }
    link(current.page - 1, "chevron.backward", L("Previous page"))
  }

  @ViewBuilder private var next: some View {
    link(current.page + 1, "chevron.forward", L("Next page"))
    if current.pages > 3 { link(current.pages - 1, "forward.end.fill", L("Oldest actions")) }
  }

  private func link(_ page: Int, _ icon: String, _ label: String) -> some View {
    Button {
      navigate(page)
    } label: {
      Image(systemName: icon)
    }
    .frame(width: 44)
    .disabled(page < 0 || page >= current.pages || page == current.page)
    .accessibilityLabel(label)
    .accessibilityValue(pageTitle)
  }

  private func navigate(_ page: Int) {
    guard page != current.page, page >= 0, page < current.pages else { return }
    do {
      let result = try store.history(id: match.id, revision: match.revision, page: page)
      older = page == 0 ? nil : result
      failedPage = nil
    } catch {
      failedPage = page
      scrollToHeading()
      UIAccessibility.post(
        notification: .announcement, argument: L("Could not load this page of the action history."))
    }
  }
}

private struct HistoryRow: View {
  @Environment(\.locale) private var locale
  @Environment(\.timeZone) private var timeZone
  let entry: HistoryEntry
  let last: Bool

  private var symbol: String {
    switch entry.kind {
    case "start": return "flag.fill"
    case "record": return "plus"
    case "undo": return "arrow.uturn.backward"
    case "correct": return "pencil"
    case "pause": return "pause.fill"
    case "resume": return "play.fill"
    case "cancel": return "xmark"
    case "authority_transfer": return "arrow.left.arrow.right"
    default: return "clock"
    }
  }

  private var tint: Color {
    if entry.superseded { return .secondary }
    switch entry.kind {
    case "cancel": return .negative
    case "start", "resume": return .positive
    default: return .ocean
    }
  }

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      VStack(spacing: 0) {
        Image(systemName: symbol).font(.caption.bold()).foregroundStyle(tint)
          .frame(minWidth: 28, minHeight: 28)
          .background(tint.opacity(0.1), in: Circle())
        if !last { Rectangle().fill(Color.ocean.opacity(0.18)).frame(width: 1) }
      }.accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 5) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(verbatim: "#\(entry.sequence)").font(.caption.bold().monospacedDigit())
            .foregroundStyle(tint)
            .accessibilityLabel(String(format: L("Action %d"), entry.sequence))
          if let time = entry.localTime(locale: locale, timeZone: timeZone) {
            Text(time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
          }
        }
        Text(entry.label).font(.subheadline.weight(.medium))
          .foregroundStyle(entry.superseded ? Color.secondary : Color.primary)
        if entry.superseded {
          Label(L("Not counted"), systemImage: "minus.circle")
            .font(.caption.bold()).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.secondary.opacity(0.1), in: Capsule())
        }
      }
      .padding(.bottom, last ? 0 : 16)
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .combine)
  }
}

struct Pages: View {
  let index: Int
  let count: Int
  let change: (Int) -> Void
  var body: some View {
    HStack {
      Button {
        change(index - 1)
      } label: {
        Image(systemName: "arrow.left")
      }
      .frame(width: 44).disabled(index == 0).accessibilityLabel(L("Previous page"))
      Spacer()
      Text("\(index + 1) / \(count)").font(.subheadline.monospacedDigit().bold()).foregroundStyle(
        .secondary)
      Spacer()
      Button {
        change(index + 1)
      } label: {
        Image(systemName: "arrow.right")
      }
      .frame(width: 44).disabled(index + 1 >= count).accessibilityLabel(L("Next page"))
    }.buttonStyle(ScoreButton())
  }
}
