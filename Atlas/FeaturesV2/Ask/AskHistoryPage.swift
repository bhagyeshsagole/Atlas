import SwiftUI

/// Past conversations, the newest first. Opening one goes on where it ended.
struct AskHistoryPage: View {
    let stores: AthleteStores
    let open: (AskThread) -> Void
    @State private var search = ""

    private var threads: [AskThread] {
        let all = stores.ask.past.threads
        return search.trimmed.isEmpty ? all : all.filter { $0.turns.contains { $0.question.localizedStandardContains(search) } }
    }

    var body: some View {
        let days = Dictionary(grouping: threads) { Calendar.current.startOfDay(for: $0.changed) }.sorted { $0.key > $1.key }
        AtlasList {
            if !stores.ask.past.isOn { Section { Text("Atlas doesn’t keep new conversations. You can change this under What Atlas may send.").font(.subheadline) } }
            ForEach(days, id: \.key) { day, threads in
                Section(Words.day(day)) {
                    ForEach(threads) { thread in
                        Button { open(thread) } label: { ThreadRow(thread: thread) }.buttonStyle(PressStyle())
                            .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { withAnimation(.smooth) { stores.ask.past.remove(thread.id) } } }
                    }
                }
            }
        }
        .overlay {
            if threads.isEmpty {
                VStack(spacing: AtlasDesign.Space.group) {
                    DotView(picture: .pentagon(size: 6, core: 1, parts: DayShape.Kind.allCases.map { .init(DotRole($0), 0) }, body: [], palette: Look.shared.palette)).frame(width: 120, height: 120).accessibilityHidden(true)
                    Text(search.trimmed.isEmpty ? "No conversations yet." : "No conversation with these words.").font(.title3).foregroundStyle(AtlasDesign.Ink.primary)
                }
            }
        }
        .modifier(ThreadSearch(text: $search, isOn: !stores.ask.past.threads.isEmpty))
        .navigationTitle("Conversations").navigationBarTitleDisplayMode(.inline)
        .task { await stores.ask.past.load() }
    }
}

/// The search field, once there is something to find.
private struct ThreadSearch: ViewModifier {
    @Binding var text: String
    let isOn: Bool
    func body(content: Content) -> some View { if isOn { content.searchable(text: $text, prompt: "Find a conversation") } else { content } }
}

struct ThreadRow: View {
    let thread: AskThread

    var body: some View {
        let count = thread.turns.count
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(thread.title.isEmpty ? "A photo" : thread.title).lineLimit(2)
                Text("\(Words.time(thread.changed)), \(count == 1 ? "1 message" : "\(count) messages")").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(AtlasDesign.Ink.secondary.opacity(0.6)).accessibilityHidden(true)
        }
        .foregroundStyle(AtlasDesign.Ink.primary).frame(minHeight: AtlasDesign.Layout.hit).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
