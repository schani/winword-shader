// ============================================================================
// Microsoft Word for Windows 1.0 — 100% GPU Shader Implementation
// render.wgsl: Fullscreen triangle fragment rasterizer
// Multi-window MDI, movable/resizable document windows, movable modal dialogs,
// authentic 1989 Ribbon + 2-row Ruler, native 5-size GPU fonts & GPU cursors!
// ============================================================================

@group(0) @binding(0) var<storage, read> state: AppState;
@group(0) @binding(1) var<storage, read> docs: DocsBuffer;
@group(0) @binding(2) var<storage, read> layouts: LayoutsBuffer;
@group(0) @binding(3) var<storage, read> font_buf: array<u32, 380000>;
@group(0) @binding(4) var<storage, read> fs_buf: FsBuffer;

// Classic Windows 3.0 16-color VGA Palette
const COL_BLACK: vec3<f32>      = vec3<f32>(0.0, 0.0, 0.0);
const COL_WHITE: vec3<f32>      = vec3<f32>(1.0, 1.0, 1.0);
const COL_NAVY: vec3<f32>       = vec3<f32>(0.0, 0.0, 0.502);
const COL_GRAY: vec3<f32>       = vec3<f32>(0.753, 0.753, 0.753);
const COL_DKGRAY: vec3<f32>     = vec3<f32>(0.502, 0.502, 0.502);
const COL_LTGRAY: vec3<f32>     = vec3<f32>(0.875, 0.875, 0.875);
const COL_MDI_BG: vec3<f32>     = vec3<f32>(0.502, 0.502, 0.502);
const COL_DESKTOP: vec3<f32>    = vec3<f32>(0.502, 0.502, 0.502);
const COL_SHADOW: vec3<f32>     = vec3<f32>(0.28, 0.28, 0.28);
const COL_STYLE_BG: vec3<f32>   = vec3<f32>(0.93, 0.93, 0.91);
const COL_NONPRINT: vec3<f32>   = vec3<f32>(0.2, 0.42, 0.75);
const COL_YELLOW_HI: vec3<f32>  = vec3<f32>(1.0, 1.0, 0.88);

struct VsOut {
  @builtin(position) pos: vec4<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) vid: u32) -> VsOut {
  var p = array<vec2<f32>, 3>(
    vec2<f32>(-1.0, -1.0),
    vec2<f32>( 3.0, -1.0),
    vec2<f32>(-1.0,  3.0)
  );
  var o: VsOut;
  o.pos = vec4<f32>(p[vid], 0.0, 1.0);
  return o;
}

// ============================================================================
// Pure GPU UI Font & Widget Primitives (Authentic Windows 3.0 8pt Helv Bitmap)
// ============================================================================

fn hit_ui_glyph(px: i32, py: i32, gx0: i32, gy0: i32, glyph: u32, bold: bool) -> bool {
  let lx = px - gx0;
  let ly = py - gy0;
  if (ly < 0 || ly >= 14 || lx < -2 || lx >= 16) { return false; }
  return sample_glyph_ui(glyph, bold, lx, ly);
}

fn ui_char_adv(ch: u32, bold: bool) -> i32 {
  return i32(glyph_advance_ui(ch, bold));
}

fn hit_str4(px: i32, py: i32, x0: i32, y0: i32, bold: bool, ul_idx: i32,
            w0: u32, w1: u32, w2: u32, w3: u32) -> bool {
  if (py < y0 || py >= y0 + 14 || px < x0 - 2) { return false; }
  let words = array<u32, 4>(w0, w1, w2, w3);
  var cx = x0;
  for (var i = 0; i < 16; i++) {
    let ch = (words[i >> 2] >> (u32(i & 3) * 8u)) & 0xFFu;
    if (ch == 0u) { break; }
    let adv = ui_char_adv(ch, bold);
    if (px >= cx - 2 && px < cx + adv + 2) {
      if (hit_ui_glyph(px, py, cx, y0, ch, bold)) { return true; }
      if (i == ul_idx && py == y0 + 11 && px >= cx && px < cx + adv - 1) { return true; }
    }
    cx += adv;
    if (cx > px + 2) { break; }
  }
  return false;
}

fn hit_str8(px: i32, py: i32, x0: i32, y0: i32, bold: bool, ul_idx: i32,
            w0: u32, w1: u32, w2: u32, w3: u32, w4: u32, w5: u32, w6: u32, w7: u32) -> bool {
  if (py < y0 || py >= y0 + 14 || px < x0 - 2) { return false; }
  let words = array<u32, 8>(w0, w1, w2, w3, w4, w5, w6, w7);
  var cx = x0;
  for (var i = 0; i < 32; i++) {
    let ch = (words[i >> 2] >> (u32(i & 3) * 8u)) & 0xFFu;
    if (ch == 0u) { break; }
    let adv = ui_char_adv(ch, bold);
    if (px >= cx - 2 && px < cx + adv + 2) {
      if (hit_ui_glyph(px, py, cx, y0, ch, bold)) { return true; }
      if (i == ul_idx && py == y0 + 11 && px >= cx && px < cx + adv - 1) { return true; }
    }
    cx += adv;
    if (cx > px + 2) { break; }
  }
  return false;
}

fn hit_uint(px: i32, py: i32, x0: i32, y0: i32, val: u32, bold: bool) -> bool {
  if (py < y0 || py >= y0 + 14 || px < x0) { return false; }
  var digits = array<u32, 8>(0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u);
  var n = 0;
  var v = val;
  if (v == 0u) {
    digits[0] = 48u;
    n = 1;
  } else {
    while (v > 0u && n < 8) {
      digits[n] = 48u + (v % 10u);
      v /= 10u;
      n += 1;
    }
  }
  var cx = x0;
  for (var i = n - 1; i >= 0; i--) {
    let ch = digits[i];
    let adv = ui_char_adv(ch, bold);
    if (px >= cx && px < cx + adv + 2) {
      if (hit_ui_glyph(px, py, cx, y0, ch, bold)) { return true; }
    }
    cx += adv;
  }
  return false;
}

// Render signed inch value from eighths (e.g. -4 -> -0.50", 2 -> 0.25", 10 -> 1.25")
fn hit_eighths_inches(px: i32, py: i32, x0: i32, y0: i32, eighths: i32, bold: bool) -> bool {
  if (py < y0 || py >= y0 + 14 || px < x0) { return false; }
  var cx = x0;
  var ae = eighths;
  if (ae < 0) {
    if (hit_ui_glyph(px, py, cx, y0, 45u, bold)) { return true; } // '-'
    cx += ui_char_adv(45u, bold);
    ae = -ae;
  }
  let whole = u32(ae / 8);
  let rem = u32(ae % 8);
  let hundredths = (rem * 100u) / 8u; // 0, 12, 25, 37, 50, 62, 75, 87
  let d_w = 48u + (whole % 10u);
  let d_t = 48u + (hundredths / 10u);
  let d_h = 48u + (hundredths % 10u);
  let chars = array<u32, 5>(d_w, 46u, d_t, d_h, 34u); // X.XX"
  for (var i = 0; i < 5; i++) {
    let ch = chars[i];
    let adv = ui_char_adv(ch, bold);
    if (px >= cx && px < cx + adv + 2) {
      if (hit_ui_glyph(px, py, cx, y0, ch, bold)) { return true; }
    }
    cx += adv;
  }
  return false;
}

fn hit_win_filename(px: i32, py: i32, x0: i32, y0: i32, wid: u32, bold: bool) -> bool {
  if (py < y0 || py >= y0 + 14 || px < x0) { return false; }
  var cx = x0;
  let flen = min(state.wins[wid].filename_len, 32u);
  for (var i = 0u; i < flen; i++) {
    let ch = state.wins[wid].filename[i];
    let adv = ui_char_adv(ch, bold);
    if (px >= cx && px < cx + adv + 2) {
      if (hit_ui_glyph(px, py, cx, y0, ch, bold)) { return true; }
    }
    cx += adv;
  }
  if (state.wins[wid].dirty != 0u) {
    if (hit_ui_glyph(px, py, cx + 2, y0, 42u, bold)) { return true; } // '*'
  }
  return false;
}

fn hit_fs_name(px: i32, py: i32, x0: i32, y0: i32, slot: u32, bold: bool) -> bool {
  if (py < y0 || py >= y0 + 14 || px < x0) { return false; }
  var cx = x0;
  let flen = min(fs_buf.files[slot].name_len, 32u);
  for (var i = 0u; i < flen; i++) {
    let ch = fs_buf.files[slot].name[i];
    let adv = ui_char_adv(ch, bold);
    if (px >= cx && px < cx + adv + 2) {
      if (hit_ui_glyph(px, py, cx, y0, ch, bold)) { return true; }
    }
    cx += adv;
  }
  return false;
}

fn hit_buf_text(px: i32, py: i32, x0: i32, y0: i32, which: u32, len: u32) -> bool {
  if (py < y0 || py >= y0 + 14 || px < x0) { return false; }
  var cx = x0;
  let n = min(len, 60u);
  for (var i = 0u; i < n; i++) {
    var ch = 0u;
    if (which == 0u) { ch = state.find_text[i]; }
    else if (which == 1u) { ch = state.replace_text[i]; }
    else if (i < 32u) { ch = state.save_name[i]; }
    let adv = ui_char_adv(ch, false);
    if (px >= cx && px < cx + adv + 2) {
      if (hit_ui_glyph(px, py, cx, y0, ch, false)) { return true; }
    }
    cx += adv;
  }
  return false;
}

fn measure_buf_text(which: u32, len: u32) -> i32 {
  var cx = 0;
  let n = min(len, 60u);
  for (var i = 0u; i < n; i++) {
    var ch = 0u;
    if (which == 0u) { ch = state.find_text[i]; }
    else if (which == 1u) { ch = state.replace_text[i]; }
    else if (i < 32u) { ch = state.save_name[i]; }
    cx += ui_char_adv(ch, false);
  }
  return cx;
}

fn draw_bevel_btn(px: i32, py: i32, x0: i32, y0: i32, x1: i32, y1: i32, pressed: bool, is_def: bool) -> vec3<f32> {
  if (is_def && (px == x0 || px == x1 - 1 || py == y0 || py == y1 - 1)) { return COL_BLACK; }
  let bx0 = select(x0, x0 + 1, is_def);
  let by0 = select(y0, y0 + 1, is_def);
  let bx1 = select(x1, x1 - 1, is_def);
  let by1 = select(y1, y1 - 1, is_def);
  if (px == bx0 || px == bx1 - 1 || py == by0 || py == by1 - 1) { return COL_BLACK; }
  if (pressed) {
    if (px == bx0 + 1 || py == by0 + 1) { return COL_DKGRAY; }
    if (px == bx1 - 2 || py == by1 - 2) { return COL_WHITE; }
    return COL_LTGRAY;
  }
  if (px == bx0 + 1 || py == by0 + 1) { return COL_WHITE; }
  if (px == bx1 - 2 || py == by1 - 2) { return COL_DKGRAY; }
  if (px == bx1 - 3 || py == by1 - 3) { return COL_DKGRAY; }
  return COL_GRAY;
}

fn draw_sunken_box(px: i32, py: i32, x0: i32, y0: i32, x1: i32, y1: i32) -> vec3<f32> {
  if (px == x0 || px == x1 - 1 || py == y0 || py == y1 - 1) { return COL_BLACK; }
  if (px == x0 + 1 || py == y0 + 1) { return COL_DKGRAY; }
  return COL_WHITE;
}

// ============================================================================
// Pure GPU Windows 3.0 Mouse Cursors (Zero Browser Cursor!)
// ============================================================================

const CUR_ARROW_B: array<u32, 19> = array<u32, 19>(0x8000u, 0xc000u, 0xa000u, 0x9000u, 0x8800u, 0x8400u, 0x8200u, 0x8100u, 0x8080u, 0x8040u, 0x8020u, 0x81f0u, 0x9200u, 0xa900u, 0xc900u, 0x8480u, 0x480u, 0x300u, 0x0u);
const CUR_ARROW_W: array<u32, 19> = array<u32, 19>(0x0u, 0x0u, 0x4000u, 0x6000u, 0x7000u, 0x7800u, 0x7c00u, 0x7e00u, 0x7f00u, 0x7f80u, 0x7fc0u, 0x7e00u, 0x6c00u, 0x4600u, 0x600u, 0x300u, 0x300u, 0x0u, 0x0u);
const CUR_IBEAM_B: array<u32, 15> = array<u32, 15>(0xee00u, 0x1000u, 0x1000u, 0x1000u, 0x1000u, 0x1000u, 0x1000u, 0x1000u, 0x1000u, 0x1000u, 0x1000u, 0x1000u, 0x1000u, 0x1000u, 0xee00u);

fn overlay_gpu_cursor(px: i32, py: i32, base_col: vec3<f32>) -> vec3<f32> {
  if ((state.ui_flags & UI_MOUSE_IN_WIN) == 0u) { return base_col; }
  let shape = state.cursor_shape;
  let dx = px - state.mouse_x;
  let dy = py - state.mouse_y;

  if (shape == CUR_ARROW) {
    if (dx >= 0 && dx < 12 && dy >= 0 && dy < 19) {
      let bit = 1u << (15u - u32(dx));
      if ((CUR_ARROW_B[dy] & bit) != 0u) { return COL_BLACK; }
      if ((CUR_ARROW_W[dy] & bit) != 0u) { return COL_WHITE; }
    }
    return base_col;
  }
  if (shape == CUR_IBEAM) {
    let lx = dx + 3;
    let ly = dy + 7;
    if (lx >= 0 && lx < 7 && ly >= 0 && ly < 15) {
      let bit = 1u << (15u - u32(lx));
      if ((CUR_IBEAM_B[ly] & bit) != 0u) { return COL_BLACK; }
    }
    return base_col;
  }
  if (shape == CUR_SIZE_WE) {
    let ax = abs(dx); let ay = abs(dy);
    if (ax <= 8 && ay <= 4) {
      let in_bar = (ay == 0 && ax <= 6);
      let in_head = (ax >= 4 && ax <= 7 && ay <= (7 - ax));
      if (in_bar || in_head) { return COL_WHITE; }
      let out_bar = (ay == 1 && ax <= 5);
      let out_head = (ax >= 3 && ax <= 8 && ay <= (8 - ax));
      if (out_bar || out_head) { return COL_BLACK; }
    }
    return base_col;
  }
  if (shape == CUR_SIZE_NS) {
    let ax = abs(dx); let ay = abs(dy);
    if (ay <= 8 && ax <= 4) {
      let in_bar = (ax == 0 && ay <= 6);
      let in_head = (ay >= 4 && ay <= 7 && ax <= (7 - ay));
      if (in_bar || in_head) { return COL_WHITE; }
      let out_bar = (ax == 1 && ay <= 5);
      let out_head = (ay >= 3 && ay <= 8 && ax <= (8 - ay));
      if (out_bar || out_head) { return COL_BLACK; }
    }
    return base_col;
  }
  if (shape == CUR_SIZE_NWSE || shape == CUR_SIZE_NESW) {
    let sx = select(dx, -dx, shape == CUR_SIZE_NESW);
    if (abs(sx) <= 7 && abs(dy) <= 7) {
      let on_diag = abs(sx - dy) <= 1 && abs(sx) <= 5 && abs(dy) <= 5;
      let on_end = (sx <= -3 && dy <= -3 && sx + dy >= -10) || (sx >= 3 && dy >= 3 && sx + dy <= 10);
      if (sx == dy && abs(sx) <= 5) { return COL_WHITE; }
      if (on_diag || on_end) { return COL_BLACK; }
    }
    return base_col;
  }
  if (shape == CUR_MOVE) {
    let ax = abs(dx); let ay = abs(dy);
    if (ax <= 8 && ay <= 8) {
      let in_h = (ay == 0 && ax <= 6) || (ax >= 4 && ax <= 6 && ay <= (6 - ax));
      let in_v = (ax == 0 && ay <= 6) || (ay >= 4 && ay <= 6 && ax <= (6 - ay));
      if (in_h || in_v) { return COL_WHITE; }
      let out_h = (ay <= 1 && ax <= 7) || (ax >= 3 && ax <= 7 && ay <= (7 - ax));
      let out_v = (ax <= 1 && ay <= 7) || (ay >= 3 && ay <= 7 && ax <= (7 - ay));
      if (out_h || out_v) { return COL_BLACK; }
    }
    return base_col;
  }
  return base_col;
}

// ============================================================================
// Dropdown Menu Label Renderer (Static + Dynamic Window 1..4 List)
// ============================================================================

fn hit_menu_label(px: i32, py: i32, menu_id: i32, item: i32, ox: i32, oy: i32, mw: i32) -> bool {
  let ty = oy + 3 + item * MENU_ITEM_H + 3;
  let tx = ox + 16;
  let sx = ox + mw - 52;
  if (menu_id == MENU_WINDOW && item >= 4) {
    var k = 0;
    for (var w = 0u; w < MAX_MDI_WINS; w++) {
      if (state.wins[w].used != 0u) {
        if (k == item - 4) {
          if (hit_ui_glyph(px, py, tx, ty, 49u + u32(k), false)) { return true; }
          if (hit_win_filename(px, py, tx + 12, ty, w, false)) { return true; }
          return false;
        }
        k += 1;
      }
    }
    return false;
  }
  var lw0 = 0u; var lw1 = 0u; var lw2 = 0u; var lw3 = 0u;
  var lw4 = 0u; var lw5 = 0u; var lw6 = 0u; var lw7 = 0u;
  var ul = -1;
  var sw0 = 0u; var sw1 = 0u; var sw2 = 0u; var sw3 = 0u;
  if (menu_id == 0) {
    if (item == 0) {
      ul = 0; lw0=0x77654eu; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x4e2bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 1) {
      ul = 0; lw0=0x6e65704fu; lw1=0x2e2e2eu; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x4f2bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 2) {
      ul = 0; lw0=0x736f6c43u; lw1=0x65u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x34462bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 3) {
      ul = 0; lw0=0x65766153u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x532bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 4) {
      ul = 5; lw0=0x65766153u; lw1=0x2e734120u; lw2=0x2e2eu; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 6) {
      ul = 0; lw0=0x6e697250u; lw1=0x2e2e2e74u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x502bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 8) {
      ul = 1; lw0=0x74697845u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x2b746c41u; sw1=0x3446u; sw2=0x0u; sw3=0x0u;
    }
  }
  if (menu_id == 1) {
    if (item == 0) {
      ul = 0; lw0=0x6f646e55u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x5a2bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 1) {
      ul = 0; lw0=0x6f646552u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x592bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 3) {
      ul = 2; lw0=0x747543u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x582bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 4) {
      ul = 0; lw0=0x79706f43u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x432bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 5) {
      ul = 0; lw0=0x74736150u; lw1=0x65u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x562bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 6) {
      ul = 7; lw0=0x656c6553u; lw1=0x41207463u; lw2=0x6c6cu; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x412bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 8) {
      ul = 0; lw0=0x72616553u; lw1=0x2e2e6863u; lw2=0x2eu; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x462bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 9) {
      ul = 0; lw0=0x6c706552u; lw1=0x2e656361u; lw2=0x2e2eu; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x482bu; sw2=0x0u; sw3=0x0u;
    }
  }
  if (menu_id == 2) {
    if (item == 0) {
      ul = 0; lw0=0x6d726f4eu; lw1=0x6c61u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 1) {
      ul = 0; lw0=0x65676150u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 2) {
      ul = 0; lw0=0x66617244u; lw1=0x74u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 4) {
      ul = 0; lw0=0x62626952u; lw1=0x6e6fu; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 5) {
      ul = 2; lw0=0x656c7552u; lw1=0x72u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 6) {
      ul = 0; lw0=0x74617453u; lw1=0x42207375u; lw2=0x7261u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 7) {
      ul = 6; lw0=0x6c797453u; lw1=0x72412065u; lw2=0x6165u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 8) {
      ul = 0;
      if ((state.ui_flags & UI_SHORT_MENUS) != 0u) {
        lw0=0x6c6c7546u; lw1=0x6e654d20u; lw2=0x7375u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      } else {
        lw0=0x726f6853u; lw1=0x654d2074u; lw2=0x73756eu; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      }
    }
  }
  if (menu_id == 3) {
    if (item == 0) {
      ul = 0; lw0=0x65676150u; lw1=0x65724220u; lw2=0x6b61u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x746e452bu; sw2=0x0u; sw3=0x0u;
    }
    if (item == 1) {
      ul = 0; lw0=0x69726f48u; lw1=0x746e6f7au; lw2=0x52206c61u; lw3=0x656c75u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 2) {
      ul = 0; lw0=0x65746144u; lw1=0x61745320u; lw2=0x706du; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 3) {
      ul = 0; lw0=0x79706f43u; lw1=0x68676972u; lw2=0x79532074u; lw3=0x6c6f626du; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
  }
  if (menu_id == 4) {
    if (item == 0) {
      ul = 0; lw0=0x72616843u; lw1=0x65746361u; lw2=0x2e2e2e72u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 1) {
      ul = 0; lw0=0x61726150u; lw1=0x70617267u; lw2=0x2e2e2e68u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 3) {
      ul = 7; lw0=0x6c797453u; lw1=0x4e203a65u; lw2=0x616d726fu; lw3=0x6cu; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 4) {
      ul = 15; lw0=0x6c797453u; lw1=0x48203a65u; lw2=0x69646165u; lw3=0x3120676eu; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 5) {
      ul = 15; lw0=0x6c797453u; lw1=0x48203a65u; lw2=0x69646165u; lw3=0x3220676eu; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 6) {
      ul = 15; lw0=0x6c797453u; lw1=0x48203a65u; lw2=0x69646165u; lw3=0x3320676eu; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 7) {
      ul = 7; lw0=0x6c797453u; lw1=0x43203a65u; lw2=0x65646fu; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
  }
  if (menu_id == 5) {
    if (item == 0) {
      ul = 0; lw0=0x64726f57u; lw1=0x756f4320u; lw2=0x2e2e746eu; lw3=0x2eu; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 1) {
      ul = 0; lw0=0x6d6d7553u; lw1=0x20797261u; lw2=0x6f666e49u; lw3=0x2e2e2eu; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 2) {
      ul = 5; lw0=0x776f6853u; lw1=0x6c6c4120u; lw2=0x292a2820u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 3) {
      ul = 0; lw0=0x6e65704fu; lw1=0x41455220u; lw2=0x2e454d44u; lw3=0x434f44u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
  }
  if (menu_id == 6) {
    if (item == 0) {
      ul = 0; lw0=0x65736e49u; lw1=0x50207472u; lw2=0x72676e61u; lw3=0x6d61u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 1) {
      ul = 0; lw0=0x61656c43u; lw1=0x6f462072u; lw2=0x74616d72u; lw3=0x676e6974u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
  }
  if (menu_id == 7) {
    if (item == 0) {
      ul = 0; lw0=0x2077654eu; lw1=0x646e6957u; lw2=0x776fu; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 1) {
      ul = 0; lw0=0x61727241u; lw1=0x2065676eu; lw2=0x6c6c41u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 2) {
      ul = 0; lw0=0x63736143u; lw1=0x656461u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
  }
  if (menu_id == 8) {
    if (item == 0) {
      ul = 0; lw0=0x6279654bu; lw1=0x6472616fu; lw2=0x6f685320u; lw3=0x75637472u; lw4=0x2e2e7374u; lw5=0x2eu; lw6=0x0u; lw7=0x0u;
    }
    if (item == 1) {
      ul = 0; lw0=0x20776f48u; lw1=0x57207449u; lw2=0x736b726fu; lw3=0x6c532820u; lw4=0x73656469u; lw5=0x2e2e2e29u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 2) {
      ul = 0; lw0=0x756f6241u; lw1=0x694d2074u; lw2=0x736f7263u; lw3=0x2074666fu; lw4=0x64726f57u; lw5=0x2e2e2eu; lw6=0x0u; lw7=0x0u;
      sw0=0x3146u; sw1=0x0u; sw2=0x0u; sw3=0x0u;
    }
  }
  if (menu_id == 10) {
    if (item == 0) {
      ul = 0; lw0=0x63736143u; lw1=0x656461u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 1) {
      ul = 0; lw0=0x696e694du; lw1=0x657a696du; lw2=0x636f4420u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 2) {
      ul = 0; lw0=0x756f6241u; lw1=0x2e2e2e74u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x2b746c41u; sw1=0x3446u; sw2=0x0u; sw3=0x0u;
    }
  }
  if (menu_id == 11) {
    if (item == 0) {
      ul = 0; lw0=0x74736552u; lw1=0x65726fu; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 1) {
      ul = 0; lw0=0x65766f4du; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 2) {
      ul = 0; lw0=0x657a6953u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 3) {
      ul = 2; lw0=0x696e694du; lw1=0x657a696du; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 4) {
      ul = 2; lw0=0x6978614du; lw1=0x657a696du; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 5) {
      ul = 0; lw0=0x736f6c43u; lw1=0x65u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x6c727443u; sw1=0x34462bu; sw2=0x0u; sw3=0x0u;
    }
  }
  if (menu_id == 12) {
    if (item == 0) {
      ul = 0; lw0=0x65766f4du; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 1) {
      ul = 0; lw0=0x736f6c43u; lw1=0x65u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
      sw0=0x637345u; sw1=0x0u; sw2=0x0u; sw3=0x0u;
    }
  }
  if (menu_id == 20) {
    if (item == 0) {
      ul = -1; lw0=0x6d726f4eu; lw1=0x6c61u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 1) {
      ul = -1; lw0=0x64616548u; lw1=0x20676e69u; lw2=0x31u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 2) {
      ul = -1; lw0=0x64616548u; lw1=0x20676e69u; lw2=0x32u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 3) {
      ul = -1; lw0=0x64616548u; lw1=0x20676e69u; lw2=0x33u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 4) {
      ul = -1; lw0=0x65646f43u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
  }
  if (menu_id == 21) {
    if (item == 0) {
      ul = -1; lw0=0x20736d54u; lw1=0x6e6d52u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 1) {
      ul = -1; lw0=0x766c6548u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 2) {
      ul = -1; lw0=0x72756f43u; lw1=0x726569u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
  }
  if (menu_id == 22) {
    if (item == 0) {
      ul = -1; lw0=0x3031u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 1) {
      ul = -1; lw0=0x3231u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 2) {
      ul = -1; lw0=0x3431u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 3) {
      ul = -1; lw0=0x3831u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
    if (item == 4) {
      ul = -1; lw0=0x3432u; lw1=0x0u; lw2=0x0u; lw3=0x0u; lw4=0x0u; lw5=0x0u; lw6=0x0u; lw7=0x0u;
    }
  }
  if (lw0 != 0u && hit_str8(px, py, tx, ty, false, ul, lw0, lw1, lw2, lw3, lw4, lw5, lw6, lw7)) { return true; }
  if (sw0 != 0u && hit_str4(px, py, sx, ty, false, -1, sw0, sw1, sw2, sw3)) { return true; }

  return false;
}

fn menu_item_checked(menu_id: i32, item: i32) -> bool {
  let aw = min(state.active_win, MAX_MDI_WINS - 1u);
  if (menu_id == MENU_VIEW) {
    let vm = state.wins[aw].view_mode;
    if (item == 0) { return vm == VIEW_NORMAL; }
    if (item == 1) { return vm == VIEW_PAGE; }
    if (item == 2) { return vm == VIEW_DRAFT; }
    if (item == 4) { return (state.ui_flags & UI_SHOW_RIBBON) != 0u; }
    if (item == 5) { return (state.ui_flags & UI_SHOW_RULER) != 0u; }
    if (item == 6) { return (state.ui_flags & UI_SHOW_STATUS) != 0u; }
    if (item == 7) { return (state.ui_flags & UI_SHOW_STYLE_AREA) != 0u; }
  }
  if (menu_id == MENU_UTILITIES && item == 2) {
    return (state.ui_flags & UI_SHOW_NONPRINT) != 0u;
  }
  if (menu_id == MENU_STYLE_DROP) { return para_style(state.wins[aw].cur_para_fmt) == u32(item); }
  if (menu_id == MENU_FONT_DROP)  { return cell_font(state.wins[aw].cur_ch_style) == u32(item); }
  if (menu_id == MENU_SIZE_DROP)  { return cell_size_idx(state.wins[aw].cur_ch_style) == u32(item); }
  if (menu_id == MENU_WINDOW && item >= 4) {
    var k = 0;
    for (var w = 0u; w < MAX_MDI_WINS; w++) {
      if (state.wins[w].used != 0u) {
        if (k == item - 4) { return w == aw; }
        k += 1;
      }
    }
  }
  return false;
}

// ============================================================================
// Modal Dialog Rasterizer (All Dialogs Movable via persistent dlg_x, dlg_y!)
// ============================================================================

fn render_dialog(px: i32, py: i32, dlg: u32, r: vec4<i32>) -> vec3<f32> {
  let x0 = r.x; let y0 = r.y; let x1 = r.z; let y1 = r.w;
  let aw = min(state.active_win, MAX_MDI_WINS - 1u);

  // Outer black border + 1px white highlight
  if (px == x0 || px == x1 - 1 || py == y0 || py == y1 - 1) { return COL_BLACK; }
  if (px == x0 + 1 || px == x1 - 2 || py == y0 + 1 || py == y1 - 2) { return COL_WHITE; }

  var col = COL_GRAY;
  var dt_has = false;
  var dt_x = 0; var dt_y = 0; var dt_bold = false; var dt_ul = -1;
  var dt_fg = COL_BLACK;
  var dt_w0 = 0u; var dt_w1 = 0u; var dt_w2 = 0u; var dt_w3 = 0u;
  var dt_w4 = 0u; var dt_w5 = 0u; var dt_w6 = 0u; var dt_w7 = 0u;

  // Title bar (y0+2 .. y0+21)
  if (py >= y0 + 2 && py < y0 + 21) {
    if (py == y0 + 20) { return COL_BLACK; }
    if (px < x0 + 21) {
      if (px == x0 + 20) { return COL_BLACK; }
      var c = COL_GRAY;
      if (hit_ui_glyph(px, py, x0 + 7, y0 + 6, GLYPH_SYSBAR, false)) { c = COL_BLACK; }
      return c;
    }
    col = COL_NAVY;
    let ty = y0 + 5;
    let cx = (x0 + x1) / 2;
    switch (dlg) {
      case 1u:  { dt_has = true; dt_x = cx - 66; dt_y = ty; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x756f6241u; dt_w1=0x694d2074u; dt_w2=0x736f7263u; dt_w3=0x2074666fu; dt_w4=0x64726f57u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
      case 2u:  { dt_has = true; dt_x = cx - 22; dt_y = ty; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x72616553u; dt_w1=0x6863u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
      case 3u:  { dt_has = true; dt_x = cx - 26; dt_y = ty; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x6c706552u; dt_w1=0x656361u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
      case 4u:  { dt_has = true; dt_x = cx - 18; dt_y = ty; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x6e65704fu; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
      case 5u:  { dt_has = true; dt_x = cx - 26; dt_y = ty; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x65766153u; dt_w1=0x734120u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
      case 6u:  { dt_has = true; dt_x = cx - 56; dt_y = ty; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x6d726f46u; dt_w1=0x43207461u; dt_w2=0x61726168u; dt_w3=0x72657463u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
      case 7u:  { dt_has = true; dt_x = cx - 56; dt_y = ty; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x6d726f46u; dt_w1=0x50207461u; dt_w2=0x67617261u; dt_w3=0x68706172u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
      case 8u:  { dt_has = true; dt_x = cx - 38; dt_y = ty; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x64726f57u; dt_w1=0x756f4320u; dt_w2=0x746eu; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
      case 9u:  { dt_has = true; dt_x = cx - 48; dt_y = ty; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x7263694du; dt_w1=0x666f736fu; dt_w2=0x6f572074u; dt_w3=0x6472u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
      case 10u: { dt_has = true; dt_x = cx - 42; dt_y = ty; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x6d6d7553u; dt_w1=0x20797261u; dt_w2=0x6f666e49u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
      case 11u: { dt_has = true; dt_x = cx - 16; dt_y = ty; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x6e697250u; dt_w1=0x74u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
      case 12u: { dt_has = true; dt_x = cx - 98; dt_y = ty; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x64726f57u; dt_w1=0x726f6620u; dt_w2=0x6e695720u; dt_w3=0x73776f64u; dt_w4=0x302e3120u; dt_w5=0x79654b20u; dt_w6=0x72616f62u; dt_w7=0x64u; }
      default: {}
    }
  } else if (dlg == DLG_ABOUT) {
    if (point_in_rect(px, py, x0 + 18, y0 + 34, x0 + 66, y0 + 82)) {
      if (px == x0 + 18 || px == x0 + 65 || py == y0 + 34 || py == y0 + 81) { return COL_BLACK; }
      col = COL_NAVY;
      { dt_has = true; dt_x = x0 + 34; dt_y = y0 + 52; dt_bold = true; dt_ul = -1; dt_fg = COL_WHITE; dt_w0=0x57u; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else if (py == y0 + 96 && px >= x0 + 16 && px < x1 - 16) {
      return COL_DKGRAY;
    } else if (py == y0 + 97 && px >= x0 + 16 && px < x1 - 16) {
      return COL_WHITE;
    } else {
      if (px >= (x0 + 80) - 2 && px < (x0 + 80) + 216 && py >= (y0 + 36) && py < (y0 + 36) + 14) { dt_has = true; dt_x = x0 + 80; dt_y = y0 + 36; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x7263694du; dt_w1=0x666f736fu; dt_w2=0x6f572074u; dt_w3=0x66206472u; dt_w4=0x5720726fu; dt_w5=0x6f646e69u; dt_w6=0x7377u; dt_w7=0x0u; }
      if (px >= (x0 + 80) - 2 && px < (x0 + 80) + 240 && py >= (y0 + 54) && py < (y0 + 54) + 14) { dt_has = true; dt_x = x0 + 80; dt_y = y0 + 54; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x73726556u; dt_w1=0x206e6f69u; dt_w2=0x20302e31u; dt_w3=0x75704f28u; dt_w4=0x202d2073u; dt_w5=0x20766f4eu; dt_w6=0x39383931u; dt_w7=0x29u; }
      if (px >= (x0 + 80) - 2 && px < (x0 + 80) + 192 && py >= (y0 + 70) && py < (y0 + 70) + 14) { dt_has = true; dt_x = x0 + 80; dt_y = y0 + 70; dt_bold = false; dt_ul = -1; dt_fg = COL_NAVY; dt_w0=0x25303031u; dt_w1=0x62655720u; dt_w2=0x20555047u; dt_w3=0x4c534757u; dt_w4=0x61685320u; dt_w5=0x726564u; dt_w6=0x0u; dt_w7=0x0u; }
      if (px >= (x0 + 20) - 2 && px < (x0 + 20) + 248 && py >= (y0 + 108) && py < (y0 + 108) + 14) { dt_has = true; dt_x = x0 + 20; dt_y = y0 + 108; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x68747541u; dt_w1=0x69746e65u; dt_w2=0x69572063u; dt_w3=0x2e33206eu; dt_w4=0x69422030u; dt_w5=0x70616d74u; dt_w6=0x6e6f4620u; dt_w7=0x7374u; }
      if (px >= (x0 + 20) - 2 && px < (x0 + 20) + 240 && py >= (y0 + 126) && py < (y0 + 126) + 14) { dt_has = true; dt_x = x0 + 20; dt_y = y0 + 126; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x61766f4du; dt_w1=0x20656c62u; dt_w2=0x6c616944u; dt_w3=0x2073676fu; dt_w4=0x444d2026u; dt_w5=0x69572049u; dt_w6=0x776f646eu; dt_w7=0x73u; }
      if (px >= (x0 + 20) - 2 && px < (x0 + 20) + 232 && py >= (y0 + 144) && py < (y0 + 144) + 14) { dt_has = true; dt_x = x0 + 20; dt_y = y0 + 144; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x2d555047u; dt_w1=0x646e6552u; dt_w2=0x64657265u; dt_w3=0x6e695720u; dt_w4=0x302e3320u; dt_w5=0x72754320u; dt_w6=0x73726f73u; dt_w7=0x0u; }
      if (px >= (x0 + 20) - 2 && px < (x0 + 20) + 240 && py >= (y0 + 162) && py < (y0 + 162) + 14) { dt_has = true; dt_x = x0 + 20; dt_y = y0 + 162; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x6f72655au; dt_w1=0x55504320u; dt_w2=0x61745320u; dt_w3=0x6f206574u; dt_w4=0x65522072u; dt_w5=0x7265646eu; dt_w6=0x646f4320u; dt_w7=0x65u; }
      let bx0 = (x0 + x1) / 2 - 44; let by0 = y1 - 36;
      if (point_in_rect(px, py, bx0, by0, bx0 + 88, by0 + 24)) {
        col = draw_bevel_btn(px, py, bx0, by0, bx0 + 88, by0 + 24, false, true);
        { dt_has = true; dt_x = bx0 + 35; dt_y = by0 + 6; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x4b4fu; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
      }
    }
  } else if (dlg == DLG_WORDCOUNT) {
    if (hit_uint(px, py, x0 + 160, y0 + 58, state.wins[aw].total_pages, true)) { return COL_BLACK; }
    if (hit_uint(px, py, x0 + 160, y0 + 78, state.wins[aw].para_count, true)) { return COL_BLACK; }
    if (hit_uint(px, py, x0 + 160, y0 + 98, state.wins[aw].line_count, true)) { return COL_BLACK; }
    if (hit_uint(px, py, x0 + 160, y0 + 118, state.wins[aw].word_count, true)) { return COL_BLACK; }
    if (hit_uint(px, py, x0 + 160, y0 + 138, state.wins[aw].doc_len, true)) { return COL_BLACK; }
    if (px >= (x0 + 18) - 2 && px < (x0 + 18) + 168 && py >= (y0 + 34) && py < (y0 + 34) + 14) { dt_has = true; dt_x = x0 + 18; dt_y = y0 + 34; dt_bold = true; dt_ul = -1; dt_fg = COL_NAVY; dt_w0=0x75636f44u; dt_w1=0x746e656du; dt_w2=0x61745320u; dt_w3=0x74736974u; dt_w4=0x3a736369u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 24) - 2 && px < (x0 + 24) + 56 && py >= (y0 + 58) && py < (y0 + 58) + 14) { dt_has = true; dt_x = x0 + 24; dt_y = y0 + 58; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x65676150u; dt_w1=0x3a73u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 24) - 2 && px < (x0 + 24) + 96 && py >= (y0 + 78) && py < (y0 + 78) + 14) { dt_has = true; dt_x = x0 + 24; dt_y = y0 + 78; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x61726150u; dt_w1=0x70617267u; dt_w2=0x3a7368u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 24) - 2 && px < (x0 + 24) + 56 && py >= (y0 + 98) && py < (y0 + 98) + 14) { dt_has = true; dt_x = x0 + 24; dt_y = y0 + 98; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x656e694cu; dt_w1=0x3a73u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 24) - 2 && px < (x0 + 24) + 56 && py >= (y0 + 118) && py < (y0 + 118) + 14) { dt_has = true; dt_x = x0 + 24; dt_y = y0 + 118; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x64726f57u; dt_w1=0x3a73u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 24) - 2 && px < (x0 + 24) + 96 && py >= (y0 + 138) && py < (y0 + 138) + 14) { dt_has = true; dt_x = x0 + 24; dt_y = y0 + 138; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x72616843u; dt_w1=0x65746361u; dt_w2=0x3a7372u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    let bx0 = (x0 + x1) / 2 - 44; let by0 = y1 - 36;
    if (point_in_rect(px, py, bx0, by0, bx0 + 88, by0 + 24)) {
      col = draw_bevel_btn(px, py, bx0, by0, bx0 + 88, by0 + 24, false, true);
      { dt_has = true; dt_x = bx0 + 35; dt_y = by0 + 6; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x4b4fu; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    }
  } else if (dlg == DLG_SUMMARY_INFO) {
    if (hit_win_filename(px, py, x0 + 106, y0 + 58, aw, true)) { return COL_BLACK; }
    if (hit_uint(px, py, x0 + 122, y0 + 120, state.wins[aw].total_pages, true)) { return COL_BLACK; }
    if (hit_uint(px, py, x0 + 160, y0 + 120, state.wins[aw].word_count, true)) { return COL_BLACK; }
    if (hit_uint(px, py, x0 + 122, y0 + 140, state.wins[aw].doc_len, true)) { return COL_BLACK; }
    if (px >= (x0 + 18) - 2 && px < (x0 + 18) + 176 && py >= (y0 + 34) && py < (y0 + 34) + 14) { dt_has = true; dt_x = x0 + 18; dt_y = y0 + 34; dt_bold = true; dt_ul = -1; dt_fg = COL_NAVY; dt_w0=0x75636f44u; dt_w1=0x746e656du; dt_w2=0x6d755320u; dt_w3=0x7972616du; dt_w4=0x666e4920u; dt_w5=0x6fu; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 22) - 2 && px < (x0 + 22) + 80 && py >= (y0 + 58) && py < (y0 + 58) + 14) { dt_has = true; dt_x = x0 + 22; dt_y = y0 + 58; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x656c6946u; dt_w1=0x656d616eu; dt_w2=0x3au; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 22) - 2 && px < (x0 + 22) + 64 && py >= (y0 + 78) && py < (y0 + 78) + 14) { dt_has = true; dt_x = x0 + 22; dt_y = y0 + 78; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x68747541u; dt_w1=0x3a726fu; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 106) - 2 && px < (x0 + 106) + 112 && py >= (y0 + 78) && py < (y0 + 78) + 14) { dt_has = true; dt_x = x0 + 106; dt_y = y0 + 78; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x7375704fu; dt_w1=0x55504720u; dt_w2=0x65735520u; dt_w3=0x72u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 22) - 2 && px < (x0 + 22) + 64 && py >= (y0 + 98) && py < (y0 + 98) + 14) { dt_has = true; dt_x = x0 + 22; dt_y = y0 + 98; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x74617453u; dt_w1=0x3a7375u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (state.wins[aw].dirty != 0u) {
      if (px >= (x0 + 106) - 2 && px < (x0 + 106) + 72 && py >= (y0 + 98) && py < (y0 + 98) + 14) { dt_has = true; dt_x = x0 + 106; dt_y = y0 + 98; dt_bold = true; dt_ul = -1; dt_fg = COL_NAVY; dt_w0=0x69646f4du; dt_w1=0x64656966u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else {
      if (px >= (x0 + 106) - 2 && px < (x0 + 106) + 48 && py >= (y0 + 98) && py < (y0 + 98) + 14) { dt_has = true; dt_x = x0 + 106; dt_y = y0 + 98; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x65766153u; dt_w1=0x64u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    }
    if (px >= (x0 + 22) - 2 && px < (x0 + 22) + 120 && py >= (y0 + 120) && py < (y0 + 120) + 14) { dt_has = true; dt_x = x0 + 22; dt_y = y0 + 120; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x65676150u; dt_w1=0x202f2073u; dt_w2=0x64726f57u; dt_w3=0x3a73u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 148) - 2 && px < (x0 + 148) + 16 && py >= (y0 + 120) && py < (y0 + 120) + 14) { dt_has = true; dt_x = x0 + 148; dt_y = y0 + 120; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x2fu; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 22) - 2 && px < (x0 + 22) + 96 && py >= (y0 + 140) && py < (y0 + 140) + 14) { dt_has = true; dt_x = x0 + 22; dt_y = y0 + 140; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x72616843u; dt_w1=0x65746361u; dt_w2=0x3a7372u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    let bx0 = (x0 + x1) / 2 - 44; let by0 = y1 - 36;
    if (point_in_rect(px, py, bx0, by0, bx0 + 88, by0 + 24)) {
      col = draw_bevel_btn(px, py, bx0, by0, bx0 + 88, by0 + 24, false, true);
      { dt_has = true; dt_x = bx0 + 35; dt_y = by0 + 6; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x4b4fu; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    }
  } else if (dlg == DLG_CONFIRM_CLOSE) {
    let pw = min(state.pending_close_win, MAX_MDI_WINS - 1u);
    if (hit_win_filename(px, py, x0 + 22, y0 + 54, pw, true)) { return COL_NAVY; }
    if (px >= (x0 + 22) - 2 && px < (x0 + 22) + 208 && py >= (y0 + 36) && py < (y0 + 36) + 14) { dt_has = true; dt_x = x0 + 22; dt_y = y0 + 36; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x65766153u; dt_w1=0x61686320u; dt_w2=0x7365676eu; dt_w3=0x206f7420u; dt_w4=0x75636f64u; dt_w5=0x746e656du; dt_w6=0x3au; dt_w7=0x0u; }
    if (point_in_rect(px, py, x0 + 36, y0 + 84, x0 + 116, y0 + 110)) {
      col = draw_bevel_btn(px, py, x0 + 36, y0 + 84, x0 + 116, y0 + 110, false, true);
      { dt_has = true; dt_x = x0 + 64; dt_y = y0 + 91; dt_bold = true; dt_ul = 0; dt_fg = COL_BLACK; dt_w0=0x736559u; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else if (point_in_rect(px, py, x0 + 130, y0 + 84, x0 + 210, y0 + 110)) {
      col = draw_bevel_btn(px, py, x0 + 130, y0 + 84, x0 + 210, y0 + 110, false, false);
      { dt_has = true; dt_x = x0 + 162; dt_y = y0 + 91; dt_bold = false; dt_ul = 0; dt_fg = COL_BLACK; dt_w0=0x6f4eu; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else if (point_in_rect(px, py, x0 + 224, y0 + 84, x0 + 304, y0 + 110)) {
      col = draw_bevel_btn(px, py, x0 + 224, y0 + 84, x0 + 304, y0 + 110, false, false);
      { dt_has = true; dt_x = x0 + 244; dt_y = y0 + 91; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x636e6143u; dt_w1=0x6c65u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    }
  } else if (dlg == DLG_FIND) {
    if (point_in_rect(px, py, x0 + 92, y0 + 34, x1 - 14, y0 + 56)) {
      col = draw_sunken_box(px, py, x0 + 92, y0 + 34, x1 - 14, y0 + 56);
      if (hit_buf_text(px, py, x0 + 97, y0 + 39, 0u, state.find_len)) { col = COL_BLACK; }
      let cx = x0 + 97 + measure_buf_text(0u, state.find_len);
      if (((state.time_ms / 500u) & 1u) == 0u && px == cx && py >= y0 + 38 && py < y0 + 52) { col = COL_BLACK; }
      return col;
    }
    if (point_in_rect(px, py, x0 + 14, y0 + 70, x0 + 28, y0 + 84)) {
      col = draw_sunken_box(px, py, x0 + 14, y0 + 70, x0 + 28, y0 + 84);
      if ((state.dialog_flags & 1u) != 0u && hit_ui_glyph(px, py, x0 + 17, y0 + 72, GLYPH_CHECK, true)) { col = COL_BLACK; }
      return col;
    }
    if (px >= (x0 + 14) - 2 && px < (x0 + 14) + 96 && py >= (y0 + 40) && py < (y0 + 40) + 14) { dt_has = true; dt_x = x0 + 14; dt_y = y0 + 40; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x72616553u; dt_w1=0x46206863u; dt_w2=0x3a726fu; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 34) - 2 && px < (x0 + 34) + 88 && py >= (y0 + 71) && py < (y0 + 71) + 14) { dt_has = true; dt_x = x0 + 34; dt_y = y0 + 71; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x6374614du; dt_w1=0x61432068u; dt_w2=0x6573u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (point_in_rect(px, py, x0 + 162, y0 + 98, x0 + 246, y0 + 124)) {
      col = draw_bevel_btn(px, py, x0 + 162, y0 + 98, x0 + 246, y0 + 124, false, true);
      { dt_has = true; dt_x = x0 + 184; dt_y = y0 + 105; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x72616553u; dt_w1=0x6863u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else if (point_in_rect(px, py, x0 + 256, y0 + 98, x0 + 338, y0 + 124)) {
      col = draw_bevel_btn(px, py, x0 + 256, y0 + 98, x0 + 338, y0 + 124, false, false);
      { dt_has = true; dt_x = x0 + 278; dt_y = y0 + 105; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x636e6143u; dt_w1=0x6c65u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    }
  } else if (dlg == DLG_REPLACE) {
    if (point_in_rect(px, py, x0 + 98, y0 + 34, x1 - 14, y0 + 56)) {
      col = draw_sunken_box(px, py, x0 + 98, y0 + 34, x1 - 14, y0 + 56);
      if (hit_buf_text(px, py, x0 + 103, y0 + 39, 0u, state.find_len)) { col = COL_BLACK; }
      if (state.dialog_focus == 0u && ((state.time_ms / 500u) & 1u) == 0u) {
        let cx = x0 + 103 + measure_buf_text(0u, state.find_len);
        if (px == cx && py >= y0 + 38 && py < y0 + 52) { col = COL_BLACK; }
      }
      return col;
    }
    if (point_in_rect(px, py, x0 + 98, y0 + 66, x1 - 14, y0 + 88)) {
      col = draw_sunken_box(px, py, x0 + 98, y0 + 66, x1 - 14, y0 + 88);
      if (hit_buf_text(px, py, x0 + 103, y0 + 71, 1u, state.replace_len)) { col = COL_BLACK; }
      if (state.dialog_focus == 1u && ((state.time_ms / 500u) & 1u) == 0u) {
        let cx = x0 + 103 + measure_buf_text(1u, state.replace_len);
        if (px == cx && py >= y0 + 70 && py < y0 + 84) { col = COL_BLACK; }
      }
      return col;
    }
    if (point_in_rect(px, py, x0 + 14, y0 + 100, x0 + 28, y0 + 114)) {
      col = draw_sunken_box(px, py, x0 + 14, y0 + 100, x0 + 28, y0 + 114);
      if ((state.dialog_flags & 1u) != 0u && hit_ui_glyph(px, py, x0 + 17, y0 + 102, GLYPH_CHECK, true)) { col = COL_BLACK; }
      return col;
    }
    if (px >= (x0 + 14) - 2 && px < (x0 + 14) + 96 && py >= (y0 + 39) && py < (y0 + 39) + 14) { dt_has = true; dt_x = x0 + 14; dt_y = y0 + 39; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x72616553u; dt_w1=0x46206863u; dt_w2=0x3a726fu; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 14) - 2 && px < (x0 + 14) + 112 && py >= (y0 + 71) && py < (y0 + 71) + 14) { dt_has = true; dt_x = x0 + 14; dt_y = y0 + 71; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x6c706552u; dt_w1=0x20656361u; dt_w2=0x68746957u; dt_w3=0x3au; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 34) - 2 && px < (x0 + 34) + 88 && py >= (y0 + 101) && py < (y0 + 101) + 14) { dt_has = true; dt_x = x0 + 34; dt_y = y0 + 101; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x6374614du; dt_w1=0x61432068u; dt_w2=0x6573u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (point_in_rect(px, py, x0 + 14, y0 + 134, x0 + 94, y0 + 160)) {
      col = draw_bevel_btn(px, py, x0 + 14, y0 + 134, x0 + 94, y0 + 160, false, true);
      { dt_has = true; dt_x = x0 + 34; dt_y = y0 + 141; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x72616553u; dt_w1=0x6863u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else if (point_in_rect(px, py, x0 + 102, y0 + 134, x0 + 182, y0 + 160)) {
      col = draw_bevel_btn(px, py, x0 + 102, y0 + 134, x0 + 182, y0 + 160, false, false);
      { dt_has = true; dt_x = x0 + 118; dt_y = y0 + 141; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x6c706552u; dt_w1=0x656361u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else if (point_in_rect(px, py, x0 + 190, y0 + 134, x0 + 276, y0 + 160)) {
      col = draw_bevel_btn(px, py, x0 + 190, y0 + 134, x0 + 276, y0 + 160, false, false);
      { dt_has = true; dt_x = x0 + 202; dt_y = y0 + 141; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x6c706552u; dt_w1=0x20656361u; dt_w2=0x6c6c41u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else if (point_in_rect(px, py, x0 + 284, y0 + 134, x0 + 352, y0 + 160)) {
      col = draw_bevel_btn(px, py, x0 + 284, y0 + 134, x0 + 352, y0 + 160, false, false);
      { dt_has = true; dt_x = x0 + 302; dt_y = y0 + 141; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x736f6c43u; dt_w1=0x65u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    }
  } else if (dlg == DLG_OPEN) {
    if (point_in_rect(px, py, x0 + 16, y0 + 48, x0 + 224, y0 + 178)) {
      col = draw_sunken_box(px, py, x0 + 16, y0 + 48, x0 + 224, y0 + 178);
      var row = 0;
      for (var i = 0u; i < FS_MAX_FILES; i++) {
        if (fs_buf.files[i].used != 0u) {
          let ry0 = y0 + 52 + row * 20;
          let ry1 = ry0 + 18;
          if (py >= ry0 && py < ry1 && px >= x0 + 18 && px < x0 + 222) {
            let sel = (u32(row) == state.dialog_sel);
            if (sel) { col = COL_NAVY; }
            if (hit_fs_name(px, py, x0 + 24, ry0 + 3, i, sel)) {
              col = select(COL_BLACK, COL_WHITE, sel);
            }
          }
          row += 1;
        }
      }
      return col;
    }
    if (px >= (x0 + 16) - 2 && px < (x0 + 16) + 216 && py >= (y0 + 30) && py < (y0 + 30) + 14) { dt_has = true; dt_x = x0 + 16; dt_y = y0 + 30; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x20555047u; dt_w1=0x74726956u; dt_w2=0x206c6175u; dt_w3=0x656c6946u; dt_w4=0x2a282073u; dt_w5=0x434f442eu; dt_w6=0x3a29u; dt_w7=0x0u; }
    if (px >= (x0 + 16) - 2 && px < (x0 + 16) + 224 && py >= (y0 + 192) && py < (y0 + 192) + 14) { dt_has = true; dt_x = x0 + 16; dt_y = y0 + 192; dt_bold = false; dt_ul = -1; dt_fg = COL_DKGRAY; dt_w0=0x62756f44u; dt_w1=0x632d656cu; dt_w2=0x6b63696cu; dt_w3=0x20726f20u; dt_w4=0x73657270u; dt_w5=0x6e452073u; dt_w6=0x726574u; dt_w7=0x0u; }
    if (point_in_rect(px, py, x0 + 240, y0 + 48, x0 + 328, y0 + 74)) {
      col = draw_bevel_btn(px, py, x0 + 240, y0 + 48, x0 + 328, y0 + 74, false, true);
      { dt_has = true; dt_x = x0 + 268; dt_y = y0 + 55; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x6e65704fu; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else if (point_in_rect(px, py, x0 + 240, y0 + 84, x0 + 328, y0 + 110)) {
      col = draw_bevel_btn(px, py, x0 + 240, y0 + 84, x0 + 328, y0 + 110, false, false);
      { dt_has = true; dt_x = x0 + 264; dt_y = y0 + 91; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x636e6143u; dt_w1=0x6c65u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    }
  } else if (dlg == DLG_SAVEAS) {
    if (point_in_rect(px, py, x0 + 16, y0 + 54, x1 - 16, y0 + 78)) {
      col = draw_sunken_box(px, py, x0 + 16, y0 + 54, x1 - 16, y0 + 78);
      if (hit_buf_text(px, py, x0 + 22, y0 + 60, 2u, state.save_name_len)) { col = COL_BLACK; }
      let cx = x0 + 22 + measure_buf_text(2u, state.save_name_len);
      if (((state.time_ms / 500u) & 1u) == 0u && px == cx && py >= y0 + 58 && py < y0 + 72) { col = COL_BLACK; }
      return col;
    }
    if (px >= (x0 + 16) - 2 && px < (x0 + 16) + 160 && py >= (y0 + 34) && py < (y0 + 34) + 14) { dt_has = true; dt_x = x0 + 16; dt_y = y0 + 34; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x65766153u; dt_w1=0x636f4420u; dt_w2=0x6e656d75u; dt_w3=0x614e2074u; dt_w4=0x3a656du; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (point_in_rect(px, py, x0 + 150, y0 + 106, x0 + 234, y0 + 132)) {
      col = draw_bevel_btn(px, py, x0 + 150, y0 + 106, x0 + 234, y0 + 132, false, true);
      { dt_has = true; dt_x = x0 + 178; dt_y = y0 + 113; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x65766153u; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else if (point_in_rect(px, py, x0 + 244, y0 + 106, x0 + 328, y0 + 132)) {
      col = draw_bevel_btn(px, py, x0 + 244, y0 + 106, x0 + 328, y0 + 132, false, false);
      { dt_has = true; dt_x = x0 + 266; dt_y = y0 + 113; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x636e6143u; dt_w1=0x6c65u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    }
  } else if (dlg == DLG_FMT_CHAR) {
    if (px >= (x0 + 14) - 2 && px < (x0 + 14) + 48 && py >= (y0 + 32) && py < (y0 + 32) + 14) { dt_has = true; dt_x = x0 + 14; dt_y = y0 + 32; dt_bold = true; dt_ul = -1; dt_fg = COL_NAVY; dt_w0=0x746e6f46u; dt_w1=0x3au; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 136) - 2 && px < (x0 + 136) + 64 && py >= (y0 + 32) && py < (y0 + 32) + 14) { dt_has = true; dt_x = x0 + 136; dt_y = y0 + 32; dt_bold = true; dt_ul = -1; dt_fg = COL_NAVY; dt_w0=0x6e696f50u; dt_w1=0x3a7374u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 220) - 2 && px < (x0 + 220) + 72 && py >= (y0 + 32) && py < (y0 + 32) + 14) { dt_has = true; dt_x = x0 + 220; dt_y = y0 + 32; dt_bold = true; dt_ul = -1; dt_fg = COL_NAVY; dt_w0=0x65666645u; dt_w1=0x3a737463u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    for (var i = 0; i < 3; i++) {
      let ry0 = y0 + 50 + i * 22;
      if (point_in_rect(px, py, x0 + 14, ry0, x0 + 124, ry0 + 20)) {
        let sel = (state.dialog_tmp0 == u32(i));
        col = select(COL_WHITE, COL_NAVY, sel);
        let fg = select(COL_BLACK, COL_WHITE, sel);
        if (i == 0) { dt_has = true; dt_x = x0 + 22; dt_y = ry0 + 4; dt_bold = false; dt_ul = -1; dt_fg = fg; dt_w0=0x20736d54u; dt_w1=0x6e6d52u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else if (i == 1) { dt_has = true; dt_x = x0 + 22; dt_y = ry0 + 4; dt_bold = false; dt_ul = -1; dt_fg = fg; dt_w0=0x766c6548u; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else { dt_has = true; dt_x = x0 + 22; dt_y = ry0 + 4; dt_bold = false; dt_ul = -1; dt_fg = fg; dt_w0=0x72756f43u; dt_w1=0x726569u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        break;
      }
    }
    for (var i = 0; i < 5; i++) {
      let ry0 = y0 + 50 + i * 22;
      if (point_in_rect(px, py, x0 + 136, ry0, x0 + 206, ry0 + 20)) {
        let sel = (state.dialog_tmp1 == u32(i));
        col = select(COL_WHITE, COL_NAVY, sel);
        if (hit_uint(px, py, x0 + 148, ry0 + 4, size_pt_num(u32(i)), false)) {
          col = select(COL_BLACK, COL_WHITE, sel);
        }
        return col;
      }
    }
    let fbits = array<u32, 7>(CH_BOLD, CH_ITALIC, CH_UNDERLINE, CH_WORD_UNDERLINE, CH_DBL_UNDERLINE, CH_SMALL_CAPS, CH_STRIKE);
    for (var i = 0; i < 7; i++) {
      let ry0 = y0 + 48 + i * 21;
      if (point_in_rect(px, py, x0 + 220, ry0 + 2, x0 + 234, ry0 + 16)) {
        col = draw_sunken_box(px, py, x0 + 220, ry0 + 2, x0 + 234, ry0 + 16);
        if ((state.dialog_tmp2 & fbits[i]) != 0u && hit_ui_glyph(px, py, x0 + 223, ry0 + 4, GLYPH_CHECK, true)) { col = COL_BLACK; }
        return col;
      }
      if (px >= x0 + 238 && py >= ry0 + 3 && py < ry0 + 17) {
        if (i == 0) { dt_has = true; dt_x = x0 + 240; dt_y = ry0 + 3; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x646c6f42u; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else if (i == 1) { dt_has = true; dt_x = x0 + 240; dt_y = ry0 + 3; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x6c617449u; dt_w1=0x6369u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else if (i == 2) { dt_has = true; dt_x = x0 + 240; dt_y = ry0 + 3; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x65646e55u; dt_w1=0x6e696c72u; dt_w2=0x55282065u; dt_w3=0x29u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else if (i == 3) { dt_has = true; dt_x = x0 + 240; dt_y = ry0 + 3; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x64726f57u; dt_w1=0x646e5520u; dt_w2=0x202e7265u; dt_w3=0x295728u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else if (i == 4) { dt_has = true; dt_x = x0 + 240; dt_y = ry0 + 3; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x62756f44u; dt_w1=0x5520656cu; dt_w2=0x7265646eu; dt_w3=0x2eu; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else if (i == 5) { dt_has = true; dt_x = x0 + 240; dt_y = ry0 + 3; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x6c616d53u; dt_w1=0x6143206cu; dt_w2=0x28207370u; dt_w3=0x294bu; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else { dt_has = true; dt_x = x0 + 240; dt_y = ry0 + 3; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x69727453u; dt_w1=0x6874656bu; dt_w2=0x67756f72u; dt_w3=0x68u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        break;
      }
    }
    if (point_in_rect(px, py, x0 + 106, y0 + 202, x0 + 188, y0 + 228)) {
      col = draw_bevel_btn(px, py, x0 + 106, y0 + 202, x0 + 188, y0 + 228, false, true);
      { dt_has = true; dt_x = x0 + 138; dt_y = y0 + 209; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x4b4fu; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else if (point_in_rect(px, py, x0 + 204, y0 + 202, x0 + 286, y0 + 228)) {
      col = draw_bevel_btn(px, py, x0 + 204, y0 + 202, x0 + 286, y0 + 228, false, false);
      { dt_has = true; dt_x = x0 + 225; dt_y = y0 + 209; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x636e6143u; dt_w1=0x6c65u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    }
  } else if (dlg == DLG_FMT_PARA) {
    if (px >= (x0 + 14) - 2 && px < (x0 + 14) + 88 && py >= (y0 + 32) && py < (y0 + 32) + 14) { dt_has = true; dt_x = x0 + 14; dt_y = y0 + 32; dt_bold = true; dt_ul = -1; dt_fg = COL_NAVY; dt_w0=0x67696c41u; dt_w1=0x6e656d6eu; dt_w2=0x3a74u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 130) - 2 && px < (x0 + 130) + 96 && py >= (y0 + 32) && py < (y0 + 32) + 14) { dt_has = true; dt_x = x0 + 130; dt_y = y0 + 32; dt_bold = true; dt_ul = -1; dt_fg = COL_NAVY; dt_w0=0x656e694cu; dt_w1=0x61705320u; dt_w2=0x3a6563u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 252) - 2 && px < (x0 + 252) + 112 && py >= (y0 + 32) && py < (y0 + 32) + 14) { dt_has = true; dt_x = x0 + 252; dt_y = y0 + 32; dt_bold = true; dt_ul = -1; dt_fg = COL_NAVY; dt_w0=0x65646e49u; dt_w1=0x2073746eu; dt_w2=0x296e6928u; dt_w3=0x3au; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    for (var i = 0; i < 4; i++) {
      let ry0 = y0 + 50 + i * 22;
      if (point_in_rect(px, py, x0 + 14, ry0, x0 + 118, ry0 + 20)) {
        let sel = (state.dialog_tmp0 == u32(i));
        col = select(COL_WHITE, COL_NAVY, sel);
        let fg = select(COL_BLACK, COL_WHITE, sel);
        if (i == 0) { dt_has = true; dt_x = x0 + 22; dt_y = ry0 + 4; dt_bold = false; dt_ul = -1; dt_fg = fg; dt_w0=0x7466654cu; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else if (i == 1) { dt_has = true; dt_x = x0 + 22; dt_y = ry0 + 4; dt_bold = false; dt_ul = -1; dt_fg = fg; dt_w0=0x746e6543u; dt_w1=0x64657265u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else if (i == 2) { dt_has = true; dt_x = x0 + 22; dt_y = ry0 + 4; dt_bold = false; dt_ul = -1; dt_fg = fg; dt_w0=0x68676952u; dt_w1=0x74u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else { dt_has = true; dt_x = x0 + 22; dt_y = ry0 + 4; dt_bold = false; dt_ul = -1; dt_fg = fg; dt_w0=0x7473754au; dt_w1=0x65696669u; dt_w2=0x64u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        break;
      }
    }
    for (var i = 0; i < 3; i++) {
      let ry0 = y0 + 50 + i * 22;
      if (point_in_rect(px, py, x0 + 130, ry0, x0 + 234, ry0 + 20)) {
        let sel = (state.dialog_tmp1 == u32(i));
        col = select(COL_WHITE, COL_NAVY, sel);
        let fg = select(COL_BLACK, COL_WHITE, sel);
        if (i == 0) { dt_has = true; dt_x = x0 + 138; dt_y = ry0 + 4; dt_bold = false; dt_ul = -1; dt_fg = fg; dt_w0=0x676e6953u; dt_w1=0x2820656cu; dt_w2=0x297831u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else if (i == 1) { dt_has = true; dt_x = x0 + 138; dt_y = ry0 + 4; dt_bold = false; dt_ul = -1; dt_fg = fg; dt_w0=0x20352e31u; dt_w1=0x656e694cu; dt_w2=0x73u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        else { dt_has = true; dt_x = x0 + 138; dt_y = ry0 + 4; dt_bold = false; dt_ul = -1; dt_fg = fg; dt_w0=0x62756f44u; dt_w1=0x2820656cu; dt_w2=0x297832u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
        break;
      }
    }
    if (point_in_rect(px, py, x0 + 130, y0 + 133, x0 + 144, y0 + 147)) {
      col = draw_sunken_box(px, py, x0 + 130, y0 + 133, x0 + 144, y0 + 147);
      if (state.dialog_tmp5 != 0u && hit_ui_glyph(px, py, x0 + 133, y0 + 135, GLYPH_CHECK, true)) { col = COL_BLACK; }
      return col;
    }
    if (px >= (x0 + 150) - 2 && px < (x0 + 150) + 104 && py >= (y0 + 134) && py < (y0 + 134) + 14) { dt_has = true; dt_x = x0 + 150; dt_y = y0 + 134; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x63617053u; dt_w1=0x65422065u; dt_w2=0x65726f66u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (point_in_rect(px, py, x0 + 130, y0 + 157, x0 + 144, y0 + 171)) {
      col = draw_sunken_box(px, py, x0 + 130, y0 + 157, x0 + 144, y0 + 171);
      if (state.dialog_tmp6 != 0u && hit_ui_glyph(px, py, x0 + 133, y0 + 159, GLYPH_CHECK, true)) { col = COL_BLACK; }
      return col;
    }
    if (px >= (x0 + 150) - 2 && px < (x0 + 150) + 88 && py >= (y0 + 158) && py < (y0 + 158) + 14) { dt_has = true; dt_x = x0 + 150; dt_y = y0 + 158; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x65676150u; dt_w1=0x65724220u; dt_w2=0x6b61u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    let ys = array<i32, 3>(y0 + 50, y0 + 92, y0 + 134);
    let vals = array<i32, 3>(i32(state.dialog_tmp2), i32(state.dialog_tmp3) - 32, i32(state.dialog_tmp4));
    for (var i = 0; i < 3; i++) {
      let sy = ys[i];
      if (point_in_rect(px, py, x0 + 252, sy, x0 + 272, sy + 20)) {
        col = draw_bevel_btn(px, py, x0 + 252, sy, x0 + 272, sy + 20, false, false);
        if (hit_ui_glyph(px, py, x0 + 258, sy + 4, 45u, true)) { col = COL_BLACK; }
        return col;
      }
      if (point_in_rect(px, py, x0 + 274, sy, x0 + 346, sy + 20)) {
        col = draw_sunken_box(px, py, x0 + 274, sy, x0 + 346, sy + 20);
        if (hit_eighths_inches(px, py, x0 + 286, sy + 4, vals[i], false)) { col = COL_BLACK; }
        return col;
      }
      if (point_in_rect(px, py, x0 + 348, sy, x0 + 368, sy + 20)) {
        col = draw_bevel_btn(px, py, x0 + 348, sy, x0 + 368, sy + 20, false, false);
        if (hit_ui_glyph(px, py, x0 + 354, sy + 4, 43u, true)) { col = COL_BLACK; }
        return col;
      }
    }
    if (px >= (x0 + 252) - 2 && px < (x0 + 252) + 80 && py >= (y0 + 73) && py < (y0 + 73) + 14) { dt_has = true; dt_x = x0 + 252; dt_y = y0 + 73; dt_bold = false; dt_ul = -1; dt_fg = COL_DKGRAY; dt_w0=0x6d6f7246u; dt_w1=0x66654c20u; dt_w2=0x74u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 252) - 2 && px < (x0 + 252) + 88 && py >= (y0 + 115) && py < (y0 + 115) + 14) { dt_has = true; dt_x = x0 + 252; dt_y = y0 + 115; dt_bold = false; dt_ul = -1; dt_fg = COL_DKGRAY; dt_w0=0x73726946u; dt_w1=0x694c2074u; dt_w2=0x656eu; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 252) - 2 && px < (x0 + 252) + 88 && py >= (y0 + 157) && py < (y0 + 157) + 14) { dt_has = true; dt_x = x0 + 252; dt_y = y0 + 157; dt_bold = false; dt_ul = -1; dt_fg = COL_DKGRAY; dt_w0=0x6d6f7246u; dt_w1=0x67695220u; dt_w2=0x7468u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (point_in_rect(px, py, x0 + 104, y0 + 212, x0 + 186, y0 + 238)) {
      col = draw_bevel_btn(px, py, x0 + 104, y0 + 212, x0 + 186, y0 + 238, false, true);
      { dt_has = true; dt_x = x0 + 136; dt_y = y0 + 219; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x4b4fu; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else if (point_in_rect(px, py, x0 + 204, y0 + 212, x0 + 286, y0 + 238)) {
      col = draw_bevel_btn(px, py, x0 + 204, y0 + 212, x0 + 286, y0 + 238, false, false);
      { dt_has = true; dt_x = x0 + 224; dt_y = y0 + 219; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x636e6143u; dt_w1=0x6c65u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    }
  } else if (dlg == DLG_PRINT) {
    if (hit_win_filename(px, py, x0 + 82, y0 + 50, aw, true)) { return COL_NAVY; }
    // Radio buttons: All / Current Page / Pages
    let rys = array<i32, 3>(y0 + 86, y0 + 108, y0 + 130);
    for (var i = 0; i < 3; i++) {
      let rx = x0 + 24;
      let ry = rys[i] + 5;
      let d2 = (px - rx) * (px - rx) + (py - ry) * (py - ry);
      if (d2 <= 30) {
        if (d2 >= 18) { return COL_BLACK; }
        if (state.dialog_tmp0 == u32(i) && d2 <= 5) { return COL_BLACK; }
        return COL_WHITE;
      }
    }
    if (point_in_rect(px, py, x0 + 138, y0 + 125, x0 + 156, y0 + 143)) {
      col = draw_bevel_btn(px, py, x0 + 138, y0 + 125, x0 + 156, y0 + 143, false, false);
      if (hit_ui_glyph(px, py, x0 + 144, y0 + 128, 45u, true)) { col = COL_BLACK; }
      return col;
    }
    if (point_in_rect(px, py, x0 + 158, y0 + 125, x0 + 182, y0 + 143)) {
      col = draw_sunken_box(px, py, x0 + 158, y0 + 125, x0 + 182, y0 + 143);
      if (hit_uint(px, py, x0 + 165, y0 + 128, state.dialog_tmp2, false)) { col = COL_BLACK; }
      return col;
    }
    if (point_in_rect(px, py, x0 + 184, y0 + 125, x0 + 202, y0 + 143)) {
      col = draw_bevel_btn(px, py, x0 + 184, y0 + 125, x0 + 202, y0 + 143, false, false);
      if (hit_ui_glyph(px, py, x0 + 190, y0 + 128, 43u, true)) { col = COL_BLACK; }
      return col;
    }
    if (point_in_rect(px, py, x0 + 232, y0 + 125, x0 + 250, y0 + 143)) {
      col = draw_bevel_btn(px, py, x0 + 232, y0 + 125, x0 + 250, y0 + 143, false, false);
      if (hit_ui_glyph(px, py, x0 + 238, y0 + 128, 45u, true)) { col = COL_BLACK; }
      return col;
    }
    if (point_in_rect(px, py, x0 + 252, y0 + 125, x0 + 276, y0 + 143)) {
      col = draw_sunken_box(px, py, x0 + 252, y0 + 125, x0 + 276, y0 + 143);
      if (hit_uint(px, py, x0 + 259, y0 + 128, state.dialog_tmp3, false)) { col = COL_BLACK; }
      return col;
    }
    if (point_in_rect(px, py, x0 + 278, y0 + 125, x0 + 296, y0 + 143)) {
      col = draw_bevel_btn(px, py, x0 + 278, y0 + 125, x0 + 296, y0 + 143, false, false);
      if (hit_ui_glyph(px, py, x0 + 284, y0 + 128, 43u, true)) { col = COL_BLACK; }
      return col;
    }
    if (point_in_rect(px, py, x0 + 232, y0 + 82, x0 + 252, y0 + 102)) {
      col = draw_bevel_btn(px, py, x0 + 232, y0 + 82, x0 + 252, y0 + 102, false, false);
      if (hit_ui_glyph(px, py, x0 + 239, y0 + 85, 45u, true)) { col = COL_BLACK; }
      return col;
    }
    if (point_in_rect(px, py, x0 + 254, y0 + 82, x0 + 292, y0 + 102)) {
      col = draw_sunken_box(px, py, x0 + 254, y0 + 82, x0 + 292, y0 + 102);
      if (hit_uint(px, py, x0 + 268, y0 + 85, state.dialog_tmp1, false)) { col = COL_BLACK; }
      return col;
    }
    if (point_in_rect(px, py, x0 + 294, y0 + 82, x0 + 314, y0 + 102)) {
      col = draw_bevel_btn(px, py, x0 + 294, y0 + 82, x0 + 314, y0 + 102, false, false);
      if (hit_ui_glyph(px, py, x0 + 301, y0 + 85, 43u, true)) { col = COL_BLACK; }
      return col;
    }
    if (point_in_rect(px, py, x0 + 18, y0 + 160, x0 + 32, y0 + 174)) {
      col = draw_sunken_box(px, py, x0 + 18, y0 + 160, x0 + 32, y0 + 174);
      if (state.dialog_tmp4 != 0u && hit_ui_glyph(px, py, x0 + 21, y0 + 162, GLYPH_CHECK, true)) { col = COL_BLACK; }
      return col;
    }
    if (px >= (x0 + 16) - 2 && px < (x0 + 16) + 280 && py >= (y0 + 32) && py < (y0 + 32) + 14) { dt_has = true; dt_x = x0 + 16; dt_y = y0 + 32; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x6e697250u; dt_w1=0x3a726574u; dt_w2=0x55504720u; dt_w3=0x46445020u; dt_w4=0x69725720u; dt_w5=0x20726574u; dt_w6=0x42455728u; dt_w7=0x29555047u; }
    if (px >= (x0 + 16) - 2 && px < (x0 + 16) + 80 && py >= (y0 + 50) && py < (y0 + 50) + 14) { dt_has = true; dt_x = x0 + 16; dt_y = y0 + 50; dt_bold = false; dt_ul = -1; dt_fg = COL_DKGRAY; dt_w0=0x75636f44u; dt_w1=0x746e656du; dt_w2=0x3au; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 16) - 2 && px < (x0 + 16) + 104 && py >= (y0 + 68) && py < (y0 + 68) + 14) { dt_has = true; dt_x = x0 + 16; dt_y = y0 + 68; dt_bold = true; dt_ul = -1; dt_fg = COL_NAVY; dt_w0=0x6e697250u; dt_w1=0x61522074u; dt_w2=0x3a65676eu; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 36) - 2 && px < (x0 + 36) + 32 && py >= (y0 + 85) && py < (y0 + 85) + 14) { dt_has = true; dt_x = x0 + 36; dt_y = y0 + 85; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x6c6c41u; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 36) - 2 && px < (x0 + 36) + 104 && py >= (y0 + 107) && py < (y0 + 107) + 14) { dt_has = true; dt_x = x0 + 36; dt_y = y0 + 107; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x72727543u; dt_w1=0x20746e65u; dt_w2=0x65676150u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 36) - 2 && px < (x0 + 36) + 56 && py >= (y0 + 129) && py < (y0 + 129) + 14) { dt_has = true; dt_x = x0 + 36; dt_y = y0 + 129; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x65676150u; dt_w1=0x3a73u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 104) - 2 && px < (x0 + 104) + 48 && py >= (y0 + 129) && py < (y0 + 129) + 14) { dt_has = true; dt_x = x0 + 104; dt_y = y0 + 129; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x6d6f7246u; dt_w1=0x3au; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 210) - 2 && px < (x0 + 210) + 32 && py >= (y0 + 129) && py < (y0 + 129) + 14) { dt_has = true; dt_x = x0 + 210; dt_y = y0 + 129; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x3a6f54u; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 180) - 2 && px < (x0 + 180) + 64 && py >= (y0 + 86) && py < (y0 + 86) + 14) { dt_has = true; dt_x = x0 + 180; dt_y = y0 + 86; dt_bold = true; dt_ul = -1; dt_fg = COL_NAVY; dt_w0=0x69706f43u; dt_w1=0x3a7365u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (px >= (x0 + 40) - 2 && px < (x0 + 40) + 112 && py >= (y0 + 160) && py < (y0 + 160) + 14) { dt_has = true; dt_x = x0 + 40; dt_y = y0 + 160; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x66617244u; dt_w1=0x75512074u; dt_w2=0x74696c61u; dt_w3=0x79u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    if (point_in_rect(px, py, x0 + 96, y0 + 196, x0 + 180, y0 + 222)) {
      col = draw_bevel_btn(px, py, x0 + 96, y0 + 196, x0 + 180, y0 + 222, false, true);
      { dt_has = true; dt_x = x0 + 129; dt_y = y0 + 202; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x4b4fu; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    } else if (point_in_rect(px, py, x0 + 196, y0 + 196, x0 + 280, y0 + 222)) {
      col = draw_bevel_btn(px, py, x0 + 196, y0 + 196, x0 + 280, y0 + 222, false, false);
      { dt_has = true; dt_x = x0 + 220; dt_y = y0 + 202; dt_bold = false; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x636e6143u; dt_w1=0x6c65u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    }
  } else if (dlg == DLG_KEYBOARD) {
    if (point_in_rect(px, py, x0 + 14, y0 + 30, x0 + 434, y0 + 244)) {
      col = draw_sunken_box(px, py, x0 + 14, y0 + 30, x0 + 434, y0 + 244);
      if (px == x0 + 224 && py >= y0 + 36 && py < y0 + 238) { return COL_GRAY; }
      let rel_y = py - (y0 + 38);
      if (rel_y >= 0 && rel_y < 12 * 16) {
        let row = u32(rel_y / 16);
        let is_right = (px >= x0 + 226);
        let col_idx = select(0u, 1u, is_right);
        let idx = col_idx * 12u + row;
        let is_hdr = (row == 0u) || (!is_right && row == 7u) || (is_right && row == 6u);
        let b = idx * 8u;
        dt_has = true;
        dt_x = select(x0 + 24, x0 + 236, is_right);
        dt_y = y0 + 38 + i32(row) * 16;
        dt_bold = is_hdr;
        dt_fg = select(COL_BLACK, COL_NAVY, is_hdr);
        dt_w0 = KBD_STRS[b+0u]; dt_w1 = KBD_STRS[b+1u]; dt_w2 = KBD_STRS[b+2u]; dt_w3 = KBD_STRS[b+3u];
        dt_w4 = KBD_STRS[b+4u]; dt_w5 = KBD_STRS[b+5u]; dt_w6 = KBD_STRS[b+6u]; dt_w7 = KBD_STRS[b+7u];
      }
    } else if (point_in_rect(px, py, x0 + 180, y0 + 254, x0 + 268, y0 + 280)) {
      col = draw_bevel_btn(px, py, x0 + 180, y0 + 254, x0 + 268, y0 + 280, false, true);
      { dt_has = true; dt_x = x0 + 216; dt_y = y0 + 260; dt_bold = true; dt_ul = -1; dt_fg = COL_BLACK; dt_w0=0x4b4fu; dt_w1=0x0u; dt_w2=0x0u; dt_w3=0x0u; dt_w4=0x0u; dt_w5=0x0u; dt_w6=0x0u; dt_w7=0x0u; }
    }
  }

  if (dt_has && hit_str8(px, py, dt_x, dt_y, dt_bold, dt_ul, dt_w0, dt_w1, dt_w2, dt_w3, dt_w4, dt_w5, dt_w6, dt_w7)) {
    return dt_fg;
  }
  return col;
}

// ============================================================================
// Pure GPU Ribbon & Ruler Hover Tooltip Renderer (Table-Driven — 1 hit_str8!)
// ============================================================================

const KBD_STRS: array<u32, 192> = array<u32, 192>(
  0x656c6946u, 0x57202620u, 0x6f646e69u, 0x7377u, 0x0u, 0x0u, 0x0u, 0x0u,
  0x6c727443u, 0x20204e2bu, 0x77654e20u, 0x636f4420u, 0x6e656d75u, 0x74u, 0x0u, 0x0u,
  0x6c727443u, 0x20204f2bu, 0x65704f20u, 0x6f44206eu, 0x656d7563u, 0x746eu, 0x0u, 0x0u,
  0x6c727443u, 0x2020532bu, 0x76615320u, 0x6f442065u, 0x656d7563u, 0x746eu, 0x0u, 0x0u,
  0x6c727443u, 0x2020502bu, 0x69725020u, 0x4420746eu, 0x6d75636fu, 0x746e65u, 0x0u, 0x0u,
  0x6c727443u, 0x2036462bu, 0x78654e20u, 0x69572074u, 0x776f646eu, 0x0u, 0x0u, 0x0u,
  0x6c727443u, 0x2034462bu, 0x6f6c4320u, 0x57206573u, 0x6f646e69u, 0x77u, 0x0u, 0x0u,
  0x74696445u, 0x53202620u, 0x63726165u, 0x68u, 0x0u, 0x0u, 0x0u, 0x0u,
  0x6c727443u, 0x2f205a2bu, 0x20205920u, 0x6f646e55u, 0x52202f20u, 0x6f6465u, 0x0u, 0x0u,
  0x6c727443u, 0x432f582bu, 0x2020562fu, 0x2f747543u, 0x79706f43u, 0x7361502fu, 0x6574u, 0x0u,
  0x6c727443u, 0x2020412bu, 0x20202020u, 0x656c6553u, 0x41207463u, 0x6c6cu, 0x0u, 0x0u,
  0x6c727443u, 0x2f20462bu, 0x20204820u, 0x72616553u, 0x2f206863u, 0x70655220u, 0x6563616cu, 0x0u,
  0x72616843u, 0x65746361u, 0x6f462072u, 0x74616d72u, 0x0u, 0x0u, 0x0u, 0x0u,
  0x6c727443u, 0x2020422bu, 0x6c6f4220u, 0x64u, 0x0u, 0x0u, 0x0u, 0x0u,
  0x6c727443u, 0x2020492bu, 0x61744920u, 0x63696cu, 0x0u, 0x0u, 0x0u, 0x0u,
  0x6c727443u, 0x2020552bu, 0x646e5520u, 0x696c7265u, 0x656eu, 0x0u, 0x0u, 0x0u,
  0x6c727443u, 0x2020442bu, 0x756f4420u, 0x20656c62u, 0x65646e55u, 0x6e696c72u, 0x65u, 0x0u,
  0x6c727443u, 0x20204b2bu, 0x616d5320u, 0x43206c6cu, 0x737061u, 0x0u, 0x0u, 0x0u,
  0x61726150u, 0x70617267u, 0x20262068u, 0x6373694du, 0x0u, 0x0u, 0x0u, 0x0u,
  0x6c727443u, 0x2f204c2bu, 0x20204520u, 0x7466654cu, 0x43202f20u, 0x65746e65u, 0x72u, 0x0u,
  0x6c727443u, 0x2f20522bu, 0x20204a20u, 0x68676952u, 0x202f2074u, 0x7473754au, 0x796669u, 0x0u,
  0x6c727443u, 0x352f312bu, 0x2020322fu, 0x656e694cu, 0x61705320u, 0x676e6963u, 0x0u, 0x0u,
  0x6c727443u, 0x746e452bu, 0x20207265u, 0x65676150u, 0x65724220u, 0x6b61u, 0x0u, 0x0u,
  0x20203146u, 0x20202020u, 0x20202020u, 0x756f6241u, 0x69572074u, 0x726f576eu, 0x64u, 0x0u
);

const TIP_STRS: array<u32, 192> = array<u32, 192>(
  0x746e6f46u, 0x68432820u, 0x63617261u, 0x20726574u, 0x65707954u, 0x65636166u, 0x29u, 0x0u,
  0x6e696f50u, 0x28207374u, 0x746e6f46u, 0x7a695320u, 0x2965u, 0x0u, 0x0u, 0x0u,
  0x646c6f42u, 0x74432820u, 0x422b6c72u, 0x29u, 0x0u, 0x0u, 0x0u, 0x0u,
  0x6c617449u, 0x28206369u, 0x6c727443u, 0x29492bu, 0x0u, 0x0u, 0x0u, 0x0u,
  0x6c616d53u, 0x6143206cu, 0x28207370u, 0x6c727443u, 0x294b2bu, 0x0u, 0x0u, 0x0u,
  0x746e6f43u, 0x6f756e69u, 0x55207375u, 0x7265646eu, 0x656e696cu, 0x74432820u, 0x552b6c72u, 0x29u,
  0x64726f57u, 0x646e5520u, 0x696c7265u, 0x656eu, 0x0u, 0x0u, 0x0u, 0x0u,
  0x62756f44u, 0x5520656cu, 0x7265646eu, 0x656e696cu, 0x74432820u, 0x442b6c72u, 0x29u, 0x0u,
  0x65707553u, 0x72637372u, 0x747069u, 0x0u, 0x0u, 0x0u, 0x0u, 0x0u,
  0x73627553u, 0x70697263u, 0x74u, 0x0u, 0x0u, 0x0u, 0x0u, 0x0u,
  0x776f6853u, 0x6c6c4120u, 0x6e6f4e20u, 0x6e697270u, 0x676e6974u, 0x61684320u, 0x7372u, 0x0u,
  0x61726150u, 0x70617267u, 0x74532068u, 0x656c79u, 0x0u, 0x0u, 0x0u, 0x0u,
  0x67696c41u, 0x654c206eu, 0x28207466u, 0x6c727443u, 0x294c2bu, 0x0u, 0x0u, 0x0u,
  0x746e6543u, 0x64657265u, 0x74432820u, 0x452b6c72u, 0x29u, 0x0u, 0x0u, 0x0u,
  0x67696c41u, 0x6952206eu, 0x20746867u, 0x72744328u, 0x29522b6cu, 0x0u, 0x0u, 0x0u,
  0x7473754au, 0x65696669u, 0x43282064u, 0x2b6c7274u, 0x294au, 0x0u, 0x0u, 0x0u,
  0x676e6953u, 0x4c20656cu, 0x20656e69u, 0x63617053u, 0x20676e69u, 0x72744328u, 0x29312b6cu, 0x0u,
  0x20352e31u, 0x656e694cu, 0x61705320u, 0x676e6963u, 0x74432820u, 0x352b6c72u, 0x29u, 0x0u,
  0x62756f44u, 0x4c20656cu, 0x20656e69u, 0x63617053u, 0x20676e69u, 0x72744328u, 0x29322b6cu, 0x0u,
  0x736f6c43u, 0x50206465u, 0x67617261u, 0x68706172u, 0x70302820u, 0x65422074u, 0x65726f66u, 0x29u,
  0x6e65704fu, 0x72615020u, 0x61726761u, 0x28206870u, 0x74703231u, 0x66654220u, 0x2965726fu, 0x0u,
  0x7466654cu, 0x62615420u, 0x6f745320u, 0x70u, 0x0u, 0x0u, 0x0u, 0x0u,
  0x746e6543u, 0x54207265u, 0x53206261u, 0x706f74u, 0x0u, 0x0u, 0x0u, 0x0u,
  0x68676952u, 0x61542074u, 0x74532062u, 0x706fu, 0x0u, 0x0u, 0x0u, 0x0u
);

const TIP_WIDTHS: array<i32, 24> = array<i32, 24>(
  136, 94, 70, 67, 101, 151, 86, 132, 65, 56, 140, 87, 92, 92, 101, 85, 142, 128, 147, 154, 154, 77, 90, 84
);

fn tooltip_width(tip_id: u32) -> i32 {
  if (tip_id == 0u || tip_id > 24u) { return 0; }
  return TIP_WIDTHS[tip_id - 1u];
}

fn hit_tooltip_text(px: i32, py: i32, tip_id: u32, tx: i32, ty: i32) -> bool {
  if (tip_id == 0u || tip_id > 24u) { return false; }
  let b = (tip_id - 1u) * 8u;
  return hit_str8(px, py, tx, ty, false, -1,
    TIP_STRS[b+0u], TIP_STRS[b+1u], TIP_STRS[b+2u], TIP_STRS[b+3u],
    TIP_STRS[b+4u], TIP_STRS[b+5u], TIP_STRS[b+6u], TIP_STRS[b+7u]);
}

// ============================================================================
// Single MDI Child Window Content Rasterizer (Frame, Title, Scrollbars, Doc!)
// ============================================================================

fn render_mdi_window(px: i32, py: i32, wid: u32, mr: MdiRects, is_active: bool) -> vec3<f32> {
  let w = state.wins[wid];

  // Minimized Windows 3.0 Document Icon!
  if (w.win_state == WIN_STATE_MIN) {
    let ix0 = mr.win_x0; let iy0 = mr.win_y0;
    // Page icon (32x30 centered in 76x48 box)
    let px0 = ix0 + 22; let py0 = iy0 + 2;
    let px1 = px0 + 30; let py1 = py0 + 30;
    if (point_in_rect(px, py, px0, py0, px1, py1)) {
      let lx = px - px0; let ly = py - py0;
      // Dog-ear cut top-right
      if (lx + (6 - ly) > 29 && ly < 7) { return COL_MDI_BG; }
      if (lx == 0 || lx == 29 || ly == 0 || ly == 29 || (lx == 22 && ly <= 7) || (ly == 7 && lx >= 22) || (lx - 22 == ly && ly <= 7)) {
        return COL_BLACK;
      }
      // Tiny text lines inside icon
      if (ly == 11 && lx >= 5 && lx <= 24) { return COL_NAVY; }
      if ((ly == 15 || ly == 19 || ly == 23) && lx >= 5 && lx <= 24) { return COL_DKGRAY; }
      return COL_WHITE;
    }
    // Filename plate underneath
    if (py >= iy0 + 34 && py < iy0 + 48) {
      let plate = select(COL_MDI_BG, COL_NAVY, is_active);
      let fg = COL_WHITE;
      if (hit_win_filename(px, py, ix0 + 4, iy0 + 35, wid, false)) { return fg; }
      return plate;
    }
    return COL_MDI_BG;
  }

  // Restored MDI Window 4px Resizable Border (with authentic corner tick marks!)
  if (mr.has_frame) {
    let on_outer = (px == mr.win_x0 || px == mr.win_x1 - 1 || py == mr.win_y0 || py == mr.win_y1 - 1);
    let on_inner = (px == mr.win_x0 + 3 || px == mr.win_x1 - 4 || py == mr.win_y0 + 3 || py == mr.win_y1 - 4);
    let in_border = !point_in_rect(px, py, mr.win_x0 + 4, mr.win_y0 + 4, mr.win_x1 - 4, mr.win_y1 - 4);
    if (in_border) {
      if (on_outer || on_inner) { return COL_BLACK; }
      // Corner resize ticks at 20px from corners
      if ((py == mr.win_y0 + 20 || py == mr.win_y1 - 21) && (px < mr.win_x0 + 4 || px >= mr.win_x1 - 4)) { return COL_BLACK; }
      if ((px == mr.win_x0 + 20 || px == mr.win_x1 - 21) && (py < mr.win_y0 + 4 || py >= mr.win_y1 - 4)) { return COL_BLACK; }
      return select(COL_WHITE, COL_GRAY, is_active);
    }

    // Restored MDI Child Title Bar (19px tall)
    if (py >= mr.title_y0 && py < mr.title_y1) {
      if (py == mr.title_y1 - 1) { return COL_BLACK; }
      // Child System Menu box
      if (px < mr.win_x0 + 23) {
        if (px == mr.win_x0 + 22) { return COL_BLACK; }
        var c = COL_GRAY;
        if (hit_ui_glyph(px, py, mr.win_x0 + 9, mr.title_y0 + 3, GLYPH_SYSBAR, false)) { c = COL_BLACK; }
        return c;
      }
      // Child Minimize ▼ & Maximize ▲ buttons
      if (px >= mr.win_x1 - 42 && px < mr.win_x1 - 23) {
        var c = draw_bevel_btn(px, py, mr.win_x1 - 42, mr.title_y0, mr.win_x1 - 23, mr.title_y1 - 1, false, false);
        if (hit_ui_glyph(px, py, mr.win_x1 - 36, mr.title_y0 + 3, GLYPH_DOWN, false)) { c = COL_BLACK; }
        return c;
      }
      if (px >= mr.win_x1 - 23) {
        var c = draw_bevel_btn(px, py, mr.win_x1 - 23, mr.title_y0, mr.win_x1 - 4, mr.title_y1 - 1, false, false);
        if (hit_ui_glyph(px, py, mr.win_x1 - 17, mr.title_y0 + 3, GLYPH_UP, false)) { c = COL_BLACK; }
        return c;
      }
      let app_foc = (state.ui_flags & UI_APP_FOCUSED) != 0u;
      let lit = is_active && app_foc;
      let bg = select(COL_WHITE, COL_NAVY, lit);
      let fg = select(COL_BLACK, COL_WHITE, lit);
      let title_x = (mr.win_x0 + mr.win_x1) / 2 - i32(w.filename_len) * 3;
      if (hit_win_filename(px, py, max(title_x, mr.win_x0 + 28), mr.title_y0 + 3, wid, lit)) { return fg; }
      return bg;
    }
  }

  // Bottom-right scrollbar corner square
  if (px >= mr.vscroll_x0 && py >= mr.hscroll_y0) {
    if (px == mr.vscroll_x0 || py == mr.hscroll_y0) { return COL_BLACK; }
    return COL_GRAY;
  }

  // Vertical Scrollbar
  if (px >= mr.vscroll_x0 && py >= mr.doc_y0 && py < mr.hscroll_y0) {
    if (px == mr.vscroll_x0) { return COL_BLACK; }
    if (py < mr.doc_y0 + 16) {
      var c = draw_bevel_btn(px, py, mr.vscroll_x0, mr.doc_y0, mr.vscroll_x1, mr.doc_y0 + 16, false, false);
      if (hit_ui_glyph(px, py, mr.vscroll_x0 + 4, mr.doc_y0 + 2, GLYPH_UP, false)) { c = COL_BLACK; }
      return c;
    }
    if (py >= mr.doc_y1 - 16) {
      var c = draw_bevel_btn(px, py, mr.vscroll_x0, mr.doc_y1 - 16, mr.vscroll_x1, mr.doc_y1, false, false);
      if (hit_ui_glyph(px, py, mr.vscroll_x0 + 4, mr.doc_y1 - 14, GLYPH_DOWN, false)) { c = COL_BLACK; }
      return c;
    }
    let view_h = max(mr.doc_y1 - mr.doc_y0, 40);
    let track_y0 = mr.doc_y0 + 16;
    let track_h = max(view_h - 32, 16);
    let max_sy = max(i32(w.doc_height) - view_h + 40, 1);
    let thumb_h = clamp((view_h * track_h) / max(i32(w.doc_height), view_h), 18, track_h);
    let thumb_y = track_y0 + (w.scroll_y * max(track_h - thumb_h, 1)) / max_sy;
    if (py >= thumb_y && py < thumb_y + thumb_h) {
      return draw_bevel_btn(px, py, mr.vscroll_x0, thumb_y, mr.vscroll_x1, thumb_y + thumb_h, false, false);
    }
    return select(COL_LTGRAY, COL_GRAY, ((px + py) & 1) == 0);
  }

  // Horizontal Scrollbar
  if (py >= mr.hscroll_y0 && px >= mr.client_x0 && px < mr.vscroll_x0) {
    if (py == mr.hscroll_y0) { return COL_BLACK; }
    if (px < mr.client_x0 + 16) {
      var c = draw_bevel_btn(px, py, mr.client_x0, mr.hscroll_y0, mr.client_x0 + 16, mr.hscroll_y1, false, false);
      if (hit_ui_glyph(px, py, mr.client_x0 + 5, mr.hscroll_y0 + 2, GLYPH_LEFT, false)) { c = COL_BLACK; }
      return c;
    }
    if (px >= mr.vscroll_x0 - 16) {
      var c = draw_bevel_btn(px, py, mr.vscroll_x0 - 16, mr.hscroll_y0, mr.vscroll_x0, mr.hscroll_y1, false, false);
      if (hit_ui_glyph(px, py, mr.vscroll_x0 - 12, mr.hscroll_y0 + 2, GLYPH_RIGHT, false)) { c = COL_BLACK; }
      return c;
    }
    let bar_w = max(mr.vscroll_x0 - mr.client_x0 - 32, 24);
    let content_w = select(TEXT_WIDTH_PX + 80, PAGE_WIDTH_PX + 60, w.view_mode == VIEW_PAGE);
    let view_w = max(mr.doc_x1 - mr.doc_x0, 80);
    let max_sx = max(content_w - view_w, 1);
    let thumb_w = clamp((view_w * bar_w) / max(content_w, view_w), 24, bar_w);
    let thumb_x = mr.client_x0 + 16 + (w.scroll_x * max(bar_w - thumb_w, 1)) / max_sx;
    if (px >= thumb_x && px < thumb_x + thumb_w) {
      return draw_bevel_btn(px, py, thumb_x, mr.hscroll_y0, thumb_x + thumb_w, mr.hscroll_y1, false, false);
    }
    return select(COL_LTGRAY, COL_GRAY, ((px + py) & 1) == 0);
  }

  // Style Area Gutter
  if (px >= mr.style_area_x0 && px < mr.style_area_x1 && py >= mr.doc_y0 && py < mr.doc_y1) {
    if (px == mr.style_area_x1 - 1) { return COL_BLACK; }
    let doc_y = (py - mr.doc_y0) + w.scroll_y;
    let lc = min(w.line_count, MAX_LINES);
    var lo = 0u; var hi = lc;
    while (lo < hi) {
      let mid = (lo + hi) >> 1u;
      if (layouts.wins[wid].lines[mid].y_top + i32(layouts.wins[wid].lines[mid].height) <= doc_y) { lo = mid + 1u; }
      else { hi = mid; }
    }
    if (lo < lc) {
      let ln = layouts.wins[wid].lines[lo];
      if ((ln.flags & LF_PARA_START) != 0u && doc_y >= ln.y_top && doc_y < ln.y_top + i32(ln.height)) {
        let sid = (ln.flags >> 12u) & 0xFu;
        let ly = mr.doc_y0 + (ln.y_top - w.scroll_y) + max(i32(ln.baseline) - 10, 0);
        var hit = false;
        if (sid == STYLE_NORMAL) { hit = hit_str4(px, py, mr.style_area_x0 + 6, ly, false, -1, 0x6d726f4eu, 0x6c61u, 0x0u, 0x0u); }
        else if (sid == STYLE_H1) { hit = hit_str4(px, py, mr.style_area_x0 + 6, ly, true, -1, 0x64616548u, 0x20676e69u, 0x31u, 0x0u); }
        else if (sid == STYLE_H2) { hit = hit_str4(px, py, mr.style_area_x0 + 6, ly, true, -1, 0x64616548u, 0x20676e69u, 0x32u, 0x0u); }
        else if (sid == STYLE_H3) { hit = hit_str4(px, py, mr.style_area_x0 + 6, ly, false, -1, 0x64616548u, 0x20676e69u, 0x33u, 0x0u); }
        else { hit = hit_str4(px, py, mr.style_area_x0 + 6, ly, false, -1, 0x65646f43u, 0x0u, 0x0u, 0x0u); }
        if (hit) { return COL_DKGRAY; }
      }
    }
    return COL_STYLE_BG;
  }

  // Document Viewport (Normal / Page / Draft)
  let doc_y = (py - mr.doc_y0) + w.scroll_y;
  let doc_x = px - (mr.paper_origin_x - w.scroll_x);
  var bg = COL_WHITE;

  if (w.view_mode == VIEW_PAGE) {
    let sheet_x0 = (mr.paper_origin_x - w.scroll_x) - PAGE_MARGIN_X;
    let sheet_x1 = sheet_x0 + PAGE_WIDTH_PX;
    let stride = PAGE_HEIGHT_PX + PAGE_GAP_PX;
    let p_idx = doc_y / stride;
    let local_py = doc_y - p_idx * stride;
    let valid_page = (doc_y >= 0 && p_idx >= 0 && u32(p_idx) < w.total_pages);
    let on_sheet = valid_page && px >= sheet_x0 && px < sheet_x1 && local_py >= 0 && local_py < PAGE_HEIGHT_PX;
    let on_shadow = valid_page && px >= sheet_x0 + 5 && px < sheet_x1 + 5 && local_py >= 5 && local_py < PAGE_HEIGHT_PX + 5;
    if (!on_sheet) {
      if (on_shadow) { return COL_SHADOW; }
      return COL_DESKTOP;
    }
    if (px == sheet_x0 || px == sheet_x1 - 1 || local_py == 0 || local_py == PAGE_HEIGHT_PX - 1) {
      return COL_BLACK;
    }
    // Page footer
    if (local_py >= PAGE_HEIGHT_PX - 32 && local_py < PAGE_HEIGHT_PX - 16) {
      let fy = mr.doc_y0 + (p_idx * stride + PAGE_HEIGHT_PX - 30 - w.scroll_y);
      let fx = (sheet_x0 + sheet_x1) / 2 - 24;
      if (hit_str4(px, py, fx, fy, false, -1, 0x65676150u, 0x0u, 0x0u, 0x0u)) { return COL_DKGRAY; }
      if (hit_uint(px, py, fx + 34, fy, u32(p_idx + 1), false)) { return COL_DKGRAY; }
    }
  }

  // Binary search line covering doc_y
  let lc = min(w.line_count, MAX_LINES);
  var lo = 0u; var hi = lc;
  while (lo < hi) {
    let mid = (lo + hi) >> 1u;
    if (layouts.wins[wid].lines[mid].y_top + i32(layouts.wins[wid].lines[mid].height) <= doc_y) { lo = mid + 1u; }
    else { hi = mid; }
  }

  var col = bg;
  let smin = min(w.cursor, w.sel_anchor);
  let smax = max(w.cursor, w.sel_anchor);
  let show_np = (state.ui_flags & UI_SHOW_NONPRINT) != 0u;

  if (lo < lc) {
    let ln = layouts.wins[wid].lines[lo];
    if (w.view_mode == VIEW_NORMAL && (ln.flags & LF_PAGE_BREAK) != 0u && doc_y == ln.y_top - 4) {
      if (((px / 4) & 1) == 0 && doc_x >= 0 && doc_x < TEXT_WIDTH_PX) { return COL_DKGRAY; }
    }

    if (doc_y >= ln.y_top && doc_y < ln.y_top + i32(ln.height)) {
      let ly = doc_y - ln.y_top;

      // Binary search character at doc_x
      var hit_char = false;
      var in_sel = false;
      var is_np_glyph = false;

      if (ln.char_end > ln.char_start) {
        var clo = ln.char_start;
        var chi = ln.char_end;
        while (clo < chi) {
          let mid = (clo + chi) >> 1u;
          let packed = layouts.wins[wid].char_x[mid];
          let cx = unpack_char_x(packed);
          let cw = i32(unpack_char_w(packed));
          if (cx + cw <= doc_x) { clo = mid + 1u; }
          else { chi = mid; }
        }
        // Scan +-2 neighbor chars so Bold+Italic overhangs NEVER clip!
        let j_lo = select(ln.char_start, clo - 2u, clo >= ln.char_start + 2u);
        let j_hi = min(clo + 2u, ln.char_end - 1u);
        for (var j = j_lo; j <= j_hi; j++) {
          let packed = layouts.wins[wid].char_x[j];
          let cx = unpack_char_x(packed);
          let cw = i32(unpack_char_w(packed));
          let cell = docs.wins[wid].cells[j];
          let ch = cell_char(cell.ch_style);
          if (doc_x >= cx && doc_x < cx + cw && j >= smin && j < smax) {
            in_sel = true;
          }
          if (ch == 10u || ch == 12u) {
            if (show_np) {
              let gy = ly - (i32(ln.baseline) - 9);
              if (sample_glyph_raw(FONT_HELV, GLYPH_PILCROW, doc_x - cx, gy)) {
                hit_char = true;
                is_np_glyph = true;
              }
            }
          } else if (doc_x >= cx - 6 && doc_x < cx + cw + 8) {
            let hit_k = sample_styled_glyph(cell.ch_style, w.view_mode, doc_x - cx, ly, cw, i32(ln.baseline), show_np);
            if (hit_k != 0u) {
              hit_char = true;
              if (hit_k == 2u) { is_np_glyph = true; }
              else { is_np_glyph = false; }
            }
          }
        }
      } else if (show_np && lo == lc - 1u) {
        let gy = ly - (i32(ln.baseline) - 9);
        if (sample_glyph_raw(FONT_HELV, GLYPH_PILCROW, doc_x - ln.x_left, gy)) {
          hit_char = true;
          is_np_glyph = true;
        }
      }

      if (in_sel) {
        col = select(COL_DKGRAY, COL_BLACK, is_active);
        if (hit_char) { col = COL_WHITE; }
      } else if (hit_char) {
        col = select(COL_BLACK, COL_NONPRINT, is_np_glyph);
      }
    }
  } else if (w.view_mode == VIEW_NORMAL && lc > 0u) {
    let last_ln = layouts.wins[wid].lines[lc - 1u];
    let end_y = last_ln.y_top + i32(last_ln.height) + 6;
    if (doc_y >= end_y && doc_y < end_y + 2 && doc_x >= 0 && doc_x < 12) {
      return COL_BLACK;
    }
  }

  // Blinking Caret (ONLY in active window, when no dialog/menu open, AND browser focused!)
  let app_foc = (state.ui_flags & UI_APP_FOCUSED) != 0u;
  if (is_active && app_foc && state.active_dialog == DLG_NONE && state.active_menu == MENU_NONE) {
    let since_act = select(0u, state.time_ms - state.last_activity_ms, state.time_ms >= state.last_activity_ms);
    let blink_on = (since_act < 500u) || (((state.time_ms / 520u) & 1u) == 0u);
    if (blink_on) {
      let cx_scr = (mr.paper_origin_x - w.scroll_x) + w.caret_x;
      let cy_scr = mr.doc_y0 + (w.caret_y - w.scroll_y);
      let ch_scr = i32(max(w.caret_h, 14u));
      let cw_scr = select(2, 7, (state.ui_flags & UI_OVERTYPE) != 0u);
      if (px >= cx_scr && px < cx_scr + cw_scr && py >= cy_scr + 1 && py < cy_scr + ch_scr - 1) {
        return COL_WHITE - col;
      }
    }
  }

  return col;
}

// ============================================================================
// Main Fragment Shader Entry Point
// ============================================================================

fn render_scene(px: i32, py: i32) -> vec3<f32> {
  if (state.initialized == 0u) {
    return COL_GRAY;
  }

  let vw = max(state.viewport_w, 320u);
  let vh = max(state.viewport_h, 240u);
  let w_scr = i32(vw);
  let h_scr = i32(vh);
  let ui = compute_ui_rects(vw, vh, state.ui_flags);
  let aw = min(state.active_win, MAX_MDI_WINS - 1u);
  let has_win = (state.wins[aw].used != 0u);
  let has_max = has_win && (state.wins[aw].win_state == WIN_STATE_MAX);
  let short_m = (state.ui_flags & UI_SHORT_MENUS) != 0u;
  let app_foc = (state.ui_flags & UI_APP_FOCUSED) != 0u;

  var open_cnt = 0;
  for (var wi = 0u; wi < MAX_MDI_WINS; wi++) {
    if (state.wins[wi].used != 0u) { open_cnt += 1; }
  }

  var col = COL_GRAY;

  // --- LAYER 1: Active Dropdown Menu Overlay (topmost UI, below GPU cursor) ---
  if (state.active_menu != MENU_NONE) {
    let orig = menu_dropdown_origin(
      state.active_menu, ui, has_max, short_m, state.wins[aw], state.ui_flags,
      state.active_dialog, state.dlg_x, state.dlg_y, state.dlg_pos_valid,
      vw, vh, open_cnt
    );
    let mw = menu_dropdown_width(state.active_menu);
    let cnt = menu_dropdown_count(state.active_menu, open_cnt);
    let mh = cnt * MENU_ITEM_H + 6;
    if (point_in_rect(px, py, orig.x, orig.y, orig.x + mw, orig.y + mh)) {
      if (px == orig.x || px == orig.x + mw - 1 || py == orig.y || py == orig.y + mh - 1) {
        return COL_BLACK;
      }
      var mc = COL_WHITE;
      let rel_y = py - (orig.y + 3);
      if (rel_y >= 0 && rel_y < cnt * MENU_ITEM_H) {
        let item = rel_y / MENU_ITEM_H;
        let in_y = rel_y - item * MENU_ITEM_H;
        if (menu_item_is_sep(state.active_menu, item)) {
          if (in_y == MENU_ITEM_H / 2 && px >= orig.x + 2 && px < orig.x + mw - 2) { mc = COL_DKGRAY; }
        } else {
          let hov = (item == state.hover_menu_item);
          if (hov) { mc = COL_NAVY; }
          let fg = select(COL_BLACK, COL_WHITE, hov);
          if (menu_item_checked(state.active_menu, item)) {
            if (hit_ui_glyph(px, py, orig.x + 4, orig.y + 3 + item * MENU_ITEM_H + 3, GLYPH_CHECK, true)) { mc = fg; }
          }
          if (hit_menu_label(px, py, state.active_menu, item, orig.x, orig.y, mw)) { mc = fg; }
        }
      }
      return mc;
    }
    if (point_in_rect(px, py, orig.x + 4, orig.y + 4, orig.x + mw + 4, orig.y + mh + 4)) {
      return COL_SHADOW;
    }
  }

  // --- LAYER 2: Movable Modal Dialog Overlay ---
  if (state.active_dialog != DLG_NONE) {
    let dr = dialog_rect(state.active_dialog, state.dlg_x, state.dlg_y, state.dlg_pos_valid, vw, vh);
    if (point_in_rect(px, py, dr.x, dr.y, dr.z, dr.w)) {
      return render_dialog(px, py, state.active_dialog, dr);
    }
    if (point_in_rect(px, py, dr.x + 6, dr.y + 6, dr.z + 6, dr.w + 6)) {
      return COL_SHADOW;
    }
  }

  // --- LAYER 2.5: Ribbon & Ruler Hover Tooltip (100% GPU, classic pale-yellow box) ---
  if (state.hover_tip_id != TIP_NONE && state.active_menu == MENU_NONE && state.active_dialog == DLG_NONE &&
      state.time_ms >= state.hover_tip_since && (state.time_ms - state.hover_tip_since) >= 150u) {
    let tw = tooltip_width(state.hover_tip_id);
    if (tw > 0) {
      let th = 19;
      let tx0 = clamp(state.hover_tip_x, 6, max(w_scr - tw - 8, 6));
      let ty0 = clamp(state.hover_tip_y, 6, max(h_scr - th - 8, 6));
      if (point_in_rect(px, py, tx0, ty0, tx0 + tw, ty0 + th)) {
        if (px == tx0 || px == tx0 + tw - 1 || py == ty0 || py == ty0 + th - 1) {
          return COL_BLACK;
        }
        var tc = COL_YELLOW_HI;
        if (hit_tooltip_text(px, py, state.hover_tip_id, tx0 + 6, ty0 + 3)) { tc = COL_BLACK; }
        return tc;
      }
      if (point_in_rect(px, py, tx0 + 2, ty0 + 2, tx0 + tw + 2, ty0 + th + 2)) {
        return COL_SHADOW;
      }
    }
  }

  // --- LAYER 3: Outer Windows 3.0 Frame Border ---
  if (px < ui.border || px >= w_scr - ui.border || py < ui.border || py >= h_scr - ui.border) {
    if (px == 0 || px == w_scr - 1 || py == 0 || py == h_scr - 1 ||
        px == ui.border - 1 || px == w_scr - ui.border || py == ui.border - 1 || py == h_scr - ui.border) {
      return COL_BLACK;
    }
    if ((py == 24 || py == h_scr - 25) && (px < ui.border || px >= w_scr - ui.border)) {
      return COL_BLACK;
    }
    if ((px == 24 || px == w_scr - 25) && (py < ui.border || py >= h_scr - ui.border)) {
      return COL_BLACK;
    }
    return COL_GRAY;
  }

  // --- LAYER 4: Outer Application Title Bar ---
  if (py >= ui.title_y0 && py < ui.title_y1) {
    if (py == ui.title_y1 - 1) { return COL_BLACK; }
    if (px < ui.border + 20) {
      if (px == ui.border + 19) { return COL_BLACK; }
      var c = COL_GRAY;
      if (hit_ui_glyph(px, py, ui.border + 6, ui.title_y0 + 4, GLYPH_SYSBAR, false)) { c = COL_BLACK; }
      return c;
    }
    if (px >= w_scr - ui.border - 40 && px < w_scr - ui.border - 20) {
      var c = draw_bevel_btn(px, py, w_scr - ui.border - 40, ui.title_y0, w_scr - ui.border - 20, ui.title_y1 - 1, false, false);
      if (hit_ui_glyph(px, py, w_scr - ui.border - 34, ui.title_y0 + 3, GLYPH_DOWN, false)) { c = COL_BLACK; }
      return c;
    }
    if (px >= w_scr - ui.border - 20) {
      var c = draw_bevel_btn(px, py, w_scr - ui.border - 20, ui.title_y0, w_scr - ui.border, ui.title_y1 - 1, false, false);
      let ic = select(GLYPH_UP, GLYPH_RESTORE, has_max);
      if (hit_ui_glyph(px, py, w_scr - ui.border - 14, ui.title_y0 + 3, ic, false)) { c = COL_BLACK; }
      return c;
    }
    let bg = select(COL_WHITE, COL_NAVY, app_foc);
    let fg = select(COL_BLACK, COL_WHITE, app_foc);
    let ty = ui.title_y0 + 4;
    var c = bg;
    let cx = select(w_scr / 2 - 52, w_scr / 2 - 96, has_max);
    var tw0 = 0u; var tw1 = 0u; var tw2 = 0u; var tw3 = 0u;
    if (has_max) {
      tw0=0x7263694du; tw1=0x666f736fu; tw2=0x6f572074u; tw3=0x2d206472u;
      if (hit_win_filename(px, py, cx + 114, ty, aw, true)) { c = fg; }
    } else {
      tw0=0x7263694du; tw1=0x666f736fu; tw2=0x6f572074u; tw3=0x6472u;
    }
    if (hit_str4(px, py, cx, ty, true, -1, tw0, tw1, tw2, tw3)) { c = fg; }
    return c;
  }

  // --- LAYER 5: Menu Bar (with Maximized Doc System Menu + Restore button!) ---
  if (py >= ui.menu_y0 && py < ui.menu_y1) {
    if (py == ui.menu_y1 - 1) { return COL_BLACK; }
    if (has_max && px < ui.border + 20) {
      if (px == ui.border + 19) { return COL_BLACK; }
      var c = COL_GRAY;
      if (hit_ui_glyph(px, py, ui.border + 6, ui.menu_y0 + 3, GLYPH_SYSBAR, false)) { c = COL_BLACK; }
      return c;
    }
    if (has_max && px >= w_scr - ui.border - 20) {
      var c = draw_bevel_btn(px, py, w_scr - ui.border - 20, ui.menu_y0, w_scr - ui.border, ui.menu_y1 - 1, false, false);
      if (hit_ui_glyph(px, py, w_scr - ui.border - 14, ui.menu_y0 + 3, GLYPH_RESTORE, false)) { c = COL_BLACK; }
      return c;
    }
    var c = COL_WHITE;
    let ty = ui.menu_y0 + 3;
    var mw0 = 0u; var mw1 = 0u; var mw2 = 0u; var mw3 = 0u;
    var mtx = 0; var mul = 0; var mfg = COL_BLACK;
    for (var m = 0; m < 9; m++) {
      if (m == MENU_MACRO && short_m) { continue; }
      let mx0 = menu_bar_x0(m, has_max, short_m);
      let mx1 = menu_bar_x1(m, has_max, short_m);
      if (px >= mx0 && px < mx1) {
        let sel = (state.active_menu == m);
        if (sel) { c = COL_NAVY; }
        mfg = select(COL_BLACK, COL_WHITE, sel);
        mtx = mx0 + 6;
        mul = select(0, 2, m == 4);
        if (m == 0) { mw0=0x656c6946u; mw1=0x0u; mw2=0x0u; mw3=0x0u; }
        else if (m == 1) { mw0=0x74696445u; mw1=0x0u; mw2=0x0u; mw3=0x0u; }
        else if (m == 2) { mw0=0x77656956u; mw1=0x0u; mw2=0x0u; mw3=0x0u; }
        else if (m == 3) { mw0=0x65736e49u; mw1=0x7472u; mw2=0x0u; mw3=0x0u; }
        else if (m == 4) { mw0=0x6d726f46u; mw1=0x7461u; mw2=0x0u; mw3=0x0u; }
        else if (m == 5) { mw0=0x6c697455u; mw1=0x65697469u; mw2=0x73u; mw3=0x0u; }
        else if (m == 6) { mw0=0x7263614du; mw1=0x6fu; mw2=0x0u; mw3=0x0u; }
        else if (m == 7) { mw0=0x646e6957u; mw1=0x776fu; mw2=0x0u; mw3=0x0u; }
        else if (m == 8) { mw0=0x706c6548u; mw1=0x0u; mw2=0x0u; mw3=0x0u; }
        break;
      }
    }
    if (mw0 != 0u && hit_str4(px, py, mtx, ty, false, mul, mw0, mw1, mw2, mw3)) { c = mfg; }
    return c;
  }

  // --- LAYER 6: Authentic 1989 Ribbon (Character Formatting Only: Font, Pts, B I K U W D Sup Sub *) ---
  if ((state.ui_flags & UI_SHOW_RIBBON) != 0u && py >= ui.ribbon_y0 && py < ui.ribbon_y1) {
    if (py == ui.ribbon_y1 - 1) { return COL_BLACK; }
    var c = COL_GRAY;
    let ry0 = ui.ribbon_y0 + 3;
    let ry1 = ui.ribbon_y0 + 25;
    let cs = select(0u, state.wins[aw].cur_ch_style, has_win);
    let cf = cell_flags(cs);

    if (px < 178) {
      var rw0 = 0u; var rw1 = 0u; var rw2 = 0u; var rw3 = 0u;
      var rx = 10;
      if (point_in_rect(px, py, 44, ry0, 144, ry1)) {
        if (px >= 126) {
          c = draw_bevel_btn(px, py, 126, ry0, 144, ry1, state.active_menu == MENU_FONT_DROP, false);
          if (hit_ui_glyph(px, py, 131, ry0 + 5, GLYPH_DOWN, false)) { c = COL_BLACK; }
          return c;
        }
        c = draw_sunken_box(px, py, 44, ry0, 127, ry1);
        rx = 50;
        let fid = cell_font(cs);
        if (fid == FONT_TMS_RMN) { rw0=0x20736d54u; rw1=0x6e6d52u; rw2=0x0u; rw3=0x0u; }
        else if (fid == FONT_HELV) { rw0=0x766c6548u; rw1=0x0u; rw2=0x0u; rw3=0x0u; }
        else { rw0=0x72756f43u; rw1=0x726569u; rw2=0x0u; rw3=0x0u; }
      } else if (px < 44) {
        rx = 10; rw0=0x746e6f46u; rw1=0x3au; rw2=0x0u; rw3=0x0u;
      } else {
        rx = 152; rw0=0x3a737450u; rw1=0x0u; rw2=0x0u; rw3=0x0u;
      }
      if (rw0 != 0u && hit_str4(px, py, rx, ry0 + 5, false, -1, rw0, rw1, rw2, rw3)) { c = COL_BLACK; }
      return c;
    }

    if (point_in_rect(px, py, 178, ry0, 234, ry1)) {
      if (px >= 216) {
        c = draw_bevel_btn(px, py, 216, ry0, 234, ry1, state.active_menu == MENU_SIZE_DROP, false);
        if (hit_ui_glyph(px, py, 221, ry0 + 5, GLYPH_DOWN, false)) { c = COL_BLACK; }
      } else {
        c = draw_sunken_box(px, py, 178, ry0, 217, ry1);
        if (hit_uint(px, py, 188, ry0 + 5, size_pt_num(cell_size_idx(cs)), false)) { c = COL_BLACK; }
      }
      return c;
    }

    // Character toggles: B, I, K, U, W, D
    if (point_in_rect(px, py, 246, ry0, 270, ry1)) {
      c = draw_bevel_btn(px, py, 246, ry0, 270, ry1, (cf & CH_BOLD) != 0u, false);
      if (hit_ui_glyph(px, py, 254, ry0 + 5, 66u, true)) { c = COL_BLACK; }
      return c;
    }
    if (point_in_rect(px, py, 272, ry0, 296, ry1)) {
      c = draw_bevel_btn(px, py, 272, ry0, 296, ry1, (cf & CH_ITALIC) != 0u, false);
      if (sample_glyph_styled(FONT_TMS_RMN, 0u, 3u, 73u, px - 282, py - (ry0 + 3))) { c = COL_BLACK; }
      return c;
    }
    if (point_in_rect(px, py, 298, ry0, 322, ry1)) {
      c = draw_bevel_btn(px, py, 298, ry0, 322, ry1, (cf & CH_SMALL_CAPS) != 0u, false);
      if (hit_ui_glyph(px, py, 306, ry0 + 5, 75u, true)) { c = COL_BLACK; }
      return c;
    }
    if (point_in_rect(px, py, 324, ry0, 348, ry1)) {
      c = draw_bevel_btn(px, py, 324, ry0, 348, ry1, (cf & CH_UNDERLINE) != 0u, false);
      if (hit_ui_glyph(px, py, 332, ry0 + 4, 85u, false) || (py == ry0 + 17 && px >= 331 && px <= 341)) { c = COL_BLACK; }
      return c;
    }
    if (point_in_rect(px, py, 350, ry0, 374, ry1)) {
      c = draw_bevel_btn(px, py, 350, ry0, 374, ry1, (cs & CH_WORD_UNDERLINE) != 0u, false);
      if (hit_ui_glyph(px, py, 357, ry0 + 4, 87u, false) || (py == ry0 + 17 && ((px >= 355 && px <= 360) || (px >= 364 && px <= 369)))) { c = COL_BLACK; }
      return c;
    }
    if (point_in_rect(px, py, 376, ry0, 400, ry1)) {
      c = draw_bevel_btn(px, py, 376, ry0, 400, ry1, (cf & CH_DBL_UNDERLINE) != 0u, false);
      if (hit_ui_glyph(px, py, 384, ry0 + 4, 68u, false) || ((py == ry0 + 16 || py == ry0 + 18) && px >= 383 && px <= 393)) { c = COL_BLACK; }
      return c;
    }
    if (point_in_rect(px, py, 410, ry0, 434, ry1)) {
      c = draw_bevel_btn(px, py, 410, ry0, 434, ry1, (cf & CH_SUPER) != 0u, false);
      if (hit_ui_glyph(px, py, 418, ry0 + 5, GLYPH_SUP_ICON, false)) { c = COL_BLACK; }
      return c;
    }
    if (point_in_rect(px, py, 436, ry0, 460, ry1)) {
      c = draw_bevel_btn(px, py, 436, ry0, 460, ry1, (cf & CH_SUB) != 0u, false);
      if (hit_ui_glyph(px, py, 444, ry0 + 5, GLYPH_SUB_ICON, false)) { c = COL_BLACK; }
      return c;
    }
    if (point_in_rect(px, py, 472, ry0, 498, ry1)) {
      c = draw_bevel_btn(px, py, 472, ry0, 498, ry1, (state.ui_flags & UI_SHOW_NONPRINT) != 0u, false);
      if (hit_ui_glyph(px, py, 482, ry0 + 5, 42u, true)) { c = COL_BLACK; }
      return c;
    }
    return c;
  }

  // --- LAYER 7: Authentic 1989 2-Row Ruler (Row 1: Style/Align/Space/Para/Tabs, Row 2: Scale) ---
  if ((state.ui_flags & UI_SHOW_RULER) != 0u && py >= ui.ruler_y0 && py < ui.ruler_y1) {
    let pf = select(0u, state.wins[aw].cur_para_fmt, has_win);
    if (py < ui.ruler_ctrl_y1) {
      if (py == ui.ruler_ctrl_y1 - 1) { return COL_DKGRAY; }
      var c = COL_GRAY;
      let cy0 = ui.ruler_y0 + 2;
      let cy1 = ui.ruler_ctrl_y1 - 2;
      if (px < 150) {
        var sw0 = 0u; var sw1 = 0u; var sw2 = 0u; var sw3 = 0u;
        var sx = 10;
        if (point_in_rect(px, py, 44, cy0, 150, cy1)) {
          if (px >= 132) {
            c = draw_bevel_btn(px, py, 132, cy0, 150, cy1, state.active_menu == MENU_STYLE_DROP, false);
            if (hit_ui_glyph(px, py, 137, cy0 + 4, GLYPH_DOWN, false)) { c = COL_BLACK; }
            return c;
          }
          c = draw_sunken_box(px, py, 44, cy0, 133, cy1);
          sx = 50;
          let sid = para_style(pf);
          if (sid == STYLE_NORMAL) { sw0=0x6d726f4eu; sw1=0x6c61u; sw2=0x0u; sw3=0x0u; }
          else if (sid == STYLE_H1) { sw0=0x64616548u; sw1=0x20676e69u; sw2=0x31u; sw3=0x0u; }
          else if (sid == STYLE_H2) { sw0=0x64616548u; sw1=0x20676e69u; sw2=0x32u; sw3=0x0u; }
          else if (sid == STYLE_H3) { sw0=0x64616548u; sw1=0x20676e69u; sw2=0x33u; sw3=0x0u; }
          else { sw0=0x65646f43u; sw1=0x0u; sw2=0x0u; sw3=0x0u; }
        } else if (px < 44) {
          sx = 10; sw0=0x6c797453u; sw1=0x3a65u; sw2=0x0u; sw3=0x0u;
        }
        if (sw0 != 0u && hit_str4(px, py, sx, cy0 + 4, false, -1, sw0, sw1, sw2, sw3)) { c = COL_BLACK; }
        return c;
      }

      // Alignment icons
      let al = para_align(pf);
      let al_g = array<u32, 4>(GLYPH_ALIGN_L, GLYPH_ALIGN_C, GLYPH_ALIGN_R, GLYPH_ALIGN_J);
      for (var i = 0; i < 4; i++) {
        let bx = 162 + i * 24;
        if (point_in_rect(px, py, bx, cy0, bx + 22, cy1)) {
          c = draw_bevel_btn(px, py, bx, cy0, bx + 22, cy1, al == u32(i), false);
          if (hit_ui_glyph(px, py, bx + 7, cy0 + 4, al_g[i], false)) { c = COL_BLACK; }
          return c;
        }
      }
      // Line Spacing icons (1, 1.5, 2)
      let sp = para_spacing(pf);
      let sp_g = array<u32, 3>(GLYPH_SPACE_1, GLYPH_SPACE_15, GLYPH_SPACE_2);
      for (var i = 0; i < 3; i++) {
        let bx = 266 + i * 24;
        if (point_in_rect(px, py, bx, cy0, bx + 22, cy1)) {
          c = draw_bevel_btn(px, py, bx, cy0, bx + 22, cy1, sp == u32(i), false);
          if (hit_ui_glyph(px, py, bx + 7, cy0 + 4, sp_g[i], false)) { c = COL_BLACK; }
          return c;
        }
      }
      // Para Spacing: Closed (0pt) / Open (12pt before)
      let is_open = para_space_before(pf);
      if (point_in_rect(px, py, 346, cy0, 368, cy1)) {
        c = draw_bevel_btn(px, py, 346, cy0, 368, cy1, !is_open, false);
        if (hit_ui_glyph(px, py, 353, cy0 + 4, GLYPH_PARA_CLOSED, false)) { c = COL_BLACK; }
        return c;
      }
      if (point_in_rect(px, py, 370, cy0, 392, cy1)) {
        c = draw_bevel_btn(px, py, 370, cy0, 392, cy1, is_open, false);
        if (hit_ui_glyph(px, py, 377, cy0 + 4, GLYPH_PARA_OPEN, false)) { c = COL_BLACK; }
        return c;
      }
      // Tab Alignment Type buttons (Left, Center, Right)
      let tab_g = array<u32, 3>(GLYPH_TAB_MARK, GLYPH_TAB_CENTER, GLYPH_TAB_RIGHT);
      for (var i = 0; i < 3; i++) {
        let bx = 404 + i * 24;
        if (point_in_rect(px, py, bx, cy0, bx + 22, cy1)) {
          c = draw_bevel_btn(px, py, bx, cy0, bx + 22, cy1, state.ruler_tab_type == u32(i), false);
          if (hit_ui_glyph(px, py, bx + 7, cy0 + 4, tab_g[i], false)) { c = COL_BLACK; }
          return c;
        }
      }
      return c;
    }

    // Bottom row: Measurement Scale
    if (py == ui.ruler_y1 - 1) { return COL_BLACK; }
    var c = COL_LTGRAY;
    if (has_win && state.wins[aw].win_state != WIN_STATE_MIN) {
      let mr = compute_mdi_rects(state.wins[aw], ui, state.ui_flags);
      let rx0 = mr.paper_origin_x - state.wins[aw].scroll_x;
      let rx1 = rx0 + TEXT_WIDTH_PX;
      let ly = py - ui.ruler_ctrl_y1;
      if (px >= rx0 && px <= rx1 && ly >= 2 && ly < 20) {
        c = COL_WHITE;
        let rel = px - rx0;
        if (rel >= 0 && (rel % PX_PER_EIGHTH) == 0) {
          let e = rel / PX_PER_EIGHTH;
          if ((e % 8) == 0 && e > 0 && e < 52) {
            if (ly >= 12 && ly < 19) { c = COL_BLACK; }
          } else if ((e % 4) == 0) {
            if (ly >= 13 && ly < 19) { c = COL_BLACK; }
          } else {
            if (ly >= 15 && ly < 19) { c = COL_DKGRAY; }
          }
        }
        for (var inch = 1; inch <= 6; inch++) {
          let ix = rx0 + inch * PX_PER_INCH - 3;
          if (hit_ui_glyph(px, py, ix, ui.ruler_ctrl_y1 + 2, 48u + u32(inch), false)) { c = COL_BLACK; }
        }
      }
      for (var t = 0u; t < state.wins[aw].tab_count; t++) {
        let te = state.wins[aw].tab_stops[t] & 0xFFu;
        let tt = (state.wins[aw].tab_stops[t] >> 8u) & 3u;
        let tx = rx0 + i32(te) * PX_PER_EIGHTH - 3;
        let tg = select(select(GLYPH_TAB_MARK, GLYPH_TAB_CENTER, tt == 1u), GLYPH_TAB_RIGHT, tt == 2u);
        if (hit_ui_glyph(px, py, tx, ui.ruler_ctrl_y1 + 10, tg, false)) { c = COL_NAVY; }
      }
      let left_px = rx0 + i32(para_left_e(pf)) * PX_PER_EIGHTH;
      let first_px = rx0 + clamp(i32(para_left_e(pf)) + para_first_rel_e(pf), 0, 44) * PX_PER_EIGHTH;
      let right_px = rx1 - i32(para_right_e(pf)) * PX_PER_EIGHTH;
      if (hit_ui_glyph(px, py, first_px - 3, ui.ruler_ctrl_y1 + 2, GLYPH_IND_FIRST, false)) { c = COL_BLACK; }
      if (hit_ui_glyph(px, py, left_px - 3, ui.ruler_ctrl_y1 + 14, GLYPH_IND_LEFT, false)) { c = COL_BLACK; }
      if (hit_ui_glyph(px, py, right_px - 3, ui.ruler_ctrl_y1 + 14, GLYPH_IND_LEFT, false)) { c = COL_NAVY; }
    }
    return c;
  }

  // --- LAYER 8: Status Bar (Collapsed to 1 hit_str8 call!) ---
  if ((state.ui_flags & UI_SHOW_STATUS) != 0u && py >= ui.status_y0 && py < ui.status_y1) {
    if (py == ui.status_y0) { return COL_BLACK; }
    var c = COL_GRAY;
    let sy = ui.status_y0 + 4;
    let sx_ext = w_scr - 165;
    let sx_ovr = w_scr - 120;
    let sx_cap = w_scr - 75;
    if (px == sx_ext - 6 || px == sx_ovr - 6 || px == sx_cap - 6) { return COL_DKGRAY; }

    var st_x = 12; var st_bold = false; var st_fg = COL_BLACK;
    var st0 = 0u; var st1 = 0u; var st2 = 0u; var st3 = 0u;
    var st4 = 0u; var st5 = 0u; var st6 = 0u; var st7 = 0u;

    if (px >= sx_ext - 2) {
      if (px < sx_ovr - 6) {
        st_x = sx_ext; st_fg = select(COL_DKGRAY, COL_BLACK, (state.ui_flags & UI_EXTEND) != 0u);
        st0=0x545845u; st1=0x0u; st2=0x0u; st3=0x0u; st4=0x0u; st5=0x0u; st6=0x0u; st7=0x0u;
      } else if (px < sx_cap - 6) {
        st_x = sx_ovr; st_fg = select(COL_DKGRAY, COL_BLACK, (state.ui_flags & UI_OVERTYPE) != 0u);
        st0=0x52564fu; st1=0x0u; st2=0x0u; st3=0x0u; st4=0x0u; st5=0x0u; st6=0x0u; st7=0x0u;
      } else {
        st_x = sx_cap; st_fg = select(COL_DKGRAY, COL_BLACK, (state.ui_flags & UI_CAPS) != 0u);
        st0=0x53504143u; st1=0x0u; st2=0x0u; st3=0x0u; st4=0x0u; st5=0x0u; st6=0x0u; st7=0x0u;
      }
    } else if (state.status_msg_code != STATUS_NONE) {
      st_x = 12; st_bold = true; st_fg = COL_NAVY;
      switch (state.status_msg_code) {
        case 1u:  { st0=0x65766153u; st1=0x6f742064u; st2=0x55504720u; st3=0x72697620u; st4=0x6c617574u; st5=0x73696420u; st6=0x2e6bu; st7=0x0u; }
        case 2u:  { st0=0x6e65704fu; st1=0x64206465u; st2=0x6d75636fu; st3=0x20746e65u; st4=0x4d206e69u; st5=0x77204944u; st6=0x6f646e69u; st7=0x2e77u; }
        case 3u:  { st0=0x61657243u; st1=0x20646574u; st2=0x2077656eu; st3=0x2049444du; st4=0x75636f64u; st5=0x746e656du; st6=0x2eu; st7=0x0u; }
        case 4u:  { st0=0x72616553u; st1=0x74206863u; st2=0x20747865u; st3=0x20746f6eu; st4=0x6e756f66u; st5=0x2e64u; st6=0x0u; st7=0x0u; }
        case 5u:  { st0=0x6c706552u; st1=0x64656361u; st2=0x63636f20u; st3=0x65727275u; st4=0x7365636eu; st5=0x2eu; st6=0x0u; st7=0x0u; }
        case 6u:  { st0=0x69706f43u; st1=0x73206465u; st2=0x63656c65u; st3=0x6e6f6974u; st4=0x206f7420u; st5=0x20555047u; st6=0x70696c63u; st7=0x2eu; }
        case 7u:  { st0=0x20747543u; st1=0x656c6573u; st2=0x6f697463u; st3=0x6f74206eu; st4=0x55504720u; st5=0x696c6320u; st6=0x2e70u; st7=0x0u; }
        case 8u:  { st0=0x74736150u; st1=0x66206465u; st2=0x206d6f72u; st3=0x20555047u; st4=0x70696c63u; st5=0x72616f62u; st6=0x2e64u; st7=0x0u; }
        case 9u:  { st0=0x6f646e55u; st1=0x6d6f6320u; st2=0x74656c70u; st3=0x2e65u; st4=0x0u; st5=0x0u; st6=0x0u; st7=0x0u; }
        case 10u: { st0=0x6f646552u; st1=0x6d6f6320u; st2=0x74656c70u; st3=0x2e65u; st4=0x0u; st5=0x0u; st6=0x0u; st7=0x0u; }
        case 11u: { st0=0x7263614du; st1=0x7865206fu; st2=0x74756365u; st3=0x6f206465u; st4=0x5047206eu; st5=0x2e55u; st6=0x0u; st7=0x0u; }
        case 12u: { st0=0x656e6547u; st1=0x65746172u; st2=0x44502064u; st3=0x2e312046u; st4=0x6e6f2034u; st5=0x55504720u; st6=0x2eu; st7=0x0u; }
        case 13u: { st0=0x20555047u; st1=0x74726976u; st2=0x206c6175u; st3=0x6b736964u; st4=0x6c756620u; st5=0x3828206cu; st6=0x78616d20u; st7=0x2e29u; }
        case 14u: { st0=0x2078614du; st1=0x444d2034u; st2=0x69772049u; st3=0x776f646eu; st4=0x706f2073u; st5=0x2e6e65u; st6=0x0u; st7=0x0u; }
        case 15u: { st0=0x736f6c43u; st1=0x64206465u; st2=0x6d75636fu; st3=0x20746e65u; st4=0x646e6977u; st5=0x2e776fu; st6=0x0u; st7=0x0u; }
        default: {}
      }
    } else if (has_win) {
      let cw = state.wins[aw];
      if (hit_uint(px, py, 30, sy, max(cw.caret_page, 1u), false)) { return COL_BLACK; }
      if (hit_uint(px, py, 94, sy, max(cw.caret_page, 1u), false)) { return COL_BLACK; }
      if (hit_uint(px, py, 114, sy, max(cw.total_pages, 1u), false)) { return COL_BLACK; }
      if (hit_uint(px, py, 166, sy, cw.caret_line + 1u, false)) { return COL_BLACK; }
      if (hit_uint(px, py, 222, sy, cw.caret_col + 1u, false)) { return COL_BLACK; }
      if (hit_uint(px, py, 308, sy, cw.word_count, false)) { return COL_BLACK; }
      if (px < 30) { st_x = 12; st0=0x6750u; st1=0x0u; st2=0x0u; st3=0x0u; st4=0x0u; st5=0x0u; st6=0x0u; st7=0x0u; }
      else if (px >= 52 && px < 94) { st_x = 54; st0=0x20636553u; st1=0x31u; st2=0x0u; st3=0x0u; st4=0x0u; st5=0x0u; st6=0x0u; st7=0x0u; }
      else if (px >= 104 && px < 114) { st_x = 106; st0=0x2fu; st1=0x0u; st2=0x0u; st3=0x0u; st4=0x0u; st5=0x0u; st6=0x0u; st7=0x0u; }
      else if (px >= 146 && px < 166) { st_x = 148; st0=0x6e4cu; st1=0x0u; st2=0x0u; st3=0x0u; st4=0x0u; st5=0x0u; st6=0x0u; st7=0x0u; }
      else if (px >= 196 && px < 222) { st_x = 198; st0=0x6c6f43u; st1=0x0u; st2=0x0u; st3=0x0u; st4=0x0u; st5=0x0u; st6=0x0u; st7=0x0u; }
      else if (px >= 262 && px < 308) { st_x = 264; st0=0x64726f57u; st1=0x3a73u; st2=0x0u; st3=0x0u; st4=0x0u; st5=0x0u; st6=0x0u; st7=0x0u; }
    } else {
      st_x = 12; st_fg = COL_DKGRAY;
      st0=0x64206f4eu; st1=0x6d75636fu; st2=0x20746e65u; st3=0x6e65706fu; st4=0x74432820u; st5=0x4e2b6c72u; st6=0x77654e20u; st7=0x29u;
    }
    if (st0 != 0u && hit_str8(px, py, st_x, sy, st_bold, -1, st0, st1, st2, st3, st4, st5, st6, st7)) { c = st_fg; }
    return c;
  }

  // --- LAYER 9: Multi-Window MDI Workspace (Z-Ordered Overlapping Document Windows!) ---
  var top_wid: i32 = -1;
  var top_z: i32 = -1;
  var top_mr: MdiRects;
  var in_shadow = false;

  for (var wi = 0u; wi < MAX_MDI_WINS; wi++) {
    if (state.wins[wi].used == 0u) { continue; }
    let mr = compute_mdi_rects(state.wins[wi], ui, state.ui_flags);
    if (point_in_rect(px, py, mr.win_x0, mr.win_y0, mr.win_x1, mr.win_y1)) {
      if (i32(state.wins[wi].z_order) >= top_z) {
        top_z = i32(state.wins[wi].z_order);
        top_wid = i32(wi);
        top_mr = mr;
      }
    } else if (mr.has_frame && point_in_rect(px, py, mr.win_x0 + 4, mr.win_y0 + 4, mr.win_x1 + 4, mr.win_y1 + 4)) {
      in_shadow = true;
    }
  }

  if (top_wid >= 0) {
    let wid = u32(top_wid);
    col = render_mdi_window(px, py, wid, top_mr, wid == aw);
  } else {
    col = select(COL_MDI_BG, COL_SHADOW, in_shadow);
  }

  return col;
}

@fragment
fn fs_main(@builtin(position) frag_pos: vec4<f32>) -> @location(0) vec4<f32> {
  let px = i32(frag_pos.x);
  let py = i32(frag_pos.y);
  let col = render_scene(px, py);
  return vec4<f32>(overlay_gpu_cursor(px, py, col), 1.0);
}
