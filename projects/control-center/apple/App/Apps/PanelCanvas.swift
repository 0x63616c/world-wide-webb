import SwiftUI

extension EnvironmentValues {
    @Entry var panelCanvasProfile: PanelCanvasProfile = .spacious
    @Entry var panelContentInsets = EdgeInsets()
}

/// Measure inside the navigation content so its directional system insets are
/// known before extending the background to the window edges. The same subtree
/// resizes in place when the window changes; navigation and gestures stay alive.
struct PanelCanvas<Content: View>: View {
    @ViewBuilder var content: (CGSize) -> Content

    var body: some View {
        GeometryReader { safeArea in
            GeometryReader { display in
                content(display.size)
                    .frame(width: display.size.width, height: display.size.height)
                    .environment(\.panelCanvasProfile, PanelCanvasProfile.resolve(size: safeArea.size))
                    .environment(\.panelContentInsets, safeArea.safeAreaInsets)
            }
            .ignoresSafeArea()
        }
        .background(.black)
    }
}

/// Backgrounds fill the canvas; foreground controls retain each directional inset.
struct AppCanvasPage<Content: View>: View {
    @Environment(\.panelContentInsets) private var contentInsets
    var fullBleed = false
    @ViewBuilder var content: Content

    var body: some View {
        content.safeAreaPadding(fullBleed ? EdgeInsets() : contentInsets).background(.black)
    }
}

/// Shared geometry for controls placed in a wide trailing system rail (such as iPhone Duo's
/// folded outer display right-side bar, where system chrome and camera occlusion live).
enum PanelTrailingRail {
    static let standardItemSide: CGFloat = 48

    static func fits(contentInsets: EdgeInsets, itemSide: CGFloat = standardItemSide) -> Bool {
        contentInsets.trailing >= itemSide + 16
    }

    static func insets(
        in geometry: GeometryProxy,
        contentInsets: EdgeInsets,
        itemSide: CGFloat = standardItemSide,
        inset: CGFloat = 20,
        glassEdgeInset: CGFloat = 0
    ) -> EdgeInsets {
        let railFits = fits(contentInsets: contentInsets, itemSide: itemSide)
        let centeredTrailing =
            railFits
            ? max(
                (contentInsets.trailing - itemSide) / 2,
                (contentInsets.trailing + glassEdgeInset - itemSide) / 2)
            : contentInsets.trailing + inset
        var result = EdgeInsets(
            top: contentInsets.top + inset,
            leading: inset,
            bottom: contentInsets.bottom + inset,
            trailing: centeredTrailing)
        if #available(iOS 27.1, *) {
            let cameras = geometry.reservedRegions(kind: .occlusion).filter {
                $0.isActive && $0.frame.width > 0 && $0.frame.height > 0 && $0.frame.midX > geometry.size.width * 0.6
            }
            if let camera = cameras.max(by: { $0.frame.midX < $1.frame.midX }) {
                let below = camera.frame.maxY + camera.margins.bottom + 12
                let above = camera.frame.minY - camera.margins.top - 12 - itemSide
                let top = below + itemSide + inset <= geometry.size.height - contentInsets.bottom ? below : above
                if top >= contentInsets.top + inset {
                    result.top = top
                    let cameraTrailing = geometry.size.width - camera.frame.midX - itemSide / 2
                    result.trailing = max(railFits ? centeredTrailing : inset / 2, cameraTrailing)
                }
            }
        }
        return result
    }
}
