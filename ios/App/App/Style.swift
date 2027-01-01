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

// swift-format-ignore: AlwaysUseLowerCamelCase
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
  fileprivate static func pair(_ light: String, _ dark: String) -> Color {
    let day = UIColor(Color(hex: light))
    let night = UIColor(Color(hex: dark))
    return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? night : day })
  }

  static func gameTint(_ game: String) -> Color {
    switch game {
    case "yams", "clever", "belote", "molkky": return .positive
    case "421", "flip-7", "rummy", "scrabble": return .amber
    case "times-up", "skull-king", "seven-wonders", "tarot": return .violetInk
    case "darts", "cricket", "6-qui-prend", "uno": return .negative
    default: return .ocean
    }
  }

  static let canvas = pair("f3f5fa", "0b1220")
  static let paper = pair("ffffff", "151f31")
  static let ink = pair("151e37", "f1f4ff")
  static let muted = pair("58637c", "aab4ca")
  static var ocean: Color { AccentPalette.current.tint }
  static let onOcean = pair("ffffff", "101c43")
  static var selected: Color { AccentPalette.current.selected }
  static let mist = pair("edf1f8", "202d43")
  static let edge = pair("dce3f0", "304057")
  static let inputEdge = pair("828ea8", "72809c")
  static let negative = pair("b32940", "ffacb7")
  static let positive = pair("097054", "6ee2b7")
  static let violetInk = pair("7442ba", "ccaaff")
  static let amber = pair("995000", "ffca7b")
}

struct PageBackground: View {
  @Environment(\.accentPalette) private var palette

  var body: some View {
    Color.canvas.overlay(alignment: .top) {
      LinearGradient(
        colors: [palette.tint.opacity(0.10), palette.tint.opacity(0)],
        startPoint: .topLeading, endPoint: .bottomTrailing
      )
      .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
      .frame(height: 340)
    }.ignoresSafeArea()
  }
}

struct AccentPalette: Identifiable {
  let id: String
  let name: String
  let tint: Color
  let selected: Color
  let source: String

  private init(
    _ id: String, _ name: String, _ light: String, _ dark: String, _ day: String, _ night: String
  ) {
    self.id = id
    self.name = name
    source = "#" + light
    tint = .pair(light, dark)
    selected = .pair(day, night)
  }

  static let choices = [
    AccentPalette("blue", "Blue", "2449cb", "adc1ff", "e9efff", "25345d"),
    AccentPalette("cyan", "Cyan", "006780", "79e5ff", "daf6ff", "123d4f"),
    AccentPalette("emerald", "Emerald", "006d55", "79e9c2", "ddf7ee", "113e38"),
    AccentPalette("lime", "Lime", "467000", "c3ea76", "ecf7d2", "304516"),
    AccentPalette("gold", "Gold", "855900", "ffda80", "fff1ca", "49390d"),
    AccentPalette("indigo", "Indigo", "4544b0", "bab7ff", "ecebff", "312f60"),
    AccentPalette("violet", "Purple", "7034be", "d5b3ff", "f2eaff", "3d295d"),
    AccentPalette("pink", "Pink", "a8206c", "ffadd9", "ffe8f4", "55243f"),
    AccentPalette("red", "Red", "bf1818", "ff4038", "ffe8e6", "450d0b"),
    AccentPalette("coral", "Coral", "b53527", "ffb9aa", "ffebe7", "542c31"),
  ]

  static func resolve(_ id: String?) -> Self {
    if let preset = choices.first(where: { $0.id == id }) { return preset }
    guard let id, let rgb = RGBColor(hex: id) else { return choices[0] }
    return AccentPalette(custom: rgb)
  }

  private init(custom rgb: RGBColor) {
    source = rgb.hex
    id = source
    name = "Custom color"
    tint = .pair(rgb.readable(dark: false).hex, rgb.readable(dark: true).hex)
    selected = .pair(rgb.mixed(with: RGBColor(1, 1, 1), amount: 0.90).hex,
                     rgb.mixed(with: RGBColor(0.06, 0.10, 0.16), amount: 0.85).hex)
  }

  static var current: Self {
    resolve(UserDefaults.standard.string(forKey: "accent"))
  }
}

extension EnvironmentValues {
  @Entry var accentPalette = AccentPalette.current
}

struct CustomColorPicker: View {
  let hex: String
  let change: (String) -> Void

  var body: some View {
    ColorPicker(selection: Binding(
      get: { Color(hex: hex) },
      set: { color in
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: nil) else { return }
        change(RGBColor(r, g, b).hex)
      }), supportsOpacity: false
    ) {
      HStack {
        Text(L("Custom color")).font(.subheadline.weight(.medium))
        Spacer()
        Text(hex.uppercased()).font(.footnote.monospaced()).foregroundStyle(Color.muted)
      }.frame(minHeight: 44).accessibilityHidden(true)
    }
    .accessibilityLabel(L("Custom color"))
    .accessibilityValue(hex.uppercased())
    .accessibilityIdentifier("customColor")
  }
}

enum GameTheme: String, CaseIterable {
  case standard, felt, night, lagoon, ember, graphite

  var title: String {
    switch self {
    case .standard: return L("Standard")
    case .felt: return L("Green felt")
    case .night: return L("Night")
    case .lagoon: return L("Lagoon")
    case .ember: return L("Ember")
    case .graphite: return L("Graphite")
    }
  }

  var gradient: LinearGradient {
    let colors: [String]
    switch self {
    case .standard: colors = ["0e1b3d", "1c3878", "0e1b3d"]
    case .felt: colors = ["073a33", "0d6246", "043832"]
    case .night: colors = ["13132c", "382560", "101329"]
    case .lagoon: colors = ["052838", "006077", "08263c"]
    case .ember: colors = ["421932", "893423", "3e1723"]
    case .graphite: colors = ["15181d", "414c58", "101318"]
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
    let box = RoundedRectangle(cornerRadius: 19, style: .continuous)
    return padding(inset).frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.paper, in: box).overlay(
        box.stroke(Color.edge.opacity(0.75), lineWidth: 0.7)
      )
      .shadow(color: Color.ink.opacity(0.025), radius: 3, y: 2)
  }

  func page() -> some View {
    frame(maxWidth: 1120, alignment: .leading).padding(.horizontal, 14)
      .padding(.top, 12).padding(.bottom, 22).frame(maxWidth: .infinity)
  }

  func fieldBox(inset: CGFloat = 14) -> some View {
    let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
    return padding(.horizontal, inset).frame(minHeight: 46).background(Color.paper, in: shape)
      .overlay(shape.stroke(Color.inputEdge.opacity(0.58), lineWidth: 0.85))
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
      "game-pieces-4x3": [
        "421", "5000-10000", "6-qui-prend", "seven-wonders", "belote", "cricket",
        "dominoes", "flip-7", "molkky", "petanque", "qwixx", "rummy",
      ],
      "game-pieces-3x3": [
        "scrabble", "skull-king", "skyjo", "tarot", "times-up", "clever", "uno", "darts", "yams",
      ],
      "game-pieces-extra-4x3": [
        "punto", "cabo", "trio", "carcassonne",
        "ticket-to-ride", "azul", "splendor", "poker",
        "american-pool", "english-pool", "snooker", "darts-practice",
      ],
    ]
    for (name, ids) in boards {
      let columns = ids.count / 3
      guard
        let url = Bundle.main.url(forResource: name, withExtension: "webp"),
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
      SectionSymbol(icon: icon, size: 46)
      Text(title).font(.headline).multilineTextAlignment(.center)
    }.frame(maxWidth: .infinity).padding(.vertical, 16).card()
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
    }.font(.caption.bold()).fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 10).padding(.vertical, 5)
      .foregroundStyle(color).background(color.opacity(0.13), in: Capsule())
  }
}

struct ActionStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accentPalette) private var palette
  var primary = false
  var expand = true
  var outline = false

  func makeBody(configuration: Configuration) -> some View {
    let fill: Color = primary ? palette.tint : (outline ? .paper : palette.selected)
    let tint: Color? = primary ? palette.tint : (outline ? nil : palette.tint.opacity(0.11))
    configuration.label.font(.subheadline.bold()).multilineTextAlignment(.center)
      .padding(.horizontal, 14).padding(.vertical, 7)
      .frame(maxWidth: expand ? .infinity : nil, minHeight: 44)
      .foregroundStyle(!enabled ? Color.muted : primary ? Color.onOcean : palette.tint)
      .contentShape(Capsule())
      .controlSurface(in: Capsule(), tint: tint, fill: fill, interactive: true)
      .opacity(configuration.isPressed ? 0.76 : 1)
  }
}

enum PageLayout {
  static func wide(_ width: CGFloat, _ type: DynamicTypeSize) -> Bool {
    width >= 680 && type <= .xLarge
  }
}

struct TitleWithDetail<Detail: View>: View {
  let title: String
  var font: Font = .title2.bold()
  @ViewBuilder let detail: () -> Detail

  private var heading: some View {
    Text(title).font(font).accessibilityAddTraits(.isHeader)
  }

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        heading.fixedSize()
        Spacer(minLength: 0)
        detail().fixedSize()
      }
      VStack(alignment: .leading, spacing: 5) {
        heading.fixedSize(horizontal: false, vertical: true)
        detail()
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

struct SectionSymbol: View {
  @Environment(\.accentPalette) private var palette
  let icon: String
  var size: CGFloat = 34
  var color: Color?

  var body: some View {
    Image(systemName: icon).resizable().scaledToFit()
      .fontWeight(.semibold).frame(width: size * 0.6, height: size * 0.53)
      .foregroundStyle(color ?? palette.tint).frame(width: size, height: size)
      .background(color?.opacity(0.12) ?? palette.selected,
        in: RoundedRectangle(cornerRadius: size * 0.34, style: .continuous))
      .accessibilityHidden(true)
  }
}

struct SectionHeading: View {
  let title: String
  let icon: String

  var body: some View {
    HStack(spacing: 10) {
      SectionSymbol(icon: icon)
      Text(title).font(.headline).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
    }
  }
}

struct PageActionHeading: View {
  let icon: String
  let title: String
  let actionTitle: String
  let wide: Bool
  var enabled = true
  let action: () -> Void

  private func addButton(expand: Bool) -> some View {
    Button(action: action) {
      HStack(spacing: 7) {
        Image(systemName: "plus").accessibilityHidden(true)
        Text(actionTitle)
      }
      .fixedSize(horizontal: !expand, vertical: true)
    }.buttonStyle(ActionStyle(primary: true, expand: expand)).disabled(!enabled)
  }

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 10) {
        PageHeading(icon: icon, title: title, showIcon: wide).fixedSize()
        Spacer(minLength: 0)
        addButton(expand: false)
      }
      VStack(spacing: 12) {
        PageHeading(icon: icon, title: title)
        addButton(expand: true)
      }
    }
  }
}

struct PageHeading: View {
  let icon: String
  let title: String
  var showIcon = true

  var body: some View {
    HStack(spacing: 12) {
      if showIcon { SectionSymbol(icon: icon, size: 42) }
      Text(title).font(.system(.title, design: .rounded, weight: .bold))
        .tracking(-0.65).accessibilityAddTraits(.isHeader)
    }.frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
  }
}

struct Shortcut: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accentPalette) private var palette
  let title: String
  let icon: String
  var caption: String?
  let action: () -> Void

  var body: some View {
    let dark = scheme == .dark
    let iconColor = dark ? palette.tint : Color.white
    Button(action: action) {
      Group {
        if let caption {
          VStack(spacing: 5) {
            Image(systemName: icon).font(.body.weight(.medium)).foregroundStyle(iconColor)
            Text(caption).font(.caption.weight(.semibold))
              .lineLimit(1).minimumScaleFactor(0.82)
          }
          .padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 54, maxHeight: .infinity)
        } else {
          HStack(spacing: 9) {
            Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(iconColor)
            Text(title).font(.subheadline.weight(.semibold))
              .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
          }
          .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
      }
      .accessibilityElement(children: .ignore).accessibilityLabel(title)
      .foregroundStyle(dark ? Color.ink : Color.white)
      .background(dark ? palette.selected : palette.tint,
        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
}

struct ShortcutGrid<Content: View>: View {
  var compact = false
  @ScaledMetric(relativeTo: .subheadline) private var minimum: CGFloat = 154
  @ViewBuilder let content: () -> Content

  var body: some View {
    AdaptiveGridLayout(minimum: compact ? 60 : minimum) { content() }
  }
}

// Keep cells the same height when a translated label wraps.
struct AdaptiveGridLayout: Layout {
  let minimum: CGFloat
  private let gap: CGFloat = 10

  private func columns(_ width: CGFloat, count: Int) -> Int {
    if width >= minimum * 3 + gap * 2 { return min(count, 3) }
    return width >= minimum * 2 + gap ? min(count, 2) : 1
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard !subviews.isEmpty else { return .zero }
    let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? minimum * 2 + gap
    let count = columns(width, count: subviews.count)
    let cell = (width + gap) / CGFloat(count) - gap
    let height = subviews.map { $0.sizeThatFits(.init(width: cell, height: nil)).height }.max() ?? 0
    let rows = (subviews.count + count - 1) / count
    return CGSize(width: width, height: (height + gap) * CGFloat(rows) - gap)
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    guard !subviews.isEmpty else { return }
    let count = columns(bounds.width, count: subviews.count)
    let rows = (subviews.count + count - 1) / count
    let dx = (bounds.width + gap) / CGFloat(count)
    let dy = (bounds.height + gap) / CGFloat(rows)
    for (index, item) in subviews.enumerated() {
      item.place(
        at: CGPoint(
          x: bounds.minX + CGFloat(index % count) * dx,
          y: bounds.minY + CGFloat(index / count) * dy),
        proposal: .init(width: dx - gap, height: dy - gap))
    }
  }
}

struct SearchBox: View {
  @Binding var text: String
  let hint: String
  var showsIcon = true
  var body: some View {
    HStack(spacing: 9) {
      if showsIcon {
        Image(systemName: "magnifyingglass").foregroundStyle(Color.muted).accessibilityHidden(true)
      }
      TextField(hint, text: $text, prompt: Text(hint).foregroundColor(Color.muted))
        .textFieldStyle(.plain).autocorrectionDisabled().submitLabel(.search)
        .font(.subheadline).frame(minWidth: 60)
      if !text.isEmpty {
        Button {
          text = ""
        } label: {
          Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44).contentShape(Rectangle())
            .padding(.trailing, -10)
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
  var fallback: String?
  @State private var choosing = false

  private var current: String {
    choices.first { $0.id == selected }?.name ?? fallback ?? title
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      if showsTitle { Text(title).font(.footnote.bold()) }
      Group {
        if choices.count > 12 && choices.contains(where: { Int($0.name) == nil }) {
          Button { choosing = true } label: { field }
            .sheet(isPresented: $choosing) {
              SearchableChoices(title: title, choices: choices, selected: $selected)
            }
        } else {
          Menu {
            Picker(title, selection: $selected) {
              ForEach(choices) { choice in Text(choice.name).tag(choice.id) }
            }
          } label: { field }
        }
      }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(current)
    }
  }

  private var field: some View {
    HStack {
      Text(current).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(Color.muted)
    }.font(.subheadline.weight(.medium)).frame(maxWidth: .infinity).fieldBox()
  }
}

private struct SearchableChoices: View {
  let title: String
  let choices: [Choice]
  @Binding var selected: String
  @Environment(\.dismiss) private var dismiss
  @State private var search = ""

  var body: some View {
    let query = search.libraryQuery
    let matches = choices.filter { $0.name.matchesLibraryQuery(query) }
    VStack(spacing: 12) {
      HStack {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        Spacer()
        Button { dismiss() } label: {
          Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(L("Close"))
      }
      SearchBox(text: $search, hint: L("Search"))
      ScrollView {
        LazyVStack(spacing: 0) {
          if matches.isEmpty { EmptyCard(icon: "magnifyingglass", title: L("No results")) }
          ForEach(matches) { choice in
            Button {
              selected = choice.id
              dismiss()
            } label: {
              HStack {
                Text(choice.name).multilineTextAlignment(.leading)
                Spacer()
                if selected == choice.id {
                  Image(systemName: "checkmark").bold().foregroundStyle(Color.ocean)
                }
              }.padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 48)
                .background(selected == choice.id ? Color.ocean.opacity(0.1) : .clear,
                  in: RoundedRectangle(cornerRadius: 12)).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selected == choice.id ? .isSelected : [])
            Divider()
          }
        }
      }.id(query).scrollDismissesKeyboard(.interactively)
    }.padding(.horizontal, 16).padding(.top, 12)
      .background(Color.canvas).presentationDragIndicator(.visible)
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
