import SwiftUI

struct ExerciseNotesSheet: View {
    enum Tab: String, CaseIterable {
        case session = "This Session"
        case all = "All Notes"
    }

    let sessionExercises: [String]
    let onSelect: (String) -> Void

    @EnvironmentObject private var notesStore: ExerciseNotesStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: Tab = .session
    @State private var searchText: String = ""

    private var orderedSessionExercises: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for name in sessionExercises {
            let key = ExerciseKeyNormalizer.normalize(name)
            if seen.insert(key).inserted {
                ordered.append(name)
            }
        }
        return ordered
    }

    private var filteredAllNotes: [ExerciseNote] {
        let _ = notesStore.refreshToken
        let all = notesStore.allNotes()
        guard searchText.isEmpty == false else { return all }
        let term = searchText.lowercased()
        return all.filter {
            $0.displayName.lowercased().contains(term) || $0.noteText.lowercased().contains(term)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                segmentControl
                ScrollView {
                    VStack(spacing: 12) {
                        if selectedTab == .session {
                            if orderedSessionExercises.isEmpty {
                                emptyState("No exercises in this session yet.")
                            } else {
                                ForEach(orderedSessionExercises, id: \.self) { name in
                                    noteRow(name: name, note: notesStore.note(for: name))
                                }
                            }
                        } else {
                            if filteredAllNotes.isEmpty {
                                emptyState("No notes found.")
                            } else {
                                ForEach(filteredAllNotes, id: \.id) { note in
                                    noteRow(name: note.displayName, note: note)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, AppStyle.contentPaddingLarge)
                    .padding(.vertical, 4)
                }
            }
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search notes")
            .navigationTitle("Exercise Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .atlasBackground()
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var segmentControl: some View {
        HStack(spacing: 10) {
            ForEach(Tab.allCases, id: \.self) { tab in
                Button {
                    Haptics.playLightTap()
                    selectedTab = tab
                } label: {
                    Text(tab.rawValue)
                        .appFont(.footnote, weight: .semibold)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(
                            Capsule()
                                .fill(tab == selectedTab ? Color.white.opacity(0.16) : Color.white.opacity(0.08))
                        )
                        .overlay(
                            Capsule()
                                .stroke(Color.white.opacity(tab == selectedTab ? 0.55 : 0.18), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, AppStyle.contentPaddingLarge)
    }

    private func noteRow(name: String, note: ExerciseNote?) -> some View {
        Button {
            Haptics.playLightTap()
            onSelect(name)
        } label: {
            AtlasRowPill {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(name)
                            .appFont(.body, weight: .semibold)
                            .foregroundStyle(.primary)
                            .responsiveTitle()
                        if let note, note.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                            Text(note.noteText.trimmingCharacters(in: .whitespacesAndNewlines))
                                .appFont(.footnote, weight: .regular)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        } else {
                            Text("Add note")
                                .appFont(.footnote, weight: .semibold)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "pencil")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(10)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func emptyState(_ message: String) -> some View {
        VStack(spacing: 8) {
            Text(message)
                .appFont(.body, weight: .semibold)
                .foregroundStyle(.secondary)
            Text("Notes stay local even if sync is offline.")
                .appFont(.footnote, weight: .medium)
                .foregroundStyle(.secondary.opacity(0.8))
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 40)
    }
}
