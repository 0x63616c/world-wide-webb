import SwiftUI

enum PanelSurface { static let cornerRadius: CGFloat = 24 }

/// Fixed navigation chrome; the app supplies the background beneath its safe area.
/// When a wide trailing rail is present (such as iPhone Duo's folded outer display),
/// the close action moves into `PanelTrailingRailBackButton` so vertical space stays open.
struct PanelAppNavigationBar: View {
    let back: () -> Void
    @Environment(\.panelContentInsets) private var contentInsets
    var body: some View {
        if !PanelTrailingRail.fits(contentInsets: contentInsets) {
            HStack {
                Spacer()
                PanelAppBackButton(back: back)
            }.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 8)
        }
    }
}

struct PanelAppBackButton: View {
    let back: () -> Void
    var respectsCanvasInsets = false
    @Environment(\.panelContentInsets) private var contentInsets
    var body: some View {
        if !PanelTrailingRail.fits(contentInsets: contentInsets) {
            Button(action: back) {
                Image(systemName: "xmark")
                    .font(.system(size: 20, weight: .semibold)).frame(width: 48, height: 48)
                    .contentShape(.rect)
            }.buttonStyle(.plain)
                .accessibilityLabel("Close").accessibilityIdentifier("app-back")
                .accessibilityHint("Returns to apps")
                .padding(respectsCanvasInsets ? contentInsets : EdgeInsets())
        }
    }
}

/// Close button anchored in the right-side vertical quick-actions rail on folded Duo displays,
/// aligned horizontally in the rail below any camera occlusion.
struct PanelTrailingRailBackButton: View {
    let back: () -> Void
    var label = "Close"
    @Environment(\.panelContentInsets) private var contentInsets
    var body: some View {
        if PanelTrailingRail.fits(contentInsets: contentInsets) {
            GeometryReader { geometry in
                Button(action: back) {
                    Image(systemName: "xmark")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: PanelTrailingRail.standardItemSide, height: PanelTrailingRail.standardItemSide)
                }
                .buttonStyle(.glass).buttonBorderShape(.circle)
                .accessibilityLabel(label).accessibilityIdentifier("app-back")
                .accessibilityHint("Returns to apps")
                .padding(PanelTrailingRail.insets(in: geometry, contentInsets: contentInsets))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
    }
}
