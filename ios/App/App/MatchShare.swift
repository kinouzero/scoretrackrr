import SwiftUI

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
    ([match.name] + match.players.map { $0.name + " " + $0.score }).joined(separator: ", ")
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
        ForEach(match.players.filter(\.winner) + match.players.filter { !$0.winner }) { player in
          HStack(spacing: 11) {
            if player.winner {
              Image(systemName: "trophy.fill").foregroundStyle(Color.yellow)
            }
            Text(player.name).font(.title3.bold()).lineLimit(2).minimumScaleFactor(0.7)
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
