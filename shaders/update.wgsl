// ============================================================================
// Microsoft Word for Windows 1.0 — 100% GPU Shader Implementation
// update.wgsl: Multi-window MDI, movable/resizable document windows, movable
// modal dialogs, authentic 1989 Ribbon + 2-row Ruler, GPU double-click &
// cursor shape classification, undo/redo, clipboard, search/replace, VFS.
// ============================================================================

@group(0) @binding(0) var<uniform> input: InputFrame;
@group(0) @binding(1) var<storage, read_write> state: AppState;
@group(0) @binding(2) var<storage, read_write> docs: DocsBuffer;
@group(0) @binding(3) var<storage, read> layouts: LayoutsBuffer;
@group(0) @binding(4) var<storage, read_write> undo_buf: UndoBuffer;
@group(0) @binding(5) var<storage, read_write> clip_buf: array<CharCell, 16384>;
@group(0) @binding(6) var<storage, read_write> fs_buf: FsBuffer;

// ============================================================================
// MDI Window Helpers
// ============================================================================

fn aw_idx() -> u32 { return min(state.active_win, MAX_MDI_WINS - 1u); }

fn has_open_win() -> bool {
  return state.wins[aw_idx()].used != 0u;
}

fn count_open_wins() -> i32 {
  var c = 0;
  for (var i = 0u; i < MAX_MDI_WINS; i++) {
    if (state.wins[i].used != 0u) { c += 1; }
  }
  return c;
}

fn is_any_win_maximized() -> bool {
  let aw = aw_idx();
  return state.wins[aw].used != 0u && state.wins[aw].win_state == WIN_STATE_MAX;
}

fn bring_mdi_to_front(wid: u32) {
  if (wid >= MAX_MDI_WINS || state.wins[wid].used == 0u) { return; }
  let old_z = state.wins[wid].z_order;
  var has_other = false;
  var max_other_z: u32 = 0u;
  for (var i = 0u; i < MAX_MDI_WINS; i++) {
    if (i != wid && state.wins[i].used != 0u) {
      if (state.wins[i].z_order > old_z) {
        state.wins[i].z_order -= 1u;
      }
      if (!has_other || state.wins[i].z_order > max_other_z) {
        max_other_z = state.wins[i].z_order;
        has_other = true;
      }
    }
  }
  state.wins[wid].z_order = select(0u, max_other_z + 1u, has_other);
  // In Windows 3.0 MDI, if another window was maximized and we activate a non-minimized window, maximize it too
  let prev_aw = aw_idx();
  if (prev_aw != wid && state.wins[prev_aw].used != 0u && state.wins[prev_aw].win_state == WIN_STATE_MAX) {
    if (state.wins[wid].win_state != WIN_STATE_MIN) {
      state.wins[prev_aw].win_state = WIN_STATE_NORMAL;
      state.wins[wid].win_state = WIN_STATE_MAX;
    }
  }
  state.active_win = wid;
}

fn find_free_mdi_slot() -> i32 {
  for (var i = 0u; i < MAX_MDI_WINS; i++) {
    if (state.wins[i].used == 0u) { return i32(i); }
  }
  return -1;
}

fn activate_topmost_win() {
  var best: i32 = -1;
  var best_z: i32 = -1;
  for (var i = 0u; i < MAX_MDI_WINS; i++) {
    if (state.wins[i].used != 0u && i32(state.wins[i].z_order) > best_z) {
      best_z = i32(state.wins[i].z_order);
      best = i32(i);
    }
  }
  if (best >= 0) {
    state.active_win = u32(best);
  }
}

fn cycle_next_mdi_win() {
  let cur = aw_idx();
  for (var step = 1u; step <= MAX_MDI_WINS; step++) {
    let cand = (cur + step) % MAX_MDI_WINS;
    if (state.wins[cand].used != 0u) {
      if (state.wins[cand].win_state == WIN_STATE_MIN) {
        state.wins[cand].win_state = WIN_STATE_NORMAL;
      }
      bring_mdi_to_front(cand);
      return;
    }
  }
}

fn cascade_mdi_wins(ui: UiRects) {
  let mdi_w = max(ui.mdi_x1 - ui.mdi_x0, 320);
  let mdi_h = max(ui.mdi_y1 - ui.mdi_y0, 200);
  let base_w = clamp(mdi_w - 110, 360, 760);
  let base_h = clamp(mdi_h - 80, 220, 480);
  var idx = 0;
  for (var z = 0u; z < MAX_MDI_WINS; z++) {
    for (var i = 0u; i < MAX_MDI_WINS; i++) {
      if (state.wins[i].used != 0u && state.wins[i].z_order == z) {
        state.wins[i].win_state = WIN_STATE_NORMAL;
        state.wins[i].x = 12 + idx * 32;
        state.wins[i].y = 8 + idx * 26;
        state.wins[i].w = base_w;
        state.wins[i].h = base_h;
        state.wins[i].layout_dirty = 1u;
        idx += 1;
      }
    }
  }
}

fn arrange_all_mdi_wins(ui: UiRects) {
  var cnt = 0;
  for (var i = 0u; i < MAX_MDI_WINS; i++) {
    if (state.wins[i].used != 0u && state.wins[i].win_state != WIN_STATE_MIN) { cnt += 1; }
  }
  if (cnt == 0) {
    for (var i = 0u; i < MAX_MDI_WINS; i++) {
      if (state.wins[i].used != 0u) {
        state.wins[i].win_state = WIN_STATE_NORMAL;
        cnt += 1;
      }
    }
  }
  if (cnt == 0) { return; }
  let mdi_w = max(ui.mdi_x1 - ui.mdi_x0, 320);
  let mdi_h = max(ui.mdi_y1 - ui.mdi_y0, 200);
  var k = 0;
  for (var i = 0u; i < MAX_MDI_WINS; i++) {
    if (state.wins[i].used != 0u && state.wins[i].win_state != WIN_STATE_MIN) {
      state.wins[i].win_state = WIN_STATE_NORMAL;
      if (cnt == 1) {
        state.wins[i].x = 0; state.wins[i].y = 0;
        state.wins[i].w = mdi_w; state.wins[i].h = mdi_h;
      } else if (cnt == 2) {
        // Side-by-side if wide, else stacked
        if (mdi_w >= 760) {
          let hw = mdi_w / 2;
          state.wins[i].x = k * hw; state.wins[i].y = 0;
          state.wins[i].w = select(hw, mdi_w - hw, k == 1);
          state.wins[i].h = mdi_h;
        } else {
          let hh = mdi_h / 2;
          state.wins[i].x = 0; state.wins[i].y = k * hh;
          state.wins[i].w = mdi_w;
          state.wins[i].h = select(hh, mdi_h - hh, k == 1);
        }
      } else {
        // 2x2 grid for 3-4 windows
        let hw = mdi_w / 2;
        let hh = mdi_h / 2;
        let col = k % 2;
        let row = k / 2;
        state.wins[i].x = col * hw;
        state.wins[i].y = row * hh;
        state.wins[i].w = select(hw, mdi_w - hw, col == 1);
        state.wins[i].h = select(hh, mdi_h - hh, row == 1);
      }
      state.wins[i].layout_dirty = 1u;
      k += 1;
    }
  }
}

// Hit-test resize border on a restored MDI window: returns EDGE_* bitmask
fn hit_test_mdi_resize(mx: i32, my: i32, mr: MdiRects) -> i32 {
  if (!mr.has_frame) { return 0; }
  if (!point_in_rect(mx, my, mr.win_x0 - 2, mr.win_y0 - 2, mr.win_x1 + 2, mr.win_y1 + 2)) { return 0; }
  let in_inner = point_in_rect(mx, my, mr.win_x0 + 5, mr.win_y0 + 5, mr.win_x1 - 5, mr.win_y1 - 5);
  if (in_inner) { return 0; }
  var edge = 0;
  if (mx < mr.win_x0 + 14) { edge |= EDGE_LEFT; }
  if (mx >= mr.win_x1 - 14) { edge |= EDGE_RIGHT; }
  if (my < mr.win_y0 + 14) { edge |= EDGE_TOP; }
  if (my >= mr.win_y1 - 14) { edge |= EDGE_BOTTOM; }
  // On non-corner edge strips, restrict strictly to the 5px edge
  if (mx >= mr.win_x0 + 5 && mx < mr.win_x1 - 5) { edge &= ~(EDGE_LEFT | EDGE_RIGHT); }
  if (my >= mr.win_y0 + 5 && my < mr.win_y1 - 5) { edge &= ~(EDGE_TOP | EDGE_BOTTOM); }
  return edge;
}

// Find topmost MDI window containing (mx, my), returning -1 if none
fn find_mdi_at(mx: i32, my: i32, ui: UiRects) -> i32 {
  var best: i32 = -1;
  var best_z: i32 = -1;
  for (var i = 0u; i < MAX_MDI_WINS; i++) {
    if (state.wins[i].used == 0u) { continue; }
    let mr = compute_mdi_rects(state.wins[i], ui, state.ui_flags);
    if (point_in_rect(mx, my, mr.win_x0, mr.win_y0, mr.win_x1, mr.win_y1)) {
      if (i32(state.wins[i].z_order) >= best_z) {
        best_z = i32(state.wins[i].z_order);
        best = i32(i);
      }
    }
  }
  return best;
}

// ============================================================================
// Active Document Editing Helpers
// ============================================================================

fn sel_min() -> u32 {
  let aw = aw_idx();
  return min(state.wins[aw].cursor, state.wins[aw].sel_anchor);
}
fn sel_max() -> u32 {
  let aw = aw_idx();
  return max(state.wins[aw].cursor, state.wins[aw].sel_anchor);
}
fn has_sel() -> bool {
  let aw = aw_idx();
  return state.wins[aw].cursor != state.wins[aw].sel_anchor;
}

fn set_status(code: u32, arg: u32) {
  state.status_msg_code = code;
  state.status_msg_arg = arg;
  state.status_msg_until = state.time_ms + 3000u;
}

fn sync_cur_fmt_from_cursor() {
  let aw = aw_idx();
  if (state.wins[aw].used == 0u) { return; }
  let dlen = state.wins[aw].doc_len;
  if (dlen == 0u) { return; }
  var idx = state.wins[aw].cursor;
  if (idx >= dlen) {
    idx = dlen - 1u;
  } else if (idx > 0u && cell_char(docs.wins[aw].cells[idx].ch_style) == 10u) {
    let prev = docs.wins[aw].cells[idx - 1u];
    if (cell_char(prev.ch_style) != 10u) {
      idx = idx - 1u;
    }
  }
  let c = docs.wins[aw].cells[idx];
  state.wins[aw].cur_ch_style = c.ch_style & ~0xFFu;
  state.wins[aw].cur_para_fmt = c.para_fmt;
}

fn push_undo() {
  let aw = aw_idx();
  if (state.wins[aw].used == 0u) { return; }
  let slot = (state.undo_head + state.undo_pos) % UNDO_SLOTS;
  undo_buf.slots[slot].win_idx = aw;
  undo_buf.slots[slot].doc_len = state.wins[aw].doc_len;
  undo_buf.slots[slot].cursor = state.wins[aw].cursor;
  undo_buf.slots[slot].sel_anchor = state.wins[aw].sel_anchor;
  undo_buf.slots[slot].cur_ch_style = state.wins[aw].cur_ch_style;
  undo_buf.slots[slot].cur_para_fmt = state.wins[aw].cur_para_fmt;
  undo_buf.slots[slot].tab_count = state.wins[aw].tab_count;
  for (var t = 0u; t < 16u; t++) {
    undo_buf.slots[slot].tab_stops[t] = state.wins[aw].tab_stops[t];
  }
  for (var i = 0u; i < state.wins[aw].doc_len; i++) {
    undo_buf.slots[slot].cells[i] = docs.wins[aw].cells[i];
  }
  if (state.undo_pos + 1u < UNDO_SLOTS) {
    state.undo_pos += 1u;
    state.undo_count = state.undo_pos;
  } else {
    state.undo_head = (state.undo_head + 1u) % UNDO_SLOTS;
    state.undo_count = UNDO_SLOTS - 1u;
  }
}

fn do_undo() {
  let aw = aw_idx();
  if (state.undo_pos == 0u || state.wins[aw].used == 0u) { return; }
  // Save current state at undo_pos for Redo
  let redo_slot = (state.undo_head + state.undo_pos) % UNDO_SLOTS;
  undo_buf.slots[redo_slot].win_idx = aw;
  undo_buf.slots[redo_slot].doc_len = state.wins[aw].doc_len;
  undo_buf.slots[redo_slot].cursor = state.wins[aw].cursor;
  undo_buf.slots[redo_slot].sel_anchor = state.wins[aw].sel_anchor;
  undo_buf.slots[redo_slot].cur_ch_style = state.wins[aw].cur_ch_style;
  undo_buf.slots[redo_slot].cur_para_fmt = state.wins[aw].cur_para_fmt;
  undo_buf.slots[redo_slot].tab_count = state.wins[aw].tab_count;
  for (var t = 0u; t < 16u; t++) {
    undo_buf.slots[redo_slot].tab_stops[t] = state.wins[aw].tab_stops[t];
  }
  for (var i = 0u; i < state.wins[aw].doc_len; i++) {
    undo_buf.slots[redo_slot].cells[i] = docs.wins[aw].cells[i];
  }
  if (state.undo_count < state.undo_pos + 1u) {
    state.undo_count = state.undo_pos + 1u;
  }

  state.undo_pos -= 1u;
  let slot = (state.undo_head + state.undo_pos) % UNDO_SLOTS;
  let tw = min(undo_buf.slots[slot].win_idx, MAX_MDI_WINS - 1u);
  if (state.wins[tw].used == 0u) { return; }
  bring_mdi_to_front(tw);
  let dlen = min(undo_buf.slots[slot].doc_len, MAX_DOC_CHARS);
  for (var i = 0u; i < dlen; i++) {
    docs.wins[tw].cells[i] = undo_buf.slots[slot].cells[i];
  }
  state.wins[tw].doc_len = dlen;
  state.wins[tw].cursor = min(undo_buf.slots[slot].cursor, dlen);
  state.wins[tw].sel_anchor = min(undo_buf.slots[slot].sel_anchor, dlen);
  state.wins[tw].cur_ch_style = undo_buf.slots[slot].cur_ch_style;
  state.wins[tw].cur_para_fmt = undo_buf.slots[slot].cur_para_fmt;
  state.wins[tw].tab_count = undo_buf.slots[slot].tab_count;
  for (var t = 0u; t < 16u; t++) {
    state.wins[tw].tab_stops[t] = undo_buf.slots[slot].tab_stops[t];
  }
  state.wins[tw].dirty = 1u;
  state.wins[tw].layout_dirty = 2u;
  set_status(STATUS_UNDONE, 0u);
}

fn do_redo() {
  if (state.undo_pos + 1u >= state.undo_count) { return; }
  state.undo_pos += 1u;
  let slot = (state.undo_head + state.undo_pos) % UNDO_SLOTS;
  let tw = min(undo_buf.slots[slot].win_idx, MAX_MDI_WINS - 1u);
  if (state.wins[tw].used == 0u) { return; }
  bring_mdi_to_front(tw);
  let dlen = min(undo_buf.slots[slot].doc_len, MAX_DOC_CHARS);
  for (var i = 0u; i < dlen; i++) {
    docs.wins[tw].cells[i] = undo_buf.slots[slot].cells[i];
  }
  state.wins[tw].doc_len = dlen;
  state.wins[tw].cursor = min(undo_buf.slots[slot].cursor, dlen);
  state.wins[tw].sel_anchor = min(undo_buf.slots[slot].sel_anchor, dlen);
  state.wins[tw].cur_ch_style = undo_buf.slots[slot].cur_ch_style;
  state.wins[tw].cur_para_fmt = undo_buf.slots[slot].cur_para_fmt;
  state.wins[tw].tab_count = undo_buf.slots[slot].tab_count;
  for (var t = 0u; t < 16u; t++) {
    state.wins[tw].tab_stops[t] = undo_buf.slots[slot].tab_stops[t];
  }
  state.wins[tw].dirty = 1u;
  state.wins[tw].layout_dirty = 2u;
  set_status(STATUS_REDONE, 0u);
}

fn delete_range(start: u32, end: u32) {
  let aw = aw_idx();
  let dlen = state.wins[aw].doc_len;
  let s = min(start, dlen);
  let e = min(end, dlen);
  if (e <= s) { return; }
  let count = e - s;
  for (var i = s; i + count < dlen; i++) {
    docs.wins[aw].cells[i] = docs.wins[aw].cells[i + count];
  }
  state.wins[aw].doc_len = dlen - count;
  state.wins[aw].cursor = s;
  state.wins[aw].sel_anchor = s;
  state.wins[aw].caret_affinity_end = 0u;
  state.wins[aw].dirty = 1u;
  state.wins[aw].layout_dirty = 2u;
}

fn insert_cell_at(pos: u32, cell: CharCell) {
  let aw = aw_idx();
  let dlen = state.wins[aw].doc_len;
  if (dlen >= MAX_DOC_CHARS - 1u) { return; }
  let p = min(pos, dlen);
  var i = dlen;
  while (i > p) {
    docs.wins[aw].cells[i] = docs.wins[aw].cells[i - 1u];
    i -= 1u;
  }
  docs.wins[aw].cells[p] = cell;
  state.wins[aw].doc_len = dlen + 1u;
  state.wins[aw].cursor = p + 1u;
  state.wins[aw].sel_anchor = p + 1u;
  state.wins[aw].caret_affinity_end = 0u;
  state.wins[aw].dirty = 1u;
  state.wins[aw].layout_dirty = 2u;
}

fn para_start_of(pos: u32) -> u32 {
  let aw = aw_idx();
  var p = min(pos, state.wins[aw].doc_len);
  while (p > 0u) {
    let ch = cell_char(docs.wins[aw].cells[p - 1u].ch_style);
    if (ch == 10u || ch == 12u) { break; }
    p -= 1u;
  }
  return p;
}

fn para_end_of(pos: u32) -> u32 {
  let aw = aw_idx();
  let dlen = state.wins[aw].doc_len;
  var p = min(pos, dlen);
  while (p < dlen) {
    let ch = cell_char(docs.wins[aw].cells[p].ch_style);
    p += 1u;
    if (ch == 10u || ch == 12u) { break; }
  }
  return p;
}

// Fixed paragraph selection range: excludes next paragraph when selection ends right after \n!
fn selected_para_range() -> vec2<u32> {
  let s0 = para_start_of(sel_min());
  var end_anchor = sel_max();
  if (has_sel() && end_anchor > sel_min()) {
    end_anchor -= 1u;
  }
  let s1 = para_end_of(end_anchor);
  return vec2<u32>(s0, s1);
}

fn apply_ch_flag_toggle(flag_bit: u32) {
  let aw = aw_idx();
  if (state.wins[aw].used == 0u) { return; }
  let ul_mask = CH_UNDERLINE | CH_WORD_UNDERLINE | CH_DBL_UNDERLINE;
  if (has_sel()) {
    push_undo();
    let s = sel_min();
    let e = sel_max();
    var all_set = true;
    for (var i = s; i < e; i++) {
      if ((docs.wins[aw].cells[i].ch_style & flag_bit) == 0u) {
        all_set = false;
        break;
      }
    }
    for (var i = s; i < e; i++) {
      var cs = docs.wins[aw].cells[i].ch_style;
      if (all_set) {
        cs = cs & ~flag_bit;
      } else {
        if ((flag_bit & ul_mask) != 0u) { cs = cs & ~ul_mask; }
        if (flag_bit == CH_SUPER) { cs = cs & ~CH_SUB; }
        if (flag_bit == CH_SUB) { cs = cs & ~CH_SUPER; }
        cs = cs | flag_bit;
      }
      docs.wins[aw].cells[i].ch_style = cs;
    }
    state.wins[aw].dirty = 1u;
    state.wins[aw].layout_dirty = 1u;
    sync_cur_fmt_from_cursor();
  } else {
    if ((state.wins[aw].cur_ch_style & flag_bit) != 0u) {
      state.wins[aw].cur_ch_style &= ~flag_bit;
    } else {
      if ((flag_bit & ul_mask) != 0u) { state.wins[aw].cur_ch_style &= ~ul_mask; }
      if (flag_bit == CH_SUPER) { state.wins[aw].cur_ch_style &= ~CH_SUB; }
      if (flag_bit == CH_SUB) { state.wins[aw].cur_ch_style &= ~CH_SUPER; }
      state.wins[aw].cur_ch_style |= flag_bit;
    }
  }
}

fn apply_font_change(font_id: u32) {
  let aw = aw_idx();
  if (state.wins[aw].used == 0u) { return; }
  state.wins[aw].cur_ch_style = set_cell_font(state.wins[aw].cur_ch_style, font_id);
  if (has_sel()) {
    push_undo();
    let s = sel_min();
    let e = sel_max();
    for (var i = s; i < e; i++) {
      docs.wins[aw].cells[i].ch_style = set_cell_font(docs.wins[aw].cells[i].ch_style, font_id);
    }
    state.wins[aw].dirty = 1u;
    state.wins[aw].layout_dirty = 1u;
  }
}

fn apply_size_change(size_idx: u32) {
  let aw = aw_idx();
  if (state.wins[aw].used == 0u) { return; }
  state.wins[aw].cur_ch_style = set_cell_size_idx(state.wins[aw].cur_ch_style, size_idx);
  if (has_sel()) {
    push_undo();
    let s = sel_min();
    let e = sel_max();
    for (var i = s; i < e; i++) {
      docs.wins[aw].cells[i].ch_style = set_cell_size_idx(docs.wins[aw].cells[i].ch_style, size_idx);
    }
    state.wins[aw].dirty = 1u;
    state.wins[aw].layout_dirty = 1u;
  }
}

fn apply_para_align(al: u32) {
  let aw = aw_idx();
  if (state.wins[aw].used == 0u) { return; }
  push_undo();
  let pr = selected_para_range();
  for (var i = pr.x; i < pr.y; i++) {
    docs.wins[aw].cells[i].para_fmt = set_para_align(docs.wins[aw].cells[i].para_fmt, al);
  }
  state.wins[aw].cur_para_fmt = set_para_align(state.wins[aw].cur_para_fmt, al);
  state.wins[aw].dirty = 1u;
  state.wins[aw].layout_dirty = 1u;
}

fn apply_para_spacing(sp: u32) {
  let aw = aw_idx();
  if (state.wins[aw].used == 0u) { return; }
  push_undo();
  let pr = selected_para_range();
  for (var i = pr.x; i < pr.y; i++) {
    docs.wins[aw].cells[i].para_fmt = set_para_spacing(docs.wins[aw].cells[i].para_fmt, sp);
  }
  state.wins[aw].cur_para_fmt = set_para_spacing(state.wins[aw].cur_para_fmt, sp);
  state.wins[aw].dirty = 1u;
  state.wins[aw].layout_dirty = 1u;
}

fn apply_para_space_before(open_on: bool) {
  let aw = aw_idx();
  if (state.wins[aw].used == 0u) { return; }
  push_undo();
  let pr = selected_para_range();
  for (var i = pr.x; i < pr.y; i++) {
    docs.wins[aw].cells[i].para_fmt = set_para_space_before(docs.wins[aw].cells[i].para_fmt, open_on);
  }
  state.wins[aw].cur_para_fmt = set_para_space_before(state.wins[aw].cur_para_fmt, open_on);
  state.wins[aw].dirty = 1u;
  state.wins[aw].layout_dirty = 1u;
}

fn apply_para_indents_no_undo(left_e: u32, first_rel_e: i32, right_e: u32) {
  let aw = aw_idx();
  let pr = selected_para_range();
  for (var i = pr.x; i < pr.y; i++) {
    var pf = docs.wins[aw].cells[i].para_fmt;
    pf = set_para_left_e(pf, left_e);
    pf = set_para_first_rel_e(pf, first_rel_e);
    pf = set_para_right_e(pf, right_e);
    docs.wins[aw].cells[i].para_fmt = pf;
  }
  var cpf = state.wins[aw].cur_para_fmt;
  cpf = set_para_left_e(cpf, left_e);
  cpf = set_para_first_rel_e(cpf, first_rel_e);
  cpf = set_para_right_e(cpf, right_e);
  state.wins[aw].cur_para_fmt = cpf;
  state.wins[aw].dirty = 1u;
  state.wins[aw].layout_dirty = 1u;
}

fn apply_style_preset(style_id: u32) {
  let aw = aw_idx();
  if (state.wins[aw].used == 0u) { return; }
  push_undo();
  let ch_fmt = default_style_ch(style_id);
  let pr = selected_para_range();
  for (var i = pr.x; i < pr.y; i++) {
    let ch = cell_char(docs.wins[aw].cells[i].ch_style);
    docs.wins[aw].cells[i].ch_style = ch_fmt | ch;
    docs.wins[aw].cells[i].para_fmt = set_para_style(docs.wins[aw].cells[i].para_fmt, style_id);
  }
  state.wins[aw].cur_ch_style = ch_fmt;
  state.wins[aw].cur_para_fmt = set_para_style(state.wins[aw].cur_para_fmt, style_id);
  state.wins[aw].dirty = 1u;
  state.wins[aw].layout_dirty = 1u;
}

fn do_copy() {
  let aw = aw_idx();
  if (!has_sel() || state.wins[aw].used == 0u) { return; }
  let s = sel_min();
  let e = sel_max();
  let n = min(e - s, MAX_DOC_CHARS);
  for (var i = 0u; i < n; i++) {
    clip_buf[i] = docs.wins[aw].cells[s + i];
  }
  state.clip_len = n;
  set_status(STATUS_COPIED, n);
}

fn do_cut() {
  if (!has_sel() || !has_open_win()) { return; }
  do_copy();
  push_undo();
  delete_range(sel_min(), sel_max());
  set_status(STATUS_CUT, state.clip_len);
}

fn do_paste() {
  let aw = aw_idx();
  if (state.clip_len == 0u || state.wins[aw].used == 0u) { return; }
  let del_n = select(0u, sel_max() - sel_min(), has_sel());
  let avail = MAX_DOC_CHARS - 1u - (state.wins[aw].doc_len - del_n);
  if (avail == 0u) { return; }
  push_undo();
  if (has_sel()) {
    delete_range(sel_min(), sel_max());
  }
  let p = state.wins[aw].cursor;
  let dlen = state.wins[aw].doc_len;
  let n = min(state.clip_len, MAX_DOC_CHARS - 1u - dlen);
  if (n == 0u) { return; }
  var i = dlen;
  while (i > p) {
    docs.wins[aw].cells[i + n - 1u] = docs.wins[aw].cells[i - 1u];
    i -= 1u;
  }
  for (var k = 0u; k < n; k++) {
    docs.wins[aw].cells[p + k] = clip_buf[k];
  }
  state.wins[aw].doc_len = dlen + n;
  state.wins[aw].cursor = p + n;
  state.wins[aw].sel_anchor = p + n;
  state.wins[aw].dirty = 1u;
  state.wins[aw].layout_dirty = 2u;
  sync_cur_fmt_from_cursor();
  set_status(STATUS_PASTED, n);
}

// ============================================================================
// GPU Virtual Filesystem + Multi-Window Open / New / Save / Close
// ============================================================================

fn fs_open_in_mdi(slot: u32) {
  if (slot >= FS_MAX_FILES || fs_buf.files[slot].used == 0u) { return; }
  // If already open in an MDI window, just focus & restore it!
  for (var w = 0u; w < MAX_MDI_WINS; w++) {
    if (state.wins[w].used != 0u && state.wins[w].fs_slot == i32(slot)) {
      if (state.wins[w].win_state == WIN_STATE_MIN) {
        state.wins[w].win_state = WIN_STATE_NORMAL;
      }
      bring_mdi_to_front(w);
      set_status(STATUS_OPENED, slot);
      return;
    }
  }
  let free_w = find_free_mdi_slot();
  if (free_w < 0) {
    set_status(STATUS_MAX_WINS, MAX_MDI_WINS);
    return;
  }
  let wid = u32(free_w);
  let dlen = min(fs_buf.files[slot].doc_len, MAX_DOC_CHARS);
  for (var i = 0u; i < dlen; i++) {
    docs.wins[wid].cells[i] = fs_buf.files[slot].cells[i];
  }
  let n_open = count_open_wins();
  let was_max = is_any_win_maximized();
  state.wins[wid].used = 1u;
  state.wins[wid].win_state = select(WIN_STATE_NORMAL, WIN_STATE_MAX, was_max);
  state.wins[wid].z_order = u32(n_open);
  state.wins[wid].dirty = 0u;
  state.wins[wid].x = 18 + n_open * 28;
  state.wins[wid].y = 12 + n_open * 24;
  state.wins[wid].w = 760;
  state.wins[wid].h = 460;
  state.wins[wid].min_x = 12 + i32(wid) * 86;
  state.wins[wid].min_y = 420;
  state.wins[wid].scroll_x = 0;
  state.wins[wid].scroll_y = 0;
  state.wins[wid].doc_len = dlen;
  state.wins[wid].cursor = 0u;
  state.wins[wid].sel_anchor = 0u;
  state.wins[wid].desired_x = -1;
  state.wins[wid].cur_ch_style = select(pack_ch_style(0u, 0u, FONT_TMS_RMN, 0u), docs.wins[wid].cells[0].ch_style & ~0xFFu, dlen > 0u);
  state.wins[wid].cur_para_fmt = select(pack_para_fmt(STYLE_NORMAL, ALIGN_LEFT, SPACE_SINGLE, 0u, 0, 0u), docs.wins[wid].cells[0].para_fmt, dlen > 0u);
  state.wins[wid].layout_dirty = 1u;
  state.wins[wid].view_mode = VIEW_NORMAL;
  state.wins[wid].tab_count = 3u;
  state.wins[wid].tab_stops[0] = 12u;
  state.wins[wid].tab_stops[1] = 24u;
  state.wins[wid].tab_stops[2] = 36u;
  state.wins[wid].filename_len = fs_buf.files[slot].name_len;
  state.wins[wid].fs_slot = i32(slot);
  state.wins[wid].caret_affinity_end = 0u;
  for (var i = 0u; i < 32u; i++) {
    state.wins[wid].filename[i] = fs_buf.files[slot].name[i];
  }
  bring_mdi_to_front(wid);
  set_status(STATUS_OPENED, slot);
}

fn names_equal_ci(a_len: u32, slot: u32) -> bool {
  if (fs_buf.files[slot].used == 0u || fs_buf.files[slot].name_len != a_len) { return false; }
  for (var i = 0u; i < a_len; i++) {
    if (to_upper_ascii(state.save_name[i]) != to_upper_ascii(fs_buf.files[slot].name[i])) {
      return false;
    }
  }
  return true;
}

fn fs_save_win_as_save_name(wid: u32) -> bool {
  if (state.save_name_len == 0u || state.wins[wid].used == 0u) { return false; }
  var target_slot: i32 = -1;
  for (var i = 0u; i < FS_MAX_FILES; i++) {
    if (names_equal_ci(state.save_name_len, i)) {
      target_slot = i32(i);
      break;
    }
  }
  if (target_slot < 0) {
    for (var i = 0u; i < FS_MAX_FILES; i++) {
      if (fs_buf.files[i].used == 0u) {
        target_slot = i32(i);
        break;
      }
    }
  }
  if (target_slot < 0) {
    set_status(STATUS_FS_FULL, 0u);
    return false;
  }
  let s = u32(target_slot);
  fs_buf.files[s].used = 1u;
  fs_buf.files[s].name_len = state.save_name_len;
  fs_buf.files[s].doc_len = state.wins[wid].doc_len;
  for (var i = 0u; i < 32u; i++) {
    let ch = select(0u, to_upper_ascii(state.save_name[i]), i < state.save_name_len);
    fs_buf.files[s].name[i] = ch;
    state.wins[wid].filename[i] = ch;
  }
  state.wins[wid].filename_len = state.save_name_len;
  state.wins[wid].fs_slot = i32(s);
  for (var i = 0u; i < state.wins[wid].doc_len; i++) {
    fs_buf.files[s].cells[i] = docs.wins[wid].cells[i];
  }
  state.wins[wid].dirty = 0u;
  set_status(STATUS_SAVED, s);
  return true;
}

fn fs_save_win(wid: u32) -> bool {
  if (state.wins[wid].used == 0u) { return false; }
  state.save_name_len = state.wins[wid].filename_len;
  for (var i = 0u; i < 32u; i++) {
    state.save_name[i] = state.wins[wid].filename[i];
  }
  return fs_save_win_as_save_name(wid);
}

fn create_new_mdi_doc() {
  let free_w = find_free_mdi_slot();
  if (free_w < 0) {
    set_status(STATUS_MAX_WINS, MAX_MDI_WINS);
    return;
  }
  let wid = u32(free_w);
  let n_open = count_open_wins();
  let was_max = is_any_win_maximized();
  state.wins[wid].used = 1u;
  state.wins[wid].win_state = select(WIN_STATE_NORMAL, WIN_STATE_MAX, was_max);
  state.wins[wid].z_order = u32(n_open);
  state.wins[wid].dirty = 0u;
  state.wins[wid].x = 22 + n_open * 28;
  state.wins[wid].y = 14 + n_open * 24;
  state.wins[wid].w = 740;
  state.wins[wid].h = 440;
  state.wins[wid].min_x = 12 + i32(wid) * 86;
  state.wins[wid].min_y = 420;
  state.wins[wid].scroll_x = 0;
  state.wins[wid].scroll_y = 0;
  state.wins[wid].doc_len = 0u;
  state.wins[wid].cursor = 0u;
  state.wins[wid].sel_anchor = 0u;
  state.wins[wid].desired_x = -1;
  state.wins[wid].cur_ch_style = pack_ch_style(0u, 0u, FONT_TMS_RMN, 0u);
  state.wins[wid].cur_para_fmt = pack_para_fmt(STYLE_NORMAL, ALIGN_LEFT, SPACE_SINGLE, 0u, 0, 0u);
  state.wins[wid].layout_dirty = 1u;
  state.wins[wid].view_mode = VIEW_NORMAL;
  state.wins[wid].tab_count = 3u;
  state.wins[wid].tab_stops[0] = 12u;
  state.wins[wid].tab_stops[1] = 24u;
  state.wins[wid].tab_stops[2] = 36u;
  state.wins[wid].fs_slot = -1;
  state.wins[wid].caret_affinity_end = 0u;

  state.new_doc_counter += 1u;
  let num = state.new_doc_counter;
  state.wins[wid].filename[0] = 68u;  // D
  state.wins[wid].filename[1] = 79u;  // O
  state.wins[wid].filename[2] = 67u;  // C
  state.wins[wid].filename[3] = 85u;  // U
  state.wins[wid].filename[4] = 77u;  // M
  state.wins[wid].filename[5] = 69u;  // E
  state.wins[wid].filename[6] = 78u;  // N
  state.wins[wid].filename[7] = 84u;  // T
  var nl = 8u;
  if (num >= 10u) {
    state.wins[wid].filename[nl] = 48u + ((num / 10u) % 10u); nl += 1u;
  }
  state.wins[wid].filename[nl] = 48u + (num % 10u); nl += 1u;
  state.wins[wid].filename_len = nl;

  bring_mdi_to_front(wid);
  set_status(STATUS_NEW_DOC, num);
}

fn force_close_mdi_win(wid: u32) {
  if (wid >= MAX_MDI_WINS || state.wins[wid].used == 0u) { return; }
  let old_z = state.wins[wid].z_order;
  state.wins[wid].used = 0u;
  state.wins[wid].dirty = 0u;
  for (var i = 0u; i < MAX_MDI_WINS; i++) {
    if (state.wins[i].used != 0u && state.wins[i].z_order > old_z) {
      state.wins[i].z_order -= 1u;
    }
  }
  activate_topmost_win();
  set_status(STATUS_CLOSED, 0u);
}

fn request_close_mdi_win(wid: u32) {
  if (wid >= MAX_MDI_WINS || state.wins[wid].used == 0u) { return; }
  if (state.wins[wid].dirty != 0u) {
    state.pending_close_win = wid;
    open_dialog(DLG_CONFIRM_CLOSE);
  } else {
    force_close_mdi_win(wid);
  }
}

// ============================================================================
// Find & Replace (Fixed: auto-scroll on match, status not overwritten, capacity guard!)
// ============================================================================

fn find_match_at(pos: u32, match_case: bool) -> bool {
  let aw = aw_idx();
  let flen = state.find_len;
  if (flen == 0u || pos + flen > state.wins[aw].doc_len) { return false; }
  for (var i = 0u; i < flen; i++) {
    var a = cell_char(docs.wins[aw].cells[pos + i].ch_style);
    var b = state.find_text[i];
    if (!match_case) {
      a = to_lower_ascii(a);
      b = to_lower_ascii(b);
    }
    if (a != b) { return false; }
  }
  return true;
}

fn do_find_next(report_not_found: bool) -> bool {
  let aw = aw_idx();
  if (state.find_len == 0u || state.wins[aw].used == 0u) { return false; }
  let match_case = (state.dialog_flags & 1u) != 0u;
  let dlen = state.wins[aw].doc_len;
  let start = sel_max();
  for (var i = start; i + state.find_len <= dlen; i++) {
    if (find_match_at(i, match_case)) {
      state.wins[aw].sel_anchor = i;
      state.wins[aw].cursor = i + state.find_len;
      state.wins[aw].layout_dirty = 2u; // auto-scroll to found text!
      return true;
    }
  }
  for (var i = 0u; i < min(start, dlen); i++) {
    if (find_match_at(i, match_case)) {
      state.wins[aw].sel_anchor = i;
      state.wins[aw].cursor = i + state.find_len;
      state.wins[aw].layout_dirty = 2u;
      return true;
    }
  }
  if (report_not_found) {
    set_status(STATUS_NOT_FOUND, 0u);
  }
  return false;
}

fn do_replace_one() {
  let aw = aw_idx();
  if (state.find_len == 0u || state.wins[aw].used == 0u) { return; }
  let match_case = (state.dialog_flags & 1u) != 0u;
  if (has_sel() && (sel_max() - sel_min() == state.find_len) && find_match_at(sel_min(), match_case)) {
    let s = sel_min();
    // Guard capacity BEFORE deleting!
    if (state.wins[aw].doc_len - state.find_len + state.replace_len >= MAX_DOC_CHARS - 1u) {
      return;
    }
    push_undo();
    let sample_cell = docs.wins[aw].cells[s];
    delete_range(s, s + state.find_len);
    for (var i = 0u; i < state.replace_len; i++) {
      insert_cell_at(s + i, CharCell((sample_cell.ch_style & ~0xFFu) | (state.replace_text[i] & 0xFFu), sample_cell.para_fmt));
    }
    _ = do_find_next(false); // do not overwrite STATUS_REPLACED!
    set_status(STATUS_REPLACED, 1u);
  } else {
    _ = do_find_next(true);
  }
}

fn do_replace_all() {
  let aw = aw_idx();
  if (state.find_len == 0u || state.wins[aw].used == 0u) { return; }
  let match_case = (state.dialog_flags & 1u) != 0u;
  var count = 0u;
  var pos = 0u;
  var pushed = false;
  while (pos + state.find_len <= state.wins[aw].doc_len) {
    if (find_match_at(pos, match_case)) {
      if (state.wins[aw].doc_len - state.find_len + state.replace_len >= MAX_DOC_CHARS - 1u) {
        break;
      }
      if (!pushed) { push_undo(); pushed = true; }
      let sample_cell = docs.wins[aw].cells[pos];
      delete_range(pos, pos + state.find_len);
      for (var i = 0u; i < state.replace_len; i++) {
        insert_cell_at(pos + i, CharCell((sample_cell.ch_style & ~0xFFu) | (state.replace_text[i] & 0xFFu), sample_cell.para_fmt));
      }
      pos += state.replace_len;
      count += 1u;
    } else {
      pos += 1u;
    }
  }
  if (count > 0u) {
    set_status(STATUS_REPLACED, count);
  } else {
    set_status(STATUS_NOT_FOUND, 0u);
  }
}

// ============================================================================
// Hit Testing & Caret Navigation
// ============================================================================

fn hit_test_doc(wid: u32, mx: i32, my: i32, mr: MdiRects) -> u32 {
  let lc = state.wins[wid].line_count;
  if (lc == 0u) { return 0u; }
  let doc_y = (my - mr.doc_y0) + state.wins[wid].scroll_y;
  let doc_x = mx - (mr.paper_origin_x - state.wins[wid].scroll_x);

  var li: u32 = lc - 1u;
  for (var i = 0u; i < lc; i++) {
    let ln = layouts.wins[wid].lines[i];
    if (doc_y < ln.y_top + i32(ln.height)) {
      li = i;
      break;
    }
  }

  let ln = layouts.wins[wid].lines[li];
  if (ln.char_start == ln.char_end) {
    state.wins[wid].caret_affinity_end = 0u;
    return ln.char_start;
  }

  var best_pos = ln.char_start;
  for (var p = ln.char_start; p < ln.char_end; p++) {
    let ch = cell_char(docs.wins[wid].cells[p].ch_style);
    if (ch == 10u || ch == 12u) {
      state.wins[wid].caret_affinity_end = 0u;
      return p;
    }
    let packed = layouts.wins[wid].char_x[p];
    let cx = unpack_char_x(packed);
    let cw = i32(unpack_char_w(packed));
    if (doc_x < cx + cw / 2) {
      state.wins[wid].caret_affinity_end = 0u;
      return p;
    }
    best_pos = p + 1u;
  }
  state.wins[wid].caret_affinity_end = select(0u, 1u, (ln.flags & LF_PARA_END) == 0u);
  return min(best_pos, state.wins[wid].doc_len);
}

fn clamp_scroll(wid: u32, ui: UiRects) {
  let mr = compute_mdi_rects(state.wins[wid], ui, state.ui_flags);
  let view_h = max(mr.doc_y1 - mr.doc_y0, 40);
  let max_sy = max(i32(state.wins[wid].doc_height) - view_h + 40, 0);
  state.wins[wid].scroll_y = clamp(state.wins[wid].scroll_y, 0, max_sy);
  let view_w = max(mr.doc_x1 - mr.doc_x0, 80);
  let content_w = select(TEXT_WIDTH_PX + 80, PAGE_WIDTH_PX + 60, state.wins[wid].view_mode == VIEW_PAGE);
  let max_sx = max(content_w - view_w, 0);
  state.wins[wid].scroll_x = clamp(state.wins[wid].scroll_x, 0, max_sx);
}

fn move_vertical(dir: i32, extend: bool) {
  let aw = aw_idx();
  let lc = state.wins[aw].line_count;
  if (lc == 0u || state.wins[aw].used == 0u) { return; }
  if (state.wins[aw].desired_x < 0) {
    state.wins[aw].desired_x = state.wins[aw].caret_x;
  }
  let target_line = u32(clamp(i32(state.wins[aw].caret_line) + dir, 0, i32(lc) - 1));
  let ln = layouts.wins[aw].lines[target_line];
  var best_pos = ln.char_start;
  let tx = state.wins[aw].desired_x;
  for (var p = ln.char_start; p < ln.char_end; p++) {
    let ch = cell_char(docs.wins[aw].cells[p].ch_style);
    if (ch == 10u || ch == 12u) {
      best_pos = p;
      break;
    }
    let packed = layouts.wins[aw].char_x[p];
    let cx = unpack_char_x(packed);
    let cw = i32(unpack_char_w(packed));
    if (tx < cx + cw / 2) {
      best_pos = p;
      break;
    }
    best_pos = p + 1u;
  }
  state.wins[aw].cursor = min(best_pos, state.wins[aw].doc_len);
  state.wins[aw].caret_affinity_end = select(0u, 1u, best_pos == ln.char_end && (ln.flags & LF_PARA_END) == 0u);
  if (!extend && (state.ui_flags & UI_EXTEND) == 0u) {
    state.wins[aw].sel_anchor = state.wins[aw].cursor;
  }
  state.wins[aw].layout_dirty = 2u;
  sync_cur_fmt_from_cursor();
}

// ============================================================================
// Dialog Open & Persistent Movable Positioning
// ============================================================================

fn open_dialog(dlg: u32) {
  let aw = aw_idx();
  state.active_dialog = dlg;
  state.active_menu = MENU_NONE;
  state.dialog_focus = 0u;
  state.dialog_sel = 0u;
  let sz = dialog_size(dlg);
  state.dlg_x = max((i32(state.viewport_w) - sz.x) / 2, 4);
  state.dlg_y = max((i32(state.viewport_h) - sz.y) / 2, 4);
  state.dlg_pos_valid = 1u;

  if (dlg == DLG_SAVEAS && state.wins[aw].used != 0u) {
    state.save_name_len = state.wins[aw].filename_len;
    state.save_name_cursor = state.save_name_len;
    for (var i = 0u; i < 32u; i++) {
      state.save_name[i] = state.wins[aw].filename[i];
    }
  } else if (dlg == DLG_FMT_CHAR && state.wins[aw].used != 0u) {
    let cs = state.wins[aw].cur_ch_style;
    state.dialog_tmp0 = cell_font(cs);
    state.dialog_tmp1 = cell_size_idx(cs);
    state.dialog_tmp2 = cell_flags(cs) | (cs & CH_WORD_UNDERLINE);
  } else if (dlg == DLG_FMT_PARA && state.wins[aw].used != 0u) {
    let pf = state.wins[aw].cur_para_fmt;
    state.dialog_tmp0 = para_align(pf);
    state.dialog_tmp1 = para_spacing(pf);
    state.dialog_tmp2 = para_left_e(pf);
    state.dialog_tmp3 = u32(para_first_rel_e(pf) + 32);
    state.dialog_tmp4 = para_right_e(pf);
    state.dialog_tmp5 = select(0u, 1u, para_space_before(pf));
    state.dialog_tmp6 = select(0u, 1u, para_page_break(pf));
  } else if (dlg == DLG_PRINT && state.wins[aw].used != 0u) {
    state.dialog_tmp0 = 0u; // 0=All, 1=Current Page, 2=Pages
    state.dialog_tmp1 = 1u; // Copies
    state.dialog_tmp2 = 1u; // From page
    state.dialog_tmp3 = max(state.wins[aw].total_pages, 1u); // To page
    state.dialog_tmp4 = 0u; // Draft quality
  }
}

fn insert_ascii_lit4(packed: u32, ch_fmt: u32, para_fmt: u32) {
  let aw = aw_idx();
  let b0 = packed & 0xFFu;
  if (b0 != 0u) { insert_cell_at(state.wins[aw].cursor, CharCell((ch_fmt & ~0xFFu) | b0, para_fmt)); }
  let b1 = (packed >> 8u) & 0xFFu;
  if (b1 != 0u) { insert_cell_at(state.wins[aw].cursor, CharCell((ch_fmt & ~0xFFu) | b1, para_fmt)); }
  let b2 = (packed >> 16u) & 0xFFu;
  if (b2 != 0u) { insert_cell_at(state.wins[aw].cursor, CharCell((ch_fmt & ~0xFFu) | b2, para_fmt)); }
  let b3 = (packed >> 24u) & 0xFFu;
  if (b3 != 0u) { insert_cell_at(state.wins[aw].cursor, CharCell((ch_fmt & ~0xFFu) | b3, para_fmt)); }
}

// ============================================================================
// Menu Actions
// ============================================================================

fn execute_menu_action(menu_id: i32, item: i32, ui: UiRects) {
  state.active_menu = MENU_NONE;
  state.hover_menu_item = -1;
  let aw = aw_idx();

  if (menu_id == MENU_FILE) {
    switch (item) {
      case 0: { create_new_mdi_doc(); }                                  // New
      case 1: { open_dialog(DLG_OPEN); }                                 // Open...
      case 2: { if (has_open_win()) { request_close_mdi_win(aw); } }     // Close
      case 3: { if (has_open_win()) { _ = fs_save_win(aw); } }       // Save
      case 4: { if (has_open_win()) { open_dialog(DLG_SAVEAS); } }       // Save As...
      case 6: { if (has_open_win()) { open_dialog(DLG_PRINT); } }        // Print...
      case 8: { open_dialog(DLG_ABOUT); }                                // Exit
      default: {}
    }
  } else if (menu_id == MENU_EDIT) {
    switch (item) {
      case 0: { do_undo(); }
      case 1: { do_redo(); }
      case 3: { do_cut(); }
      case 4: { do_copy(); }
      case 5: { do_paste(); }
      case 6: {
        if (has_open_win()) {
          state.wins[aw].sel_anchor = 0u;
          state.wins[aw].cursor = state.wins[aw].doc_len;
          state.wins[aw].layout_dirty = 1u;
        }
      }
      case 8: { if (has_open_win()) { open_dialog(DLG_FIND); } }
      case 9: { if (has_open_win()) { open_dialog(DLG_REPLACE); } }
      default: {}
    }
  } else if (menu_id == MENU_VIEW) {
    switch (item) {
      case 0: { if (has_open_win()) { state.wins[aw].view_mode = VIEW_NORMAL; state.wins[aw].layout_dirty = 2u; } }
      case 1: { if (has_open_win()) { state.wins[aw].view_mode = VIEW_PAGE;   state.wins[aw].layout_dirty = 2u; } }
      case 2: { if (has_open_win()) { state.wins[aw].view_mode = VIEW_DRAFT;  state.wins[aw].layout_dirty = 2u; } }
      case 4: { state.ui_flags ^= UI_SHOW_RIBBON; }
      case 5: { state.ui_flags ^= UI_SHOW_RULER; }
      case 6: { state.ui_flags ^= UI_SHOW_STATUS; }
      case 7: { state.ui_flags ^= UI_SHOW_STYLE_AREA; }
      case 8: { state.ui_flags ^= UI_SHORT_MENUS; } // Authentic WinWord 1.0 Short/Full Menus!
      default: {}
    }
  } else if (menu_id == MENU_INSERT) {
    if (!has_open_win()) { return; }
    push_undo();
    if (has_sel()) { delete_range(sel_min(), sel_max()); }
    let cf = state.wins[aw].cur_ch_style;
    let pf = state.wins[aw].cur_para_fmt;
    switch (item) {
      case 0: { insert_cell_at(state.wins[aw].cursor, CharCell((cf & ~0xFFu) | 12u, pf)); }
      case 1: {
        insert_cell_at(state.wins[aw].cursor, CharCell((cf & ~0xFFu) | 10u, pf));
        for (var i = 0u; i < 40u; i++) {
          insert_cell_at(state.wins[aw].cursor, CharCell((cf & ~0xFFu) | 45u, pf));
        }
        insert_cell_at(state.wins[aw].cursor, CharCell((cf & ~0xFFu) | 10u, pf));
      }
      case 2: {
        // Fixed Sol bug: "November 1989" (with space!)
        insert_ascii_lit4(0x65766F4Eu, cf, pf); // Nove
        insert_ascii_lit4(0x7265626Du, cf, pf); // mber
        insert_ascii_lit4(0x393120u,   cf, pf); // " 19"
        insert_ascii_lit4(0x3938u,     cf, pf); // "89"
      }
      case 3: { insert_cell_at(state.wins[aw].cursor, CharCell((cf & ~0xFFu) | GLYPH_COPY, pf)); }
      default: {}
    }
  } else if (menu_id == MENU_FORMAT) {
    if (!has_open_win()) { return; }
    switch (item) {
      case 0: { open_dialog(DLG_FMT_CHAR); }
      case 1: { open_dialog(DLG_FMT_PARA); }
      case 3: { apply_style_preset(STYLE_NORMAL); }
      case 4: { apply_style_preset(STYLE_H1); }
      case 5: { apply_style_preset(STYLE_H2); }
      case 6: { apply_style_preset(STYLE_H3); }
      case 7: { apply_style_preset(STYLE_CODE); }
      default: {}
    }
  } else if (menu_id == MENU_UTILITIES) {
    switch (item) {
      case 0: { if (has_open_win()) { open_dialog(DLG_WORDCOUNT); } }
      case 1: { if (has_open_win()) { open_dialog(DLG_SUMMARY_INFO); } }
      case 2: { state.ui_flags ^= UI_SHOW_NONPRINT; }
      case 3: { fs_open_in_mdi(0u); }
      default: {}
    }
  } else if (menu_id == MENU_MACRO) {
    if (!has_open_win()) { return; }
    if (item == 0) {
      push_undo();
      if (has_sel()) { delete_range(sel_min(), sel_max()); }
      let cf = state.wins[aw].cur_ch_style;
      let pf = state.wins[aw].cur_para_fmt;
      insert_ascii_lit4(0x20656854u, cf, pf); // "The "
      insert_ascii_lit4(0x63697571u, cf, pf); // "quic"
      insert_ascii_lit4(0x7262206Bu, cf, pf); // "k br"
      insert_ascii_lit4(0x206E776Fu, cf, pf); // "own "
      insert_ascii_lit4(0x20786F66u, cf, pf); // "fox "
      insert_ascii_lit4(0x706D756Au, cf, pf); // "jump"
      insert_ascii_lit4(0x766F2073u, cf, pf); // "s ov"
      insert_ascii_lit4(0x74207265u, cf, pf); // "er t"
      insert_ascii_lit4(0x6C206568u, cf, pf); // "he l"
      insert_ascii_lit4(0x20797A61u, cf, pf); // "azy "
      insert_ascii_lit4(0x2E676F64u, cf, pf); // "dog."
      insert_ascii_lit4(0x00000020u, cf, pf); // " "
      set_status(STATUS_MACRO_INFO, 0u);
    } else if (item == 1) {
      apply_style_preset(STYLE_NORMAL);
    }
  } else if (menu_id == MENU_WINDOW) {
    if (item == 0) {
      create_new_mdi_doc();
    } else if (item == 1) {
      arrange_all_mdi_wins(ui);
    } else if (item == 2) {
      cascade_mdi_wins(ui);
    } else if (item >= 4) {
      // Activate nth open document window
      var idx = 0;
      for (var w = 0u; w < MAX_MDI_WINS; w++) {
        if (state.wins[w].used != 0u) {
          if (idx == item - 4) {
            if (state.wins[w].win_state == WIN_STATE_MIN) {
              state.wins[w].win_state = WIN_STATE_NORMAL;
            }
            bring_mdi_to_front(w);
            break;
          }
          idx += 1;
        }
      }
    }
  } else if (menu_id == MENU_HELP) {
    if (item == 0) { open_dialog(DLG_KEYBOARD); }
    else if (item == 1) { state.slides_req_seq += 1u; }
    else if (item == 2) { open_dialog(DLG_ABOUT); }
  } else if (menu_id == MENU_SYSTEM) {
    if (item == 0) { cascade_mdi_wins(ui); }
    else if (item == 1 && has_open_win()) { state.wins[aw].win_state = WIN_STATE_MIN; activate_topmost_win(); }
    else if (item == 2) { open_dialog(DLG_ABOUT); }
  } else if (menu_id == MENU_DOC_SYSTEM) {
    if (!has_open_win()) { return; }
    switch (item) {
      case 0: { state.wins[aw].win_state = WIN_STATE_NORMAL; state.wins[aw].layout_dirty = 1u; } // Restore
      case 1: { state.wins[aw].win_state = WIN_STATE_NORMAL; }                                    // Move
      case 2: { state.wins[aw].win_state = WIN_STATE_NORMAL; }                                    // Size
      case 3: { state.wins[aw].win_state = WIN_STATE_MIN; }                                       // Minimize
      case 4: { state.wins[aw].win_state = WIN_STATE_MAX; state.wins[aw].layout_dirty = 1u; }     // Maximize
      case 5: { request_close_mdi_win(aw); }                                                      // Close
      default: {}
    }
  } else if (menu_id == MENU_DLG_SYSTEM) {
    if (item == 1) { state.active_dialog = DLG_NONE; }
  } else if (menu_id == MENU_STYLE_DROP) {
    if (item >= 0 && item <= 4) { apply_style_preset(u32(item)); }
  } else if (menu_id == MENU_FONT_DROP) {
    if (item >= 0 && item <= 2) { apply_font_change(u32(item)); }
  } else if (menu_id == MENU_SIZE_DROP) {
    if (item >= 0 && item <= 4) { apply_size_change(u32(item)); }
  }
}

// ============================================================================
// Modal Dialog Input Handlers (All Dialogs Movable + Keyboard Navigable!)
// ============================================================================

fn handle_dialog_key(ev: InputEvent) {
  let dlg = state.active_dialog;
  let aw = aw_idx();
  if (ev.code == KEY_ESCAPE) {
    state.active_dialog = DLG_NONE;
    state.active_menu = MENU_NONE;
    return;
  }

  if (dlg == DLG_ABOUT || dlg == DLG_WORDCOUNT || dlg == DLG_SUMMARY_INFO || dlg == DLG_KEYBOARD) {
    if (ev.code == KEY_ENTER) { state.active_dialog = DLG_NONE; }
    return;
  }

  if (dlg == DLG_PRINT) {
    if (ev.code == KEY_ENTER) {
      state.print_win = aw;
      state.print_range_mode = state.dialog_tmp0;
      state.print_copies = max(state.dialog_tmp1, 1u);
      state.print_from_page = max(state.dialog_tmp2, 1u);
      state.print_to_page = max(state.dialog_tmp3, 1u);
      state.print_draft = state.dialog_tmp4;
      state.print_req_seq += 1u;
      set_status(STATUS_PRINT_INFO, state.dialog_tmp1);
      state.active_dialog = DLG_NONE;
    }
    return;
  }

  if (dlg == DLG_CONFIRM_CLOSE) {
    let ch = to_upper_ascii(ev.char_code);
    if (ev.code == KEY_ENTER || ch == 89u) { // Yes
      let wid = state.pending_close_win;
      if (fs_save_win(wid)) { force_close_mdi_win(wid); }
      state.active_dialog = DLG_NONE;
    } else if (ch == 78u) { // No
      force_close_mdi_win(state.pending_close_win);
      state.active_dialog = DLG_NONE;
    }
    return;
  }

  if (dlg == DLG_OPEN) {
    if (ev.code == KEY_UP && state.dialog_sel > 0u) {
      state.dialog_sel -= 1u;
    } else if (ev.code == KEY_DOWN) {
      var cnt = 0u;
      for (var i = 0u; i < FS_MAX_FILES; i++) { if (fs_buf.files[i].used != 0u) { cnt += 1u; } }
      if (state.dialog_sel + 1u < cnt) { state.dialog_sel += 1u; }
    } else if (ev.code == KEY_ENTER) {
      var idx = 0u;
      for (var i = 0u; i < FS_MAX_FILES; i++) {
        if (fs_buf.files[i].used != 0u) {
          if (idx == state.dialog_sel) { fs_open_in_mdi(i); break; }
          idx += 1u;
        }
      }
      state.active_dialog = DLG_NONE;
    }
    return;
  }

  if (dlg == DLG_SAVEAS) {
    if (ev.code == KEY_ENTER) {
      _ = fs_save_win_as_save_name(aw);
      state.active_dialog = DLG_NONE;
    } else if (ev.code == KEY_BACKSPACE && state.save_name_len > 0u) {
      state.save_name_len -= 1u;
    } else if (ev.char_code >= 32u && ev.char_code < 127u && state.save_name_len < 28u) {
      state.save_name[state.save_name_len] = to_upper_ascii(ev.char_code);
      state.save_name_len += 1u;
    }
    return;
  }

  if (dlg == DLG_FIND || dlg == DLG_REPLACE) {
    if (ev.code == KEY_TAB && dlg == DLG_REPLACE) {
      state.dialog_focus = 1u - state.dialog_focus;
      return;
    }
    if (ev.code == KEY_ENTER) {
      _ = do_find_next(true);
      return;
    }
    if (state.dialog_focus == 0u || dlg == DLG_FIND) {
      if (ev.code == KEY_BACKSPACE && state.find_len > 0u) {
        state.find_len -= 1u;
      } else if (ev.char_code >= 32u && ev.char_code < 127u && state.find_len < 60u) {
        state.find_text[state.find_len] = ev.char_code;
        state.find_len += 1u;
      }
    } else {
      if (ev.code == KEY_BACKSPACE && state.replace_len > 0u) {
        state.replace_len -= 1u;
      } else if (ev.char_code >= 32u && ev.char_code < 127u && state.replace_len < 60u) {
        state.replace_text[state.replace_len] = ev.char_code;
        state.replace_len += 1u;
      }
    }
    return;
  }

  if (dlg == DLG_FMT_CHAR && ev.code == KEY_ENTER) {
    apply_font_change(state.dialog_tmp0);
    apply_size_change(state.dialog_tmp1);
    let nf = state.dialog_tmp2;
    if (has_sel()) {
      push_undo();
      for (var i = sel_min(); i < sel_max(); i++) {
        docs.wins[aw].cells[i].ch_style = (docs.wins[aw].cells[i].ch_style & ~(0xFF00u | CH_WORD_UNDERLINE)) | nf;
      }
      state.wins[aw].layout_dirty = 1u;
    }
    state.wins[aw].cur_ch_style = (state.wins[aw].cur_ch_style & ~(0xFF00u | CH_WORD_UNDERLINE)) | nf;
    state.active_dialog = DLG_NONE;
    return;
  }

  if (dlg == DLG_FMT_PARA && ev.code == KEY_ENTER) {
    apply_fmt_para_dialog();
    state.active_dialog = DLG_NONE;
  }
}

fn apply_fmt_para_dialog() {
  let aw = aw_idx();
  if (state.wins[aw].used == 0u) { return; }
  // Single undo snapshot for entire Format Paragraph OK!
  push_undo();
  let al = state.dialog_tmp0;
  let sp = state.dialog_tmp1;
  let lf = state.dialog_tmp2;
  let fr = i32(state.dialog_tmp3) - 32;
  let rt = state.dialog_tmp4;
  let sb = state.dialog_tmp5 != 0u;
  let pb = state.dialog_tmp6 != 0u;
  let pr = selected_para_range();
  for (var i = pr.x; i < pr.y; i++) {
    var pf = docs.wins[aw].cells[i].para_fmt;
    pf = set_para_align(pf, al);
    pf = set_para_spacing(pf, sp);
    pf = set_para_left_e(pf, lf);
    pf = set_para_first_rel_e(pf, fr);
    pf = set_para_right_e(pf, rt);
    pf = set_para_space_before(pf, sb);
    pf = set_para_page_break(pf, pb);
    docs.wins[aw].cells[i].para_fmt = pf;
  }
  var cpf = state.wins[aw].cur_para_fmt;
  cpf = set_para_align(cpf, al);
  cpf = set_para_spacing(cpf, sp);
  cpf = set_para_left_e(cpf, lf);
  cpf = set_para_first_rel_e(cpf, fr);
  cpf = set_para_right_e(cpf, rt);
  cpf = set_para_space_before(cpf, sb);
  cpf = set_para_page_break(cpf, pb);
  state.wins[aw].cur_para_fmt = cpf;
  state.wins[aw].dirty = 1u;
  state.wins[aw].layout_dirty = 1u;
}

fn handle_dialog_click(mx: i32, my: i32, is_dbl: bool) {
  let dlg = state.active_dialog;
  let aw = aw_idx();
  let r = dialog_rect(dlg, state.dlg_x, state.dlg_y, state.dlg_pos_valid, state.viewport_w, state.viewport_h);
  let x0 = r.x; let y0 = r.y; let x1 = r.z; let y1 = r.w;

  // Dialog System Menu box (top-left of title bar): double-click closes, single-click opens Move/Close menu!
  if (point_in_rect(mx, my, x0 + 2, y0 + 2, x0 + 21, y0 + 21)) {
    if (is_dbl) {
      state.active_dialog = DLG_NONE;
      state.active_menu = MENU_NONE;
    } else {
      state.active_menu = select(MENU_DLG_SYSTEM, MENU_NONE, state.active_menu == MENU_DLG_SYSTEM);
      state.hover_menu_item = -1;
    }
    return;
  }

  // Draggable dialog title bar!
  if (point_in_rect(mx, my, x0 + 21, y0 + 2, x1 - 2, y0 + 21)) {
    state.active_menu = MENU_NONE;
    state.drag_mode = DRAG_DLG_MOVE;
    state.drag_start_x = mx;
    state.drag_start_y = my;
    state.drag_orig_x = x0;
    state.drag_orig_y = y0;
    return;
  }

  state.active_menu = MENU_NONE;

  if (dlg == DLG_ABOUT || dlg == DLG_WORDCOUNT || dlg == DLG_SUMMARY_INFO) {
    let bx0 = (x0 + x1) / 2 - 44;
    let by0 = y1 - 36;
    if (point_in_rect(mx, my, bx0, by0, bx0 + 88, by0 + 24)) {
      state.active_dialog = DLG_NONE;
    }
    return;
  }

  if (dlg == DLG_CONFIRM_CLOSE) {
    if (point_in_rect(mx, my, x0 + 36, y0 + 84, x0 + 116, y0 + 110)) {
      let wid = state.pending_close_win;
      if (fs_save_win(wid)) { force_close_mdi_win(wid); }
      state.active_dialog = DLG_NONE;
    } else if (point_in_rect(mx, my, x0 + 130, y0 + 84, x0 + 210, y0 + 110)) {
      force_close_mdi_win(state.pending_close_win);
      state.active_dialog = DLG_NONE;
    } else if (point_in_rect(mx, my, x0 + 224, y0 + 84, x0 + 304, y0 + 110)) {
      state.active_dialog = DLG_NONE;
    }
    return;
  }

  if (dlg == DLG_FIND) {
    if (point_in_rect(mx, my, x0 + 14, y0 + 68, x0 + 150, y0 + 88)) {
      state.dialog_flags ^= 1u;
    } else if (point_in_rect(mx, my, x0 + 162, y0 + 98, x0 + 246, y0 + 124)) {
      _ = do_find_next(true);
    } else if (point_in_rect(mx, my, x0 + 256, y0 + 98, x0 + 338, y0 + 124)) {
      state.active_dialog = DLG_NONE;
    }
    return;
  }

  if (dlg == DLG_REPLACE) {
    if (point_in_rect(mx, my, x0 + 98, y0 + 34, x1 - 14, y0 + 56)) {
      state.dialog_focus = 0u;
    } else if (point_in_rect(mx, my, x0 + 98, y0 + 66, x1 - 14, y0 + 88)) {
      state.dialog_focus = 1u;
    } else if (point_in_rect(mx, my, x0 + 14, y0 + 98, x0 + 150, y0 + 118)) {
      state.dialog_flags ^= 1u;
    } else if (point_in_rect(mx, my, x0 + 14, y0 + 134, x0 + 94, y0 + 160)) {
      _ = do_find_next(true);
    } else if (point_in_rect(mx, my, x0 + 102, y0 + 134, x0 + 182, y0 + 160)) {
      do_replace_one();
    } else if (point_in_rect(mx, my, x0 + 190, y0 + 134, x0 + 276, y0 + 160)) {
      do_replace_all();
    } else if (point_in_rect(mx, my, x0 + 284, y0 + 134, x0 + 352, y0 + 160)) {
      state.active_dialog = DLG_NONE;
    }
    return;
  }

  if (dlg == DLG_OPEN) {
    if (point_in_rect(mx, my, x0 + 16, y0 + 48, x0 + 224, y0 + 178)) {
      let row = (my - (y0 + 52)) / 20;
      var cnt = 0;
      for (var i = 0u; i < FS_MAX_FILES; i++) {
        if (fs_buf.files[i].used != 0u) {
          if (cnt == row) {
            state.dialog_sel = u32(row);
            if (is_dbl) {
              fs_open_in_mdi(i);
              state.active_dialog = DLG_NONE;
            }
            break;
          }
          cnt += 1;
        }
      }
    } else if (point_in_rect(mx, my, x0 + 240, y0 + 48, x0 + 328, y0 + 74)) {
      var idx = 0u;
      for (var i = 0u; i < FS_MAX_FILES; i++) {
        if (fs_buf.files[i].used != 0u) {
          if (idx == state.dialog_sel) { fs_open_in_mdi(i); break; }
          idx += 1u;
        }
      }
      state.active_dialog = DLG_NONE;
    } else if (point_in_rect(mx, my, x0 + 240, y0 + 84, x0 + 328, y0 + 110)) {
      state.active_dialog = DLG_NONE;
    }
    return;
  }

  if (dlg == DLG_SAVEAS) {
    if (point_in_rect(mx, my, x0 + 150, y0 + 106, x0 + 234, y0 + 132)) {
      _ = fs_save_win_as_save_name(aw);
      state.active_dialog = DLG_NONE;
    } else if (point_in_rect(mx, my, x0 + 244, y0 + 106, x0 + 328, y0 + 132)) {
      state.active_dialog = DLG_NONE;
    }
    return;
  }

  if (dlg == DLG_FMT_CHAR) {
    for (var i = 0; i < 3; i++) {
      if (point_in_rect(mx, my, x0 + 14, y0 + 50 + i * 22, x0 + 124, y0 + 70 + i * 22)) {
        state.dialog_tmp0 = u32(i);
        return;
      }
    }
    for (var i = 0; i < 5; i++) {
      if (point_in_rect(mx, my, x0 + 136, y0 + 50 + i * 22, x0 + 206, y0 + 70 + i * 22)) {
        state.dialog_tmp1 = u32(i);
        return;
      }
    }
    let fbits = array<u32, 7>(CH_BOLD, CH_ITALIC, CH_UNDERLINE, CH_WORD_UNDERLINE, CH_DBL_UNDERLINE, CH_SMALL_CAPS, CH_STRIKE);
    for (var i = 0; i < 7; i++) {
      if (point_in_rect(mx, my, x0 + 220, y0 + 48 + i * 21, x0 + 372, y0 + 67 + i * 21)) {
        let fb = fbits[i];
        let ul_mask = CH_UNDERLINE | CH_WORD_UNDERLINE | CH_DBL_UNDERLINE;
        if ((state.dialog_tmp2 & fb) != 0u) {
          state.dialog_tmp2 &= ~fb;
        } else {
          if ((fb & ul_mask) != 0u) { state.dialog_tmp2 &= ~ul_mask; }
          state.dialog_tmp2 |= fb;
        }
        return;
      }
    }
    if (point_in_rect(mx, my, x0 + 106, y0 + 202, x0 + 188, y0 + 228)) {
      apply_font_change(state.dialog_tmp0);
      apply_size_change(state.dialog_tmp1);
      let nf = state.dialog_tmp2;
      if (has_sel()) {
        push_undo();
        for (var i = sel_min(); i < sel_max(); i++) {
          docs.wins[aw].cells[i].ch_style = (docs.wins[aw].cells[i].ch_style & ~(0xFF00u | CH_WORD_UNDERLINE)) | nf;
        }
        state.wins[aw].layout_dirty = 1u;
      }
      state.wins[aw].cur_ch_style = (state.wins[aw].cur_ch_style & ~(0xFF00u | CH_WORD_UNDERLINE)) | nf;
      state.active_dialog = DLG_NONE;
    } else if (point_in_rect(mx, my, x0 + 204, y0 + 202, x0 + 286, y0 + 228)) {
      state.active_dialog = DLG_NONE;
    }
    return;
  }

  if (dlg == DLG_FMT_PARA) {
    // Alignment (4 items)
    for (var i = 0; i < 4; i++) {
      if (point_in_rect(mx, my, x0 + 14, y0 + 50 + i * 22, x0 + 118, y0 + 70 + i * 22)) {
        state.dialog_tmp0 = u32(i);
        return;
      }
    }
    // Line spacing (3 items)
    for (var i = 0; i < 3; i++) {
      if (point_in_rect(mx, my, x0 + 130, y0 + 50 + i * 22, x0 + 234, y0 + 70 + i * 22)) {
        state.dialog_tmp1 = u32(i);
        return;
      }
    }
    // Space Before (Open 12pt) & Page Break Before checkboxes
    if (point_in_rect(mx, my, x0 + 130, y0 + 130, x0 + 244, y0 + 150)) {
      state.dialog_tmp5 ^= 1u;
      return;
    }
    if (point_in_rect(mx, my, x0 + 130, y0 + 154, x0 + 244, y0 + 174)) {
      state.dialog_tmp6 ^= 1u;
      return;
    }
    // Indent steppers (fixed unsigned underflow!)
    if (point_in_rect(mx, my, x0 + 252, y0 + 50, x0 + 272, y0 + 70)) {
      if (state.dialog_tmp2 >= 2u) { state.dialog_tmp2 -= 2u; } else { state.dialog_tmp2 = 0u; }
      return;
    }
    if (point_in_rect(mx, my, x0 + 348, y0 + 50, x0 + 368, y0 + 70)) {
      state.dialog_tmp2 = min(state.dialog_tmp2 + 2u, 32u);
      return;
    }
    if (point_in_rect(mx, my, x0 + 252, y0 + 92, x0 + 272, y0 + 112)) {
      if (state.dialog_tmp3 >= 18u) { state.dialog_tmp3 -= 2u; } else { state.dialog_tmp3 = 16u; }
      return;
    }
    if (point_in_rect(mx, my, x0 + 348, y0 + 92, x0 + 368, y0 + 112)) {
      state.dialog_tmp3 = min(state.dialog_tmp3 + 2u, 48u);
      return;
    }
    if (point_in_rect(mx, my, x0 + 252, y0 + 134, x0 + 272, y0 + 154)) {
      if (state.dialog_tmp4 >= 2u) { state.dialog_tmp4 -= 2u; } else { state.dialog_tmp4 = 0u; }
      return;
    }
    if (point_in_rect(mx, my, x0 + 348, y0 + 134, x0 + 368, y0 + 154)) {
      state.dialog_tmp4 = min(state.dialog_tmp4 + 2u, 32u);
      return;
    }
    // OK / Cancel
    if (point_in_rect(mx, my, x0 + 104, y0 + 212, x0 + 186, y0 + 238)) {
      apply_fmt_para_dialog();
      state.active_dialog = DLG_NONE;
    } else if (point_in_rect(mx, my, x0 + 204, y0 + 212, x0 + 286, y0 + 238)) {
      state.active_dialog = DLG_NONE;
    }
    return;
  }

  if (dlg == DLG_PRINT) {
    let max_pg = max(state.wins[aw].total_pages, 1u);
    // Print Range radio buttons: All / Current Page / Pages
    if (point_in_rect(mx, my, x0 + 16, y0 + 82, x0 + 140, y0 + 100)) { state.dialog_tmp0 = 0u; return; }
    if (point_in_rect(mx, my, x0 + 16, y0 + 104, x0 + 140, y0 + 122)) { state.dialog_tmp0 = 1u; return; }
    if (point_in_rect(mx, my, x0 + 16, y0 + 126, x0 + 100, y0 + 144)) { state.dialog_tmp0 = 2u; return; }
    // From / To page steppers
    if (point_in_rect(mx, my, x0 + 138, y0 + 125, x0 + 156, y0 + 143)) {
      state.dialog_tmp0 = 2u;
      if (state.dialog_tmp2 > 1u) { state.dialog_tmp2 -= 1u; }
      return;
    }
    if (point_in_rect(mx, my, x0 + 184, y0 + 125, x0 + 202, y0 + 143)) {
      state.dialog_tmp0 = 2u;
      state.dialog_tmp2 = min(state.dialog_tmp2 + 1u, state.dialog_tmp3);
      return;
    }
    if (point_in_rect(mx, my, x0 + 232, y0 + 125, x0 + 250, y0 + 143)) {
      state.dialog_tmp0 = 2u;
      if (state.dialog_tmp3 > state.dialog_tmp2) { state.dialog_tmp3 -= 1u; }
      return;
    }
    if (point_in_rect(mx, my, x0 + 278, y0 + 125, x0 + 296, y0 + 143)) {
      state.dialog_tmp0 = 2u;
      state.dialog_tmp3 = min(state.dialog_tmp3 + 1u, max_pg);
      return;
    }
    // Copies stepper
    if (point_in_rect(mx, my, x0 + 232, y0 + 82, x0 + 252, y0 + 102)) {
      if (state.dialog_tmp1 > 1u) { state.dialog_tmp1 -= 1u; }
      return;
    }
    if (point_in_rect(mx, my, x0 + 294, y0 + 82, x0 + 314, y0 + 102)) {
      state.dialog_tmp1 = min(state.dialog_tmp1 + 1u, 99u);
      return;
    }
    // Draft Quality checkbox
    if (point_in_rect(mx, my, x0 + 16, y0 + 158, x0 + 160, y0 + 178)) {
      state.dialog_tmp4 ^= 1u;
      return;
    }
    // OK / Cancel
    if (point_in_rect(mx, my, x0 + 96, y0 + 196, x0 + 180, y0 + 222)) {
      state.print_win = aw;
      state.print_range_mode = state.dialog_tmp0;
      state.print_copies = max(state.dialog_tmp1, 1u);
      state.print_from_page = max(state.dialog_tmp2, 1u);
      state.print_to_page = max(state.dialog_tmp3, 1u);
      state.print_draft = state.dialog_tmp4;
      state.print_req_seq += 1u;
      set_status(STATUS_PRINT_INFO, state.dialog_tmp1);
      state.active_dialog = DLG_NONE;
    } else if (point_in_rect(mx, my, x0 + 196, y0 + 196, x0 + 280, y0 + 222)) {
      state.active_dialog = DLG_NONE;
    }
    return;
  }

  if (dlg == DLG_KEYBOARD) {
    if (point_in_rect(mx, my, x0 + 180, y0 + 254, x0 + 268, y0 + 280)) {
      state.active_dialog = DLG_NONE;
    }
    return;
  }
}

// ============================================================================
// Main Keyboard Handler
// ============================================================================

fn handle_keydown(ev: InputEvent, ui: UiRects) {
  state.last_activity_ms = state.time_ms;
  if ((ev.mods & MOD_CAPS) != 0u) {
    state.ui_flags |= UI_CAPS;
  } else {
    state.ui_flags &= ~UI_CAPS;
  }

  if (state.active_dialog != DLG_NONE) {
    handle_dialog_key(ev);
    return;
  }

  let ctrl = (ev.mods & (MOD_CTRL | MOD_META)) != 0u;
  let shift = (ev.mods & MOD_SHIFT) != 0u;
  let alt = (ev.mods & MOD_ALT) != 0u;
  let aw = aw_idx();
  let open_cnt = count_open_wins();

  // Menu keyboard navigation
  if (state.active_menu != MENU_NONE) {
    if (ev.code == KEY_ESCAPE) {
      state.active_menu = MENU_NONE;
      state.hover_menu_item = -1;
      return;
    }
    let cnt = menu_dropdown_count(state.active_menu, open_cnt);
    if (ev.code == KEY_DOWN && cnt > 0) {
      var nxt = state.hover_menu_item + 1;
      for (var tries = 0; tries < cnt; tries++) {
        if (nxt >= cnt) { nxt = 0; }
        if (!menu_item_is_sep(state.active_menu, nxt)) { break; }
        nxt += 1;
      }
      state.hover_menu_item = nxt;
      return;
    }
    if (ev.code == KEY_UP && cnt > 0) {
      var prv = state.hover_menu_item - 1;
      for (var tries = 0; tries < cnt; tries++) {
        if (prv < 0) { prv = cnt - 1; }
        if (!menu_item_is_sep(state.active_menu, prv)) { break; }
        prv -= 1;
      }
      state.hover_menu_item = prv;
      return;
    }
    if (ev.code == KEY_ENTER && state.hover_menu_item >= 0) {
      execute_menu_action(state.active_menu, state.hover_menu_item, ui);
      return;
    }
    if (ev.code == KEY_RIGHT && state.active_menu >= 0 && state.active_menu <= 8) {
      var nm = (state.active_menu + 1) % 9;
      if (nm == MENU_MACRO && (state.ui_flags & UI_SHORT_MENUS) != 0u) { nm = MENU_WINDOW; }
      state.active_menu = nm;
      state.hover_menu_item = 0;
      return;
    }
    if (ev.code == KEY_LEFT && state.active_menu >= 0 && state.active_menu <= 8) {
      var nm = (state.active_menu + 8) % 9;
      if (nm == MENU_MACRO && (state.ui_flags & UI_SHORT_MENUS) != 0u) { nm = MENU_UTILITIES; }
      state.active_menu = nm;
      state.hover_menu_item = 0;
      return;
    }
  }

  if (ev.code == KEY_F10) {
    state.active_menu = select(MENU_FILE, MENU_NONE, state.active_menu != MENU_NONE);
    state.hover_menu_item = 0;
    return;
  }
  if (ev.code == KEY_F1) {
    open_dialog(DLG_ABOUT);
    return;
  }
  if (ev.code == KEY_F6 && ctrl) {
    cycle_next_mdi_win();
    return;
  }
  if (ev.code == KEY_F4 && ctrl && has_open_win()) {
    request_close_mdi_win(aw);
    return;
  }

  // Alt+Letter menu accelerators
  if (alt && !ctrl && ev.char_code != 0u) {
    let u = to_upper_ascii(ev.char_code);
    var m: i32 = MENU_NONE;
    if (u == 70u) { m = MENU_FILE; }
    else if (u == 69u) { m = MENU_EDIT; }
    else if (u == 86u) { m = MENU_VIEW; }
    else if (u == 73u) { m = MENU_INSERT; }
    else if (u == 84u) { m = MENU_FORMAT; }
    else if (u == 85u) { m = MENU_UTILITIES; }
    else if (u == 77u && (state.ui_flags & UI_SHORT_MENUS) == 0u) { m = MENU_MACRO; }
    else if (u == 87u) { m = MENU_WINDOW; }
    else if (u == 72u) { m = MENU_HELP; }
    if (m != MENU_NONE) {
      state.active_menu = m;
      state.hover_menu_item = 0;
      return;
    }
  }

  // Ctrl/Cmd shortcuts
  if (ctrl) {
    let u = to_upper_ascii(ev.char_code);
    if (u == 78u) { create_new_mdi_doc(); return; }
    if (u == 79u) { open_dialog(DLG_OPEN); return; }
    if (u == 80u && has_open_win()) { open_dialog(DLG_PRINT); return; }
    if (u == 87u && has_open_win()) { request_close_mdi_win(aw); return; }
    if (u == 83u && has_open_win()) { _ = fs_save_win(aw); return; }
    if (!has_open_win()) { return; }
    if (u == 66u) { apply_ch_flag_toggle(CH_BOLD); return; }
    if (u == 73u) { apply_ch_flag_toggle(CH_ITALIC); return; }
    if (u == 85u) { apply_ch_flag_toggle(CH_UNDERLINE); return; }
    if (u == 75u) { apply_ch_flag_toggle(CH_SMALL_CAPS); return; }
    if (u == 68u) { apply_ch_flag_toggle(CH_DBL_UNDERLINE); return; }
    if (u == 88u) { do_cut(); return; }
    if (u == 67u) { do_copy(); return; }
    if (u == 86u) { do_paste(); return; }
    if (u == 90u) { if (shift) { do_redo(); } else { do_undo(); } return; }
    if (u == 89u) { do_redo(); return; }
    if (u == 65u) {
      state.wins[aw].sel_anchor = 0u;
      state.wins[aw].cursor = state.wins[aw].doc_len;
      state.wins[aw].layout_dirty = 1u;
      return;
    }
    if (u == 70u) { open_dialog(DLG_FIND); return; }
    if (u == 72u) { open_dialog(DLG_REPLACE); return; }
    if (u == 76u) { apply_para_align(ALIGN_LEFT); return; }
    if (u == 69u) { apply_para_align(ALIGN_CENTER); return; }
    if (u == 82u) { apply_para_align(ALIGN_RIGHT); return; }
    if (u == 74u) { apply_para_align(ALIGN_JUSTIFY); return; }
    if (u == 49u) { apply_para_spacing(SPACE_SINGLE); return; }
    if (u == 50u) { apply_para_spacing(SPACE_DOUBLE); return; }
    if (u == 53u) { apply_para_spacing(SPACE_ONE_HALF); return; }
    if (ev.code == KEY_HOME) {
      state.wins[aw].cursor = 0u;
      state.wins[aw].caret_affinity_end = 0u;
      if (!shift) { state.wins[aw].sel_anchor = 0u; }
      state.wins[aw].desired_x = -1;
      state.wins[aw].layout_dirty = 2u;
      sync_cur_fmt_from_cursor();
      return;
    }
    if (ev.code == KEY_END) {
      state.wins[aw].cursor = state.wins[aw].doc_len;
      state.wins[aw].caret_affinity_end = 0u;
      if (!shift) { state.wins[aw].sel_anchor = state.wins[aw].doc_len; }
      state.wins[aw].desired_x = -1;
      state.wins[aw].layout_dirty = 2u;
      sync_cur_fmt_from_cursor();
      return;
    }
    if (ev.code == KEY_LEFT) {
      var p = state.wins[aw].cursor;
      while (p > 0u && !is_word_char(cell_char(docs.wins[aw].cells[p - 1u].ch_style))) { p -= 1u; }
      while (p > 0u && is_word_char(cell_char(docs.wins[aw].cells[p - 1u].ch_style))) { p -= 1u; }
      state.wins[aw].cursor = p;
      state.wins[aw].caret_affinity_end = 0u;
      if (!shift) { state.wins[aw].sel_anchor = p; }
      state.wins[aw].desired_x = -1;
      state.wins[aw].layout_dirty = 2u;
      sync_cur_fmt_from_cursor();
      return;
    }
    if (ev.code == KEY_RIGHT) {
      var p = state.wins[aw].cursor;
      let dlen = state.wins[aw].doc_len;
      while (p < dlen && is_word_char(cell_char(docs.wins[aw].cells[p].ch_style))) { p += 1u; }
      while (p < dlen && !is_word_char(cell_char(docs.wins[aw].cells[p].ch_style))) { p += 1u; }
      state.wins[aw].cursor = p;
      state.wins[aw].caret_affinity_end = 0u;
      if (!shift) { state.wins[aw].sel_anchor = p; }
      state.wins[aw].desired_x = -1;
      state.wins[aw].layout_dirty = 2u;
      sync_cur_fmt_from_cursor();
      return;
    }
    if (ev.code == KEY_ENTER) {
      push_undo();
      if (has_sel()) { delete_range(sel_min(), sel_max()); }
      insert_cell_at(state.wins[aw].cursor, CharCell((state.wins[aw].cur_ch_style & ~0xFFu) | 12u, state.wins[aw].cur_para_fmt));
      return;
    }
    return;
  }

  if (!has_open_win() || state.wins[aw].win_state == WIN_STATE_MIN) { return; }

  // Navigation & Editing Keys
  let ext = shift || ((state.ui_flags & UI_EXTEND) != 0u);
  if (ev.code == KEY_INSERT) {
    state.ui_flags ^= UI_OVERTYPE;
    return;
  }
  if (ev.code == KEY_LEFT) {
    if (has_sel() && !ext) {
      state.wins[aw].cursor = sel_min();
      state.wins[aw].sel_anchor = state.wins[aw].cursor;
    } else if (state.wins[aw].cursor > 0u) {
      state.wins[aw].cursor -= 1u;
      if (!ext) { state.wins[aw].sel_anchor = state.wins[aw].cursor; }
    }
    state.wins[aw].caret_affinity_end = 0u;
    state.wins[aw].desired_x = -1;
    state.wins[aw].layout_dirty = 2u;
    sync_cur_fmt_from_cursor();
    return;
  }
  if (ev.code == KEY_RIGHT) {
    if (has_sel() && !ext) {
      state.wins[aw].cursor = sel_max();
      state.wins[aw].sel_anchor = state.wins[aw].cursor;
    } else if (state.wins[aw].cursor < state.wins[aw].doc_len) {
      state.wins[aw].cursor += 1u;
      if (!ext) { state.wins[aw].sel_anchor = state.wins[aw].cursor; }
    }
    state.wins[aw].caret_affinity_end = 0u;
    state.wins[aw].desired_x = -1;
    state.wins[aw].layout_dirty = 2u;
    sync_cur_fmt_from_cursor();
    return;
  }
  if (ev.code == KEY_UP) { move_vertical(-1, ext); return; }
  if (ev.code == KEY_DOWN) { move_vertical(1, ext); return; }
  if (ev.code == KEY_PAGEUP || ev.code == KEY_PAGEDOWN) {
    let mr = compute_mdi_rects(state.wins[aw], ui, state.ui_flags);
    let step = max((mr.doc_y1 - mr.doc_y0) / 18, 4);
    move_vertical(select(step, -step, ev.code == KEY_PAGEUP), ext);
    return;
  }
  if (ev.code == KEY_HOME) {
    let ln = layouts.wins[aw].lines[min(state.wins[aw].caret_line, state.wins[aw].line_count - 1u)];
    state.wins[aw].cursor = ln.char_start;
    state.wins[aw].caret_affinity_end = 0u;
    if (!ext) { state.wins[aw].sel_anchor = state.wins[aw].cursor; }
    state.wins[aw].desired_x = -1;
    state.wins[aw].layout_dirty = 2u;
    sync_cur_fmt_from_cursor();
    return;
  }
  if (ev.code == KEY_END) {
    let ln = layouts.wins[aw].lines[min(state.wins[aw].caret_line, state.wins[aw].line_count - 1u)];
    var p = ln.char_end;
    if (p > ln.char_start && p <= state.wins[aw].doc_len) {
      let last_ch = cell_char(docs.wins[aw].cells[p - 1u].ch_style);
      if (last_ch == 10u || last_ch == 12u) { p -= 1u; }
    }
    state.wins[aw].cursor = min(p, state.wins[aw].doc_len);
    state.wins[aw].caret_affinity_end = select(0u, 1u, (ln.flags & LF_PARA_END) == 0u);
    if (!ext) { state.wins[aw].sel_anchor = state.wins[aw].cursor; }
    state.wins[aw].desired_x = -1;
    state.wins[aw].layout_dirty = 2u;
    sync_cur_fmt_from_cursor();
    return;
  }

  // Backspace (skip undo push if no-op at pos 0!)
  if (ev.code == KEY_BACKSPACE) {
    if (has_sel()) {
      push_undo();
      delete_range(sel_min(), sel_max());
    } else if (state.wins[aw].cursor > 0u) {
      push_undo();
      delete_range(state.wins[aw].cursor - 1u, state.wins[aw].cursor);
    } else {
      return;
    }
    state.wins[aw].desired_x = -1;
    sync_cur_fmt_from_cursor();
    return;
  }

  // Delete (skip undo push if no-op at EOF!)
  if (ev.code == KEY_DELETE) {
    if (has_sel()) {
      push_undo();
      delete_range(sel_min(), sel_max());
    } else if (state.wins[aw].cursor < state.wins[aw].doc_len) {
      push_undo();
      delete_range(state.wins[aw].cursor, state.wins[aw].cursor + 1u);
    } else {
      return;
    }
    state.wins[aw].desired_x = -1;
    sync_cur_fmt_from_cursor();
    return;
  }

  if (ev.code == KEY_ENTER) {
    push_undo();
    if (has_sel()) { delete_range(sel_min(), sel_max()); }
    insert_cell_at(state.wins[aw].cursor, CharCell((state.wins[aw].cur_ch_style & ~0xFFu) | 10u, state.wins[aw].cur_para_fmt));
    state.wins[aw].desired_x = -1;
    return;
  }
  if (ev.code == KEY_TAB) {
    push_undo();
    if (has_sel()) { delete_range(sel_min(), sel_max()); }
    insert_cell_at(state.wins[aw].cursor, CharCell((state.wins[aw].cur_ch_style & ~0xFFu) | 9u, state.wins[aw].cur_para_fmt));
    state.wins[aw].desired_x = -1;
    return;
  }

  if (ev.char_code >= 32u && ev.char_code < 127u) {
    push_undo();
    if (has_sel()) {
      delete_range(sel_min(), sel_max());
    } else if ((state.ui_flags & UI_OVERTYPE) != 0u && state.wins[aw].cursor < state.wins[aw].doc_len) {
      let cur_ch = cell_char(docs.wins[aw].cells[state.wins[aw].cursor].ch_style);
      if (cur_ch != 10u && cur_ch != 12u) {
        docs.wins[aw].cells[state.wins[aw].cursor] = CharCell((state.wins[aw].cur_ch_style & ~0xFFu) | ev.char_code, state.wins[aw].cur_para_fmt);
        state.wins[aw].cursor += 1u;
        state.wins[aw].sel_anchor = state.wins[aw].cursor;
        state.wins[aw].dirty = 1u;
        state.wins[aw].layout_dirty = 2u;
        state.wins[aw].desired_x = -1;
        return;
      }
    }
    insert_cell_at(state.wins[aw].cursor, CharCell((state.wins[aw].cur_ch_style & ~0xFFu) | ev.char_code, state.wins[aw].cur_para_fmt));
    state.wins[aw].desired_x = -1;
  }
}

// ============================================================================
// Pure GPU Mouse Down Handler (with GPU Double/Triple-Click Classification!)
// ============================================================================

fn handle_mousedown(mx: i32, my: i32, mods: u32, is_dbl: bool, is_triple: bool, ui: UiRects) {
  state.last_activity_ms = state.time_ms;
  let aw = aw_idx();
  let open_cnt = count_open_wins();
  let has_max = is_any_win_maximized();
  let short_m = (state.ui_flags & UI_SHORT_MENUS) != 0u;

  // 1. Open dropdown menu (including dialog system menu!)
  if (state.active_menu != MENU_NONE) {
    let orig = menu_dropdown_origin(
      state.active_menu, ui, has_max, short_m, state.wins[aw], state.ui_flags,
      state.active_dialog, state.dlg_x, state.dlg_y, state.dlg_pos_valid,
      state.viewport_w, state.viewport_h, open_cnt
    );
    let mw = menu_dropdown_width(state.active_menu);
    let cnt = menu_dropdown_count(state.active_menu, open_cnt);
    let mh = cnt * MENU_ITEM_H + 6;
    if (point_in_rect(mx, my, orig.x, orig.y, orig.x + mw, orig.y + mh)) {
      if (my >= orig.y + 3 && my < orig.y + 3 + cnt * MENU_ITEM_H) {
        let item = (my - (orig.y + 3)) / MENU_ITEM_H;
        if (item >= 0 && item < cnt && !menu_item_is_sep(state.active_menu, item)) {
          execute_menu_action(state.active_menu, item, ui);
          return;
        }
      }
      return;
    }
    state.active_menu = MENU_NONE;
    state.hover_menu_item = -1;
    // If modal dialog was open behind DLG_SYSTEM menu, fall through to dialog click
    if (state.active_dialog == DLG_NONE && my >= ui.menu_y1) {
      // Allow clicking immediately on another UI element
    }
  }

  // 2. Modal dialog active
  if (state.active_dialog != DLG_NONE) {
    handle_dialog_click(mx, my, is_dbl);
    return;
  }

  // 3. Outer App Title bar
  if (my >= ui.title_y0 && my < ui.title_y1) {
    if (mx >= ui.border && mx < ui.border + 20) {
      state.active_menu = MENU_SYSTEM;
      state.hover_menu_item = -1;
    } else if (mx >= i32(state.viewport_w) - ui.border - 40 && mx < i32(state.viewport_w) - ui.border - 20) {
      // Minimize active doc window
      if (has_open_win()) { state.wins[aw].win_state = WIN_STATE_MIN; }
    } else if (mx >= i32(state.viewport_w) - ui.border - 20 && mx < i32(state.viewport_w) - ui.border) {
      // Toggle maximize / restore active doc window
      if (has_open_win()) {
        state.wins[aw].win_state = select(WIN_STATE_MAX, WIN_STATE_NORMAL, state.wins[aw].win_state == WIN_STATE_MAX);
        state.wins[aw].layout_dirty = 1u;
      }
    }
    return;
  }

  // 4. Menu bar (includes Maximized Document System Menu & Restore button!)
  if (my >= ui.menu_y0 && my < ui.menu_y1) {
    if (has_max && mx >= ui.border && mx < ui.border + 20) {
      if (is_dbl) {
        request_close_mdi_win(aw);
      } else {
        state.active_menu = MENU_DOC_SYSTEM;
        state.hover_menu_item = -1;
        state.drag_mode = DRAG_MENU;
      }
      return;
    }
    if (has_max && mx >= i32(state.viewport_w) - ui.border - 22 && mx < i32(state.viewport_w) - ui.border) {
      state.wins[aw].win_state = WIN_STATE_NORMAL;
      state.wins[aw].layout_dirty = 1u;
      return;
    }
    for (var m = 0; m < 9; m++) {
      if (m == MENU_MACRO && short_m) { continue; }
      let x0 = menu_bar_x0(m, has_max, short_m);
      let x1 = menu_bar_x1(m, has_max, short_m);
      if (mx >= x0 && mx < x1) {
        state.active_menu = m;
        state.hover_menu_item = -1;
        state.drag_mode = DRAG_MENU;
        return;
      }
    }
    return;
  }

  // 5. Authentic 1989 Ribbon (Character formatting only: Font, Pts, B, I, K, U, W, D, x2, x_2, *)
  if ((state.ui_flags & UI_SHOW_RIBBON) != 0u && my >= ui.ribbon_y0 && my < ui.ribbon_y1) {
    let ry0 = ui.ribbon_y0 + 3;
    let ry1 = ui.ribbon_y0 + 25;
    if (my >= ry0 && my < ry1) {
      if (mx >= 44 && mx < 144) { state.active_menu = MENU_FONT_DROP; state.hover_menu_item = -1; return; }
      if (mx >= 178 && mx < 234) { state.active_menu = MENU_SIZE_DROP; state.hover_menu_item = -1; return; }
      if (mx >= 246 && mx < 270) { apply_ch_flag_toggle(CH_BOLD); return; }
      if (mx >= 272 && mx < 296) { apply_ch_flag_toggle(CH_ITALIC); return; }
      if (mx >= 298 && mx < 322) { apply_ch_flag_toggle(CH_SMALL_CAPS); return; }
      if (mx >= 324 && mx < 348) { apply_ch_flag_toggle(CH_UNDERLINE); return; }
      if (mx >= 350 && mx < 374) { apply_ch_flag_toggle(CH_WORD_UNDERLINE); return; }
      if (mx >= 376 && mx < 400) { apply_ch_flag_toggle(CH_DBL_UNDERLINE); return; }
      if (mx >= 410 && mx < 434) { apply_ch_flag_toggle(CH_SUPER); return; }
      if (mx >= 436 && mx < 460) { apply_ch_flag_toggle(CH_SUB); return; }
      if (mx >= 472 && mx < 498) { state.ui_flags ^= UI_SHOW_NONPRINT; return; }
    }
    return;
  }

  // 6. Authentic 1989 2-Row Ruler
  if ((state.ui_flags & UI_SHOW_RULER) != 0u && my >= ui.ruler_y0 && my < ui.ruler_y1) {
    // Top row: Style dropdown, Align (L/C/R/J), Line Space (1/1.5/2), Para Space (Closed/Open), Tab Types (L/C/R)
    if (my < ui.ruler_ctrl_y1) {
      let cy0 = ui.ruler_y0 + 2;
      let cy1 = ui.ruler_ctrl_y1 - 2;
      if (my >= cy0 && my < cy1) {
        if (mx >= 44 && mx < 150) { state.active_menu = MENU_STYLE_DROP; state.hover_menu_item = -1; return; }
        if (mx >= 162 && mx < 184) { apply_para_align(ALIGN_LEFT); return; }
        if (mx >= 186 && mx < 208) { apply_para_align(ALIGN_CENTER); return; }
        if (mx >= 210 && mx < 232) { apply_para_align(ALIGN_RIGHT); return; }
        if (mx >= 234 && mx < 256) { apply_para_align(ALIGN_JUSTIFY); return; }
        if (mx >= 266 && mx < 288) { apply_para_spacing(SPACE_SINGLE); return; }
        if (mx >= 290 && mx < 312) { apply_para_spacing(SPACE_ONE_HALF); return; }
        if (mx >= 314 && mx < 336) { apply_para_spacing(SPACE_DOUBLE); return; }
        if (mx >= 346 && mx < 368) { apply_para_space_before(false); return; }
        if (mx >= 370 && mx < 392) { apply_para_space_before(true); return; }
        if (mx >= 404 && mx < 426) { state.ruler_tab_type = 0u; return; }
        if (mx >= 428 && mx < 450) { state.ruler_tab_type = 1u; return; }
        if (mx >= 452 && mx < 474) { state.ruler_tab_type = 2u; return; }
      }
      return;
    }
    // Bottom row: Draggable indents & tab stops aligned to active document paper origin!
    if (!has_open_win() || state.wins[aw].win_state == WIN_STATE_MIN) { return; }
    let mr = compute_mdi_rects(state.wins[aw], ui, state.ui_flags);
    let rx0 = mr.paper_origin_x - state.wins[aw].scroll_x;
    let pf = state.wins[aw].cur_para_fmt;
    let left_px = rx0 + i32(para_left_e(pf)) * PX_PER_EIGHTH;
    let first_px = rx0 + clamp(i32(para_left_e(pf)) + para_first_rel_e(pf), 0, 44) * PX_PER_EIGHTH;
    let right_px = rx0 + TEXT_WIDTH_PX - i32(para_right_e(pf)) * PX_PER_EIGHTH;

    if (abs(mx - first_px) <= 8 && my < ui.ruler_ctrl_y1 + 11) {
      push_undo();
      state.drag_mode = DRAG_RULER_FIRST;
      state.drag_win = aw;
      return;
    }
    if (abs(mx - left_px) <= 8 && my >= ui.ruler_ctrl_y1 + 10) {
      push_undo();
      state.drag_mode = DRAG_RULER_LEFT;
      state.drag_win = aw;
      return;
    }
    if (abs(mx - right_px) <= 8) {
      push_undo();
      state.drag_mode = DRAG_RULER_RIGHT;
      state.drag_win = aw;
      return;
    }
    // Click scale to toggle tab stop
    let rel_e = (mx - rx0 + PX_PER_EIGHTH / 2) / PX_PER_EIGHTH;
    if (rel_e >= 2 && rel_e <= 50) {
      push_undo();
      let ue = u32(rel_e);
      var found: i32 = -1;
      for (var i = 0u; i < state.wins[aw].tab_count; i++) {
        if (abs(i32(state.wins[aw].tab_stops[i] & 0xFFu) - rel_e) <= 1) {
          found = i32(i);
          break;
        }
      }
      if (found >= 0) {
        let fi = u32(found);
        for (var i = fi; i + 1u < state.wins[aw].tab_count; i++) {
          state.wins[aw].tab_stops[i] = state.wins[aw].tab_stops[i + 1u];
        }
        state.wins[aw].tab_count -= 1u;
      } else if (state.wins[aw].tab_count < 16u) {
        state.wins[aw].tab_stops[state.wins[aw].tab_count] = ue | ((state.ruler_tab_type & 3u) << 8u);
        state.wins[aw].tab_count += 1u;
      }
      state.wins[aw].layout_dirty = 1u;
    }
    return;
  }

  // 7. Status bar
  if ((state.ui_flags & UI_SHOW_STATUS) != 0u && my >= ui.status_y0 && my < ui.status_y1) {
    let sx_ext = i32(state.viewport_w) - 165;
    let sx_ovr = i32(state.viewport_w) - 120;
    if (mx >= sx_ext && mx < sx_ext + 38) { state.ui_flags ^= UI_EXTEND; }
    else if (mx >= sx_ovr && mx < sx_ovr + 38) { state.ui_flags ^= UI_OVERTYPE; }
    return;
  }

  // 8. MDI Client Area — hit test topmost MDI child window (Z-ordered!)
  let hit_w = find_mdi_at(mx, my, ui);
  if (hit_w < 0) { return; }
  let wid = u32(hit_w);
  let was_active = (wid == aw);
  bring_mdi_to_front(wid);
  let mr = compute_mdi_rects(state.wins[wid], ui, state.ui_flags);

  // 8a. Minimized MDI document icon (movable + double-click restores!)
  if (state.wins[wid].win_state == WIN_STATE_MIN) {
    if (is_dbl) {
      state.wins[wid].win_state = WIN_STATE_NORMAL;
      state.wins[wid].layout_dirty = 1u;
    } else {
      state.drag_mode = DRAG_MDI_ICON;
      state.drag_win = wid;
      state.drag_start_x = mx;
      state.drag_start_y = my;
      state.drag_orig_x = state.wins[wid].min_x;
      state.drag_orig_y = state.wins[wid].min_y;
    }
    return;
  }

  // 8b. Restored MDI window border 8-way resize!
  let edge = hit_test_mdi_resize(mx, my, mr);
  if (edge != 0) {
    state.drag_mode = DRAG_MDI_RESIZE;
    state.drag_win = wid;
    state.drag_orig_val = edge;
    state.drag_start_x = mx;
    state.drag_start_y = my;
    state.drag_orig_x = state.wins[wid].x;
    state.drag_orig_y = state.wins[wid].y;
    state.drag_orig_w = state.wins[wid].w;
    state.drag_orig_h = state.wins[wid].h;
    return;
  }

  // 8c. Restored MDI child title bar (System Menu, Minimize, Maximize, Move drag, Dbl-click Maximize!)
  if (mr.has_frame && my >= mr.title_y0 && my < mr.title_y1) {
    // Child System Menu box
    if (mx >= mr.win_x0 + 4 && mx < mr.win_x0 + 23) {
      if (is_dbl) {
        request_close_mdi_win(wid);
      } else {
        state.active_menu = MENU_DOC_SYSTEM;
        state.hover_menu_item = -1;
      }
      return;
    }
    // Child Minimize button ▼
    if (mx >= mr.win_x1 - 42 && mx < mr.win_x1 - 23) {
      state.wins[wid].win_state = WIN_STATE_MIN;
      return;
    }
    // Child Maximize button ▲
    if (mx >= mr.win_x1 - 23 && mx < mr.win_x1 - 4) {
      state.wins[wid].win_state = WIN_STATE_MAX;
      state.wins[wid].layout_dirty = 1u;
      return;
    }
    // Double-click title bar toggles Maximize!
    if (is_dbl) {
      state.wins[wid].win_state = WIN_STATE_MAX;
      state.wins[wid].layout_dirty = 1u;
      return;
    }
    // Drag title bar to move MDI window!
    state.drag_mode = DRAG_MDI_MOVE;
    state.drag_win = wid;
    state.drag_start_x = mx;
    state.drag_start_y = my;
    state.drag_orig_x = state.wins[wid].x;
    state.drag_orig_y = state.wins[wid].y;
    return;
  }

  // 8d. Vertical scrollbar
  if (point_in_rect(mx, my, mr.vscroll_x0, mr.doc_y0, mr.vscroll_x1, mr.doc_y1)) {
    let view_h = max(mr.doc_y1 - mr.doc_y0, 40);
    if (my < mr.doc_y0 + 16) {
      state.wins[wid].scroll_y -= 28;
    } else if (my >= mr.doc_y1 - 16) {
      state.wins[wid].scroll_y += 28;
    } else {
      let track_y0 = mr.doc_y0 + 16;
      let track_h = max(view_h - 32, 16);
      let max_sy = max(i32(state.wins[wid].doc_height) - view_h + 40, 1);
      let thumb_h = clamp((view_h * track_h) / max(i32(state.wins[wid].doc_height), view_h), 18, track_h);
      let thumb_y = track_y0 + (state.wins[wid].scroll_y * max(track_h - thumb_h, 1)) / max_sy;
      if (my < thumb_y) {
        state.wins[wid].scroll_y -= view_h - 32;
      } else if (my >= thumb_y + thumb_h) {
        state.wins[wid].scroll_y += view_h - 32;
      } else {
        state.drag_mode = DRAG_VSCROLL;
        state.drag_win = wid;
        state.drag_start_y = my;
        state.drag_orig_val = state.wins[wid].scroll_y;
      }
    }
    clamp_scroll(wid, ui);
    return;
  }

  // 8e. Horizontal scrollbar
  if (point_in_rect(mx, my, mr.client_x0, mr.hscroll_y0, mr.vscroll_x0, mr.hscroll_y1)) {
    let bar_w = max(mr.vscroll_x0 - mr.client_x0, 48);
    if (mx < mr.client_x0 + 16) {
      state.wins[wid].scroll_x -= 32;
    } else if (mx >= mr.vscroll_x0 - 16) {
      state.wins[wid].scroll_x += 32;
    } else {
      state.drag_mode = DRAG_HSCROLL;
      state.drag_win = wid;
      state.drag_start_x = mx;
      state.drag_orig_val = state.wins[wid].scroll_x;
      _ = bar_w;
    }
    clamp_scroll(wid, ui);
    return;
  }

  // 8f. Document area click / double-click word / triple-click paragraph / drag selection
  if (point_in_rect(mx, my, mr.doc_x0, mr.doc_y0, mr.doc_x1, mr.doc_y1)) {
    let pos = hit_test_doc(wid, mx, my, mr);
    if (is_triple && was_active) {
      state.wins[wid].sel_anchor = para_start_of(pos);
      state.wins[wid].cursor = para_end_of(pos);
      state.wins[wid].layout_dirty = 1u;
      sync_cur_fmt_from_cursor();
      return;
    }
    if (is_dbl && was_active) {
      var s = pos;
      var e = pos;
      let dlen = state.wins[wid].doc_len;
      while (s > 0u && is_word_char(cell_char(docs.wins[wid].cells[s - 1u].ch_style))) { s -= 1u; }
      while (e < dlen && is_word_char(cell_char(docs.wins[wid].cells[e].ch_style))) { e += 1u; }
      state.wins[wid].sel_anchor = s;
      state.wins[wid].cursor = e;
      state.wins[wid].layout_dirty = 1u;
      sync_cur_fmt_from_cursor();
      return;
    }
    state.wins[wid].cursor = pos;
    if ((mods & MOD_SHIFT) == 0u && (state.ui_flags & UI_EXTEND) == 0u) {
      state.wins[wid].sel_anchor = pos;
    }
    state.wins[wid].desired_x = -1;
    state.wins[wid].layout_dirty = 1u;
    state.drag_mode = DRAG_SELECT;
    state.drag_win = wid;
    sync_cur_fmt_from_cursor();
  }
}

// ============================================================================
// Continuous Mouse Drag & Hover Tracking (with dt_ms autoscroll!)
// ============================================================================

fn handle_continuous_drag(ui: UiRects) {
  let mx = state.mouse_x;
  let my = state.mouse_y;
  let aw = aw_idx();
  let open_cnt = count_open_wins();
  let has_max = is_any_win_maximized();
  let short_m = (state.ui_flags & UI_SHORT_MENUS) != 0u;

  // Update menu hover (and switch top-level menus during press-drag-release!)
  if (state.active_menu != MENU_NONE) {
    if (state.drag_mode == DRAG_MENU && my >= ui.menu_y0 && my < ui.menu_y1) {
      for (var m = 0; m < 9; m++) {
        if (m == MENU_MACRO && short_m) { continue; }
        if (mx >= menu_bar_x0(m, has_max, short_m) && mx < menu_bar_x1(m, has_max, short_m)) {
          if (state.active_menu != m) {
            state.active_menu = m;
            state.hover_menu_item = -1;
          }
          break;
        }
      }
    }
    let orig = menu_dropdown_origin(
      state.active_menu, ui, has_max, short_m, state.wins[aw], state.ui_flags,
      state.active_dialog, state.dlg_x, state.dlg_y, state.dlg_pos_valid,
      state.viewport_w, state.viewport_h, open_cnt
    );
    let mw = menu_dropdown_width(state.active_menu);
    let cnt = menu_dropdown_count(state.active_menu, open_cnt);
    let mh = cnt * MENU_ITEM_H + 6;
    if (point_in_rect(mx, my, orig.x, orig.y + 3, orig.x + mw, orig.y + 3 + cnt * MENU_ITEM_H)) {
      let item = (my - (orig.y + 3)) / MENU_ITEM_H;
      if (item >= 0 && item < cnt && !menu_item_is_sep(state.active_menu, item)) {
        state.hover_menu_item = item;
      } else {
        state.hover_menu_item = -1;
      }
    } else {
      state.hover_menu_item = -1;
    }
  }

  if (state.drag_mode == DRAG_NONE || state.drag_mode == DRAG_MENU) { return; }
  if ((state.mouse_buttons & 1u) == 0u) {
    state.drag_mode = DRAG_NONE;
    return;
  }

  // Movable Modal Dialog drag!
  if (state.drag_mode == DRAG_DLG_MOVE && state.active_dialog != DLG_NONE) {
    let sz = dialog_size(state.active_dialog);
    let nx = state.drag_orig_x + (mx - state.drag_start_x);
    let ny = state.drag_orig_y + (my - state.drag_start_y);
    state.dlg_x = clamp(nx, 4, max(i32(state.viewport_w) - sz.x - 4, 4));
    state.dlg_y = clamp(ny, 4, max(i32(state.viewport_h) - sz.y - 4, 4));
    state.dlg_pos_valid = 1u;
    return;
  }

  let wid = min(state.drag_win, MAX_MDI_WINS - 1u);
  if (state.wins[wid].used == 0u) { state.drag_mode = DRAG_NONE; return; }

  // Movable MDI Document Window drag!
  if (state.drag_mode == DRAG_MDI_MOVE) {
    let mdi_w = max(ui.mdi_x1 - ui.mdi_x0, 260);
    let mdi_h = max(ui.mdi_y1 - ui.mdi_y0, 160);
    let nx = state.drag_orig_x + (mx - state.drag_start_x);
    let ny = state.drag_orig_y + (my - state.drag_start_y);
    state.wins[wid].x = clamp(nx, -state.wins[wid].w + 80, max(mdi_w - 60, 0));
    state.wins[wid].y = clamp(ny, 0, max(mdi_h - 32, 0));
    return;
  }

  // Movable Minimized MDI Icon drag!
  if (state.drag_mode == DRAG_MDI_ICON) {
    let mdi_w = max(ui.mdi_x1 - ui.mdi_x0, 120);
    let mdi_h = max(ui.mdi_y1 - ui.mdi_y0, 80);
    state.wins[wid].min_x = clamp(state.drag_orig_x + (mx - state.drag_start_x), 4, max(mdi_w - 80, 4));
    state.wins[wid].min_y = clamp(state.drag_orig_y + (my - state.drag_start_y), 4, max(mdi_h - 52, 4));
    return;
  }

  // 8-Way Resizable MDI Document Window drag!
  if (state.drag_mode == DRAG_MDI_RESIZE) {
    let edge = state.drag_orig_val;
    let dx = mx - state.drag_start_x;
    let dy = my - state.drag_start_y;
    let mdi_w = max(ui.mdi_x1 - ui.mdi_x0, 260);
    let mdi_h = max(ui.mdi_y1 - ui.mdi_y0, 160);
    var nx = state.drag_orig_x;
    var ny = state.drag_orig_y;
    var nw = state.drag_orig_w;
    var nh = state.drag_orig_h;
    if ((edge & EDGE_RIGHT) != 0) {
      nw = clamp(state.drag_orig_w + dx, 240, max(mdi_w - nx, 240));
    }
    if ((edge & EDGE_BOTTOM) != 0) {
      nh = clamp(state.drag_orig_h + dy, 140, max(mdi_h - ny, 140));
    }
    if ((edge & EDGE_LEFT) != 0) {
      let max_dx = state.drag_orig_w - 240;
      let cdx = clamp(dx, -state.drag_orig_x, max_dx);
      nx = state.drag_orig_x + cdx;
      nw = state.drag_orig_w - cdx;
    }
    if ((edge & EDGE_TOP) != 0) {
      let max_dy = state.drag_orig_h - 140;
      let cdy = clamp(dy, -state.drag_orig_y, max_dy);
      ny = state.drag_orig_y + cdy;
      nh = state.drag_orig_h - cdy;
    }
    state.wins[wid].x = nx;
    state.wins[wid].y = ny;
    state.wins[wid].w = nw;
    state.wins[wid].h = nh;
    clamp_scroll(wid, ui);
    return;
  }

  let mr = compute_mdi_rects(state.wins[wid], ui, state.ui_flags);

  if (state.drag_mode == DRAG_SELECT) {
    let pos = hit_test_doc(wid, mx, clamp(my, mr.doc_y0, mr.doc_y1 - 1), mr);
    if (pos != state.wins[wid].cursor) {
      state.wins[wid].cursor = pos;
      state.wins[wid].layout_dirty = 1u;
    }
    // dt_ms-driven refresh-rate-independent autoscroll!
    let scroll_step = max(i32(input.dt_ms) / 2, 4);
    if (my < mr.doc_y0) {
      state.wins[wid].scroll_y -= scroll_step;
      clamp_scroll(wid, ui);
    } else if (my > mr.doc_y1) {
      state.wins[wid].scroll_y += scroll_step;
      clamp_scroll(wid, ui);
    }
  } else if (state.drag_mode == DRAG_VSCROLL) {
    let view_h = max(mr.doc_y1 - mr.doc_y0, 40);
    let track_h = max(view_h - 32, 16);
    let max_sy = max(i32(state.wins[wid].doc_height) - view_h + 40, 1);
    let thumb_h = clamp((view_h * track_h) / max(i32(state.wins[wid].doc_height), view_h), 18, track_h);
    let dy = my - state.drag_start_y;
    state.wins[wid].scroll_y = state.drag_orig_val + (dy * max_sy) / max(track_h - thumb_h, 1);
    clamp_scroll(wid, ui);
  } else if (state.drag_mode == DRAG_HSCROLL) {
    let dx = mx - state.drag_start_x;
    state.wins[wid].scroll_x = state.drag_orig_val + dx * 2;
    clamp_scroll(wid, ui);
  } else if (state.drag_mode == DRAG_RULER_FIRST || state.drag_mode == DRAG_RULER_LEFT || state.drag_mode == DRAG_RULER_RIGHT) {
    let rx0 = mr.paper_origin_x - state.wins[wid].scroll_x;
    let rel_e = clamp((mx - rx0 + PX_PER_EIGHTH / 2) / PX_PER_EIGHTH, 0, 48);
    let pf = state.wins[wid].cur_para_fmt;
    let cur_lf = para_left_e(pf);
    let cur_fr = para_first_rel_e(pf);
    let cur_rt = para_right_e(pf);
    if (state.drag_mode == DRAG_RULER_FIRST) {
      let new_fr = clamp(rel_e - i32(cur_lf), -24, 24);
      if (new_fr != cur_fr) { apply_para_indents_no_undo(cur_lf, new_fr, cur_rt); }
    } else if (state.drag_mode == DRAG_RULER_LEFT) {
      let new_lf = u32(clamp(rel_e, 0, 36));
      if (new_lf != cur_lf) { apply_para_indents_no_undo(new_lf, cur_fr, cur_rt); }
    } else if (state.drag_mode == DRAG_RULER_RIGHT) {
      let new_rt = u32(clamp(TEXT_WIDTH_EIGHTHS - rel_e, 0, 36));
      if (new_rt != cur_rt) { apply_para_indents_no_undo(cur_lf, cur_fr, new_rt); }
    }
  }
}

// ============================================================================
// Pure GPU Cursor Shape Classifier (Windows 3.0 Arrow, I-Beam, Resize, Move!)
// ============================================================================

fn update_cursor_shape(ui: UiRects) {
  let mx = state.mouse_x;
  let my = state.mouse_y;

  if (state.drag_mode == DRAG_DLG_MOVE || state.drag_mode == DRAG_MDI_MOVE || state.drag_mode == DRAG_MDI_ICON) {
    state.cursor_shape = CUR_MOVE;
    return;
  }
  if (state.drag_mode == DRAG_MDI_RESIZE) {
    let e = state.drag_orig_val;
    if ((e == (EDGE_LEFT | EDGE_TOP)) || (e == (EDGE_RIGHT | EDGE_BOTTOM))) { state.cursor_shape = CUR_SIZE_NWSE; return; }
    if ((e == (EDGE_RIGHT | EDGE_TOP)) || (e == (EDGE_LEFT | EDGE_BOTTOM))) { state.cursor_shape = CUR_SIZE_NESW; return; }
    if ((e & (EDGE_LEFT | EDGE_RIGHT)) != 0) { state.cursor_shape = CUR_SIZE_WE; return; }
    state.cursor_shape = CUR_SIZE_NS;
    return;
  }
  if (state.drag_mode == DRAG_SELECT) {
    state.cursor_shape = CUR_IBEAM;
    return;
  }
  if (state.active_menu != MENU_NONE || state.active_dialog != DLG_NONE) {
    state.cursor_shape = CUR_ARROW;
    return;
  }

  let hit_w = find_mdi_at(mx, my, ui);
  if (hit_w >= 0) {
    let wid = u32(hit_w);
    let mr = compute_mdi_rects(state.wins[wid], ui, state.ui_flags);
    let e = hit_test_mdi_resize(mx, my, mr);
    if (e != 0) {
      if ((e == (EDGE_LEFT | EDGE_TOP)) || (e == (EDGE_RIGHT | EDGE_BOTTOM))) { state.cursor_shape = CUR_SIZE_NWSE; return; }
      if ((e == (EDGE_RIGHT | EDGE_TOP)) || (e == (EDGE_LEFT | EDGE_BOTTOM))) { state.cursor_shape = CUR_SIZE_NESW; return; }
      if ((e & (EDGE_LEFT | EDGE_RIGHT)) != 0) { state.cursor_shape = CUR_SIZE_WE; return; }
      state.cursor_shape = CUR_SIZE_NS;
      return;
    }
    if (state.wins[wid].win_state != WIN_STATE_MIN && point_in_rect(mx, my, mr.doc_x0, mr.doc_y0, mr.doc_x1, mr.doc_y1)) {
      state.cursor_shape = CUR_IBEAM;
      return;
    }
  }
  state.cursor_shape = CUR_ARROW;
}

fn update_hover_tooltip(ui: UiRects) {
  let mx = state.mouse_x;
  let my = state.mouse_y;
  var tip: u32 = TIP_NONE;
  var tx: i32 = mx;
  var ty: i32 = my + 18;

  if (state.active_menu == MENU_NONE && state.active_dialog == DLG_NONE && state.drag_mode == DRAG_NONE && (state.ui_flags & UI_MOUSE_IN_WIN) != 0u) {
    // Ribbon controls
    if ((state.ui_flags & UI_SHOW_RIBBON) != 0u && my >= ui.ribbon_y0 + 3 && my < ui.ribbon_y0 + 25) {
      ty = ui.ribbon_y1 + 2;
      if (mx >= 44 && mx < 144)       { tip = TIP_FONT;       tx = 44; }
      else if (mx >= 178 && mx < 234) { tip = TIP_SIZE;       tx = 178; }
      else if (mx >= 246 && mx < 270) { tip = TIP_BOLD;       tx = 246; }
      else if (mx >= 272 && mx < 296) { tip = TIP_ITALIC;     tx = 272; }
      else if (mx >= 298 && mx < 322) { tip = TIP_SMALL_CAPS; tx = 298; }
      else if (mx >= 324 && mx < 348) { tip = TIP_UNDERLINE;  tx = 324; }
      else if (mx >= 350 && mx < 374) { tip = TIP_WORD_UL;    tx = 350; }
      else if (mx >= 376 && mx < 400) { tip = TIP_DBL_UL;     tx = 376; }
      else if (mx >= 410 && mx < 434) { tip = TIP_SUPER;      tx = 410; }
      else if (mx >= 436 && mx < 460) { tip = TIP_SUB;        tx = 436; }
      else if (mx >= 472 && mx < 498) { tip = TIP_SHOW_ALL;   tx = 472; }
    } else if ((state.ui_flags & UI_SHOW_RULER) != 0u && my >= ui.ruler_y0 + 2 && my < ui.ruler_ctrl_y1 - 2) {
      // Ruler top-row controls
      ty = ui.ruler_ctrl_y1 + 2;
      if (mx >= 44 && mx < 150)       { tip = TIP_STYLE;       tx = 44; }
      else if (mx >= 162 && mx < 184) { tip = TIP_ALIGN_L;     tx = 162; }
      else if (mx >= 186 && mx < 208) { tip = TIP_ALIGN_C;     tx = 186; }
      else if (mx >= 210 && mx < 232) { tip = TIP_ALIGN_R;     tx = 210; }
      else if (mx >= 234 && mx < 256) { tip = TIP_ALIGN_J;     tx = 234; }
      else if (mx >= 266 && mx < 288) { tip = TIP_SPACE_1;     tx = 266; }
      else if (mx >= 290 && mx < 312) { tip = TIP_SPACE_15;    tx = 290; }
      else if (mx >= 314 && mx < 336) { tip = TIP_SPACE_2;     tx = 314; }
      else if (mx >= 346 && mx < 368) { tip = TIP_PARA_CLOSED; tx = 346; }
      else if (mx >= 370 && mx < 392) { tip = TIP_PARA_OPEN;   tx = 370; }
      else if (mx >= 404 && mx < 426) { tip = TIP_TAB_L;       tx = 404; }
      else if (mx >= 428 && mx < 450) { tip = TIP_TAB_C;       tx = 428; }
      else if (mx >= 452 && mx < 474) { tip = TIP_TAB_R;       tx = 452; }
    }
  }

  if (tip != state.hover_tip_id) {
    state.hover_tip_id = tip;
    state.hover_tip_x = tx;
    state.hover_tip_y = ty;
    state.hover_tip_since = state.time_ms;
  }
}

// ============================================================================
// Main Update Entry Point
// ============================================================================

@compute @workgroup_size(1)
fn update_main() {
  if (state.initialized == 0u) { return; }

  let prev_vw = state.viewport_w;
  let prev_vh = state.viewport_h;
  state.viewport_w = max(input.viewport_w, 320u);
  state.viewport_h = max(input.viewport_h, 240u);
  state.mouse_x = input.mouse_x;
  state.mouse_y = input.mouse_y;
  state.mouse_buttons = input.mouse_buttons & 0xFFu;
  state.time_ms = input.time_ms;
  state.frame_count += 1u;

  if ((input.mouse_buttons & MOUSE_FLAG_IN_WIN) != 0u) {
    state.ui_flags |= UI_MOUSE_IN_WIN;
  } else {
    state.ui_flags &= ~UI_MOUSE_IN_WIN;
  }
  if ((input.mouse_buttons & MOUSE_FLAG_FOCUSED) != 0u) {
    state.ui_flags |= UI_APP_FOCUSED;
  } else {
    state.ui_flags &= ~UI_APP_FOCUSED;
  }

  if (prev_vw != state.viewport_w || prev_vh != state.viewport_h) {
    for (var w = 0u; w < MAX_MDI_WINS; w++) {
      if (state.wins[w].used != 0u) {
        state.wins[w].layout_dirty = 1u;
      }
    }
  }

  // Expire temporary status bar message
  if (state.status_msg_code != STATUS_NONE && state.time_ms >= state.status_msg_until) {
    state.status_msg_code = STATUS_NONE;
  }

  // Process raw input events (recomputing fresh ui rects each iteration!)
  let ev_count = min(input.event_count, MAX_EVENTS);
  for (var i = 0u; i < ev_count; i++) {
    let ev = input.events[i];
    let ui = compute_ui_rects(state.viewport_w, state.viewport_h, state.ui_flags);

    if (ev.kind == EVT_FOCUS) {
      if (ev.code == 0u) {
        state.ui_flags &= ~UI_APP_FOCUSED;
        state.drag_mode = DRAG_NONE;
      } else {
        state.ui_flags |= UI_APP_FOCUSED;
      }
    } else if (ev.kind == EVT_POINTER_CANCEL) {
      state.drag_mode = DRAG_NONE;
    } else if (ev.kind == EVT_KEYDOWN) {
      handle_keydown(ev, ui);
    } else if (ev.kind == EVT_MOUSEDOWN) {
      // Only left mouse button (code == 0) triggers WinWord clicks/drags!
      if (ev.code != 0u) { continue; }
      let same_spot = abs(ev.x - state.last_click_x) <= 5 && abs(ev.y - state.last_click_y) <= 5;
      let fast_enough = (state.time_ms >= state.last_click_ms) && (state.time_ms - state.last_click_ms <= 420u);
      let region_sig = (state.active_dialog << 4u) | select(0u, 1u, state.active_menu != MENU_NONE);
      if (same_spot && fast_enough && region_sig == state.last_click_region) {
        state.click_count += 1u;
      } else {
        state.click_count = 1u;
      }
      state.last_click_ms = state.time_ms;
      state.last_click_x = ev.x;
      state.last_click_y = ev.y;
      state.last_click_region = region_sig;
      let is_dbl = (state.click_count == 2u);
      let is_triple = (state.click_count >= 3u);
      handle_mousedown(ev.x, ev.y, ev.mods, is_dbl, is_triple, ui);
      // If a modal dialog opened/closed or menu closed, reset click_count so next click won't replay dblclick!
      let post_sig = (state.active_dialog << 4u) | select(0u, 1u, state.active_menu != MENU_NONE);
      if (post_sig != region_sig) {
        state.click_count = 0u;
      }
    } else if (ev.kind == EVT_MOUSEUP) {
      if (ev.code != 0u) { continue; }
      // Press-drag-release menu selection (authentic Windows 3.0!)
      if (state.drag_mode == DRAG_MENU && state.active_menu != MENU_NONE) {
        let aw = aw_idx();
        let open_cnt = count_open_wins();
        let has_max = is_any_win_maximized();
        let short_m = (state.ui_flags & UI_SHORT_MENUS) != 0u;
        let orig = menu_dropdown_origin(
          state.active_menu, ui, has_max, short_m, state.wins[aw], state.ui_flags,
          state.active_dialog, state.dlg_x, state.dlg_y, state.dlg_pos_valid,
          state.viewport_w, state.viewport_h, open_cnt
        );
        let mw = menu_dropdown_width(state.active_menu);
        let cnt = menu_dropdown_count(state.active_menu, open_cnt);
        if (point_in_rect(ev.x, ev.y, orig.x, orig.y + 3, orig.x + mw, orig.y + 3 + cnt * MENU_ITEM_H)) {
          let item = (ev.y - (orig.y + 3)) / MENU_ITEM_H;
          if (item >= 0 && item < cnt && !menu_item_is_sep(state.active_menu, item)) {
            execute_menu_action(state.active_menu, item, ui);
          }
        }
      }
      state.drag_mode = DRAG_NONE;
    } else if (ev.kind == EVT_WHEEL) {
      if (state.active_dialog == DLG_NONE && has_open_win()) {
        // Normalize DOM deltaMode (0=pixel, 1=line, 2=page) purely on GPU!
        var mult: i32 = 1;
        if (ev.code == 1u) { mult = 18; }
        else if (ev.code == 2u) { mult = 240; }
        let hit_w = find_mdi_at(state.mouse_x, state.mouse_y, ui);
        let tw = select(aw_idx(), u32(hit_w), hit_w >= 0);
        if (state.wins[tw].used != 0u && state.wins[tw].win_state != WIN_STATE_MIN) {
          state.wins[tw].scroll_y += (ev.y * mult) / 2;
          state.wins[tw].scroll_x += (ev.x * mult) / 2;
          clamp_scroll(tw, ui);
        }
      }
    }
  }

  let ui_final = compute_ui_rects(state.viewport_w, state.viewport_h, state.ui_flags);
  handle_continuous_drag(ui_final);
  update_cursor_shape(ui_final);
  update_hover_tooltip(ui_final);
}
