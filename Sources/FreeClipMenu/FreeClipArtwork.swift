import SwiftUI

struct FreeClipArtwork: View {
    let cornerRadius: CGFloat?
    let inset: CGFloat

    var body: some View {
        ZStack {
            if let cornerRadius {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(.blue.opacity(0.15))
            }
            Image(systemName: "earbuds")
                .resizable()
                .scaledToFit()
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.blue)
                .padding(inset)
        }
        .accessibilityHidden(true)
    }
}
