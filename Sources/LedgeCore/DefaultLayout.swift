import Foundation

/// The layout that the store writes when no layout file exists.
/// It has no network access, no command and no key event, and it opens only apps of macOS.
public enum DefaultLayout {
    // A raw string: the placeholder holds `\"`, which the JSON text needs as written.
    public static let json: String = #"""
        {
          "version": 1,
          "grid": {"columns": 16, "rows": 4},
          "pages": [
            {
              "name": "Main",
              "widgets": [
                {"id": "clock", "type": "core.clock", "frame": [0, 0, 4, 2]},
                {"id": "claude", "type": "claude.sessions", "frame": [4, 0, 6, 4]},
                {"id": "music", "type": "core.now-playing", "frame": [10, 0, 5, 2]},
                {"id": "safari", "type": "core.button", "frame": [0, 2, 2, 2],
                 "config": {"icon": "app", "label": "Safari", "action": {"kind": "open-app", "bundleId": "com.apple.Safari"}}},
                {"id": "terminal", "type": "core.button", "frame": [2, 2, 2, 2],
                 "config": {"icon": "app", "label": "Terminal", "action": {"kind": "open-app", "bundleId": "com.apple.Terminal"}}},
                {"id": "music-app", "type": "core.button", "frame": [15, 0, 1, 1],
                 "config": {"icon": "app", "action": {"kind": "open-app", "bundleId": "com.apple.Music"}}},
                {"id": "settings", "type": "core.button", "frame": [15, 1, 1, 1],
                 "config": {"icon": "app", "action": {"kind": "open-app", "bundleId": "com.apple.systempreferences"}}},
                {"id": "note", "type": "core.text", "frame": [10, 2, 6, 2],
                 "config": {"topic": "note", "placeholder": "ledgectl publish note '\"Hello\"'"}}
              ]
            }
          ]
        }

        """#
}
