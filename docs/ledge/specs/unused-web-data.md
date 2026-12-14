# Ledge: Remove Unused Web Data — Design

Status: approved for build on 2026-12-14. Branch `alan/unused-web-data`. Issue #36.

## 1. Intent

Each web tile with `keepData` has its own WebKit store. When a tile is removed or gets a different `id`,
its store stays on disk. Nothing removes it. The owner wants a way to remove these stores.
A store holds logins, so the owner decides each removal.

## 2. Facts from the code (2026-12-14)

- `WebWidget.storeUUID(widgetID:)` gives a version 5 UUID from the tile `id` (`Sources/LedgeWidgets/WebWidget.swift`).
- WebKit keeps each store in `~/Library/WebKit/io.github.alanjose10.Ledge/WebsiteDataStore/<UUID>/`.
- `WKWebsiteDataStore.remove(forIdentifier:)` removes a store. It fails for a store that is in use.
- The only dialog of the app is a sheet in the "Open Web Tile" window. A dialog from the menu bar would take focus
  from the frontmost app (AGENTS.md anti-goals).

## 3. Approaches

- **A menu bar item, with a submenu as the confirm step (chosen by the owner).** No data goes without a click of the owner.
  No dialog, so no change of focus. The socket does not change.
- **Automatic removal after 7 days unused.** Rejected: a login can go with no warning, and it needs a record file.
- **A `ledgectl web prune` command.** Rejected: a socket request that removes data needs a change to the security model.

## 4. Design

### 4.1 Menu

- The status item menu gets the item "Unused Web Data" with a submenu:
  - An information line, not enabled: "N old tile stores, S MB" (1 store: "1 old tile store").
  - "Remove Unused Web Data". A click removes the stores of the information line.
- With no unused store: the information line is "No unused web data", and the remove item is not enabled.
- With a layout file error or no layout: the information line is "Fix the layout first", and the remove item is not enabled.
- The app reads the folder list and the sizes each time the menu opens. It does not keep a list.

### 4.2 Unused stores

- A store is unused when its folder name is a UUID and no `core.web` tile with `keepData: true` in the current layout
  gives that UUID. All pages count. A tile with a size or config problem still counts.
- A folder name that is not a UUID is never removed.
- LedgeCore has the logic: the store UUID of a tile id, and the unused set from the folder names and the layout.
  `WebWidget` uses the same store UUID function. The value of each existing UUID must not change.

### 4.3 Removal

- The app removes each unused store with `WKWebsiteDataStore.remove(forIdentifier:)`.
- A store that fails stays. The log gets the counts of removed and failed stores, at info level, with no UUID or path.
- Before the removal, the app reads the layout and the folders again. Thus a layout change between the menu open
  and the click cannot remove a store that is now in use.

### 4.4 README

- The web widget section tells what the item does and what it removes: the cookies, site data and logins of old tiles.
- The sentence "The app doesn't remove a store…" changes to point to the menu item.
- The checklist gets an item: after a change of a tile `id`, the menu shows 1 old store; the removal leaves the
  other tiles signed in.

## 5. Non-goals

- No automatic removal.
- No names of old tiles in the menu. A UUID cannot give back its tile `id`.

## 6. Decision log

- 2026-12-14: The owner chose the menu item over automatic removal and over a `ledgectl` command.
- 2026-12-14: The owner approved the submenu as the confirm step, in place of a dialog.
