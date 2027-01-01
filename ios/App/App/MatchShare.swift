import SwiftUI

struct FinalPodium: View {
  let match: Match
  @Environment(\.dynamicTypeSize) private var type

  private func detail(_ player: Participant) -> String {
    guard !match.darts, !["yams", "times-up"].contains(match.gameId) else { return "" }
    return player.detail?.replacingOccurrences(of: "🏆", with: "")
      .trimmingCharacters(in: .whitespaces) ?? ""
  }

  var body: some View {
    let rows = match.scoreRows
    let leaders = rows.filter { $0.resultPosition <= 3 }
    let stacked = type >= .xxLarge || leaders.count > 3
    let layout = stacked
      ? AnyLayout(VStackLayout(spacing: 6))
      : AnyLayout(HStackLayout(alignment: .bottom, spacing: 6))
    VStack(spacing: 10) {
      if !rows.isEmpty {
        SectionHeading(title: L("Standings"), icon: "trophy")
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      if !leaders.isEmpty {
        layout {
          ForEach(leaders) { player in
            let first = player.winner
            let tint = first ? Color.ocean : Color.muted
            VStack(spacing: 4) {
              Avatar(name: player.name, photo: player.photo, size: first ? 44 : 34,
                avatar: player.avatar, color: player.color)
              Label("#\(player.resultPosition)", systemImage: first ? "trophy.fill" : "medal")
                .font(.subheadline.bold()).foregroundStyle(tint)
              Text(player.name).font(.subheadline.bold()).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
              if !match.darts {
                TeamLineup(names: player.memberNames).foregroundStyle(Color.muted)
                  .multilineTextAlignment(.center)
              }
              Text(player.score).font(first ? .title.bold() : .title2.bold())
                .monospacedDigit().foregroundStyle(first ? Color.ocean : Color.ink)
                .minimumScaleFactor(0.7)
              if match.darts, let average = player.average, !average.isEmpty {
                Text(L("Average") + " · " + average).font(.caption.bold())
                  .foregroundStyle(Color.muted).multilineTextAlignment(.center)
              }
              let extra = detail(player)
              if !extra.isEmpty {
                Text(extra).font(.caption).foregroundStyle(Color.muted).multilineTextAlignment(.center)
              }
            }
            .padding(.horizontal, 4).padding(.bottom, 10)
            .padding(.top, stacked ? 10 : CGFloat(10 + (3 - player.resultPosition) * 9))
            .frame(maxWidth: .infinity)
            .background(tint.opacity(first ? 0.13 : 0.07), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
              if first { RoundedRectangle(cornerRadius: 16).strokeBorder(tint.opacity(0.45)) }
            }
            .accessibilityElement(children: .combine)
          }
        }
      }
      if !match.darts {
        ForEach(rows.filter { $0.resultPosition > 3 }) { player in
          HStack {
            VStack(alignment: .leading, spacing: 3) {
              Text(player.rankedName).font(.subheadline.bold())
              TeamLineup(names: player.memberNames).foregroundStyle(Color.muted)
            }
            Spacer()
            let extra = detail(player)
            if !extra.isEmpty { Text(extra).font(.caption).foregroundStyle(Color.muted) }
            Text(player.score).bold().monospacedDigit()
          }
        }
      }
      if let highlights = match.highlights {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 20) { metrics(highlights) }
          VStack(alignment: .leading) { metrics(highlights) }
        }.font(.footnote.weight(.semibold)).foregroundStyle(Color.muted)
      }
    }
  }

  @ViewBuilder private func metrics(_ stats: Match.Highlights) -> some View {
    if stats.seconds > 0 {
      Label(playingTime(stats.seconds), systemImage: "clock")
        .accessibilityLabel(L("Playing time") + " " + playingTime(stats.seconds))
    }
    Label(L("Score entries") + " · \(stats.entries)", systemImage: "list.number")
  }
}

struct MatchShare: View {
  let match: Match
  let theme: GameTheme
  @State private var card: Card?
  @State private var failed = false

  private struct Card: Identifiable {
    let id = UUID()
    let image: Image
  }

  var body: some View {
    Button {
      let renderer = ImageRenderer(
        content: ResultCard(match: match, theme: theme).environment(\.dynamicTypeSize, .large))
      renderer.scale = 2
      if let image = renderer.uiImage {
        card = Card(image: Image(uiImage: image))
      } else {
        failed = true
      }
    } label: {
      Label(L("Share results"), systemImage: "square.and.arrow.up")
    }
    .buttonStyle(ScoreButton())
    .alert(L("Could not create the results card."), isPresented: $failed) {
      Button(L("Close"), role: .cancel) {}
    }
    .sheet(item: $card) { item in
      NavigationStack {
        ScrollView {
          item.image.resizable().scaledToFit().frame(maxWidth: 540)
            .clipShape(RoundedRectangle(cornerRadius: 19))
            .accessibilityLabel(accessibleResults)
            .padding()
        }
        .background(Color.canvas)
        .navigationTitle(L("Results card"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button(L("Close")) { card = nil }
          }
        }
        .safeAreaInset(edge: .bottom) {
          ShareLink(item: item.image, preview: SharePreview(match.name, image: item.image)) {
            Label(L("Share image"), systemImage: "square.and.arrow.up")
          }.buttonStyle(ActionStyle(primary: true)).padding()
        }
      }
    }
  }

  private var accessibleResults: String {
    ([match.name] + match.scoreRows.map { $0.rankedName + " " + $0.score }).joined(separator: ", ")
  }
}

// Draw from the final scores only, with no email address, avatar, notes, or private metadata.
private struct ResultCard: View {
  let match: Match
  let theme: GameTheme

  private var date: String? {
    let parser = Date.ISO8601FormatStyle(includingFractionalSeconds: match.updatedAt.contains("."))
    guard let date = try? parser.parse(match.updatedAt) else { return nil }
    return date.formatted(
      Date.FormatStyle(date: .long, time: .omitted, locale: Locale(identifier: appLanguage)))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 10) {
        Image("BrandIcon").resizable().frame(width: 27, height: 27)
        Text("Scoretrackrr").font(.headline.weight(.heavy))
        Spacer()
        if let date { Text(date).font(.subheadline) }
      }
      HStack(spacing: 14) {
        GameIcon(id: match.gameId, size: 57)
        Text(match.name).font(.system(size: 32, weight: .heavy, design: .rounded))
      }
      VStack(spacing: 8) {
        ForEach(match.scoreRows) { player in
          HStack(spacing: 11) {
            if player.winner {
              Image(systemName: "trophy.fill").foregroundStyle(Color.yellow)
            }
            Text(player.rankedName).font(.title3.bold()).lineLimit(2).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
              Text(player.score).font(.title.bold().monospacedDigit())
              let series = [
                player.sets.map { L("Sets") + " \($0)" },
                player.legs.map { L("Legs") + " \($0)" },
              ].compactMap { $0 }
              if !series.isEmpty { Text(series.joined(separator: " · ")).font(.footnote.bold()) }
            }
          }
          .padding(14)
          .background(
            .white.opacity(player.winner ? 0.19 : 0.08), in: RoundedRectangle(cornerRadius: 14))
        }
      }
    }
    .padding(28)
    .frame(width: 540)
    .foregroundStyle(.white)
    .background(theme.gradient)
  }
}
