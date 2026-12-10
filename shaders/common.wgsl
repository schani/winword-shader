// ============================================================================
// Microsoft Word for Windows 1.0 — 100% GPU Shader Implementation
// common.wgsl: Shared structs, constants, MDI windows, bit-packing & UI rects
// ============================================================================

const MAX_DOC_CHARS: u32 = 16384u;
const MAX_LINES: u32 = 4096u;
const MAX_MDI_WINS: u32 = 4u;
const UNDO_SLOTS: u32 = 16u;
const FS_MAX_FILES: u32 = 8u;
const MAX_EVENTS: u32 = 16u;

// InputEvent.kind (no DOM dblclick — double/triple click classified purely on GPU!)
const EVT_NONE: u32 = 0u;
const EVT_KEYDOWN: u32 = 1u;
const EVT_MOUSEDOWN: u32 = 2u;
const EVT_MOUSEUP: u32 = 3u;
const EVT_WHEEL: u32 = 5u;
const EVT_FOCUS: u32 = 6u;          // code: 1=focus, 0=blur
const EVT_POINTER_CANCEL: u32 = 7u;

// InputFrame.mouse_buttons extra status flags
const MOUSE_FLAG_IN_WIN: u32 = 1u << 8u;
const MOUSE_FLAG_FOCUSED: u32 = 1u << 9u;

// InputEvent.mods bitmask
const MOD_SHIFT: u32 = 1u;
const MOD_CTRL: u32 = 2u;
const MOD_ALT: u32 = 4u;
const MOD_META: u32 = 8u;
const MOD_CAPS: u32 = 16u;

// Special keycodes
const KEY_BACKSPACE: u32 = 8u;
const KEY_TAB: u32 = 9u;
const KEY_ENTER: u32 = 13u;
const KEY_ESCAPE: u32 = 27u;
const KEY_PAGEUP: u32 = 33u;
const KEY_PAGEDOWN: u32 = 34u;
const KEY_END: u32 = 35u;
const KEY_HOME: u32 = 36u;
const KEY_LEFT: u32 = 37u;
const KEY_UP: u32 = 38u;
const KEY_RIGHT: u32 = 39u;
const KEY_DOWN: u32 = 40u;
const KEY_INSERT: u32 = 45u;
const KEY_DELETE: u32 = 46u;
const KEY_F1: u32 = 112u;
const KEY_F4: u32 = 115u;
const KEY_F6: u32 = 117u;
const KEY_F10: u32 = 121u;

// Character style bits (stored in CharCell.ch_style)
const CH_BOLD: u32 = 1u << 8u;
const CH_ITALIC: u32 = 1u << 9u;
const CH_UNDERLINE: u32 = 1u << 10u;       // Continuous underline (U)
const CH_DBL_UNDERLINE: u32 = 1u << 11u;   // Double underline (D)
const CH_SMALL_CAPS: u32 = 1u << 12u;      // Small caps (K)
const CH_STRIKE: u32 = 1u << 13u;          // Strikethrough
const CH_SUPER: u32 = 1u << 14u;           // Superscript
const CH_SUB: u32 = 1u << 15u;             // Subscript
const CH_WORD_UNDERLINE: u32 = 1u << 22u;  // Word underline (W — skips spaces!)

// Paragraph format extra flags (bits 28..29 of para_fmt)
const PF_SPACE_BEFORE: u32 = 1u << 28u;      // Open paragraph (12pt before) vs Closed (0pt)
const PF_PAGE_BREAK_BEFORE: u32 = 1u << 29u; // Page Break Before

// Font IDs
const FONT_TMS_RMN: u32 = 0u;
const FONT_HELV: u32 = 1u;
const FONT_COURIER: u32 = 2u;

// Paragraph styles
const STYLE_NORMAL: u32 = 0u;
const STYLE_H1: u32 = 1u;
const STYLE_H2: u32 = 2u;
const STYLE_H3: u32 = 3u;
const STYLE_CODE: u32 = 4u;

// Paragraph alignment
const ALIGN_LEFT: u32 = 0u;
const ALIGN_CENTER: u32 = 1u;
const ALIGN_RIGHT: u32 = 2u;
const ALIGN_JUSTIFY: u32 = 3u;

// Line spacing
const SPACE_SINGLE: u32 = 0u;
const SPACE_ONE_HALF: u32 = 1u;
const SPACE_DOUBLE: u32 = 2u;

// View modes
const VIEW_NORMAL: u32 = 0u;
const VIEW_PAGE: u32 = 1u;
const VIEW_DRAFT: u32 = 2u;

// MDI window states
const WIN_STATE_NORMAL: u32 = 0u;
const WIN_STATE_MAX: u32 = 1u;
const WIN_STATE_MIN: u32 = 2u;

// UI flags
const UI_SHOW_RIBBON: u32 = 1u << 0u;
const UI_SHOW_RULER: u32 = 1u << 1u;
const UI_SHOW_STATUS: u32 = 1u << 2u;
const UI_SHOW_NONPRINT: u32 = 1u << 3u;
const UI_SHOW_STYLE_AREA: u32 = 1u << 4u;
const UI_OVERTYPE: u32 = 1u << 5u;
const UI_EXTEND: u32 = 1u << 6u;
const UI_CAPS: u32 = 1u << 7u;
const UI_SHORT_MENUS: u32 = 1u << 9u;
const UI_APP_FOCUSED: u32 = 1u << 10u;
const UI_MOUSE_IN_WIN: u32 = 1u << 11u;

// Menus
const MENU_NONE: i32 = -1;
const MENU_FILE: i32 = 0;
const MENU_EDIT: i32 = 1;
const MENU_VIEW: i32 = 2;
const MENU_INSERT: i32 = 3;
const MENU_FORMAT: i32 = 4;
const MENU_UTILITIES: i32 = 5;
const MENU_MACRO: i32 = 6;
const MENU_WINDOW: i32 = 7;
const MENU_HELP: i32 = 8;
const MENU_SYSTEM: i32 = 10;
const MENU_DOC_SYSTEM: i32 = 11;
const MENU_DLG_SYSTEM: i32 = 12;
const MENU_STYLE_DROP: i32 = 20;
const MENU_FONT_DROP: i32 = 21;
const MENU_SIZE_DROP: i32 = 22;

// Modal dialogs
const DLG_NONE: u32 = 0u;
const DLG_ABOUT: u32 = 1u;
const DLG_FIND: u32 = 2u;
const DLG_REPLACE: u32 = 3u;
const DLG_OPEN: u32 = 4u;
const DLG_SAVEAS: u32 = 5u;
const DLG_FMT_CHAR: u32 = 6u;
const DLG_FMT_PARA: u32 = 7u;
const DLG_WORDCOUNT: u32 = 8u;
const DLG_CONFIRM_CLOSE: u32 = 9u;
const DLG_SUMMARY_INFO: u32 = 10u;
const DLG_PRINT: u32 = 11u;
const DLG_KEYBOARD: u32 = 12u;

// Ribbon & Ruler hover tooltip IDs
const TIP_NONE: u32 = 0u;
const TIP_FONT: u32 = 1u;
const TIP_SIZE: u32 = 2u;
const TIP_BOLD: u32 = 3u;
const TIP_ITALIC: u32 = 4u;
const TIP_SMALL_CAPS: u32 = 5u;
const TIP_UNDERLINE: u32 = 6u;
const TIP_WORD_UL: u32 = 7u;
const TIP_DBL_UL: u32 = 8u;
const TIP_SUPER: u32 = 9u;
const TIP_SUB: u32 = 10u;
const TIP_SHOW_ALL: u32 = 11u;
const TIP_STYLE: u32 = 12u;
const TIP_ALIGN_L: u32 = 13u;
const TIP_ALIGN_C: u32 = 14u;
const TIP_ALIGN_R: u32 = 15u;
const TIP_ALIGN_J: u32 = 16u;
const TIP_SPACE_1: u32 = 17u;
const TIP_SPACE_15: u32 = 18u;
const TIP_SPACE_2: u32 = 19u;
const TIP_PARA_CLOSED: u32 = 20u;
const TIP_PARA_OPEN: u32 = 21u;
const TIP_TAB_L: u32 = 22u;
const TIP_TAB_C: u32 = 23u;
const TIP_TAB_R: u32 = 24u;

// Drag modes
const DRAG_NONE: u32 = 0u;
const DRAG_SELECT: u32 = 1u;
const DRAG_VSCROLL: u32 = 2u;
const DRAG_HSCROLL: u32 = 3u;
const DRAG_RULER_FIRST: u32 = 4u;
const DRAG_RULER_LEFT: u32 = 5u;
const DRAG_RULER_RIGHT: u32 = 6u;
const DRAG_DLG_MOVE: u32 = 7u;
const DRAG_MDI_MOVE: u32 = 8u;
const DRAG_MDI_RESIZE: u32 = 9u;
const DRAG_MDI_ICON: u32 = 10u;
const DRAG_MENU: u32 = 11u;

// Resize edge bitmask (stored in drag_orig_val for DRAG_MDI_RESIZE)
const EDGE_LEFT: i32 = 1;
const EDGE_RIGHT: i32 = 2;
const EDGE_TOP: i32 = 4;
const EDGE_BOTTOM: i32 = 8;

// GPU Mouse Cursor Shapes
const CUR_ARROW: u32 = 0u;
const CUR_IBEAM: u32 = 1u;
const CUR_SIZE_WE: u32 = 2u;
const CUR_SIZE_NS: u32 = 3u;
const CUR_SIZE_NWSE: u32 = 4u;
const CUR_SIZE_NESW: u32 = 5u;
const CUR_MOVE: u32 = 6u;

// Special glyph indices (0..31 in fontBuf)
const GLYPH_PILCROW: u32 = 1u;
const GLYPH_SPACE_DOT: u32 = 2u;
const GLYPH_TAB_ARROW: u32 = 3u;
const GLYPH_CHECK: u32 = 4u;
const GLYPH_UP: u32 = 5u;
const GLYPH_DOWN: u32 = 6u;
const GLYPH_LEFT: u32 = 7u;
const GLYPH_RIGHT: u32 = 8u;
const GLYPH_BULLET: u32 = 9u;
const GLYPH_COPY: u32 = 10u;
const GLYPH_SYSBAR: u32 = 11u;
const GLYPH_RESTORE: u32 = 12u;
const GLYPH_PLUS: u32 = 13u;
const GLYPH_MINUS: u32 = 14u;
const GLYPH_HALF: u32 = 15u;
const GLYPH_ALIGN_L: u32 = 16u;
const GLYPH_ALIGN_C: u32 = 17u;
const GLYPH_ALIGN_R: u32 = 18u;
const GLYPH_ALIGN_J: u32 = 19u;
const GLYPH_SPACE_1: u32 = 20u;
const GLYPH_SPACE_15: u32 = 21u;
const GLYPH_SPACE_2: u32 = 22u;
const GLYPH_SUP_ICON: u32 = 23u;
const GLYPH_SUB_ICON: u32 = 24u;
const GLYPH_IND_FIRST: u32 = 25u;
const GLYPH_IND_LEFT: u32 = 26u;
const GLYPH_TAB_MARK: u32 = 27u;
const GLYPH_PARA_CLOSED: u32 = 28u;
const GLYPH_PARA_OPEN: u32 = 29u;
const GLYPH_TAB_CENTER: u32 = 30u;
const GLYPH_TAB_RIGHT: u32 = 31u;

// Page / ruler geometry constants (80 px = 1 inch, 6.5" printable width = 520 px)
const PX_PER_INCH: i32 = 80;
const PX_PER_EIGHTH: i32 = 10;
const TEXT_WIDTH_EIGHTHS: i32 = 52;
const TEXT_WIDTH_PX: i32 = 520;
const PAGE_WIDTH_PX: i32 = 640;
const PAGE_MARGIN_X: i32 = 60;
const PAGE_MARGIN_Y: i32 = 56;
const PAGE_BODY_HEIGHT: i32 = 660;
const PAGE_HEIGHT_PX: i32 = 772;
const PAGE_GAP_PX: i32 = 24;

// Status notification codes
const STATUS_NONE: u32 = 0u;
const STATUS_SAVED: u32 = 1u;
const STATUS_OPENED: u32 = 2u;
const STATUS_NEW_DOC: u32 = 3u;
const STATUS_NOT_FOUND: u32 = 4u;
const STATUS_REPLACED: u32 = 5u;
const STATUS_COPIED: u32 = 6u;
const STATUS_CUT: u32 = 7u;
const STATUS_PASTED: u32 = 8u;
const STATUS_UNDONE: u32 = 9u;
const STATUS_REDONE: u32 = 10u;
const STATUS_MACRO_INFO: u32 = 11u;
const STATUS_PRINT_INFO: u32 = 12u;
const STATUS_FS_FULL: u32 = 13u;
const STATUS_MAX_WINS: u32 = 14u;
const STATUS_CLOSED: u32 = 15u;

// Line flags
const LF_PARA_START: u32 = 1u << 0u;
const LF_PARA_END: u32 = 1u << 1u;
const LF_PAGE_BREAK: u32 = 1u << 2u;
const LF_JUSTIFY: u32 = 1u << 3u;

// ============================================================================
// GPU Data Structures
// ============================================================================

struct InputEvent {
  kind: u32,
  code: u32,
  char_code: u32,
  mods: u32,
  x: i32,
  y: i32,
  _pad0: u32,
  _pad1: u32,
};

struct InputFrame {
  viewport_w: u32,
  viewport_h: u32,
  mouse_x: i32,
  mouse_y: i32,
  mouse_buttons: u32,
  time_ms: u32,
  dt_ms: u32,
  event_count: u32,
  events: array<InputEvent, 16>,
};

struct CharCell {
  ch_style: u32,
  para_fmt: u32,
};

struct LineInfo {
  char_start: u32,
  char_end: u32,
  y_top: i32,
  height: u32,
  baseline: u32,
  content_w: u32,
  x_left: i32,
  flags: u32,
};

struct LayoutSlot {
  lines: array<LineInfo, 4096>,
  char_x: array<u32, 16384>,
};

struct LayoutsBuffer {
  wins: array<LayoutSlot, 4>,
};

struct DocSlot {
  cells: array<CharCell, 16384>,
};

struct DocsBuffer {
  wins: array<DocSlot, 4>,
};

struct UndoSlot {
  win_idx: u32,
  doc_len: u32,
  cursor: u32,
  sel_anchor: u32,
  cur_ch_style: u32,
  cur_para_fmt: u32,
  tab_count: u32,
  _pad: u32,
  tab_stops: array<u32, 16>,
  cells: array<CharCell, 16384>,
};

struct UndoBuffer {
  slots: array<UndoSlot, 16>,
};

struct FsFile {
  used: u32,
  name_len: u32,
  doc_len: u32,
  _pad: u32,
  name: array<u32, 32>,
  cells: array<CharCell, 16384>,
};

struct FsBuffer {
  files: array<FsFile, 8>,
};

struct MdiWin {
  used: u32,
  win_state: u32,    // WIN_STATE_NORMAL / MAX / MIN
  z_order: u32,      // 0..3 (higher = closer to front)
  dirty: u32,

  x: i32,            // normal position relative to MDI client origin
  y: i32,
  w: i32,
  h: i32,

  min_x: i32,        // minimized icon position relative to MDI client origin
  min_y: i32,
  scroll_x: i32,
  scroll_y: i32,

  doc_len: u32,
  cursor: u32,
  sel_anchor: u32,
  desired_x: i32,

  cur_ch_style: u32,
  cur_para_fmt: u32,
  layout_dirty: u32,
  view_mode: u32,

  caret_x: i32,
  caret_y: i32,
  caret_h: u32,
  caret_line: u32,

  caret_col: u32,
  caret_page: u32,
  total_pages: u32,
  line_count: u32,

  doc_height: u32,
  word_count: u32,
  para_count: u32,
  tab_count: u32,

  filename_len: u32,
  fs_slot: i32,
  caret_affinity_end: u32, // 1 if caret prefers end of wrapped line
  _pad1: u32,

  tab_stops: array<u32, 16>,
  filename: array<u32, 32>,
};

struct AppState {
  initialized: u32,
  active_win: u32,
  viewport_w: u32,
  viewport_h: u32,

  mouse_x: i32,
  mouse_y: i32,
  mouse_buttons: u32,
  time_ms: u32,

  last_activity_ms: u32,
  last_click_ms: u32,
  last_click_x: i32,
  last_click_y: i32,

  click_count: u32,
  last_click_region: u32,
  ui_flags: u32,
  active_menu: i32,

  hover_menu_item: i32,
  active_dialog: u32,
  dialog_focus: u32,
  dialog_sel: u32,

  dlg_x: i32,
  dlg_y: i32,
  dlg_pos_valid: u32,
  dialog_flags: u32,

  dialog_tmp0: u32,
  dialog_tmp1: u32,
  dialog_tmp2: u32,
  dialog_tmp3: u32,

  dialog_tmp4: u32,
  dialog_tmp5: u32,
  dialog_tmp6: u32,
  dialog_tmp7: u32,

  drag_mode: u32,
  drag_win: u32,
  drag_start_x: i32,
  drag_start_y: i32,

  drag_orig_val: i32,
  drag_orig_x: i32,
  drag_orig_y: i32,
  drag_orig_w: i32,

  drag_orig_h: i32,
  cursor_shape: u32,
  ruler_tab_type: u32,
  autoscroll_accum: u32,

  status_msg_code: u32,
  status_msg_arg: u32,
  status_msg_until: u32,
  pending_close_win: u32,

  undo_head: u32,
  undo_count: u32,
  undo_pos: u32,
  clip_len: u32,

  new_doc_counter: u32,
  find_len: u32,
  find_cursor: u32,
  replace_len: u32,

  replace_cursor: u32,
  save_name_len: u32,
  save_name_cursor: u32,
  frame_count: u32,

  hover_tip_id: u32,
  hover_tip_x: i32,
  hover_tip_y: i32,
  hover_tip_since: u32,

  print_req_seq: u32,
  print_done_seq: u32,
  print_win: u32,
  print_range_mode: u32,

  print_copies: u32,
  print_from_page: u32,
  print_to_page: u32,
  print_draft: u32,

  slides_req_seq: u32,
  _pad_slides0: u32,
  _pad_slides1: u32,
  _pad_slides2: u32,

  save_name: array<u32, 32>,
  find_text: array<u32, 64>,
  replace_text: array<u32, 64>,
  wins: array<MdiWin, 4>,
};

// ============================================================================
// Packing & Unpacking Helpers
// ============================================================================

fn pack_ch_style(ch: u32, flags: u32, font_id: u32, size_idx: u32) -> u32 {
  return (ch & 0xFFu)
       | (flags & (0xFF00u | CH_WORD_UNDERLINE))
       | ((font_id & 7u) << 16u)
       | ((size_idx & 7u) << 19u);
}

fn cell_char(ch_style: u32) -> u32 { return ch_style & 0xFFu; }
fn cell_flags(ch_style: u32) -> u32 { return ch_style & 0xFF00u; }
fn cell_font(ch_style: u32) -> u32 { return (ch_style >> 16u) & 7u; }
fn cell_size_idx(ch_style: u32) -> u32 { return (ch_style >> 19u) & 7u; }

fn set_cell_font(ch_style: u32, font_id: u32) -> u32 {
  return (ch_style & ~(7u << 16u)) | ((font_id & 7u) << 16u);
}

fn set_cell_size_idx(ch_style: u32, size_idx: u32) -> u32 {
  return (ch_style & ~(7u << 19u)) | ((size_idx & 7u) << 19u);
}

fn pack_para_fmt(style_id: u32, align: u32, spacing: u32, left_e: u32, first_rel_e: i32, right_e: u32) -> u32 {
  let lf = clamp(left_e, 0u, 44u);
  let fr = u32(clamp(first_rel_e + 32, 0, 64));
  let rt = clamp(right_e, 0u, 44u);
  return (style_id & 7u)
       | ((align & 3u) << 3u)
       | ((spacing & 3u) << 5u)
       | ((lf & 0x7Fu) << 7u)
       | ((fr & 0x7Fu) << 14u)
       | ((rt & 0x7Fu) << 21u);
}

fn para_style(pf: u32) -> u32 { return pf & 7u; }
fn para_align(pf: u32) -> u32 { return (pf >> 3u) & 3u; }
fn para_spacing(pf: u32) -> u32 { return (pf >> 5u) & 3u; }
fn para_left_e(pf: u32) -> u32 { return (pf >> 7u) & 0x7Fu; }
fn para_first_rel_e(pf: u32) -> i32 { return i32((pf >> 14u) & 0x7Fu) - 32; }
fn para_right_e(pf: u32) -> u32 { return (pf >> 21u) & 0x7Fu; }
fn para_space_before(pf: u32) -> bool { return (pf & PF_SPACE_BEFORE) != 0u; }
fn para_page_break(pf: u32) -> bool { return (pf & PF_PAGE_BREAK_BEFORE) != 0u; }

fn set_para_style(pf: u32, s: u32) -> u32 { return (pf & ~7u) | (s & 7u); }
fn set_para_align(pf: u32, a: u32) -> u32 { return (pf & ~(3u << 3u)) | ((a & 3u) << 3u); }
fn set_para_spacing(pf: u32, sp: u32) -> u32 { return (pf & ~(3u << 5u)) | ((sp & 3u) << 5u); }
fn set_para_space_before(pf: u32, on: bool) -> u32 { return select(pf & ~PF_SPACE_BEFORE, pf | PF_SPACE_BEFORE, on); }
fn set_para_page_break(pf: u32, on: bool) -> u32 { return select(pf & ~PF_PAGE_BREAK_BEFORE, pf | PF_PAGE_BREAK_BEFORE, on); }

fn set_para_left_e(pf: u32, lf: u32) -> u32 {
  let c = clamp(lf, 0u, 44u);
  return (pf & ~(0x7Fu << 7u)) | (c << 7u);
}

fn set_para_first_rel_e(pf: u32, fr: i32) -> u32 {
  let c = u32(clamp(fr + 32, 0, 64));
  return (pf & ~(0x7Fu << 14u)) | (c << 14u);
}

fn set_para_right_e(pf: u32, rt: u32) -> u32 {
  let c = clamp(rt, 0u, 44u);
  return (pf & ~(0x7Fu << 21u)) | (c << 21u);
}

fn pack_char_x(x_start: i32, x_w: u32) -> u32 {
  let xb = u32(clamp(x_start + 4096, 0, 65535));
  let wb = min(x_w, 65535u);
  return xb | (wb << 16u);
}

fn unpack_char_x(packed: u32) -> i32 {
  return i32(packed & 0xFFFFu) - 4096;
}

fn unpack_char_w(packed: u32) -> u32 {
  return (packed >> 16u) & 0xFFFFu;
}

// Native 6-size Windows 3.0 96-DPI bitmap strike metrics: 0=10pt, 1=12pt, 2=14pt, 3=18pt, 4=24pt, 5=8pt
fn size_pt_num(size_idx: u32) -> u32 {
  switch (size_idx) {
    case 0u: { return 10u; }
    case 1u: { return 12u; }
    case 2u: { return 14u; }
    case 3u: { return 18u; }
    case 4u: { return 24u; }
    case 5u: { return 8u; }
    default: { return 10u; }
  }
}

fn size_glyph_h(size_idx: u32) -> u32 {
  switch (size_idx) {
    case 0u: { return 15u; }
    case 1u: { return 18u; }
    case 2u: { return 21u; }
    case 3u: { return 26u; }
    case 4u: { return 35u; }
    case 5u: { return 14u; }
    default: { return 15u; }
  }
}

fn size_line_h(size_idx: u32) -> u32 {
  switch (size_idx) {
    case 0u: { return 16u; }
    case 1u: { return 19u; }
    case 2u: { return 22u; }
    case 3u: { return 28u; }
    case 4u: { return 36u; }
    case 5u: { return 14u; }
    default: { return 16u; }
  }
}

fn size_baseline(size_idx: u32) -> u32 {
  switch (size_idx) {
    case 0u: { return 11u; }
    case 1u: { return 13u; }
    case 2u: { return 15u; }
    case 3u: { return 19u; }
    case 4u: { return 25u; }
    case 5u: { return 10u; }
    default: { return 11u; }
  }
}

// ============================================================================
// Outer Frame & Authentic 1989 Ribbon + 2-Row Ruler + MDI Geometry
// ============================================================================

struct UiRects {
  border: i32,
  title_y0: i32,
  title_y1: i32,
  menu_y0: i32,
  menu_y1: i32,
  ribbon_y0: i32,
  ribbon_y1: i32,
  ruler_y0: i32,
  ruler_ctrl_y1: i32, // end of Ruler top control row (Style, Align, Space, Para, Tabs)
  ruler_y1: i32,      // end of Ruler bottom scale row
  mdi_x0: i32,
  mdi_y0: i32,
  mdi_x1: i32,
  mdi_y1: i32,
  status_y0: i32,
  status_y1: i32,
};

fn compute_ui_rects(vw: u32, vh: u32, ui_flags: u32) -> UiRects {
  var r: UiRects;
  let w = i32(vw);
  let h = i32(vh);
  r.border = 4;
  r.title_y0 = r.border;
  r.title_y1 = r.title_y0 + 20;
  r.menu_y0 = r.title_y1;
  r.menu_y1 = r.menu_y0 + 19;

  // Authentic 1989 Ribbon: character formatting only (28px)
  r.ribbon_y0 = r.menu_y1;
  if ((ui_flags & UI_SHOW_RIBBON) != 0u) {
    r.ribbon_y1 = r.ribbon_y0 + 28;
  } else {
    r.ribbon_y1 = r.ribbon_y0;
  }

  // Authentic 1989 2-Row Ruler: 24px controls row + 22px scale row = 46px
  r.ruler_y0 = r.ribbon_y1;
  if ((ui_flags & UI_SHOW_RULER) != 0u) {
    r.ruler_ctrl_y1 = r.ruler_y0 + 24;
    r.ruler_y1 = r.ruler_ctrl_y1 + 22;
  } else {
    r.ruler_ctrl_y1 = r.ruler_y0;
    r.ruler_y1 = r.ruler_y0;
  }

  r.status_y1 = h - r.border;
  if ((ui_flags & UI_SHOW_STATUS) != 0u) {
    r.status_y0 = r.status_y1 - 21;
  } else {
    r.status_y0 = r.status_y1;
  }

  r.mdi_x0 = r.border;
  r.mdi_y0 = r.ruler_y1;
  r.mdi_x1 = w - r.border;
  r.mdi_y1 = r.status_y0;
  return r;
}

// Per-MDI child window screen rects (shared identically by update, layout, render!)
struct MdiRects {
  win_x0: i32,
  win_y0: i32,
  win_x1: i32,
  win_y1: i32,
  title_y0: i32,
  title_y1: i32,
  client_x0: i32,
  client_y0: i32,
  client_x1: i32,
  client_y1: i32,
  vscroll_x0: i32,
  vscroll_x1: i32,
  hscroll_y0: i32,
  hscroll_y1: i32,
  style_area_x0: i32,
  style_area_x1: i32,
  doc_x0: i32,
  doc_y0: i32,
  doc_x1: i32,
  doc_y1: i32,
  paper_origin_x: i32,
  has_frame: bool,
};

fn compute_mdi_rects(w: MdiWin, ui: UiRects, ui_flags: u32) -> MdiRects {
  var m: MdiRects;
  if (w.win_state == WIN_STATE_MIN) {
    let ix = ui.mdi_x0 + clamp(w.min_x, 4, max(ui.mdi_x1 - ui.mdi_x0 - 80, 4));
    let iy = ui.mdi_y0 + clamp(w.min_y, 4, max(ui.mdi_y1 - ui.mdi_y0 - 52, 4));
    m.win_x0 = ix;
    m.win_y0 = iy;
    m.win_x1 = ix + 76;
    m.win_y1 = iy + 48;
    m.title_y0 = iy;
    m.title_y1 = iy;
    m.client_x0 = ix; m.client_y0 = iy; m.client_x1 = ix; m.client_y1 = iy;
    m.vscroll_x0 = ix; m.vscroll_x1 = ix; m.hscroll_y0 = iy; m.hscroll_y1 = iy;
    m.style_area_x0 = ix; m.style_area_x1 = ix;
    m.doc_x0 = ix; m.doc_y0 = iy; m.doc_x1 = ix; m.doc_y1 = iy;
    m.paper_origin_x = ix;
    m.has_frame = false;
    return m;
  }

  if (w.win_state == WIN_STATE_MAX) {
    m.win_x0 = ui.mdi_x0;
    m.win_y0 = ui.mdi_y0;
    m.win_x1 = ui.mdi_x1;
    m.win_y1 = ui.mdi_y1;
    m.title_y0 = m.win_y0;
    m.title_y1 = m.win_y0;
    m.client_x0 = m.win_x0;
    m.client_y0 = m.win_y0;
    m.client_x1 = m.win_x1;
    m.client_y1 = m.win_y1;
    m.has_frame = false;
  } else {
    let mdi_w = max(ui.mdi_x1 - ui.mdi_x0, 260);
    let mdi_h = max(ui.mdi_y1 - ui.mdi_y0, 160);
    let ww = clamp(w.w, 240, max(mdi_w, 240));
    let wh = clamp(w.h, 140, max(mdi_h, 140));
    let wx = clamp(w.x, -ww + 80, max(mdi_w - 60, 0));
    let wy = clamp(w.y, 0, max(mdi_h - 32, 0));
    m.win_x0 = ui.mdi_x0 + wx;
    m.win_y0 = ui.mdi_y0 + wy;
    m.win_x1 = m.win_x0 + ww;
    m.win_y1 = m.win_y0 + wh;
    m.title_y0 = m.win_y0 + 4;
    m.title_y1 = m.title_y0 + 19;
    m.client_x0 = m.win_x0 + 4;
    m.client_y0 = m.title_y1;
    m.client_x1 = m.win_x1 - 4;
    m.client_y1 = m.win_y1 - 4;
    m.has_frame = true;
  }

  m.vscroll_x1 = m.client_x1;
  m.vscroll_x0 = m.vscroll_x1 - 16;
  m.hscroll_y1 = m.client_y1;
  m.hscroll_y0 = m.hscroll_y1 - 16;

  m.style_area_x0 = m.client_x0;
  if ((ui_flags & UI_SHOW_STYLE_AREA) != 0u && w.view_mode != VIEW_PAGE) {
    m.style_area_x1 = m.style_area_x0 + 78;
  } else {
    m.style_area_x1 = m.style_area_x0;
  }

  m.doc_x0 = m.style_area_x1;
  m.doc_y0 = m.client_y0;
  m.doc_x1 = m.vscroll_x0;
  m.doc_y1 = m.hscroll_y0;

  let doc_w = max(m.doc_x1 - m.doc_x0, 100);
  if (w.view_mode == VIEW_PAGE) {
    let sheet_x = m.doc_x0 + max((doc_w - PAGE_WIDTH_PX) / 2, 16);
    m.paper_origin_x = sheet_x + PAGE_MARGIN_X;
  } else {
    let pad = max(min((doc_w - TEXT_WIDTH_PX) / 2, 48), 18);
    m.paper_origin_x = m.doc_x0 + pad;
  }
  return m;
}

// Check if active MDI window is maximized
fn has_maximized_mdi(active_win: u32, w: MdiWin) -> bool {
  return w.used != 0u && w.win_state == WIN_STATE_MAX;
}

// Top-level menu item X ranges (9 menus: File..Help; skips Macro if Short Menus!)
fn menu_bar_item_w(idx: i32, short_menus: bool) -> i32 {
  switch (idx) {
    case 0: { return 36; } // File
    case 1: { return 38; } // Edit
    case 2: { return 42; } // View
    case 3: { return 48; } // Insert
    case 4: { return 54; } // Format
    case 5: { return 60; } // Utilities
    case 6: { return select(50, 0, short_menus); } // Macro (hidden in Short Menus!)
    case 7: { return 58; } // Window
    case 8: { return 42; } // Help
    default: { return 0; }
  }
}

fn menu_bar_x0(idx: i32, has_doc_sys: bool, short_menus: bool) -> i32 {
  var x = select(8, 28, has_doc_sys);
  for (var i = 0; i < idx && i < 9; i++) {
    x += menu_bar_item_w(i, short_menus);
  }
  return x;
}

fn menu_bar_x1(idx: i32, has_doc_sys: bool, short_menus: bool) -> i32 {
  return menu_bar_x0(idx, has_doc_sys, short_menus) + menu_bar_item_w(idx, short_menus);
}

fn menu_dropdown_count(menu_id: i32, open_win_count: i32) -> i32 {
  switch (menu_id) {
    case 0: { return 9; }  // File: New, Open..., Close, Save, Save As..., -, Print..., -, Exit
    case 1: { return 10; } // Edit: Undo, Redo, -, Cut, Copy, Paste, Select All, -, Search..., Replace..., (wait: 10 items, let's put Summary Info in File or Edit!)
    case 2: { return 9; }  // View: Normal, Page, Draft, -, Ribbon, Ruler, Status Bar, Style Area, Full/Short Menus
    case 3: { return 4; }  // Insert: Page Break, Horizontal Rule, Date Stamp, Symbol (Copyright)
    case 4: { return 8; }  // Format: Character..., Paragraph..., -, Normal, Heading 1, Heading 2, Heading 3, Code
    case 5: { return 4; }  // Utilities: Word Count..., Summary Info..., Show All (*), Reset Sample Docs
    case 6: { return 2; }  // Macro: Insert Lorem Paragraph, Clear Formatting
    case 7: { return 4 + max(open_win_count, 0); } // Window: New Window, Arrange All, Cascade, -, 1..4 open docs
    case 8: { return 3; }  // Help: Keyboard Shortcuts (README), How It Works (Slides)..., About Microsoft Word...
    case 10: { return 3; } // App System menu: Restore, Minimize, Close
    case 11: { return 6; } // Doc System menu: Restore, Move, Size, Minimize, Maximize, Close
    case 12: { return 2; } // Dialog System menu: Move, Close
    case 20: { return 5; } // Style dropdown
    case 21: { return 3; } // Font dropdown
    case 22: { return 5; } // Size dropdown
    default: { return 0; }
  }
}

fn menu_dropdown_width(menu_id: i32) -> i32 {
  switch (menu_id) {
    case 0: { return 174; }
    case 1: { return 188; }
    case 2: { return 174; }
    case 3: { return 182; }
    case 4: { return 176; }
    case 5: { return 184; }
    case 6: { return 186; }
    case 7: { return 180; }
    case 8: { return 190; }
    case 10: { return 120; }
    case 11: { return 132; }
    case 12: { return 100; }
    case 20: { return 106; }
    case 21: { return 100; }
    case 22: { return 56; }
    default: { return 140; }
  }
}

const MENU_ITEM_H: i32 = 18;

fn menu_item_is_sep(menu_id: i32, item: i32) -> bool {
  if (menu_id == MENU_FILE && (item == 5 || item == 7)) { return true; }
  if (menu_id == MENU_EDIT && (item == 2 || item == 7)) { return true; }
  if (menu_id == MENU_VIEW && item == 3) { return true; }
  if (menu_id == MENU_FORMAT && item == 2) { return true; }
  if (menu_id == MENU_WINDOW && item == 3) { return true; }
  return false;
}

fn dialog_size(dlg: u32) -> vec2<i32> {
  switch (dlg) {
    case 1u: { return vec2<i32>(396, 240); } // About
    case 2u: { return vec2<i32>(354, 140); } // Search (Find)
    case 3u: { return vec2<i32>(366, 178); } // Replace
    case 4u: { return vec2<i32>(344, 228); } // Open
    case 5u: { return vec2<i32>(344, 152); } // Save As
    case 6u: { return vec2<i32>(386, 240); } // Format Character
    case 7u: { return vec2<i32>(390, 252); } // Format Paragraph
    case 8u: { return vec2<i32>(314, 190); } // Word Count
    case 9u: { return vec2<i32>(340, 128); } // Confirm Save Changes
    case 10u: { return vec2<i32>(350, 210); } // Summary Info
    case 11u: { return vec2<i32>(376, 238); } // Print
    case 12u: { return vec2<i32>(448, 294); } // Keyboard Shortcuts
    default: { return vec2<i32>(340, 190); }
  }
}

fn dialog_rect(dlg: u32, dlg_x: i32, dlg_y: i32, pos_valid: u32, vw: u32, vh: u32) -> vec4<i32> {
  let sz = dialog_size(dlg);
  var x0 = (i32(vw) - sz.x) / 2;
  var y0 = (i32(vh) - sz.y) / 2;
  if (pos_valid != 0u) {
    x0 = clamp(dlg_x, 4, max(i32(vw) - sz.x - 4, 4));
    y0 = clamp(dlg_y, 4, max(i32(vh) - sz.y - 4, 4));
  }
  return vec4<i32>(x0, y0, x0 + sz.x, y0 + sz.y);
}

fn menu_dropdown_origin(
  menu_id: i32,
  ui: UiRects,
  has_doc_sys: bool,
  short_menus: bool,
  active_w: MdiWin,
  ui_flags: u32,
  active_dlg: u32,
  dlg_x: i32,
  dlg_y: i32,
  dlg_pos_valid: u32,
  vw: u32,
  vh: u32,
  open_win_count: i32
) -> vec2<i32> {
  var ox = 0;
  var oy = 0;
  if (menu_id >= 0 && menu_id <= 8) {
    ox = menu_bar_x0(menu_id, has_doc_sys, short_menus);
    oy = ui.menu_y1;
  } else if (menu_id == MENU_SYSTEM) {
    ox = ui.border;
    oy = ui.title_y1;
  } else if (menu_id == MENU_DOC_SYSTEM) {
    if (has_doc_sys) {
      ox = ui.border;
      oy = ui.menu_y1;
    } else {
      let mr = compute_mdi_rects(active_w, ui, ui_flags);
      ox = mr.win_x0 + 4;
      oy = mr.title_y1;
    }
  } else if (menu_id == MENU_DLG_SYSTEM && active_dlg != DLG_NONE) {
    let dr = dialog_rect(active_dlg, dlg_x, dlg_y, dlg_pos_valid, vw, vh);
    ox = dr.x + 2;
    oy = dr.y + 22;
  } else if (menu_id == MENU_STYLE_DROP) {
    // Style dropdown is on the Ruler top row!
    ox = 44;
    oy = ui.ruler_y0 + 22;
  } else if (menu_id == MENU_FONT_DROP) {
    // Font dropdown is on the Ribbon!
    ox = 44;
    oy = ui.ribbon_y0 + 24;
  } else if (menu_id == MENU_SIZE_DROP) {
    // Pts dropdown is on the Ribbon!
    ox = 178;
    oy = ui.ribbon_y0 + 24;
  }
  let mw = menu_dropdown_width(menu_id);
  let mh = menu_dropdown_count(menu_id, open_win_count) * MENU_ITEM_H + 6;
  ox = clamp(ox, 4, max(i32(vw) - mw - 4, 4));
  oy = clamp(oy, 4, max(i32(vh) - mh - 4, 4));
  return vec2<i32>(ox, oy);
}

fn point_in_rect(px: i32, py: i32, x0: i32, y0: i32, x1: i32, y1: i32) -> bool {
  return px >= x0 && px < x1 && py >= y0 && py < y1;
}

// Style presets
fn default_style_ch(style_id: u32) -> u32 {
  switch (style_id) {
    case 1u: { return pack_ch_style(0u, CH_BOLD, FONT_HELV, 3u); }                  // Heading 1: Helv 18pt Bold
    case 2u: { return pack_ch_style(0u, CH_BOLD | CH_UNDERLINE, FONT_HELV, 2u); }   // Heading 2: Helv 14pt Bold Underline
    case 3u: { return pack_ch_style(0u, CH_BOLD | CH_ITALIC, FONT_TMS_RMN, 1u); }   // Heading 3: Tms Rmn 12pt Bold Italic
    case 4u: { return pack_ch_style(0u, 0u, FONT_COURIER, 0u); }                    // Code: Courier 10pt
    default: { return pack_ch_style(0u, 0u, FONT_TMS_RMN, 0u); }                    // Normal: Tms Rmn 10pt
  }
}

fn to_upper_ascii(c: u32) -> u32 {
  if (c >= 97u && c <= 122u) { return c - 32u; }
  return c;
}

fn to_lower_ascii(c: u32) -> u32 {
  if (c >= 65u && c <= 90u) { return c + 32u; }
  return c;
}

fn is_word_char(c: u32) -> bool {
  return (c >= 48u && c <= 57u) || (c >= 65u && c <= 90u) || (c >= 97u && c <= 122u) || c == 95u || c == 39u;
}
