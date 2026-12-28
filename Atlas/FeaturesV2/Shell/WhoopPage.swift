import AuthenticationServices
import SwiftUI

/// WHOOP: whether it is connected, what it brings, and the way in and out.
struct WhoopPage: View {
    let stores: AthleteStores
    @State private var asksEnd = false
    @Environment(\.webAuthenticationSession) private var signIn
    @Environment(\.openURL) private var openURL

    private var strap: WearableStore { stores.wearable }
    private var canEdit: Bool { stores.sharing.scope.canEdit }

    var body: some View {
        AtlasPage {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                DotView(picture: picture).frame(maxWidth: .infinity, maxHeight: 210).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2).accessibilityIdentifier("whoop.state")
                    Text(detail).font(.body).foregroundStyle(AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if canEdit {
                actions
                days
                if isConnected { permissions }
            }
            AtlasSection("What comes from WHOOP") {
                VStack(spacing: 0) {
                    AtlasRow("Nights", detail: "Times, sleep stages, the sleep you need and how regular your nights are") { PartBadge(role: .sleep, symbol: "moon") }
                    AtlasRow("Body signals", detail: "HRV, resting pulse, breathing, blood oxygen and skin temperature") { PartBadge(role: .hrv, symbol: "waveform.path.ecg") }
                    AtlasRow("Days", detail: "WHOOP’s recovery and strain, energy and steps") { PartBadge(role: .goalStep, symbol: "figure.walk") }
                    AtlasRow("Workouts", detail: "Strain, pulse, heart rate zones, energy and distance. Atlas asks once whether to add them to your log") { PartBadge(role: .training, symbol: "dumbbell") }
                    if let body = bodyWords { AtlasRow("Body", detail: body) { PartBadge(role: .energy, symbol: "scalemass") } }
                }
                Text("Atlas works out recovery, sleep and load itself, so every device counts the same way. WHOOP’s own scores have their own page and always carry its name.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            AtlasSection("Your Apple Watch and other devices") {
                Text("They come in through Apple Health. If two devices measured the same night, you choose which one counts.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                NavigationLink { SleepSourcePage(stores: stores) } label: { AtlasRow("Whose night counts", opens: true) }.buttonStyle(PressStyle())
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Your WHOOP sign-in stays on the Atlas server. This phone and other people never see it. Disconnecting ends the access at WHOOP and deletes everything that came from it. Atlas uses WHOOP’s interface for apps and isn’t made by WHOOP.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                Button { if let url = URL(string: Config.supportURL) { openURL(url) } } label: { AtlasRow("Help and contact", opens: true) }.buttonStyle(PressStyle()).accessibilityAddTraits(.isLink)
            }
        }
        .navigationTitle("WHOOP").navigationBarTitleDisplayMode(.inline)
        .task { if strap.connection == .unknown { await strap.load() } }
        .refreshable { await strap.load() }
        .confirmationDialog("Disconnect WHOOP?", isPresented: $asksEnd, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await strap.disconnect(); await stores.recovery.load() } }
        } message: { Text("Nights, signals and workouts from WHOOP are deleted from Atlas. What you logged yourself stays.") }
    }

    private var isConnected: Bool { if case .connected = strap.connection { true } else { false } }

    private var bodyWords: String? {
        guard let body = strap.body else { return nil }
        let unit = stores.strength.unit
        let parts = [body.heightCm.map { "\(Words.whole($0)) cm" }, body.weightKg.map { "\(Words.tenth(unit.from(kg: $0))) \(unit.rawValue)" }, body.maxHeartRate.map { "highest pulse \(Words.whole($0)) bpm" }].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// The last week as WHOOP saw it. Each day opens.
    @ViewBuilder private var days: some View {
        let found = Array(stores.recovery.strapDays.suffix(7).reversed())
        if !found.isEmpty {
            AtlasSection("Your WHOOP days") {
                VStack(spacing: 0) {
                    ForEach(found) { one in
                        NavigationLink { StrapDayPage(stores: stores, day: one.day) } label: { AtlasRow(Words.day(one.day), detail: StrapWords.short(one), opens: true) }.buttonStyle(PressStyle())
                    }
                }
            }
        }
    }

    private var permissions: some View {
        AtlasPanel {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                StrapUseToggle(stores: stores, use: .ask)
                StrapUseToggle(stores: stores, use: .assistants)
            }
        }
    }

    /// Lit when data arrives, half when something has to be done, faint without a connection.
    private var picture: DotPicture {
        let share: Double = switch strap.connection { case .connected: 1; case .needsSignIn, .failed: 0.5; default: 0 }
        // A part with a value of zero still shows its normal, so without a connection there is no part.
        let body: [DotPicture.Part] = share == 0 ? [] : [.init(.breathing, share), .init(.hrv, share), .init(.pulse, share)]
        return .pentagon(size: 9, core: 5, parts: [.init(.sleep, share), .init(.energy, 0), .init(.protein, 0), .init(.training, share), .init(.goalStep, 0)], body: body, signs: 3, palette: Look.shared.palette)
    }

    private var title: String {
        switch strap.connection {
        case .unknown: "Checking the connection"
        case .notConnected: "Not connected"
        case .connected: "Connected"
        case .needsSignIn: "Sign in to WHOOP again"
        case .needsSetup: "Not available yet"
        case .full: "All places are taken"
        case .failed(.offline): "You’re offline"
        case .failed: "Couldn’t reach WHOOP"
        }
    }

    private var detail: String {
        switch strap.connection {
        case .unknown: "This takes a moment."
        case .notConnected: "Connect your strap, and your nights fill the middle of the pentagon."
        case .connected(let date): date.map { "Last read \(Words.day($0).lowercasedFirst) at \(Words.time($0))." } ?? "The first nights arrive after the next sleep that WHOOP finishes."
        case .needsSignIn: "WHOOP ended the connection. Your earlier nights are still here."
        case .needsSetup: "The connection to WHOOP isn’t switched on for this version of Atlas. If the WHOOP app writes to Apple Health, your nights arrive that way."
        case .full: "WHOOP limits how many people an app may connect until it was reviewed. Until then, turn on Apple Health in the WHOOP app, and your nights arrive that way."
        case .failed(.offline): "The nights that are already here stay available."
        case .failed: "Try again in a moment. The nights that are already here stay available."
        }
    }

    @ViewBuilder private var actions: some View {
        switch strap.connection {
        case .unknown, .needsSetup: EmptyView()
        case .notConnected: connect("Connect WHOOP")
        case .needsSignIn:
            VStack(spacing: 12) {
                connect("Sign in again")
                end
            }
        case .full: connect("Check for a place")
        case .connected:
            VStack(spacing: 12) {
                Button(strap.isWorking ? "Reading your nights" : "Read again now") {
                    Task {
                        await strap.sync()
                        await stores.recovery.load()
                        HapticPlayer.shared.play(.confirm)
                    }
                }
                .buttonStyle(AtlasActionStyle(emphasis: .secondary)).disabled(strap.isWorking).accessibilityIdentifier("whoop.sync")
                end
            }
        case .failed: Button("Try again") { Task { await strap.load() } }.buttonStyle(AtlasActionStyle(emphasis: .secondary)).disabled(strap.isWorking)
        }
    }

    private var end: some View { Button("Disconnect", role: .destructive) { asksEnd = true }.foregroundStyle(AtlasDesign.Ink.warning).buttonStyle(WordsStyle()) }

    /// WHOOP's terms ask for the person's own yes before an app keeps their data, so it stands above the button.
    private func connect(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            Text("When you connect, you agree that Atlas reads your nights, recovery, strain, workouts and body measurements from WHOOP and keeps them in your account until you disconnect. Atlas never sells them, never uses them for ads and never trains an AI with them. Friends see only what you share.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true)
            connectButton(title)
        }
    }

    private func connectButton(_ title: String) -> some View {
        Button(strap.isWorking ? "Opening WHOOP" : title) {
            Task {
                guard let page = await strap.startSignIn() else { return }
                // Closing the page is a no, and nothing else happens.
                guard let answer = try? await signIn.authenticate(using: page, callbackURLScheme: "atlas") else { return await strap.load() }
                await strap.finishSignIn(answer)
                await stores.recovery.load()
            }
        }
        .buttonStyle(AtlasActionStyle(emphasis: .primary)).disabled(strap.isWorking).accessibilityIdentifier("whoop.connect")
    }
}
