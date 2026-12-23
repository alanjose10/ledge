# Web tiles

[← Ledge](../README.md) · [Web widget](#web-widget) · [Remove unused web data](#remove-unused-web-data) · [Scroll sideways in a web tile](#scroll-sideways-in-a-web-tile) · [Type in a web tile](#type-in-a-web-tile) · [Open a web tile in a window](#open-a-web-tile-in-a-window)

## Web widget

The `core.web` widget shows a web page in a tile.

```json
{ "id": "status-page", "type": "core.web", "frame": [16, 0, 8, 4],
  "config": { "url": "https://example.com/status", "refreshSeconds": 300, "zoom": 0.8 } }
```

| Field | Range | Meaning |
|---|---|---|
| `url` | `https://`, `http://` or `file://` | The page. A web URL needs a host. A file URL must be a local file. |
| `refreshSeconds` | 5 to 86400 | Optional. The widget loads `url` again at this interval. |
| `zoom` | 0.25 to 4 | Optional. The page zoom. The default is 1. |
| `autoplay` | `true` or `false` | Optional. The default is `false`. `true` lets the page start media with no tap. |
| `keepData` | `true` or `false` | Optional. The default is `false`. `true` keeps the cookies and site data of the tile after a restart. |
| `keyboard` | `true` or `false` | Optional. The default is `false`. `true` lets a tap on a text field of the page start typing mode. See [Type in a web tile](#type-in-a-web-tile). |
| `sideScroll` | `true` or `false` | Optional. The default is `false`. `true` makes a sideways gesture on the tile scroll the page sideways instead of changing the page. See [Scroll sideways in a web tile](#scroll-sideways-in-a-web-tile). |

The tile identifies itself as Safari, so pages that check the browser still load. Web tiles hide their scroll bars, in the page and in its embedded frames, but the page still scrolls. By default, a page plays no sound or video until you tap it. Set `autoplay` to `true` to let the page start media on its own. A music player needs this to get from an ad to the song, and from one song to the next.

The widget gets taps, drags and scrolls. It only gets keyboard input in typing mode, on a tile with `keyboard` set to `true`. Its page also gets keyboard input in its **Open Web Tile** window. To sign in on a tile with `keepData`, use **Open Web Tile** in the menu bar item. See [Open a web tile in a window](#open-a-web-tile-in-a-window).

A web tile stays loaded when its page isn't showing. Its media keeps playing, and the page doesn't reload when you come back. While hidden, the tile gets no touch, and the 120 s return to `url` and `refreshSeconds` keep running. WebKit treats the hidden page as a background tab, so it can slow down the timers of the page. A layout change to the `config` or the `id` of a tile gives the tile a new page.

After the dashboard has been [idle](dashboard.md#idle-mode) for 10 minutes, web tiles unload to free memory. Media stops, and each tile loads its `url` again when the dashboard comes back. A tile with `keepData` stays signed in. A tile without it loses its cookies, so you need to sign in again.

Navigation limits:

- A link in the page can go to any `https` or `http` page.
- A `file://` page can only go to files in the folder of the `url` file.
- A link that opens a new window does nothing. The widget refuses downloads, pop-ups, page dialogs and other URL schemes.
- After 120 s with no input, a tile that is on a different host goes back to `url`.
- The page has no context menu.
- By default, the widget keeps no site data, so no cookies and no cache stay after the app stops.
- With `keepData`, the tile keeps its cookies and site data after a restart, in a store of its own. For example, a consent page that you answer once doesn't show again.
- No two tiles share a store. The `id` of the tile selects its store, so a new `id` gets a new, empty store.
- When the `url` page doesn't load, the tile shows "Page not available" and a **Retry** button.

WebKit keeps each store in a folder with a UUID name, `~/Library/WebKit/io.github.alanjose10.Ledge/WebsiteDataStore/<UUID>/`, where the UUID comes from the tile `id`. The app doesn't remove a store on its own when you remove its tile or change its `id`. Use **Unused Web Data** in the menu bar item to remove those old stores. See [Remove unused web data](#remove-unused-web-data). To remove the site data of all tiles, stop the app and then remove the `WebsiteDataStore` folder.

## Remove unused web data

**Unused Web Data** in the menu bar item has a submenu with two items:

- A line that you can't click. It says how many old tile stores there are and how much space they take, for example `3 old tile stores, 42 MB`. With one store it says `1 old tile store, …`. Sizes are in decimal megabytes, rounded to the nearest whole number. Below 1 MB it shows `<1 MB`.
- **Remove Unused Web Data**. A click removes the stores on that line: the cookies, site data and sign-ins of old tiles. There's no confirmation dialog. Opening the submenu and clicking the item is the confirmation, so the front app keeps the keyboard.

A store is old when no `core.web` tile with `keepData: true` in the current layout uses it, on any page. A tile with a size or config problem still keeps its store. Only `keepData` set to the JSON value `true` counts. Folders without a UUID name are never removed. The menu can't name the old tile, because the UUID doesn't give back the tile `id`.

- With no old store, the line says `No unused web data`, and **Remove Unused Web Data** is off.
- When the layout file has an error or no layout is loaded, the line says `Fix the layout first`, and **Remove Unused Web Data** is off.
- The app reads the folders and their sizes each time the submenu opens. It doesn't keep a list.
- Just before it removes anything, the app reads the layout and the folders again. It only removes the stores from the line that are still unused, so a tile that comes back in the layout keeps its store. A layout error at that moment stops the removal.
- While a removal runs, **Remove Unused Web Data** is off.
- WebKit refuses to remove a store that a web view still uses. That store stays, and the next scan shows it again.
- The log gets the number of removed, failed and skipped stores at info level, with no UUID or path.
- The item doesn't exist in private mode, because private mode makes no menu bar item. It also doesn't show when you run the bare binary from `swift build`, which has no bundle id.

## Scroll sideways in a web tile

Normally a sideways gesture on a web tile changes the dashboard page. Set `sideScroll` to `true` on a tile whose page scrolls sideways, such as the rows of YouTube, to scroll it instead.

```json
{ "id": "videos", "type": "core.web", "frame": [0, 0, 8, 4],
  "config": { "url": "https://www.youtube.com", "keepData": true, "sideScroll": true } }
```

On such a tile:

- A horizontal touch drag scrolls the content under your finger sideways. A fast flick keeps going with momentum, the same way a vertical scroll does, and a new touch stops it.
- A vertical touch drag scrolls up and down as before. The direction of a drag is fixed once it moves past a few points, so one drag never scrolls both ways.
- A mouse drag goes to the page, as it does in a browser, so it can select text or drag a slider of the page.
- A horizontal scroll from a thumb wheel or a trackpad scrolls the page sideways, momentum included.
- A tap and a hold work as on any other web tile.
- None of these gestures change the dashboard page.

The app decides at the start of each gesture. A gesture that starts on the tile stays with the page, even when it moves off the tile. A gesture that starts outside the tile changes the page as usual, even when it moves over the tile.

To change the page, swipe, drag or scroll outside the tile. A tile that fills the whole page leaves no room for that, so use `ledgectl page`, an action, or the menu bar item instead.

`sideScroll` has no effect in **Touch Other Apps** and in the **Open Web Tile** window. A tile with a layout problem changes the page as usual. A `sideScroll` value that isn't `true` or `false` is a config error. On a tile that shows another config error, a sideways gesture does nothing.

## Type in a web tile

Set `keyboard` to `true` on a tile to type into its page, for example to search for a song in YouTube Music. The dashboard then takes the keyboard in "typing mode", for that tile only.

```json
{ "id": "music", "type": "core.web", "frame": [0, 0, 12, 9],
  "config": { "url": "https://music.youtube.com", "keepData": true, "autoplay": true, "keyboard": true } }
```

Typing mode starts when you tap a text field in the page: a text `input`, a `textarea` or an editable element. The tap has to land on the field itself. A tap on a label or an icon that then moves focus to a field doesn't start typing mode. The field has to get focus 1 s or less after your tap on the same tile. The app records the time of the tap itself, so a page that moves focus to a field without a tap gets no keyboard. Each tap starts typing mode only once.

When typing mode starts, the app notes which app is in front and makes the panel the key window. The dashboard doesn't become the active app. The panel takes the keyboard while the noted app stays active.

Typing mode ends on any of these events:

- The text field loses focus.
- You press Esc or Return. The page gets the key first, so a search runs, and then typing mode ends.
- You tap or click outside the tile: on another tile, on another window or on another display.
- The dashboard page changes, or the tile loads a new web page.
- The screen locks, the screen saver starts, the Mac or the displays sleep, or another user session becomes active.
- A layout reload removes the tile, or sets `keyboard` to `false`.
- 60 s go by without a key press.

When typing mode ends, the page loses the keyboard and the panel stops being the key window, so your keys go back to the app in front.

While typing mode is on, the tile has a blue border and a keyboard symbol in its top right corner. When you see them, your keys are going to the dashboard.

A tap on a `keystroke` button during typing mode ends typing mode first. The app then waits, for at most 0.5 s, until the noted app is in front again, and the button sends its keys to that app. A button tapped up to 2 s after typing mode ends also waits. If a dashboard window still has the keyboard after the wait, the button sends no key, and the action fails with the cause `dashboard has the keyboard`.

A layout change to `keyboard` gives the tile a new page. The simulator window takes the keyboard in typing mode the same way the panel does.

## Open a web tile in a window

Outside typing mode, the panel takes no keyboard input. To sign in, search or type in a page, open the tile in a window:

1. Set `keepData` to `true` on the tile.
2. In the menu bar item, choose **Open Web Tile**, and then the tile.
   Each entry shows `<page name> · <widget id> (<host of the url>)`.
3. Use the page in the window that opens.
4. Close the window, and the page goes back into the tile.

How the window behaves:

- The window comes to the front and takes the keyboard, but the dashboard doesn't become the active app, and the menu bar stays with the app in front. This is necessary because a touch from the Edge can't activate the dashboard.
- The live page of the tile on the panel moves into the window itself, with no copy made, so media keeps playing and the page doesn't reload.
- While the page is in the window, the tile shows **In a window · tap to bring back**. A tap on the tile closes the window and puts the same page back in the tile, the same as the close button. To bring the window to the front, choose **Open Web Tile** again.
- In the window, the page zoom is 1. Back in the tile, the page gets the `zoom` of the tile again.
- The 120 s return to `url` and `refreshSeconds` stop while the page is in the window, and start again when it comes back.
- Typing mode of the tile doesn't start while the page is in the window. The window itself takes typing.
- The simulator has its own pages, and a page in the simulator never moves.
- When the panel has no page for a tile, the entry of that tile shows "not loaded", and you can't choose it.

The toolbar of the window has these items:

- **Back**, **Forward** and **Reload**.
- The address field. Press Return to load the address. An address without a scheme gets `https://`. The field only accepts `https` and `http` addresses.
- **Clear Site Data**. It asks you to confirm, then removes all cookies and site data of the tile and loads `url` again. That signs you out of the sites of the tile.

Pop-ups:

- In the window, a page can open a pop-up, for example a Google sign-in. The pop-up opens in a second window above the first.
- The pop-up shares the store of the tile, so `window.opener` works.
- When the page of the pop-up closes itself, the pop-up window closes.
- A pop-up only opens for an `https`, `http` or `about:blank` address. The tile itself still opens no pop-ups.
- A window can have at most 4 pop-ups at a time, and the page can't open a fifth.

Closing the window:

- When the window closes, the same page goes back into the tile. It stays where the window left it and doesn't reload.
- When the window closes, your keys go to the app in front.
- A `keystroke` button sends its keys to the app in front, even while the window has the keyboard.
  The window and its pop-ups then lose the keyboard. To type in the window again, click it, or choose **Open Web Tile** again.
- If a dashboard window keeps the keyboard, the button sends no key, and the action fails with the cause `dashboard has the keyboard`.
- Choosing the same tile again brings its open window to the front.
- When a layout change removes the tile, or changes its `config` or its `id`, the window closes, and the tile gets a new page.

Other limits:

- The window uses the store of the tile. The sign-in stays in that store only, and no other tile or Safari profile gets it.
- The window identifies itself as Safari, as the tile does.
- The sign-in survives a restart until the site ends it. A new tile `id` gets a new, empty store, so you have to sign in again.
- The window refuses downloads, file uploads, the camera, the microphone, the location and other URL schemes.
- When the web content process of the window stops, the page reloads. If it stops a second time within 10 s, the window shows the stopped page and doesn't reload it.
