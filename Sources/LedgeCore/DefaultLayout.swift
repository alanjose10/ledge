import Foundation

/// The layout that the store writes when no layout file exists.
/// It has no network access, no command and no key event, and it opens only apps of macOS.
public enum DefaultLayout {
    // A raw string: the placeholder holds `\"`, which the JSON text needs as written.
    public static let json: String = #"""
        {
          "version": 1,
          "grid": {"columns": 32, "rows": 9},
          "pages": [
            {
              "name": "Main",
              "widgets": [
                {"id": "clock", "type": "core.clock", "frame": [0, 0, 8, 5]},
                {"id": "claude", "type": "claude.sessions", "frame": [8, 0, 12, 9]},
                {"id": "music", "type": "core.now-playing", "frame": [20, 0, 12, 5]},
                {"id": "safari", "type": "core.button", "frame": [0, 5, 4, 4],
                 "config": {"icon": "app", "label": "Safari", "action": {"kind": "open-app", "bundleId": "com.apple.Safari"}}},
                {"id": "terminal", "type": "core.button", "frame": [4, 5, 4, 4],
                 "config": {"icon": "app", "label": "Terminal", "action": {"kind": "open-app", "bundleId": "com.apple.Terminal"}}},
                {"id": "music-app", "type": "core.button", "frame": [30, 5, 2, 2],
                 "config": {"icon": "app", "action": {"kind": "open-app", "bundleId": "com.apple.Music"}}},
                {"id": "settings", "type": "core.button", "frame": [30, 7, 2, 2],
                 "config": {"icon": "app", "action": {"kind": "open-app", "bundleId": "com.apple.systempreferences"}}},
                {"id": "note", "type": "core.text", "frame": [20, 5, 10, 4],
                 "config": {"topic": "note", "placeholder": "ledgectl publish note '\"Hello\"'"}}
              ]
            }
          ]
        }

        """#
}
