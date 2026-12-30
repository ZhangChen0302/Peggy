import AppKit
import ScreenCaptureKit

/// Ordinary screenshots include all windows. Only a capture operation that
/// draws its own UI over the source should pass those particular windows here.
struct CaptureWindows {
    let excluded: Set<CGWindowID>
    let tools: Set<CGWindowID>

    @MainActor init(windows: [NSWindow], excluding controls: [NSWindow] = []) {
        var hidden = Set<CGWindowID>()
        func exclude(_ window: NSWindow) {
            guard let id = CGWindowID(exactly: window.windowNumber), id != 0,
                  hidden.insert(id).inserted else { return }
            window.childWindows?.forEach(exclude)
        }
        controls.forEach(exclude)
        excluded = hidden
        tools = Set(windows.compactMap { window in
            guard window.isVisible, !window.isMiniaturized,
                  window.peggyLabel != nil || window is FloatingPanel else { return nil }
            return CGWindowID(exactly: window.windowNumber)
        })
    }

    func canSnap(_ id: CGWindowID, layer: Int) -> Bool {
        !excluded.contains(id) && (layer == 0 || tools.contains(id))
    }

    func filter(_ content: SCShareableContent, display: SCDisplay) -> SCContentFilter {
        let hidden = content.windows.filter { excluded.contains($0.windowID) }
        return SCContentFilter(display: display, excludingWindows: hidden)
    }
}
