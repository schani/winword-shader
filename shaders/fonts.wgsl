// ============================================================================
// Microsoft Word for Windows 1.0 — 100% GPU Shader Implementation
// fonts.wgsl: Authentic Windows 3.0 Monochrome Bitmap Strike Sampler
// 72 native 96-DPI strikes (Tms Rmn, Helv, Courier x 8/10/12/14/18/24pt x
// Regular/Bold/Italic/BoldItalic) — zero synthetic bold smearing, zero jagged
// italic shear, zero nearest-neighbor Small Caps / Super / Sub downscaling!
// ============================================================================

const FONT_BUF_U32S: u32 = 380000u;
const SIZE_8PT: u32 = 5u;

// Layout in font_buf: (((fid * 6 + sidx) * 4 + style) * 128 + glyph) * 36
fn font_slot_base(font_id: u32, size_idx: u32, style_idx: u32, glyph: u32) -> u32 {
  let fid = min(font_id, 2u);
  let sid = min(size_idx, 5u);
  let st = min(style_idx, 3u);
  return (((fid * 6u + sid) * 4u + st) * 128u + (glyph & 127u)) * 36u;
}

fn flags_to_style(flags: u32) -> u32 {
  let b = select(0u, 1u, (flags & CH_BOLD) != 0u);
  let it = select(0u, 2u, (flags & CH_ITALIC) != 0u);
  return b | it;
}

fn sample_glyph_styled(font_id: u32, size_idx: u32, style_idx: u32, glyph: u32, gx: i32, gy: i32) -> bool {
  if (glyph >= 128u || gy < 0 || gy >= 35) { return false; }
  let base = font_slot_base(font_id, size_idx, style_idx, glyph);
  let gmeta = font_buf[base + 35u];
  let bias = i32((gmeta >> 16u) & 0xFFu);
  let bx = gx + bias;
  if (bx < 0 || bx >= 32) { return false; }
  let row = font_buf[base + u32(gy)];
  return ((row >> (31u - u32(bx))) & 1u) != 0u;
}

fn glyph_advance_styled(font_id: u32, size_idx: u32, style_idx: u32, glyph: u32) -> u32 {
  if (glyph >= 128u) { return 4u; }
  let base = font_slot_base(font_id, size_idx, style_idx, glyph);
  let a = font_buf[base + 35u] & 0xFFu;
  return select(a, 4u, a == 0u);
}

// Fast 8pt UI & icon wrappers (authentic Windows 3.0 8pt MS Sans Serif / Helv UI!)
// ((FONT_HELV=1 * 6 + SIZE_8PT=5) * 4) * 128 * 36 = 202752u, Bold = +4608u
fn ui_glyph_base(glyph: u32, bold: bool) -> u32 {
  let sb = select(202752u, 207360u, bold && glyph >= 32u);
  return sb + (glyph & 127u) * 36u;
}

fn sample_glyph_ui(glyph: u32, bold: bool, gx: i32, gy: i32) -> bool {
  if (glyph >= 128u || gy < 0 || gy >= 14) { return false; }
  let base = ui_glyph_base(glyph, bold);
  let bias = i32((font_buf[base + 35u] >> 16u) & 0xFFu);
  let bx = gx + bias;
  if (bx < 0 || bx >= 32) { return false; }
  return ((font_buf[base + u32(gy)] >> (31u - u32(bx))) & 1u) != 0u;
}

fn glyph_advance_ui(glyph: u32, bold: bool) -> u32 {
  if (glyph >= 128u) { return 4u; }
  let a = font_buf[ui_glyph_base(glyph, bold) + 35u] & 0xFFu;
  return select(a, 4u, a == 0u);
}

fn sample_glyph_raw(font_id: u32, glyph: u32, gx: i32, gy: i32) -> bool {
  let sid = select(SIZE_8PT, 0u, font_id != FONT_HELV && glyph >= 32u);
  return sample_glyph_styled(font_id, sid, 0u, glyph, gx, gy);
}

fn glyph_advance_raw(font_id: u32, glyph: u32) -> u32 {
  let sid = select(SIZE_8PT, 0u, font_id != FONT_HELV && glyph >= 32u);
  return glyph_advance_styled(font_id, sid, 0u, glyph);
}

fn resolve_small_size(sidx: u32) -> u32 {
  if (sidx == 0u) { return SIZE_8PT; } // 10pt -> crisp native 8pt strike!
  if (sidx == SIZE_8PT) { return SIZE_8PT; }
  return sidx - 1u;
}

// Native advance width for a styled document character
fn styled_char_advance(ch_style: u32, view_mode: u32) -> u32 {
  let ch = cell_char(ch_style);
  if (ch == 10u || ch == 12u || ch == 0u) { return 0u; }
  if (view_mode == VIEW_DRAFT) {
    return glyph_advance_styled(FONT_COURIER, 0u, 0u, 65u);
  }
  let flags = cell_flags(ch_style);
  let font_id = cell_font(ch_style);
  var sidx = cell_size_idx(ch_style);
  let st = flags_to_style(flags);
  var g = ch;
  if ((flags & CH_SMALL_CAPS) != 0u && ch >= 97u && ch <= 122u) {
    g = ch - 32u;
    sidx = resolve_small_size(sidx);
  }
  if ((flags & (CH_SUPER | CH_SUB)) != 0u) {
    sidx = resolve_small_size(sidx);
  }
  let adv = glyph_advance_styled(font_id, sidx, st, g);
  return max(adv, 2u);
}

// Sample a styled document glyph at local screen-pixel coordinates (lx, ly)
// relative to (char_x_start, line_y_top).
// Returns: 0u = miss, 1u = document ink (black), 2u = nonprinting symbol (blue)
fn sample_styled_glyph(
  ch_style: u32,
  view_mode: u32,
  lx: i32,
  ly: i32,
  char_w: i32,
  line_baseline: i32,
  show_nonprint: bool
) -> u32 {
  let ch = cell_char(ch_style);
  if (view_mode == VIEW_DRAFT) {
    let gy = ly - (line_baseline - 11);
    if (ch == 32u) {
      if (show_nonprint && sample_glyph_ui(GLYPH_SPACE_DOT, false, lx - 1, gy)) { return 2u; }
      return 0u;
    }
    if (ch == 9u) {
      if (show_nonprint && sample_glyph_ui(GLYPH_TAB_ARROW, false, lx, gy)) { return 2u; }
      return 0u;
    }
    let flags = cell_flags(ch_style);
    if ((flags != 0u || (ch_style & CH_WORD_UNDERLINE) != 0u) && gy == 12 && (lx & 1) == 0 && lx >= 0 && lx < char_w) {
      return 1u;
    }
    return select(0u, 1u, sample_glyph_styled(FONT_COURIER, 0u, 0u, ch, lx, gy));
  }

  let flags = cell_flags(ch_style);
  let word_ul = (ch_style & CH_WORD_UNDERLINE) != 0u;
  let font_id = cell_font(ch_style);
  let orig_sidx = cell_size_idx(ch_style);
  let st = flags_to_style(flags);
  let strike_off = max(i32(size_baseline(orig_sidx)) / 3, 3);

  // Spaces & tabs: underlines/strikethrough are INK (1u), nonprinting dots/arrows are NONPRINT (2u)!
  if (ch == 32u) {
    if ((flags & CH_UNDERLINE) != 0u && ly == line_baseline + 2 && lx >= 0 && lx < char_w) { return 1u; }
    if ((flags & CH_DBL_UNDERLINE) != 0u && (ly == line_baseline + 1 || ly == line_baseline + 3) && lx >= 0 && lx < char_w) { return 1u; }
    if ((flags & CH_STRIKE) != 0u && ly == line_baseline - strike_off && lx >= 0 && lx < char_w) { return 1u; }
    if (show_nonprint) {
      let gy = ly - (line_baseline - 9);
      if (sample_glyph_ui(GLYPH_SPACE_DOT, false, lx - (char_w / 2 - 2), gy)) { return 2u; }
    }
    return 0u;
  }
  if (ch == 9u) {
    if ((flags & CH_UNDERLINE) != 0u && ly == line_baseline + 2 && lx >= 0 && lx < char_w) { return 1u; }
    if ((flags & CH_DBL_UNDERLINE) != 0u && (ly == line_baseline + 1 || ly == line_baseline + 3) && lx >= 0 && lx < char_w) { return 1u; }
    if (show_nonprint) {
      let gy = ly - (line_baseline - 9);
      if (sample_glyph_ui(GLYPH_TAB_ARROW, false, lx - 2, gy)) { return 2u; }
    }
    return 0u;
  }

  // Decorations for visible characters
  if (lx >= 0 && lx < char_w) {
    if (((flags & CH_UNDERLINE) != 0u || word_ul) && ly == line_baseline + 2) { return 1u; }
    if ((flags & CH_DBL_UNDERLINE) != 0u && (ly == line_baseline + 1 || ly == line_baseline + 3)) { return 1u; }
    if ((flags & CH_STRIKE) != 0u && ly == line_baseline - strike_off) { return 1u; }
  }

  var g = ch;
  var sidx = orig_sidx;
  var y_shift = 0;
  if ((flags & CH_SMALL_CAPS) != 0u && ch >= 97u && ch <= 122u) {
    g = ch - 32u;
    sidx = resolve_small_size(sidx);
  }
  if ((flags & CH_SUPER) != 0u) {
    sidx = resolve_small_size(sidx);
    y_shift = -max(i32(size_baseline(orig_sidx)) * 34 / 100, 3);
  } else if ((flags & CH_SUB) != 0u) {
    sidx = resolve_small_size(sidx);
    y_shift = max(i32(size_baseline(orig_sidx)) * 22 / 100, 2);
  }

  let g_base = i32(size_baseline(sidx));
  let glyph_top = line_baseline - g_base + y_shift;
  let gy = ly - glyph_top;
  if (sample_glyph_styled(font_id, sidx, st, g, lx, gy)) {
    return 1u;
  }
  return 0u;
}
