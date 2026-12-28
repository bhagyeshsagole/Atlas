import SwiftUI
import PhotosUI

struct RecordsStatus: View {
    let stores: AthleteStores

    @ViewBuilder var body: some View {
        switch stores.records.status {
        case .loading: ProgressView("Loading saved entries")
        case .offline: LoadRetry("Offline. Showing entries on this device.") { await stores.records.refresh() }
        case .failed(.notDeployed): Text("Saved entries aren’t available yet.")
        case .failed: LoadRetry("Couldn’t load your saved entries.") { await stores.records.refresh() }
        case .ready: EmptyView()
        }
    }
}

struct ProjectShelf: View {
    let stores: AthleteStores
    var requested: UUID?
    @State private var selection: UUID?
    @State private var archived = false
    @State private var editing: ClimbProject?
    @State private var removing: ClimbProject?
    private var store: ClimbingStore { stores.climbing }

    var body: some View {
        let items = store.projects.filter { $0.project.archived == archived }
        AtlasPage {
            RecordsStatus(stores: stores)
            Picker("Projects", selection: $archived) {
                Text("Current").tag(false)
                Text("Archived").tag(true)
            }.pickerStyle(.segmented)
            if let requested, store.projects.allSatisfy({ $0.project.id != requested }), stores.records.status == .ready {
                Text("This project is no longer available.")
            }
            if items.isEmpty, stores.records.status == .ready {
                if archived { Text("No archived projects.").foregroundStyle(AtlasDesign.Ink.secondary) } else {
                    EmptyPicture(picture: .attempts([], palette: Look.shared.palette), sentence: "Save a climb here to track your tries across sessions.", action: stores.sharing.scope.canEdit ? "Add a project" : nil) { add() }
                }
            }
            if !items.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: AtlasDesign.Space.gutter) {
                        ForEach(items, id: \.project.id) { pair in
                            ProjectFace(stores: stores, project: pair.project, progress: pair.progress) {
                                if stores.sharing.scope.canEdit {
                                    HStack {
                                        Button("Edit") { editing = pair.project }
                                        Button(archived ? "Restore" : "Archive") {
                                            var project = pair.project
                                            project.archived.toggle()
                                            store.save(project)
                                        }
                                        Button("Delete", role: .destructive) { removing = pair.project }
                                    }
                                    .buttonStyle(ChipStyle())
                                }
                            }
                            .containerRelativeFrame(.horizontal).id(pair.project.id)
                        }
                    }.scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $selection)
                .scrollIndicators(.hidden)
                if items.count > 1 {
                    Text("Project \((items.firstIndex { $0.project.id == selection } ?? 0) + 1) of \(items.count)").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                }
            }
        }
        .navigationTitle("Projects").navigationBarTitleDisplayMode(.inline)
        .toolbar { if stores.sharing.scope.canEdit, !items.isEmpty || archived { ToolbarItem(placement: .primaryAction) { Button("Add a project", systemImage: "plus") { add() } } } }
        .onChange(of: store.projects.map(\.project.id), initial: true) { _, _ in
            if let match = store.projects.first(where: { $0.project.id == requested }), selection == nil {
                archived = match.project.archived
                selection = match.project.id
            }
        }
        .sheet(item: $editing) { project in
            NavigationStack { ProjectEditor(stores: stores, project: project) }.tint(AtlasDesign.Ink.primary).presentationBackground { AtlasRoom(isCalm: true) }
        }
        .alert("Delete this project?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { project in
            Button("Delete project", role: .destructive) {
                store.remove(project)
                if let photo = project.photo { StudioPhotos(account: stores.account).remove(photo) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Your logged climbs stay in History.") }
    }

    private func add() { editing = ClimbProject(name: "", scale: store.boulderScale, grade: "", place: .indoor) }
}

private struct ProjectFace<Actions: View>: View {
    let stores: AthleteStores
    let project: ClimbProject
    let progress: ClimbProject.Progress
    @ViewBuilder let actions: Actions
    @State private var photo: UIImage?

    private var climbs: [ClimbEntry] {
        stores.history.current.climbs.filter { $0.project == project.id }.sorted { $0.date > $1.date }
    }
    /// The best try of each session, oldest first.
    private var best: [(share: Double, isSent: Bool)] {
        Dictionary(grouping: climbs.filter { $0.highPoint != nil || $0.outcome.isSend }, by: \.session)
            .values.compactMap { $0.max { score($0) < score($1) } }.sorted { $0.date < $1.date }.map { (Double(score($0)) / 100, $0.outcome.isSend) }
    }
    private func score(_ climb: ClimbEntry) -> Int { climb.outcome.isSend ? 100 : climb.highPoint ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.group) {
            PageLead(picture: .attempts(best, palette: Look.shared.palette), meaning: best.isEmpty ? "No high points yet" : "High point of each session: " + best.map { $0.isSent ? "sent" : $0.share.formatted(.percent.precision(.fractionLength(0))) }.joined(separator: ", "),
                     figure: project.grade, note: [project.scale.label, project.place == .indoor ? "gym" : "rock", project.location].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", "), sentence: project.name)
            VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
                if let sent = progress.sentOn { Label("Sent on \(sent.formatted(date: .long, time: .omitted))", systemImage: "checkmark.circle") }
                else if let reset = project.resetsOn, let left = progress.daysLeft {
                    Text("The wall is reset on \(reset.formatted(.dateTime.month(.wide).day()))" + (left > 0 ? ", in \(TrendWords.count(left, "day", "days"))." : "."))
                }
                if progress.tries == 0 { Text("No attempts logged yet.").foregroundStyle(AtlasDesign.Ink.secondary) } else {
                    Facts([.init("Sessions", progress.sessions.formatted()), .init("Tries", progress.tries.formatted()), .init("High point", progress.highPoint.map { "\($0)%" })])
                }
            }
            if let photo { Image(uiImage: photo).resizable().scaledToFill().frame(maxWidth: .infinity).frame(height: 195).clipShape(.rect(cornerRadius: 20)).accessibilityHidden(true) }
            else if project.photo != nil { Text("The photo is on another device.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
            if project.notes?.isEmpty == false || !project.links.isEmpty {
                AtlasSection("Notes") {
                    if let note = project.notes, !note.isEmpty { Text(note) }
                    ForEach(project.links, id: \.self) { url in Link(url.host() ?? url.absoluteString, destination: url).foregroundStyle(AtlasDesign.Ink.link).buttonStyle(WordsStyle()) }
                }
            }
            if !climbs.isEmpty {
                AtlasSection("Tries") {
                    VStack(spacing: 0) {
                        ForEach(climbs) { climb in
                            AtlasRow(climb.outcome.rawValue.capitalizedFirst, detail: WorkoutLook.when(climb.date) + (climb.highPoint.map { ", high point \($0)%" } ?? ""), value: TrendWords.count(climb.attempts, "try", "tries"))
                        }
                    }
                }
            }
            if project.place == .outdoor, stores.sharing.scope.canEdit {
                NavigationLink { CragPage(store: stores.climbing, place: project.location ?? "") } label: { AtlasRow("Conditions at the crag", opens: true) }.buttonStyle(PressStyle())
            }
            actions
        }
        .task(id: project.photo) {
            photo = nil
            guard let name = project.photo else { return }
            let photos = StudioPhotos(account: stores.account)
            let data = await Task.detached { photos.read(name) }.value
            if !Task.isCancelled, let data { photo = UIImage(data: data) }
        }
    }
}

extension DotPicture {
    /// How high each session got on a project. A send is a full column, a try is light with its high point full.
    static func attempts(_ sessions: [(share: Double, isSent: Bool)], palette: DotPalette) -> DotPicture {
        let shown = Array(sessions.suffix(14)), rows = 12
        return grid(columns: 27, rows: rows, palette: palette) { x, y in
            guard x % 2 == 0 else { return nil }
            guard shown.indices.contains(x / 2) else { return Cell(.training) }
            let session = shown[x / 2], high = max(Int((session.share * Double(rows)).rounded()), 1), level = rows - y
            return Cell(.training, lit: session.isSent || level == high ? 1 : 0, hint: level <= high ? 1 : 0, part: x / 2 + 1)
        }
    }
}

struct ProjectEditor: View {
    let stores: AthleteStores
    @State var project: ClimbProject
    @State private var link = ""
    @State private var picker: PhotosPickerItem?
    @State private var pending: Data?
    @State private var busy = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AtlasForm {
            Section {
                TextField("Project name", text: $project.name)
                Picker("Place", selection: $project.place) {
                    Text("Gym").tag(ClimbPlace.indoor)
                    Text("Rock").tag(ClimbPlace.outdoor)
                }
                TextField("Location", text: Binding(get: { project.location ?? "" }, set: { project.location = $0 }))
                Picker("Scale", selection: $project.scale) {
                    ForEach(GradeScale.allCases) { Text($0.label).tag($0) }
                }.onChange(of: project.scale) { _, _ in project.grade = "" }
                Picker("Grade", selection: $project.grade) {
                    Text("Choose a grade").tag("")
                    ForEach(project.scale.choices, id: \.self) { Text($0).tag($0) }
                }
                Toggle("Reset date", isOn: Binding(get: { project.resetsOn != nil }, set: { project.resetsOn = $0 ? .now : nil }))
                if let date = project.resetsOn {
                    DatePicker("Reset", selection: Binding(get: { project.resetsOn ?? date }, set: { project.resetsOn = $0 }),
                               displayedComponents: .date)
                }
            }
            Section("Private notes") {
                TextField("Moves and holds", text: Binding(get: { project.notes ?? "" }, set: { project.notes = $0 }), axis: .vertical)
                ForEach(project.links, id: \.self) { url in Text(url.absoluteString) }
                    .onDelete { project.links.remove(atOffsets: $0) }
                TextField("Link", text: $link).keyboardType(.URL).textInputAutocapitalization(.never)
                if !link.isEmpty {
                    Button("Add link") {
                        if let url = validLink { project.links.append(url); link = "" }
                    }.disabled(validLink == nil)
                }
                let change = pending == nil && project.photo == nil ? "Choose photo" : "Change photo"
                PhotosPicker(selection: $picker, matching: .images) {
                    Label(change, systemImage: "photo")
                }
                if project.photo != nil || pending != nil || failed {
                    Button("Remove photo", role: .destructive) { picker = nil; pending = nil; project.photo = nil; failed = false }
                }
                if busy { ProgressView("Preparing photo") }
                if failed { Text("Couldn’t read the photo. Choose another or remove it.") }
                Text("The photo stays on this device.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
        .task(id: picker) {
            guard let picker else { busy = false; return }
            busy = true
            let data = try? await picker.loadTransferable(type: Data.self)
            guard !Task.isCancelled else { return }
            pending = data
            failed = data == nil
            busy = false
        }
        .navigationTitle("Climbing project").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .disabled(project.name.trimmed.isEmpty || project.grade.isEmpty || busy || failed || !link.isEmpty)
            }
        }
    }

    private var validLink: URL? {
        guard let url = URL(string: link.trimmed), ["https", "http"].contains(url.scheme), url.host != nil, !project.links.contains(url) else { return nil }
        return url
    }

    private func save() {
        let photos = StudioPhotos(account: stores.account)
        let prior = stores.climbing.projects.first { $0.project.id == project.id }?.project.photo
        if let pending {
            do { project.photo = try photos.save(pending) }
            catch { failed = true; return }
        }
        stores.climbing.save(project)
        if let prior, project.photo != prior { photos.remove(prior) }
        HapticPlayer.shared.play(.confirm)
        dismiss()
    }
}
