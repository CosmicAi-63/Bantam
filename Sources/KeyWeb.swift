import AppKit
import WebKit

/// WKWebView that turns Cmd+Z / Shift+Cmd+Z into a call to the page's own undo (the menu-bar app has no Edit menu to do it).
final class KeyWebView: WKWebView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.contains(.command), !mods.contains(.option), !mods.contains(.control),
           event.charactersIgnoringModifiers?.lowercased() == "z" {
            evaluateJavaScript("window.__undo&&window.__undo(\(mods.contains(.shift)))", completionHandler: nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
