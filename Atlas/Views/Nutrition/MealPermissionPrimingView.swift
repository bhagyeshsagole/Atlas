import SwiftUI

struct MealPermissionPrimingView: View {
    let kind: MealPermissionKind
    let status: MealPermissionStatus
    let onContinue: () -> Void
    let onNotNow: () -> Void

    private var needsSettings: Bool {
        status == .denied || status == .restricted
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                PartBadge(role: .energy, symbol: kind.symbol, size: 72)
                Text(kind.title).font(AtlasDesign.TypeStyle.masthead).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(kind.benefit)
                if needsSettings { Text("To allow access, open Settings and return to Atlas.").foregroundStyle(AtlasDesign.Ink.secondary) }
                VStack(spacing: AtlasDesign.Space.tight) {
                    Button(needsSettings ? "Open Settings" : "Continue", action: onContinue).buttonStyle(AtlasActionStyle(emphasis: .primary))
                    Button("Not now", action: onNotNow).buttonStyle(AtlasActionStyle(emphasis: .secondary))
                }
                .padding(.top, AtlasDesign.Space.tight)
            }
            .padding(.horizontal, AtlasDesign.Space.gutter)
            .padding(.vertical, AtlasDesign.Space.section)
            .frame(maxWidth: AtlasDesign.Layout.formWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(AtlasDesign.Ink.primary)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }
}
