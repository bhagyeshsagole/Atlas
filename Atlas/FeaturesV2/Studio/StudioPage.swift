import SwiftUI
import PhotosUI

struct StudioPage: View {
    let stores: AthleteStores
    var workout: UUID?
    @State private var deleting: StudioProject?
    private var studio: StudioStore { stores.studio }
    var body: some View {
        let projects = studio.projects.filter { workout == nil || $0.workout == workout }
        AtlasPage {
            RecordsStatus(stores: stores)
            if let id = workout {
                AthleteState(state: stores.history.state, name: "session", retry: { await stores.history.load(everything: true) }) { history in
                    if let session = history.facts.first(where: { $0.id == id }) {
                        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.discipline.displayTitle).font(.title2)
                                Text(WorkoutLook.when(session.date)).foregroundStyle(AtlasDesign.Ink.secondary)
                            }
                            templates(id)
                        }
                    } else { Text("This session isn’t in your history.") }
                } empty: { Text("This session isn’t in your history.") }
            } else {
                Text("Turn a session into a picture with your own numbers on it.").font(.title3).fixedSize(horizontal: false, vertical: true)
            }
            if !projects.isEmpty {
                AtlasSection("Saved pictures") {
                    VStack(spacing: 0) {
                        ForEach(projects) { item in
                            let name = StoryTemplate.all.first { $0.id == item.template }?.name ?? "Your own picture"
                            HStack(spacing: 0) {
                                NavigationLink { StudioEditor(stores: stores, project: item) } label: { AtlasRow(name, detail: item.updatedAt.formatted(date: .abbreviated, time: .shortened), opens: true) }.buttonStyle(PressStyle())
                                Button("Delete \(name)", systemImage: "trash") { deleting = item }.labelStyle(TapIcon()).foregroundStyle(AtlasDesign.Ink.secondary)
                            }
                        }
                    }
                }
            }
            NavigationLink { StudioEditor(stores: stores, project: studio.start(nil, workout: workout)) } label: { AtlasRow("Start with a blank picture", opens: true) { Image(systemName: "plus").frame(width: 28) } }.buttonStyle(PressStyle())
            if workout == nil {
                AtlasSection("Choose a session") {
                    AthleteState(state: stores.history.state, name: "training history", retry: { await stores.history.load(everything: true) }) { history in
                        LazyVStack(spacing: 0) {
                            ForEach(history.facts.sorted { $0.date > $1.date }) { fact in
                                NavigationLink { StudioPage(stores: stores, workout: fact.id) } label: { AtlasRow(fact.discipline.displayTitle, detail: WorkoutLook.when(fact.date), opens: true) }.buttonStyle(PressStyle())
                            }
                        }
                    } empty: { Text("Save a workout to use its numbers here.") }
                }
            }
        }
        .disabled(!stores.sharing.scope.canEdit)
        .navigationTitle("Atlas Studio").navigationBarTitleDisplayMode(.inline)
        .task {
            if let workout, !stores.history.current.facts.contains(where: { $0.id == workout }) {
                await stores.history.load(everything: true)
            }
        }
        .alert("Delete this picture?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { project in
            Button("Delete picture", role: .destructive) {
                studio.remove(project)
                if let name = project.photo { StudioPhotos(account: stores.account).remove(name) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func templates(_ id: UUID) -> some View {
        let art = StudioArtwork(stores: stores, workout: id)
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 16) {
                ForEach(studio.templates(for: id)) { template in
                    let project = studio.start(template.spacedForPrint, workout: id)
                    let title = template.id == "run.route" ? "Run summary" : template.name
                    NavigationLink {
                        StudioEditor(stores: stores, project: project)
                    } label: {
                        VStack(alignment: .leading) {
                            StudioSurface(art: art, layers: project.visible(values: art.values).filter(art.drawable), darkInk: false)
                                .allowsHitTesting(false).aspectRatio(9 / 16, contentMode: .fit)
                                .background(.black).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                                .accessibilityHidden(true)
                            Text(title).font(.subheadline.weight(.medium))
                        }.frame(width: 196)
                    }.buttonStyle(PressStyle())
                }
            }.scrollTargetLayout()
        }.scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden).scrollClipDisabled()
    }
}

struct StudioEditor: View {
    let stores: AthleteStores
    @State var project: StudioProject
    @State private var selected: UUID?
    @State private var transient: OverlayLayer?
    @State private var photo: Data?
    @State private var cutout: Data?
    @State private var background: CGImage?
    @State private var subject: CGImage?
    @State private var imageChoice: PhotosPickerItem?
    @State private var changedPhoto = false
    @State private var busy = false
    @State private var status: String?
    @State private var caption = ""
    @State private var transparent = false
    @State private var picture: StudioPicture?
    @State private var playback: Date?
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    private var art: StudioArtwork { StudioArtwork(stores: stores, workout: project.workout) }
    private var layer: OverlayLayer? { project.layers.first { $0.id == selected } }
    private var shown: [OverlayLayer] { project.visible(values: art.values).filter(art.drawable) }
    private var files: StudioPhotos { StudioPhotos(account: stores.account) }
    private var policy: MotionBudgetPolicy { .current(reduceMotion: reduced) }

    var body: some View {
        AtlasPage(spacing: AtlasDesign.Space.group) {
            Picker("Format", selection: $project.format) { ForEach(StudioFormat.allCases) { Text($0.rawValue.athleteTitle).tag($0) } }.pickerStyle(.segmented)
            canvas
                .aspectRatio(Double(project.format.width) / Double(project.format.height), contentMode: .fit)
                .frame(maxWidth: 460, maxHeight: 490)
                .frame(maxWidth: .infinity)
            toolbar
            if busy { ProgressView("Preparing picture") }
            if let status { Text(status).font(.callout) }
            layers
            options
            VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                Toggle("Leave out the background", isOn: $transparent)
                Button("Prepare picture") { Task { await export() } }
                    .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: busy)).disabled(busy || (shown.isEmpty && (transparent || photo == nil)))
            }
        }
        .navigationTitle("Edit picture").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(busy || !stores.sharing.scope.canEdit) } }
        .onAppear { selected = selected ?? shown.first?.id }
        .onChange(of: phase) { if phase != .active { playback = nil } }
        .onDisappear { playback = nil }
        .task(id: imageChoice) { await loadPhoto() }
        .task(id: playback) {
            guard playback != nil else { return }
            do { try await Task.sleep(for: .seconds(4)); playback = nil } catch { return }
        }
        .onChange(of: project) { picture = nil }
        .onChange(of: transparent) { picture = nil }
        .sheet(isPresented: Binding(get: { picture != nil }, set: { if !$0 { picture = nil } })) {
            if let picture, let image = UIImage(data: picture.bytes) {
                AtlasSheet("Your picture", done: "Close") {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)).accessibilityLabel("Final picture")
                    Text("Check the photo, text and measurements before sharing.")
                    ShareLink("Share picture", item: picture, preview: SharePreview("Atlas", image: Image(uiImage: image))).buttonStyle(AtlasActionStyle(emphasis: .primary))
                }
            }
        }
    }

    private var canvas: some View {
        let art = self.art
        let visible = shown.map { item in transient.flatMap { $0.id == item.id ? $0 : nil } ?? item }
        let motion = StudioMotion.make(for: visible, reduceMotion: policy.level == .still)
        return GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1 / Double(motion.framesPerSecond), paused: playback == nil || phase != .active)) { frame in
                let time = playback.map { frame.date.timeIntervalSince($0) } ?? motion.seconds
                ZStack {
                    Color.black
                    if let background {
                        Image(decorative: background, scale: 1).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                    }
                    surface(art, visible, .behindSubject, motion, time)
                    if project.usesCutout, let subject {
                        Image(decorative: subject, scale: 1).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height).clipped().allowsHitTesting(false)
                    }
                    surface(art, visible, .front, motion, time)
                }
                .contentShape(Rectangle())
                .gesture(transform(size: proxy.size))
                .gesture(UndoTap { project.undo() })
                .clipped()
            }
        }.clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func surface(_ art: StudioArtwork, _ visible: [OverlayLayer], _ depth: OverlayLayer.Depth, _ motion: StudioMotion, _ time: Double) -> some View {
        StudioSurface(art: art, layers: visible.filter { $0.depth == depth }, darkInk: false, motion: motion, time: time,
                      selected: playback == nil ? selected : nil, select: { selected = $0 })
    }

    private func transform(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4).simultaneously(with: MagnifyGesture()).simultaneously(with: RotateGesture())
            .onChanged { value in
                guard var next = layer, size.width > 0 && size.height > 0 else { return }
                if let offset = value.first?.first?.translation {
                    next.x += offset.width / size.width
                    next.y += offset.height / size.height
                    for mark in [0.0, 0.5, 1.0] {
                        if abs(next.x - mark) < 0.018 { next.x = mark }
                        if abs(next.y - mark) < 0.018 { next.y = mark }
                    }
                    if let last = transient, (last.x != next.x && [0, 0.5, 1].contains(next.x)) || (last.y != next.y && [0, 0.5, 1].contains(next.y)) {
                        HapticPlayer.shared.play(.tick)
                    }
                }
                next.scale *= Double(value.first?.second?.magnification ?? 1)
                next.degrees += value.second?.rotation.degrees ?? 0
                transient = next.clamped()
            }
            .onEnded { _ in
                guard let transient else { return }
                withAnimation(policy.level == .still ? nil : .spring(duration: 0.25, bounce: 0.05)) {
                    project.update(transient, at: .now)
                    self.transient = nil
                }
            }
    }

    private var toolbar: some View {
        HStack {
            Button("Undo", systemImage: "arrow.uturn.backward") { project.undo() }.disabled(!project.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { project.redo() }.disabled(!project.canRedo)
            Spacer()
            Button("Play animation", systemImage: "play") { playback = .now }
            PhotosPicker(selection: $imageChoice, matching: .images) { Label("Choose photo", systemImage: "photo") }
                .disabled(busy)
            Menu {
                ForEach(StudioStat.allCases.filter { art.values[$0] != nil && project.shield.allows($0) }) { stat in
                    Button(art.title(.stat(stat))) { add(.stat(stat)) }
                }
                Button("Add Atlas ring") { add(.atlasRing) }
            } label: { Label("Add layer", systemImage: "plus") }
        }
        .labelStyle(.iconOnly).font(.title3).controlSize(.large).buttonStyle(.borderless).buttonSizing(.flexible)
    }

    private var layers: some View {
        AtlasSection("Layers") {
            if shown.isEmpty { Text("Add text, a photo or a measurement.").foregroundStyle(AtlasDesign.Ink.secondary) }
            ChipFlow { ForEach(shown) { item in Button(art.title(item.content)) { selected = item.id }.buttonStyle(ChipStyle(isOn: selected == item.id)) } }
            if var item = layer, shown.contains(where: { $0.id == item.id }) {
                HStack {
                    Button(item.style == "ink" ? "Use white" : "Use black") {
                        item.style = item.style == "ink" ? "plain" : "ink"
                        project.update(item, at: .now)
                    }
                    if subject != nil && project.usesCutout {
                        Button(item.depth == .front ? "Move behind" : "Move in front") {
                            item.depth = item.depth == .front ? .behindSubject : .front
                            project.update(item, at: .now)
                        }
                    }
                    Spacer()
                    Button("Remove", role: .destructive) {
                        project.remove(item.id, at: .now)
                        selected = shown.first?.id
                    }
                    .accessibilityLabel("Remove layer")
                }
                .buttonStyle(ChipStyle())
                Text("Drag the selected layer. Pinch to size it or turn it with two fingers. Tap with two fingers to undo.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            HStack {
                TextField("Your own words", text: $caption).frame(minHeight: 44)
                Button("Add text") { add(.text(caption.trimmed)); caption = "" }.buttonStyle(ChipStyle()).disabled(caption.trimmed.isEmpty)
            }
        }
    }

    @ViewBuilder private var options: some View {
        if subject != nil { Toggle("Put the person in front of background layers", isOn: $project.usesCutout) }
        if photo != nil || project.photo != nil {
            Button("Remove photo", role: .destructive) {
                photo = nil; background = nil; subject = nil; cutout = nil; changedPhoto = true
                project.usesCutout = false
                imageChoice = nil
            }
        }
        DisclosureGroup("Privacy for this picture") {
            Text("Only visible layers appear in the picture. Check any text you type and the photo itself.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            ForEach(PrivacyShield.Rule.allCases, id: \.self) { rule in
                Toggle("Allow " + rule.rawValue.athleteTitle.lowercased(), isOn: Binding(get: {
                    !project.shield.hidden.contains(rule)
                }, set: { on in
                    if on { project.shield.hidden.remove(rule) } else { project.shield.hidden.insert(rule) }
                    selected = shown.first?.id
                }))
            }
        }
    }
    private func add(_ content: OverlayLayer.Content) {
        let next = OverlayLayer(content: content)
        project.add(next, at: .now)
        selected = next.id
    }

    private func loadPhoto() async {
        guard imageChoice != nil || (!changedPhoto && project.photo != nil) else { return }
        busy = true
        defer { busy = false }
        do {
            let input: Data?
            if let imageChoice { input = try await imageChoice.loadTransferable(type: Data.self) }
            else {
                let name = project.photo, folder = files
                input = await Task.detached { name.flatMap(folder.read) }.value
            }
            guard !Task.isCancelled else { return }
            guard let input, let image = await CommunityPhoto.decode(input) else {
                status = "This photo isn’t available on this device. Choose another photo or use a plain background."
                return
            }
            photo = input
            background = image
            changedPhoto = imageChoice != nil
            cutout = nil; subject = nil
            let mask = try? await StudioRenderer().cutout(of: input)
            guard !Task.isCancelled else { return }
            if let mask, let bitmap = await CommunityPhoto.decode(mask) {
                cutout = mask; subject = bitmap
                if changedPhoto { project.usesCutout = true }
                status = nil
            } else {
                status = "Couldn’t separate a person from the photo. All layers will appear in front."
            }
        } catch { status = "Couldn’t open this photo. Choose another one." }
    }
    private func save() {
        guard !busy, stores.sharing.scope.canEdit else { return }
        busy = true
        let old = project.photo
        Task {
            defer { busy = false }
            do {
                if changedPhoto {
                    let input = photo, folder = files
                    project.photo = try await Task.detached { try input.map(folder.save) }.value
                }
                project.updatedAt = .now
                stores.studio.save(project)
                if changedPhoto, let old { files.remove(old) }
                HapticPlayer.shared.play(.confirm)
                dismiss()
            } catch { status = "Couldn’t save the photo. Try again." }
        }
    }
    private func export() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            picture = try await art.export(project, photo: photo, cutout: cutout, transparent: transparent)
        } catch { status = "Couldn’t prepare the picture. Try again." }
    }
}

private struct UndoTap: UIGestureRecognizerRepresentable {
    let undo: () -> Void
    func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
        let tap = UITapGestureRecognizer()
        tap.numberOfTouchesRequired = 2
        return tap
    }
    func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context: Context) { undo() }
}
