import AppKit
import SwiftUI

/// Hover text that reliably appears. In the built app, SwiftUI's own `.help` tooltip never showed in the top bar or
/// the inspector, however long the pointer rested there (checked by hovering, 2026-11-29); a plain AppKit tooltip
/// on a view placed behind the control does show. The view ignores clicks, so the control in front of it behaves
/// exactly as before. Menu items keep `.help`, which macOS shows as a menu item tooltip.
struct AppKitToolTip: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSView {
        let view = TipView()
        view.toolTip = text
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if view.toolTip != text { view.toolTip = text }
    }

    /// Never the target of a click: clicks go to the control in front.
    final class TipView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

extension View {
    /// Use instead of `.help(_:)` outside menus: the same text as a hover tooltip and for VoiceOver.
    func hoverHelp(_ text: String) -> some View {
        background(AppKitToolTip(text: text)).accessibilityHint(Text(text))
    }
}
