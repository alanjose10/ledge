# Ledge: Square Grid — Design

Status: approved for build on 2026-12-14. Branch `alan/square-grid`.

## 1. Intent

The owner wants grid cells that are exact squares and that fill the full Edge.
The owner said "I want it to be perfect" and chose the full redesign.

## 2. Facts from the code (2026-12-14)

- `GridMetrics` (`Sources/LedgeCore/GridGeometry.swift`) divides the 32:9 canvas into equal columns and rows.
  The default grid is 16×4. On the Edge (2560×720), a cell is 160×180 px. The cell is not square.
- The ratio 32:9 cannot be reduced. Only 32×9 (80 px cells) and 64×18 (40 px cells) give square cells with no empty strip.
- Size rules count grid cells. Widgets select their look from cell counts, for example `size.rows > 1`.
  About 20 checks in `Sources/LedgeWidgets` do this.
- The validator accepts each grid of 1×1 or larger.
- The owner's `layout.json` and `assets/readme-layout.json` use 16×4. They stack two half-height tiles and use 1×1 buttons.

## 3. Approaches

- **32×9, 80 px cells (chosen by the owner).** Every old width doubles exactly. Two stacked tiles are 4+5 rows.
  Three equal bands (3+3+3) are possible.
- **64×18, 40 px cells.** It gives equal halves. Rejected: the look is the same, frame numbers double,
  the empty-cell pattern is dense, and a 1×1 tile (32 px) is not usable.
- **16×4 with 160 px squares and a 40 px margin above and below.** Rejected: it does not fill the Edge.

## 4. Design

### 4.1 Grid

- A layout must have `"grid": {"columns": 32, "rows": 9}`. Each other grid gives `invalidGrid`.
  The message is: "The grid must be 32 columns and 9 rows."
- The `grid` key stays necessary. Thus an old file gives a clear error, not wrong sizes.
- The app does not convert old layouts. The owner's files are converted by hand (§4.5).
- `GridMetrics` keeps its math. With 32×9, a cell is a square of `canvas.height / 9`.

### 4.2 Size rules (columns × rows)

Rule: an old size of N cells becomes 2N cells. A full-height tile is 9 rows.

| Type | Old | New |
|---|---|---|
| `core.clock` | 2×1, 3×2, 4×2 | 4×2 or larger |
| `core.button` | 1×1, 2×1, 2×2 | 2×2, 3×3, 4×4, 4×2, 6×3 |
| `core.text` | any | 2×2 or larger |
| `core.progress` | 2×1 or larger | 4×2 or larger |
| `core.status-list` | 3×2 or larger | 6×4 or larger |
| `claude.sessions` | 4×2, 4×4, 6×4 | 8×4 or larger |
| `core.now-playing` | 3×2 to 6×2, 6×4 | 6×4 or larger |
| `core.web` | 2×1 or larger | 4×2 or larger |
| `core.weather` | any | 2×2 or larger |
| `core.calendar` | 2×2 or larger | 4×4 or larger |
| `core.timer` | any | 2×2 or larger |
| `core.slider` | 1×2 or larger, or 2×1 or larger | 2×4 or larger, or 4×2 or larger |
| `core.system-graph` | 2×1 or larger | 4×2 or larger |
| `claude.pet` | 2×1 or larger | 4×2 or larger |
| `core.usage` | 2×2 or larger | 4×4 or larger |

The clock, the sessions and now playing change from fixed lists to minimums.
Their look must be correct at each allowed size (§4.3).

### 4.3 Look thresholds

- Each check of cell counts gets a new threshold in new cells. Cells are always 80 px on the Edge.
- An old N-row look maps to 2N rows. A new height between two old heights takes the larger look only if it fits.
  Examine snapshots at heights 2, 3, 4, 5 and 9 rows (160, 240, 320, 400 and 720 px).
- A square button is a button with `columns == rows`. A 4×2 or 6×3 button uses the wide look.
- Now playing uses the large look only when the tile is 12 columns or wider and 7 rows or taller.
- Claude sessions computes its row capacity from the real tile height. It keeps this method.

### 4.4 Other parts

- The default layout changes to 32×9. It keeps the same widgets, with no network and no command.
- An empty cell keeps its faint square, now 80 px.
- The README gets the new size table, the new examples, new images and a checklist item:
  "Each grid cell on the Edge is a square."

### 4.5 The owner's layouts

- The builder writes a 32×9 version of `~/.config/ledge/layout.json` into a temporary folder.
  The builder validates it in an isolated instance (`LEDGE_HOME`) and draws it with `SnapshotTests`.
- The owner approves the drawing before the file replaces the live file.
- `assets/readme-layout.json` gets the same conversion. The README images are drawn again from it.

## 5. Non-goals

- No automatic conversion of 16×4 layouts.
- No other grid sizes.
- No change to touch, paging or the slide.

## 6. Decision log

- 2026-12-14: The owner chose 32×9 over 16×4 with margins and over 64×18.
- 2026-12-14: The owner opted out of more questions. The builder made the calls in §4.2 to §4.5.
