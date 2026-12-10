# Microsoft Word for Windows 1.0 — GPU Shader Edition

**Microsoft Word for Windows 1.0** (codename *Opus*, November 1989) running **entirely inside WebGPU WGSL shaders** — editor, multi-window MDI desktop, Windows 3.0 96-DPI bitmap fonts, word wrap, justification, pagination, UI chrome, cursors, hover tooltips, and even **PDF 1.4 binary generation**.

![Microsoft Word for Windows 1.0 running in WebGPU WGSL shaders](assets/winword-desktop.png)

## Quick Start

Requires a WebGPU-capable browser (Chrome, Edge, or Safari) on `localhost`:

```bash
node serve.mjs
```

Open **http://127.0.0.1:8080**.

## Highlights

- **72 Native Windows 3.0 96-DPI Monochrome Bitmap Strikes** — `Tms Rmn`, `Helv`, and `Courier` across `8 / 10 / 12 / 14 / 18 / 24 pt` × `Regular / Bold / Italic / BoldItalic`, plus 8 pt UI chrome and 32 UI icons unpacked in parallel on Frame 0 (`shaders/fonts_init.wgsl`).
- **Full 1989 Word Processor** — proportional & monospace word wrap, Left / Center / Right / Justified alignment, tabs, draggable Ruler indents, 1× / 1.5× / 2× line spacing, Space Before, Page Break Before, Bold, Italic, Small Caps, Superscript, Subscript, Continuous / Word / Double Underline, Strikethrough, Styles, 16-level Undo/Redo, formatted GPU clipboard, Search & Replace, and an in-GPU virtual filesystem (`README.DOC`, `MEMO.DOC`, `LETTER.DOC`).
- **Multi-Window MDI & Movable Dialogs** — up to 4 simultaneous document windows with click/drag-to-front Z-ordering, 8-way border resizing, draggable minimized icons, `Window → Arrange All` / `Cascade`, and 12 movable modal dialogs.
- **100% GPU PDF 1.4 Export (`File → Print...` / `Ctrl+P`)** — a WGSL compute shader constructs a complete, spec-compliant PDF 1.4 binary file byte-for-byte inside GPU storage memory (`pdf_buf`), including Base-14 Type 1 fonts with Adobe AFM widths, vector underlines/strikethroughs, justification (`Tw`), Print Range (`All` / `Current Page` / `Pages`), collated `Copies`, `Draft Quality`, backpatched `/Length`, and 20-byte `xref` table.

### Multi-Window MDI & GPU Print-to-PDF

| Multi-Window MDI (`Window → Arrange All`) | Movable `File → Print...` Dialog |
| :---: | :---: |
| ![Three tiled MDI document windows with GPU resize cursor](assets/mdi-arrange-all.png) | ![Movable Print dialog targeting GPU PDF Writer](assets/print-dialog.png) |

### Example GPU-Generated PDF

Download the actual 6.7 KB PDF 1.4 binary produced directly by [`shaders/pdf_export.wgsl`](shaders/pdf_export.wgsl): **[`assets/README.pdf`](assets/README.pdf)**

<p align="center">
  <img src="assets/pdf-output-preview.png" alt="Rendered preview of GPU-generated README.pdf" width="560" />
</p>

## 6-Pass GPU Pipeline

| Pass | Shader | Role |
| :--- | :--- | :--- |
| **1a** | [`shaders/fonts_init.wgsl`](shaders/fonts_init.wgsl) | Frame-0 parallel unpack (144 workgroups × 64 threads) of 72 Windows 3.0 96-DPI bitmap font strikes & icons into `font_buf`. |
| **1b** | [`shaders/init.wgsl`](shaders/init.wgsl) | Frame-0 bootstrap of the in-GPU filesystem (`fs_buf`) and initial cascading MDI windows. |
| **2** | [`shaders/update.wgsl`](shaders/update.wgsl) | Processes raw `InputFrame` events — MDI window manager, Z-order, 12 movable dialogs, menus, tooltips, editing, undo/redo, clipboard, search/replace, and GPU cursor shape. |
| **3** | [`shaders/layout.wgsl`](shaders/layout.wgsl) | Multi-window word wrap, justification, tabs, pagination, caret affinity, and per-line/char span tables. |
| **3b** | [`shaders/pdf_export.wgsl`](shaders/pdf_export.wgsl) | On-demand PDF 1.4 binary file generator writing raw PDF bytes directly into `pdf_buf` (1-cycle exit when idle). |
| **4** | [`shaders/render.wgsl`](shaders/render.wgsl) | Fullscreen triangle fragment rasterizer for the entire Windows 3.0 desktop, Ribbon, 2-row Ruler, tooltips, MDI windows, dialogs, and GPU mouse cursors. |

Shared structs and constants live in [`shaders/common.wgsl`](shaders/common.wgsl) and bitmap glyph sampling in [`shaders/fonts.wgsl`](shaders/fonts.wgsl).

## Honest Host Boundary

[`main.js`](main.js), [`index.html`](index.html), and [`serve.mjs`](serve.mjs) are strictly WebGPU plumbing and raw I/O transport:

- Initializes WebGPU, compiles the WGSL pipelines, allocates GPU storage buffers, and dispatches each pass.
- Packs raw browser pointer, keyboard, wheel (`deltaMode`), focus, and clock inputs into a fixed `InputFrame` uniform buffer (`cursor: none` on `<canvas>` so the GPU draws all Windows 3.0 cursors).
- When `pdf_buf` publishes a completed print job, reads back the raw GPU bytes via DMA and passes them untouched into `new Blob([bytes], { type: 'application/pdf' })` to trigger a file download — **zero PDF formatting, layout, font logic, editor state, or UI widgets run on the CPU**.

## Keyboard Shortcuts

- **Files & Windows**: `Ctrl+N` New · `Ctrl+O` Open · `Ctrl+S` Save · `Ctrl+P` Print to PDF · `Ctrl+F6` Next Window · `Ctrl+F4` Close Window
- **Editing**: `Ctrl+Z` / `Alt+Backspace` Undo · `Ctrl+Y` Redo · `Ctrl+X/C/V` Cut/Copy/Paste · `Ctrl+A` Select All · `Ctrl+Enter` Page Break · `Ctrl+F` Search · `Ctrl+H` Replace
- **Formatting**: `Ctrl+B` Bold · `Ctrl+I` Italic · `Ctrl+U` Underline · `Ctrl+D` Double Underline · `Ctrl+K` Small Caps · `Ctrl+L/E/R/J` Alignment · `Ctrl+1/5/2` Line Spacing · `F1` About
