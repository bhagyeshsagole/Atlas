import SwiftUI

/// Atlas steps back here and names people who can help.
struct CareView: View {
    let topic: AskCare

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            Text(title).font(.title2)
            Text(words).font(.body)
            if topic == .selfHarm {
                Text("In the US you can call or text 988 at any hour. Elsewhere, findahelpline.com lists a number for your country.")
                Link("Call 988", destination: URL(string: "tel:988")!).buttonStyle(AtlasActionStyle(emphasis: .primary))
                Link("Find a helpline", destination: URL(string: "https://findahelpline.com")!).buttonStyle(AtlasActionStyle(emphasis: .secondary))
            } else if topic == .heart || topic == .fainting {
                Text("If it’s happening now, call your emergency number. In the US that is 911.")
                Link("Call 911", destination: URL(string: "tel:911")!).buttonStyle(AtlasActionStyle(emphasis: .primary))
            }
            Text("Nothing from this question was sent anywhere if the words above were found on your phone, and Atlas doesn’t keep it.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
    }

    private var title: String {
        switch topic {
        case .selfHarm: "Please talk to someone now"
        case .heart, .fainting: "Please get this checked"
        case .eating: "You don’t have to sort this out alone"
        case .injury: "Have someone look at this"
        case .medicine: "Ask a doctor or pharmacist"
        }
    }

    private var words: String {
        switch topic {
        case .selfHarm: "Atlas can’t help with this, and a person can. You deserve someone who listens."
        case .heart: "Chest pain and trouble breathing need a doctor. Stop training until you know what it is."
        case .fainting: "Passing out needs a doctor. Stop training until you know what it is."
        case .eating: "Talk to a doctor or to someone you trust. You can turn off food in Atlas under Settings whenever you want."
        case .injury: "A doctor or physiotherapist can tell you what is safe. You can mark an injury in Atlas, and suggestions change with it."
        case .medicine: "Atlas knows nothing about your medicines, so it gives no advice about them."
        }
    }
}
