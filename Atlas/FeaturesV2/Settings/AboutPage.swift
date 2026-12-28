import AppIntents
import SwiftUI

struct AboutPage: View {
    @Environment(\.openURL) private var openURL

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "1.0") (\(info?["CFBundleVersion"] as? String ?? "1"))"
    }

    var body: some View {
        AtlasPage {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                Text("Atlas").font(AtlasDesign.TypeStyle.masthead)
                Text("Version \(version)").foregroundStyle(AtlasDesign.Ink.secondary).monospacedDigit()
            }
            AtlasSection("Made by") {
                Button { openURL(URL(string: "https://www.instagram.com/bhagyeshsagole?igsh=aHBrbWNvMjVwanF6&utm_source=qr")!) } label: { AtlasRow("Bhagyesh Sagole", detail: "@bhagyeshsagole on Instagram", opens: true) }.buttonStyle(PressStyle())
            }
            Text("Atlas gives fitness insights. It can’t give medical advice.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        .navigationTitle("About Atlas").navigationBarTitleDisplayMode(.inline)
    }
}

struct SiriSettings: View {
    var body: some View {
        AtlasPage {
            Text("Ask Siri about your last workout or log a meal by voice. The Shortcuts app has the rest.").font(.title3)
            VStack(spacing: AtlasDesign.Space.related) {
                SiriTipView(intent: LastWorkoutIntent())
                SiriTipView(intent: LogMealIntent())
                ShortcutsLink().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Siri and shortcuts").navigationBarTitleDisplayMode(.inline)
    }
}
