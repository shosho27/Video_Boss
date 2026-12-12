import SwiftUI

/// The macOS share sheet (AirDrop, Messages, Mail…) for saved files; greyed out until there is something to share.
struct ShareButton: View {
    let urls: [URL]
    var body: some View {
        if urls.isEmpty {
            Button { } label: { Label("Share…", systemImage: "square.and.arrow.up") }.disabled(true)
        } else {
            ShareLink(items: urls) { Label("Share…", systemImage: "square.and.arrow.up") }
        }
    }
}
