import AppKit
import ScreenCaptureKit

/// Temporary controls and overlays. A panel reused for a user-facing result
/// (e.g. a pin or quick todo) gets a peggyLabel and remains visible.
protocol CaptureHelper: AnyObject {}
final class CaptureHelperPanel: NSPanel, CaptureHelper {}

struct CaptureWindows {
    let excluded: Set<CGWindowID>
    let tools: Set<CGWindowID>

    @MainActor init(windows: [NSWindow]) {
        var helpers = Set<CGWindowID>(), documents = Set<CGWindowID>()
        for window in windows where window.isVisible && !window.isMiniaturized {
            guard let id = CGWindowID(exactly: window.windowNumber), id != 0 else { continue }
            if window.peggyLabel != nil {
                documents.insert(id)
            } else if window is CaptureHelper {
                helpers.insert(id)
            }
        }
        excluded = helpers
        tools = documents
    }

    func canSnap(_ id: CGWindowID, layer: Int) -> Bool {
        !excluded.contains(id) && (layer == 0 || tools.contains(id))
    }

    func filter(_ content: SCShareableContent, display: SCDisplay) -> SCContentFilter {
        let hidden = content.windows.filter { excluded.contains($0.windowID) }
        return SCContentFilter(display: display, excludingWindows: hidden)
    }
}
