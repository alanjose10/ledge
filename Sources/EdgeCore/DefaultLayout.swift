import Foundation

/// The layout that the store writes when no layout file exists.
public enum DefaultLayout {
    public static let json: String = """
        {
          "version": 1,
          "grid": {"columns": 16, "rows": 4},
          "pages": [
            {
              "name": "Main",
              "widgets": [
                {"id": "clock", "type": "core.clock", "frame": [0, 0, 4, 2]},
                {
                  "id": "safari",
                  "type": "core.button",
                  "frame": [4, 0, 1, 1],
                  "config": {"icon": "safari", "action": {"kind": "open-app", "bundleId": "com.apple.Safari"}}
                },
                {
                  "id": "terminal",
                  "type": "core.button",
                  "frame": [5, 0, 1, 1],
                  "config": {"icon": "terminal", "action": {"kind": "open-app", "bundleId": "com.apple.Terminal"}}
                }
              ]
            }
          ]
        }

        """
}
