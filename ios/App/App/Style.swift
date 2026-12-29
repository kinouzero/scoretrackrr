import SwiftUI

var appLanguage: String {
  let choice = UserDefaults.standard.string(forKey: "language")
  if choice == "fr" || choice == "en" { return choice! }
  return Locale.preferredLanguages.first?.hasPrefix("fr") == true ? "fr" : "en"
}

private let translations = ["fr", "en"].reduce(into: [String: Bundle]()) { result, language in
  if let folder = Bundle.main.path(forResource: language, ofType: "lproj") {
    result[language] = Bundle(path: folder)
  }
}

func L(_ key: String) -> String {
  (translations[appLanguage] ?? .main).localizedString(forKey: key, value: key, table: nil)
}

extension Color {
  init(hex: String) {
    let n = UInt64(hex.drop(while: { $0 == "#" }), radix: 16) ?? 0x2449cb
    self.init(
      red: Double(n >> 16 & 255) / 255, green: Double(n >> 8 & 255) / 255,
      blue: Double(n & 255) / 255)
  }
  private static func pair(_ light: String, _ dark: String) -> Color {
    let day = UIColor(Color(hex: light))
    let night = UIColor(Color(hex: dark))
    return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? night : day })
  }

  static func gameTint(_ game: String) -> Color {
    switch game {
    case "yams", "clever", "belote", "molkky": return .positive
    case "421", "flip-7", "rummy", "scrabble": return .amber
    case "times-up", "skull-king", "seven-wonders", "tarot": return pair("7442ba", "ccaaff")
    case "darts", "cricket", "6-qui-prend", "uno": return .negative
    default: return .ocean
    }
  }

  static let canvas = pair("f6f7fb", "0d1019")
  static let paper = pair("ffffff", "171c29")
  static let ink = pair("151e37", "f1f4ff")
  static let muted = pair("58637c", "aab4ca")
  static var ocean: Color { accent(UserDefaults.standard.string(forKey: "accent") ?? "blue") }
  static func accent(_ value: String) -> Color {
    switch value {
    case "emerald": return pair("006d55", "79e9c2")
    case "violet": return pair("7034be", "d5b3ff")
    case "coral": return pair("b53527", "ffb9aa")
    default: return pair("2449cb", "adc1ff")
    }
  }
  static let onOcean = pair("ffffff", "101c43")
  static var selected: Color {
    switch UserDefaults.standard.string(forKey: "accent") {
    case "emerald": return pair("ddf7ee", "113e38")
    case "violet": return pair("f2eaff", "3d295d")
    case "coral": return pair("ffebe7", "542c31")
    default: return pair("e9efff", "25345d")
    }
  }
  static let mist = pair("eff2f8", "222b3e")
  static let edge = pair("e0e5ef", "2c3548")
  static let inputEdge = pair("828ea8", "72809c")
  static let negative = pair("b32940", "ffacb7")
  static let positive = pair("097054", "6ee2b7")
  static let amber = pair("995000", "ffca7b")
}

enum GameTheme: String, CaseIterable {
  case standard, felt, night

  var title: String {
    switch self {
    case .standard: return L("Standard")
    case .felt: return L("Green felt")
    case .night: return L("Night")
    }
  }

  var gradient: LinearGradient {
    let colors: [String]
    switch self {
    case .standard: colors = ["0e1b3d", "1c3878", "0e1b3d"]
    case .felt: colors = ["073a33", "0d6246", "043832"]
    case .night: colors = ["13132c", "382560", "101329"]
    }
    return LinearGradient(
      colors: colors.map(Color.init(hex:)), startPoint: .topLeading, endPoint: .bottomTrailing)
  }
}

// Reserve glass for controls that sit above the page. Game content stays on solid surfaces.
private struct ControlSurface<S: Shape>: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.isEnabled) private var enabled
  let shape: S
  let tint: Color?
  let fill: Color
  let interactive: Bool

  @ViewBuilder func body(content: Content) -> some View {
    if interactive && !enabled {
      content.background(Color.mist, in: shape)
        .overlay(shape.stroke(Color.edge, lineWidth: 1))
    } else if #available(iOS 26, *), !opaque && contrast != .increased {
      content.glassEffect(.regular.tint(tint).interactive(enabled && interactive), in: shape)
    } else {
      content.background(fill, in: shape)
        .overlay(shape.stroke(contrast == .increased ? Color.muted : Color.edge, lineWidth: 1))
    }
  }
}

extension View {
  func controlSurface<S: Shape>(
    in shape: S, tint: Color? = nil, fill: Color = .paper,
    interactive: Bool = false
  ) -> some View {
    modifier(ControlSurface(shape: shape, tint: tint, fill: fill, interactive: interactive))
  }

  @ViewBuilder func groupedControls() -> some View {
    if #available(iOS 26, *) {
      GlassEffectContainer(spacing: 4) { self }
    } else {
      self
    }
  }

  func card(_ inset: CGFloat = 16) -> some View {
    let box = RoundedRectangle(cornerRadius: 21, style: .continuous)
    return padding(inset).frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.paper, in: box).overlay(
        box.stroke(Color.edge.opacity(0.65), lineWidth: 0.75)
      )
      .shadow(color: Color.black.opacity(0.035), radius: 5, y: 3)
  }

  func page() -> some View {
    frame(maxWidth: 1120, alignment: .leading).padding(.horizontal, 14)
      .padding(.top, 12).padding(.bottom, 22).frame(maxWidth: .infinity)
  }

  func fieldBox(inset: CGFloat = 14) -> some View {
    let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
    return padding(.horizontal, inset).frame(minHeight: 46).background(Color.paper, in: shape)
      .overlay(shape.stroke(Color.inputEdge.opacity(0.75), lineWidth: 0.8))
  }

  func editor(_ store: ScoreStore) -> some View {
    overlay(alignment: .top) { ProblemBanner() }
      .onAppear { store.editing = true }
      .onDisappear {
        store.editing = false
        store.problem = nil
      }
  }
}

struct ProblemBanner: View {
  @EnvironmentObject private var store: ScoreStore
  var body: some View {
    if let message = store.problem {
      HStack(spacing: 12) {
        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        Text(message).frame(maxWidth: .infinity, alignment: .leading)
        Button {
          store.problem = nil
        } label: {
          Image(systemName: "xmark.circle.fill")
        }
        .accessibilityLabel(L("Close"))
      }
      .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
      .shadow(color: .black.opacity(0.1), radius: 8).padding(.horizontal)
      .onAppear { UIAccessibility.post(notification: .announcement, argument: message) }
    }
  }
}

struct GameIcon: View {
  let id: String
  var size: CGFloat = 48

  private static let artwork: [String: UIImage] = {
    var assets: [String: UIImage] = [:]
    let boards = [
      [
        "421", "5000-10000", "6-qui-prend", "seven-wonders", "belote", "cricket",
        "dominoes", "flip-7", "molkky", "petanque", "qwixx", "rummy",
      ],
      ["scrabble", "skull-king", "skyjo", "tarot", "times-up", "clever", "uno", "darts", "yams"],
    ]
    for ids in boards {
      let columns = ids.count / 3
      guard
        let url = Bundle.main.url(forResource: "game-pieces-\(columns)x3", withExtension: "webp"),
        let source = UIImage(contentsOfFile: url.path)?.cgImage
      else { continue }
      let w = source.width / columns
      let h = source.height / 3
      for (index, id) in ids.enumerated() {
        let rect = CGRect(x: index % columns * w, y: index / columns * h, width: w, height: h)
        if let tile = source.cropping(to: rect) { assets[id] = UIImage(cgImage: tile) }
      }
    }
    return assets
  }()

  var body: some View {
    Group {
      if let image = Self.artwork[id] {
        Image(uiImage: image).resizable().scaledToFit()
      } else {
        Image(systemName: "dice.fill").resizable().scaledToFit().padding(6).foregroundStyle(.tint)
      }
    }.frame(width: size, height: size).accessibilityHidden(true)
  }
}

struct EmptyCard: View {
  let icon: String
  let title: String
  var body: some View {
    VStack(spacing: 12) {
      Image(systemName: icon).font(.largeTitle).foregroundStyle(.tint)
      Text(title).multilineTextAlignment(.center).foregroundStyle(.secondary)
    }.padding(16).frame(maxWidth: .infinity).card()
  }
}

struct StatusBadge: View {
  let status: String

  static func title(_ status: String) -> String {
    switch status {
    case "in_progress": return L("In progress")
    case "paused": return L("Paused")
    case "finished": return L("Finished")
    case "cancelled": return L("Canceled")
    default: return L("Draft")
    }
  }

  private var color: Color {
    switch status {
    case "in_progress": return .positive
    case "paused": return .amber
    case "finished": return .ocean
    case "cancelled": return .negative
    default: return .secondary
    }
  }

  var body: some View {
    HStack(spacing: 5) {
      Circle().frame(width: 6, height: 6)
      Text(Self.title(status))
    }.font(.caption.bold()).fixedSize()
      .padding(.horizontal, 10).padding(.vertical, 5)
      .foregroundStyle(color).background(color.opacity(0.13), in: Capsule())
  }
}

struct ActionStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  var primary = false
  var expand = true
  var outline = false

  func makeBody(configuration: Configuration) -> some View {
    let fill: Color = primary ? .ocean : (outline ? .paper : .selected)
    let tint: Color? = primary ? .ocean : (outline ? nil : Color.ocean.opacity(0.11))
    configuration.label.font(.subheadline.bold()).multilineTextAlignment(.center)
      .padding(.horizontal, 14).padding(.vertical, 7)
      .frame(maxWidth: expand ? .infinity : nil, minHeight: 44)
      .foregroundStyle(!enabled ? Color.muted : primary ? Color.onOcean : Color.ocean)
      .contentShape(Capsule())
      .controlSurface(in: Capsule(), tint: tint, fill: fill, interactive: true)
      .opacity(configuration.isPressed ? 0.76 : 1)
  }
}

struct PageHeading: View {
  let icon: String
  let title: String
  var body: some View {
    HStack(spacing: 11) {
      Image(systemName: icon).font(.title3).foregroundStyle(Color.ocean)
        .frame(width: 40, height: 40).background(
          Color.selected, in: RoundedRectangle(cornerRadius: 12)
        )
        .accessibilityHidden(true)
      Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct SearchBox: View {
  @Binding var text: String
  let hint: String
  var body: some View {
    HStack(spacing: 9) {
      Image(systemName: "magnifyingglass").foregroundStyle(Color.muted).accessibilityHidden(true)
      TextField(hint, text: $text).textFieldStyle(.plain).autocorrectionDisabled().submitLabel(
        .search
      )
      .font(.subheadline).frame(minWidth: 60)
      if !text.isEmpty {
        Button {
          text = ""
        } label: {
          Image(systemName: "xmark.circle.fill").frame(width: 30, height: 44)
        }
        .buttonStyle(.plain).accessibilityLabel(L("Clear search"))
      }
    }.fieldBox()
  }
}

struct ChoiceMenu: View {
  let title: String
  let choices: [Choice]
  @Binding var selected: String
  var showsTitle = true
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      if showsTitle { Text(title).font(.footnote.bold()) }
      Menu {
        Picker(title, selection: $selected) {
          ForEach(choices) { choice in Text(choice.name).tag(choice.id) }
        }
      } label: {
        HStack {
          Text(choices.first { $0.id == selected }?.name ?? title).lineLimit(2)
          Spacer()
          Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(Color.muted)
        }.font(.subheadline.weight(.medium)).frame(maxWidth: .infinity).fieldBox()
      }.buttonStyle(.plain).accessibilityLabel(title)
        .accessibilityValue(choices.first { $0.id == selected }?.name ?? title)
    }
  }
}

struct PeopleTabs: View {
  @Binding var teams: Bool
  var body: some View {
    Picker(L("Players") + " / " + L("Teams"), selection: $teams) {
      Text(L("Players")).tag(false)
      Text(L("Teams")).tag(true)
    }
    .pickerStyle(.segmented).controlSize(.large)
  }
}

struct TagFlow: Layout {
  var gap: CGFloat = 6

  private func arrange(_ items: Subviews, width: CGFloat) -> ([CGPoint], CGSize) {
    var points = [CGPoint]()
    var x: CGFloat = 0
    var y: CGFloat = 0
    var height: CGFloat = 0
    var used: CGFloat = 0
    for item in items {
      let size = item.sizeThatFits(.init(width: width, height: nil))
      if x > 0 && x + size.width > width {
        x = 0
        y += height + gap
        height = 0
      }
      points.append(.init(x: x, y: y))
      used = max(used, x + size.width)
      x += size.width + gap
      height = max(height, size.height)
    }
    return (points, CGSize(width: used, height: y + height))
  }
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    arrange(subviews, width: proposal.width ?? .greatestFiniteMagnitude).1
  }
  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    let points = arrange(subviews, width: bounds.width).0
    for (index, item) in subviews.enumerated() {
      item.place(
        at: CGPoint(x: bounds.minX + points[index].x, y: bounds.minY + points[index].y),
        proposal: .init(width: bounds.width, height: nil))
    }
  }
}

struct TagList: View {
  let tags: [String]
  var body: some View {
    TagFlow {
      ForEach(tags.indices, id: \.self) { i in
        Text(tags[i]).font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
          .multilineTextAlignment(.center).padding(.horizontal, 10).padding(.vertical, 6)
          .background(Color.mist, in: RoundedRectangle(cornerRadius: 10))
      }
    }
  }
}
