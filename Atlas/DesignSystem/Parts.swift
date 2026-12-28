import SwiftUI

/// One large, light number with its unit or target beside it.
struct Figure: View {
    let value: String
    var note: String?
    var isSmall = false
    @ScaledMetric(relativeTo: .largeTitle) private var large = 52.0
    @ScaledMetric(relativeTo: .title) private var small = 32.0

    var body: some View {
        let number = Text(value).font(.system(size: isSmall ? small : large, weight: .light)).monospacedDigit()
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: AtlasDesign.Space.tight) {
                number
                if let note { Text(note).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary) }
            }
            VStack(alignment: .leading, spacing: 0) {
                number.minimumScaleFactor(0.5).lineLimit(1)
                if let note { Text(note).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary) }
            }
        }
        .contentTransition(.numericText())
        .accessibilityElement(children: .combine)
    }
}

/// The top of a page: its picture, one large number and one sentence.
struct PageLead: View {
    let picture: DotPicture
    /// What VoiceOver says about the picture.
    let meaning: String
    var figure: String?
    var note: String?
    var sentence: String?
    var tallest: CGFloat = 170
    /// Names under the parts of the picture, for a picture whose parts differ only by color.
    var labels: [PictureLabel] = []
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .footnote) private var labelRoom = 22
    /// The largest text has no room for them. The rows below name the same parts in the same order.
    private var showsLabels: Bool { !labels.isEmpty && !size.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            DotView(picture: picture)
                .overlay(alignment: .bottom) {
                    if showsLabels {
                        PictureLabelLayout(starts: labels.map(\.start)) { ForEach(labels, id: \.text) { Text($0.text).font(.footnote).lineLimit(1).minimumScaleFactor(0.6) } }
                            .foregroundStyle(AtlasDesign.Ink.secondary).frame(height: 0, alignment: .top).offset(y: 5)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: size.isAccessibilitySize ? tallest * 0.6 : tallest)
                .padding(.bottom, showsLabels ? labelRoom : 0)
                .accessibilityElement()
                .accessibilityLabel(meaning)
                .accessibilityAddTraits(.isImage)
            VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                if let figure { Figure(value: figure, note: note) }
                if let sentence { Text(sentence).font(.title3).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The light sheet that holds what people act on. One for each page.
struct AtlasPanel<Content: View>: View {
    /// True when content scrolls underneath. Only then it needs glass.
    var floats = false
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceTransparency) private var isOpaque

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 30, style: .continuous) }

    var body: some View {
        let inner = content.padding(AtlasDesign.Space.gutter).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(AtlasDesign.Ink.primary)
        if isOpaque {
            inner.background(AtlasDesign.Paper.solid, in: shape).overlay { shape.strokeBorder(AtlasDesign.Ink.rule) }
        } else if floats {
            inner.background(AtlasDesign.Paper.sheet(0.35), in: shape).glassEffect(.regular, in: shape)
        } else {
            inner.background(AtlasDesign.Paper.box(0.55, 0.3), in: shape)
                .overlay { shape.strokeBorder(AtlasDesign.Paper.edge) }
        }
    }
}

/// A heading and what belongs to it, without a box.
struct AtlasSection<Content: View, More: View>: View {
    let title: String
    @ViewBuilder let more: More
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder more: () -> More) {
        self.title = title
        self.content = content()
        self.more = more()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(AtlasDesign.TypeStyle.heading).accessibilityAddTraits(.isHeader)
                Spacer(minLength: AtlasDesign.Space.tight)
                more.font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.link).buttonStyle(WordsStyle(isBesideHeading: true))
            }
            content
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension AtlasSection where More == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) { self.init(title, content: content) { EmptyView() } }
}

/// A box with a heading, for things that belong together and have to be told apart at a glance.
/// The owner asked for boxes on December 27, 2026, because plain text on the room was hard to read.
struct AtlasBox<Content: View, More: View>: View {
    let title: String
    @ViewBuilder let more: More
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content, @ViewBuilder more: () -> More) {
        self.title = title
        self.content = content()
        self.more = more()
    }

    var body: some View { AtlasPanel { AtlasSection(title) { content } more: { more } } }
}

extension AtlasBox where More == EmptyView {
    init(_ title: String, @ViewBuilder content: () -> Content) { self.init(title, content: content) { EmptyView() } }
}

/// A plain row with a hairline under it: what it is on the left, the measurement on the right.
struct AtlasRow<Lead: View>: View {
    let title: String
    var detail: String?
    var value: String?
    var opens = false
    @ViewBuilder let lead: Lead
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.hasRule) private var hasRule

    init(_ title: String, detail: String? = nil, value: String? = nil, opens: Bool = false, @ViewBuilder lead: () -> Lead) {
        (self.title, self.detail, self.value, self.opens) = (title, detail, value, opens)
        self.lead = lead()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AtlasDesign.Space.related) {
                lead
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: AtlasDesign.Space.tight))
                layout {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.body)
                        if let detail { Text(detail).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let value { Text(value).font(.body.monospacedDigit()).foregroundStyle(AtlasDesign.Ink.secondary) }
                }
                if opens { Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(AtlasDesign.Ink.secondary.opacity(0.6)).accessibilityHidden(true) }
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, AtlasDesign.Space.related)
            .frame(minHeight: AtlasDesign.Layout.hit)
            if hasRule { Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5) }
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension AtlasRow where Lead == EmptyView {
    init(_ title: String, detail: String? = nil, value: String? = nil, opens: Bool = false) { self.init(title, detail: detail, value: value, opens: opens) { EmptyView() } }
}

extension EnvironmentValues {
    /// Whether a row draws its hairline. The last one in a box has none.
    @Entry var hasRule = true
}

/// Rows in a box, with a hairline between them.
struct RowStack<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in row.environment(\.hasRule, row.id != rows.last?.id) }
            }
        }
        // The last row has its own room below it.
        .padding(.bottom, -AtlasDesign.Space.tight)
    }
}

/// The round button that adds or ticks off. Dark ink on the color of its part, so it reads without color too.
struct RoundAction: View {
    let role: DotRole
    let label: String
    var symbol = "plus"
    var isDone = false
    var size: CGFloat = 60
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isDone ? "checkmark" : symbol)
                .font(.title2.weight(.medium))
                .foregroundStyle(isDone ? AtlasDesign.Ink.onPrimary : AtlasDesign.Ink.onColor)
                .frame(width: size, height: size)
                .background {
                    if isDone {
                        Circle().fill(AtlasDesign.Ink.primary)
                    } else {
                        let palette = Look.shared.palette
                        Circle().fill(.linearGradient(colors: [palette.tone(role, 0.78).color, palette.tone(role, 0.5).color], startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

/// Answers a touch at once and stays still otherwise.
struct PressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.6 : 1).contentShape(Rectangle())
    }
}

/// An icon that answers a finger anywhere in its square. A frame around a button wouldn't make its touch area larger.
struct TapIcon: LabelStyle {
    var side: CGFloat = AtlasDesign.Layout.hit
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration).labelStyle(.iconOnly).frame(minWidth: side, minHeight: side).contentShape(Rectangle())
    }
}

/// The three dots with more actions for one thing.
struct OptionsMenu<Items: View>: View {
    let name: String
    @ViewBuilder let items: Items
    init(_ name: String, @ViewBuilder items: () -> Items) { (self.name, self.items) = (name, items()) }
    var body: some View { Menu { items } label: { Label(name, systemImage: "ellipsis").labelStyle(TapIcon()) } }
}

/// Words that act, such as “All food”. They answer a finger over 44 points without taking that height beside a heading.
struct WordsStyle: ButtonStyle {
    var isBesideHeading = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.6 : 1)
            .frame(minWidth: AtlasDesign.Layout.hit, minHeight: AtlasDesign.Layout.hit, alignment: isBesideHeading ? .trailing : .leading).contentShape(Rectangle())
            .padding(.vertical, isBesideHeading ? -10 : 0)
    }
}

/// A small choice. The chosen one is dark, so it reads without color.
struct ChipStyle: ButtonStyle {
    var isOn = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, AtlasDesign.Space.inset)
            .frame(minHeight: 40)
            .foregroundStyle(isOn ? AtlasDesign.Ink.onPrimary : AtlasDesign.Ink.primary)
            .background(isOn ? AtlasDesign.Ink.primary : AtlasDesign.Paper.white(0.5), in: Capsule())
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
            .padding(.vertical, 2)
            .contentShape(Capsule())
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A page without its content: the faint dots of what would be there, one sentence and the one action that helps.
struct EmptyPicture: View {
    let picture: DotPicture
    let sentence: String
    var action: String?
    var run: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            DotView(picture: picture.unlit).frame(maxWidth: .infinity, maxHeight: 150).accessibilityHidden(true)
            Text(sentence).font(.title3).fixedSize(horizontal: false, vertical: true)
            if let action { Button(action, action: run).buttonStyle(AtlasActionStyle(emphasis: .primary)) }
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Forms and settings: the room behind rows of light paper.
struct AtlasForm<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        Form { Group { content }.listRowBackground(AtlasDesign.Paper.sheet(0.42)) }
            .scrollContentBackground(.hidden).foregroundStyle(AtlasDesign.Ink.primary).tint(AtlasDesign.Ink.primary).atlasRoom(calm: true)
    }
}

/// Content in plain rows with a hairline, straight on the room.
struct AtlasList<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        List { Group { content }.listRowBackground(Color.clear).listRowSeparatorTint(AtlasDesign.Ink.rule).listSectionSeparator(.hidden) }
            .listStyle(.grouped).headerProminence(.increased)
            .scrollContentBackground(.hidden).foregroundStyle(AtlasDesign.Ink.primary).tint(AtlasDesign.Ink.primary).atlasRoom()
    }
}

/// A page that scrolls on the room, with the margins of the phone or the iPad.
struct AtlasPage<Content: View>: View {
    var spacing = AtlasDesign.Space.section
    /// Pages that slide sideways stand on one room that doesn't move.
    var isClear = false
    @ViewBuilder let content: Content
    @Environment(\.horizontalSizeClass) private var width
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) { content }
                .padding(.horizontal, AtlasDesign.Layout.gutter(for: width))
                .padding(.top, AtlasDesign.Space.tight)
                .padding(.bottom, AtlasDesign.Space.breakBetweenSections)
                .frame(maxWidth: AtlasDesign.Layout.readingWidth)
                .frame(maxWidth: .infinity)
        }
        .foregroundStyle(AtlasDesign.Ink.primary).tint(AtlasDesign.Ink.primary)
        .labeledContentStyle(RoomyLabel())
        .modifier(PageRoom(isClear: isClear))
    }
}

/// A label beside its value, or above it when the text is too large for both. Forms do this by themselves.
private struct RoomyLabel: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: Configuration
        @Environment(\.dynamicTypeSize) private var type
        var body: some View {
            if type.isAccessibilitySize {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) { configuration.label; configuration.content }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LabeledContent(configuration).labeledContentStyle(.automatic)
            }
        }
    }
}

/// A day with its time. The two buttons stand below each other when the text is large.
struct MomentPicker: View {
    let title: String
    @Binding var date: Date
    let latest: Date
    var showsTime = true
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if type.isAccessibilitySize {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
                Text(title)
                Group {
                    DatePicker(title, selection: $date, in: ...latest, displayedComponents: .date).labelsHidden()
                    if showsTime { DatePicker("\(title), time", selection: $date, in: ...latest, displayedComponents: .hourAndMinute).labelsHidden() }
                }
                // The system's date button doesn't wrap, so a larger one would be wider than a small phone.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            DatePicker(title, selection: $date, in: ...latest, displayedComponents: showsTime ? [.date, .hourAndMinute] : .date)
        }
    }
}

private struct PageRoom: ViewModifier {
    let isClear: Bool
    func body(content: Content) -> some View { if isClear { content } else { content.atlasRoom() } }
}

/// A page that opens over another one, with its title and a way back.
struct AtlasSheet<Content: View>: View {
    let title: String
    var subtitle: String?
    var done = "Done"
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    init(_ title: String, subtitle: String? = nil, done: String = "Done", @ViewBuilder content: () -> Content) {
        (self.title, self.subtitle, self.done) = (title, subtitle, done)
        self.content = content()
    }

    var body: some View {
        NavigationStack {
            AtlasPage { content }
                .navigationTitle(title).pageSubtitle(subtitle ?? "").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(done) { dismiss() } } }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }
}

extension View {
    /// The small line under a page's title. The system's own gray is too pale on the room.
    func pageSubtitle(_ text: String) -> some View {
        navigationSubtitle(text).toolbar {
            if !text.isEmpty { ToolbarItem(placement: .subtitle) { Text(text).font(.caption).foregroundStyle(AtlasDesign.Ink.secondary).lineLimit(1) } }
        }
    }

    /// Lets rows outside a list have swipe actions. Before iOS 27 the same actions are only in the row itself.
    @ViewBuilder func swipesOnPages() -> some View {
        if #available(iOS 27, *) { swipeActionsContainer() } else { self }
    }
}
