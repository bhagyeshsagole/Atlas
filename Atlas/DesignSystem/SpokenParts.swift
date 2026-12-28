import SwiftUI

/// The names of a picture's parts for VoiceOver, each over its own dots, so a finger finds them where the eye does.
struct SpokenParts: View {
    struct Part: Identifiable {
        let id: String
        let words: String
        let owns: (DotPicture.Dot) -> Bool
        let open: () -> Void
    }

    let picture: DotPicture
    let parts: [Part]

    var body: some View {
        GeometryReader { space in
            let step = min(space.size.width / max(picture.width, 1), space.size.height / max(picture.height, 1))
            let left = (space.size.width - picture.width * step) / 2, top = (space.size.height - picture.height * step) / 2
            ForEach(parts) { part in
                let place = picture.place(of: part.owns)
                Button(part.words, action: part.open)
                    .accessibilityIdentifier(part.id)
                    .frame(width: max(place.width * step, 44), height: max(place.height * step, 44))
                    .position(x: left + place.midX * step, y: top + place.midY * step)
            }
        }
    }
}

extension DotPicture {
    /// A square around the dot in the middle of a part, as large as fits into the part, in steps of the grid.
    func place(of owns: (Dot) -> Bool) -> CGRect {
        let own = dots.filter(owns), others = dots.filter { !owns($0) }
        guard !own.isEmpty else { return CGRect(x: width / 2 - 1, y: height / 2 - 1, width: 2, height: 2) }
        let x = own.map(\.x).reduce(0, +) / Double(own.count), y = own.map(\.y).reduce(0, +) / Double(own.count)
        let middle = own.min { hypot($0.x - x, $0.y - y) < hypot($1.x - x, $1.y - y) } ?? own[0]
        let reach = others.map { max(abs($0.x - middle.x), abs($0.y - middle.y)) }.min() ?? min(width, height) / 2
        let side = max(2 * reach - 1, 1)
        return CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)
    }
}
