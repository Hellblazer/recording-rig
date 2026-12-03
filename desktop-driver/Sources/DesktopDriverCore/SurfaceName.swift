// SPDX-License-Identifier: MIT
import Foundation

/// Surface names a spec may use. Claude.app 18.19841.1 merged Chat and Cowork
/// into one "Unified Claude" tab (GH #57), so the Desktop backend has two
/// surfaces: `claude` (the "Claude" mode radio) and `code`. `chat` and `cowork`
/// stay accepted as aliases of `claude` so existing specs still load.
public enum SurfaceName {
    /// The canonical name: `chat` and `cowork` collapse onto `claude`; anything
    /// else (including an unknown name, which the selectors lookup rejects) is
    /// returned unchanged.
    public static func canonical(_ name: String) -> String {
        switch name {
        case "chat", "cowork": return "claude"
        default: return name
        }
    }
}
