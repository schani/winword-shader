// ============================================================================
// Microsoft Word for Windows 1.0 — 100% GPU Shader Implementation
// layout.wgsl: Multi-window MDI GPU word-wrap, alignment, justification,
// tabs, space-before, page-break-before, pagination & caret computation.
// ============================================================================

@group(0) @binding(0) var<storage, read_write> state: AppState;
@group(0) @binding(1) var<storage, read> docs: DocsBuffer;
@group(0) @binding(2) var<storage, read_write> layouts: LayoutsBuffer;
@group(0) @binding(3) var<storage, read> font_buf: array<u32, 380000>;

fn next_tab_stop_px(wid: u32, cur_x: i32) -> i32 {
  var best: i32 = 99999;
  let tc = state.wins[wid].tab_count;
  for (var i = 0u; i < tc; i++) {
    let tx = i32(state.wins[wid].tab_stops[i] & 0xFFu) * PX_PER_EIGHTH;
    if (tx > cur_x + 4 && tx < best) {
      best = tx;
    }
  }
  if (best < 99999) {
    return best;
  }
  return ((cur_x / 40) + 1) * 40;
}

fn layout_one_win(wid: u32) {
  let doc_len = min(state.wins[wid].doc_len, MAX_DOC_CHARS);
  let view_mode = state.wins[wid].view_mode;

  // Word count & paragraph count
  var words: u32 = 0u;
  var in_word = false;
  var paras: u32 = 1u;
  for (var i = 0u; i < doc_len; i++) {
    let c = cell_char(docs.wins[wid].cells[i].ch_style);
    if (c == 10u) {
      paras += 1u;
      in_word = false;
    } else if (c == 32u || c == 9u || c == 12u) {
      in_word = false;
    } else if (!in_word) {
      in_word = true;
      words += 1u;
    }
  }
  state.wins[wid].word_count = words;
  state.wins[wid].para_count = paras;

  var line_idx: u32 = 0u;
  var pos: u32 = 0u;
  var para_start = true;
  var cur_page: u32 = 1u;
  var page_y: i32 = 0;
  var cur_y: i32 = select(14, PAGE_MARGIN_Y, view_mode == VIEW_PAGE);
  var pending_page_break = false;

  loop {
    if (line_idx >= MAX_LINES - 1u) { break; }

    var pf: u32;
    var default_ch: u32;
    if (pos < doc_len) {
      pf = docs.wins[wid].cells[pos].para_fmt;
      default_ch = docs.wins[wid].cells[pos].ch_style;
    } else {
      pf = state.wins[wid].cur_para_fmt;
      default_ch = state.wins[wid].cur_ch_style;
    }

    let left_px = i32(para_left_e(pf)) * PX_PER_EIGHTH;
    let first_px = clamp(left_px + para_first_rel_e(pf) * PX_PER_EIGHTH, 0, TEXT_WIDTH_PX - 60);
    let indent_x = select(clamp(left_px, 0, TEXT_WIDTH_PX - 60), first_px, para_start);
    let right_limit = clamp(TEXT_WIDTH_PX - i32(para_right_e(pf)) * PX_PER_EIGHTH, indent_x + 40, TEXT_WIDTH_PX);
    let avail_w = max(right_limit - indent_x, 40);

    let extra_before: i32 = select(0, 12, view_mode != VIEW_DRAFT && para_start && para_space_before(pf) && line_idx > 0u);
    let pbb = (view_mode != VIEW_DRAFT && para_start && para_page_break(pf) && page_y > 0);

    // Handle empty trailing line at end of document
    if (pos >= doc_len) {
      var lh: u32 = size_line_h(cell_size_idx(default_ch));
      var bl: u32 = size_baseline(cell_size_idx(default_ch));
      if (view_mode == VIEW_DRAFT) {
        lh = 16u;
        bl = 11u;
      } else {
        let sp = para_spacing(pf);
        if (sp == SPACE_ONE_HALF) { lh = (lh * 3u) / 2u; }
        else if (sp == SPACE_DOUBLE) { lh = lh * 2u; }
      }

      if (pending_page_break || pbb || (page_y > 0 && page_y + extra_before + i32(lh) > PAGE_BODY_HEIGHT)) {
        cur_page += 1u;
        page_y = 0;
        if (view_mode == VIEW_PAGE) {
          cur_y = i32(cur_page - 1u) * (PAGE_HEIGHT_PX + PAGE_GAP_PX) + PAGE_MARGIN_Y;
        } else if (view_mode == VIEW_NORMAL) {
          cur_y += 10;
        }
      } else if (extra_before > 0) {
        cur_y += extra_before;
        page_y += extra_before;
      }

      var x_left = indent_x;
      let al = para_align(pf);
      if (view_mode != VIEW_DRAFT) {
        if (al == ALIGN_CENTER) { x_left = indent_x + avail_w / 2; }
        else if (al == ALIGN_RIGHT) { x_left = right_limit; }
      }

      var lflags: u32 = LF_PARA_END | ((cur_page & 0xFFu) << 4u) | ((para_style(pf) & 0xFu) << 12u);
      if (para_start) { lflags |= LF_PARA_START; }
      if (pending_page_break || pbb) { lflags |= LF_PAGE_BREAK; }

      layouts.wins[wid].lines[line_idx] = LineInfo(pos, pos, cur_y, lh, bl, 0u, x_left, lflags);
      line_idx += 1u;
      cur_y += i32(lh);
      page_y += i32(lh);
      break;
    }

    // Measure characters to find wrap point for this line
    let line_start = pos;
    var scan = pos;
    var x = indent_x;
    var last_break_pos: u32 = 0u;
    var has_break = false;
    var hit_para_end = false;
    var hit_page_break = false;

    while (scan < doc_len) {
      let cell = docs.wins[wid].cells[scan];
      let ch = cell_char(cell.ch_style);
      if (ch == 10u) {
        scan += 1u;
        hit_para_end = true;
        break;
      }
      if (ch == 12u) {
        scan += 1u;
        hit_para_end = true;
        hit_page_break = true;
        break;
      }

      var adv: i32;
      if (ch == 9u) {
        let nxt = next_tab_stop_px(wid, x);
        adv = max(nxt - x, 8);
      } else {
        adv = i32(styled_char_advance(cell.ch_style, view_mode));
      }

      if (scan > line_start && x + adv > right_limit) {
        if (has_break && last_break_pos > line_start) {
          scan = last_break_pos;
        }
        break;
      }

      x += adv;
      scan += 1u;

      if (ch == 32u || ch == 9u || ch == 45u) {
        last_break_pos = scan;
        has_break = true;
      }
    }

    let line_end = scan;
    // EOF ends the last line of the paragraph (fixes EOF justification bug!)
    let is_para_last_line = hit_para_end || (line_end >= doc_len);

    // Second pass over line: max height, baseline, visible width, space count
    var max_h: u32 = 16u;
    var max_bl: u32 = 11u;
    var space_count: u32 = 0u;

    var vis_end = line_end;
    while (vis_end > line_start) {
      let c = cell_char(docs.wins[wid].cells[vis_end - 1u].ch_style);
      if (c == 10u || c == 12u) {
        vis_end -= 1u;
      } else if (!is_para_last_line && c == 32u) {
        vis_end -= 1u;
      } else {
        break;
      }
    }

    var raw_x = indent_x;
    var vis_w: i32 = 0;
    for (var i = line_start; i < line_end; i++) {
      let cs = docs.wins[wid].cells[i].ch_style;
      let ch = cell_char(cs);
      if (view_mode != VIEW_DRAFT) {
        let sidx = cell_size_idx(cs);
        max_h = max(max_h, size_line_h(sidx));
        max_bl = max(max_bl, size_baseline(sidx));
      }
      var adv: i32 = 0;
      if (ch == 10u || ch == 12u) {
        adv = 0;
      } else if (ch == 9u) {
        let nxt = next_tab_stop_px(wid, raw_x);
        adv = max(nxt - raw_x, 8);
      } else {
        adv = i32(styled_char_advance(cs, view_mode));
      }
      raw_x += adv;
      if (i < vis_end) {
        vis_w = raw_x - indent_x;
        if (ch == 32u) {
          space_count += 1u;
        }
      }
    }

    // Apply line spacing
    var line_h = max_h;
    if (view_mode == VIEW_DRAFT) {
      line_h = 16u;
      max_bl = 11u;
    } else {
      let sp = para_spacing(pf);
      if (sp == SPACE_ONE_HALF) { line_h = (max_h * 3u) / 2u; }
      else if (sp == SPACE_DOUBLE) { line_h = max_h * 2u; }
    }

    // Pagination check
    var is_pbreak_line = pending_page_break || pbb;
    if (pending_page_break || pbb || (page_y > 0 && page_y + extra_before + i32(line_h) > PAGE_BODY_HEIGHT)) {
      cur_page += 1u;
      page_y = 0;
      is_pbreak_line = true;
      if (view_mode == VIEW_PAGE) {
        cur_y = i32(cur_page - 1u) * (PAGE_HEIGHT_PX + PAGE_GAP_PX) + PAGE_MARGIN_Y;
      } else if (view_mode == VIEW_NORMAL) {
        cur_y += 10;
      }
    } else if (extra_before > 0) {
      cur_y += extra_before;
      page_y += extra_before;
    }
    pending_page_break = hit_page_break;

    // Alignment & justification (do not justify last line of paragraph or EOF!)
    let al = para_align(pf);
    var x_shift: i32 = 0;
    var do_justify = false;
    var extra_total: i32 = 0;
    if (view_mode != VIEW_DRAFT) {
      if (al == ALIGN_CENTER) {
        x_shift = max((avail_w - vis_w) / 2, 0);
      } else if (al == ALIGN_RIGHT) {
        x_shift = max(avail_w - vis_w, 0);
      } else if (al == ALIGN_JUSTIFY && !is_para_last_line && space_count > 0u && vis_w < avail_w) {
        do_justify = true;
        extra_total = avail_w - vis_w;
      }
    }

    // Populate exact per-character X positions & widths (consistent tab widths!)
    var cx = indent_x + x_shift;
    var unshifted_x = indent_x;
    var sp_seen: u32 = 0u;
    for (var i = line_start; i < line_end; i++) {
      let cs = docs.wins[wid].cells[i].ch_style;
      let ch = cell_char(cs);
      var adv: i32 = 0;
      var raw_adv: i32 = 0;
      if (ch == 10u || ch == 12u) {
        adv = 6;
        raw_adv = 0;
      } else if (ch == 9u) {
        let nxt = next_tab_stop_px(wid, unshifted_x);
        raw_adv = max(nxt - unshifted_x, 8);
        adv = raw_adv;
      } else {
        raw_adv = i32(styled_char_advance(cs, view_mode));
        adv = raw_adv;
        if (do_justify && ch == 32u && i < vis_end) {
          let base_add = extra_total / i32(space_count);
          let rem = extra_total % i32(space_count);
          adv += base_add + select(0, 1, i32(sp_seen) < rem);
          sp_seen += 1u;
        }
      }
      layouts.wins[wid].char_x[i] = pack_char_x(cx, u32(max(adv, 0)));
      if (ch != 10u && ch != 12u) {
        cx += adv;
        unshifted_x += raw_adv;
      }
    }

    var lflags: u32 = ((cur_page & 0xFFu) << 4u) | ((para_style(pf) & 0xFu) << 12u);
    if (para_start) { lflags |= LF_PARA_START; }
    if (hit_para_end) { lflags |= LF_PARA_END; }
    if (is_pbreak_line) { lflags |= LF_PAGE_BREAK; }
    if (do_justify) { lflags |= LF_JUSTIFY; }

    layouts.wins[wid].lines[line_idx] = LineInfo(
      line_start,
      line_end,
      cur_y,
      line_h,
      max_bl,
      u32(max(vis_w, 0)),
      indent_x + x_shift,
      lflags
    );
    line_idx += 1u;
    cur_y += i32(line_h);
    page_y += i32(line_h);
    pos = line_end;
    para_start = hit_para_end;

    if (pos >= doc_len && !hit_para_end) {
      break;
    }
  }

  state.wins[wid].line_count = max(line_idx, 1u);
  state.wins[wid].total_pages = cur_page;
  if (view_mode == VIEW_PAGE) {
    state.wins[wid].doc_height = cur_page * u32(PAGE_HEIGHT_PX + PAGE_GAP_PX) + 40u;
  } else {
    state.wins[wid].doc_height = u32(max(cur_y + 48, 200));
  }

  // Locate Caret (with soft-wrap affinity!)
  let cur = min(state.wins[wid].cursor, doc_len);
  let pref_end = (state.wins[wid].caret_affinity_end != 0u);
  var c_line: u32 = state.wins[wid].line_count - 1u;
  for (var li = 0u; li < state.wins[wid].line_count; li++) {
    let ln = layouts.wins[wid].lines[li];
    if (cur < ln.char_end) {
      c_line = li;
      break;
    }
    if (cur == ln.char_end && li + 1u == state.wins[wid].line_count) {
      c_line = li;
      break;
    }
    if (cur == ln.char_end && (ln.flags & LF_PARA_END) == 0u && pref_end) {
      c_line = li;
      break;
    }
  }

  let cl = layouts.wins[wid].lines[c_line];
  state.wins[wid].caret_line = c_line;
  state.wins[wid].caret_col = cur - cl.char_start;
  state.wins[wid].caret_page = (cl.flags >> 4u) & 0xFFu;
  state.wins[wid].caret_y = cl.y_top;
  state.wins[wid].caret_h = cl.height;

  if (cur < cl.char_end && cur < doc_len) {
    state.wins[wid].caret_x = unpack_char_x(layouts.wins[wid].char_x[cur]);
  } else if (cl.char_end > cl.char_start && cl.char_end - 1u < doc_len) {
    let last_i = cl.char_end - 1u;
    let last_ch = cell_char(docs.wins[wid].cells[last_i].ch_style);
    if (last_ch == 10u || last_ch == 12u) {
      state.wins[wid].caret_x = unpack_char_x(layouts.wins[wid].char_x[last_i]);
    } else {
      state.wins[wid].caret_x = unpack_char_x(layouts.wins[wid].char_x[last_i]) + i32(unpack_char_w(layouts.wins[wid].char_x[last_i]));
    }
  } else {
    state.wins[wid].caret_x = cl.x_left;
  }

  // Auto-scroll to caret when requested (layout_dirty == 2u)
  if (state.wins[wid].layout_dirty == 2u) {
    let ui = compute_ui_rects(max(state.viewport_w, 320u), max(state.viewport_h, 240u), state.ui_flags);
    let mr = compute_mdi_rects(state.wins[wid], ui, state.ui_flags);
    let view_h = max(mr.doc_y1 - mr.doc_y0, 40);
    let cy = state.wins[wid].caret_y;
    let ch = i32(max(state.wins[wid].caret_h, 16u));
    if (cy < state.wins[wid].scroll_y + 12) {
      state.wins[wid].scroll_y = max(cy - 12, 0);
    } else if (cy + ch > state.wins[wid].scroll_y + view_h - 12) {
      state.wins[wid].scroll_y = max(cy + ch - view_h + 12, 0);
    }
    let max_sy = max(i32(state.wins[wid].doc_height) - view_h + 40, 0);
    state.wins[wid].scroll_y = clamp(state.wins[wid].scroll_y, 0, max_sy);
  }

  state.wins[wid].layout_dirty = 0u;
}

@compute @workgroup_size(1)
fn layout_main() {
  if (state.initialized == 0u) {
    return;
  }
  for (var wid = 0u; wid < MAX_MDI_WINS; wid++) {
    if (state.wins[wid].used != 0u && state.wins[wid].layout_dirty != 0u) {
      layout_one_win(wid);
    }
  }
}
