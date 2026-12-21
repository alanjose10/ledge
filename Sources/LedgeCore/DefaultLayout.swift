/// The store writes this page only when the layout file does not exist.
public enum DefaultLayout {
    public static let json: String = """
        {
          "version": 1,
          "grid": {"columns": 32, "rows": 9},
          "pages": [
            {
              "name": "Main",
              "widgets": [
                {
                  "id": "open-layout",
                  "type": "core.button",
                  "frame": [13, 3, 6, 3],
                  "config": {
                    "icon": "square.and.pencil",
                    "label": "Open Layout File",
                    "action": {"kind": "open-layout"}
                  }
                }
              ]
            }
          ]
        }

        """
}
