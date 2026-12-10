// ============================================================================
// Microsoft Word for Windows 1.0 — 100% GPU Shader Implementation
// pdf_export.wgsl: 100% GPU Compute Shader PDF 1.4 Binary File Generator
//
// Constructs a complete, spec-compliant PDF 1.4 binary file byte-for-byte in
// GPU storage memory (pdf_buf):
//   - Binary PDF 1.4 header, Catalog, Pages, 12 Base-14 Type 1 Fonts,
//     shared Resources, Info metadata, per-page vector Content Streams,
//     backpatched /Length fields, 20-byte xref table, trailer & %%EOF.
//   - Full typography: Times/Helvetica/Courier x Regular/Bold/Italic/BoldItalic,
//     8-24pt, Left/Center/Right/Justified (native PDF Tw), indents, tabs,
//     Small Caps, Superscript, Subscript, continuous/word/double underline,
//     strikethrough, Print Range (All/Current/Pages), collated Copies, and
//     Draft Quality (Courier 10pt + dotted underlines).
//   - Zero PDF syntax, layout, escaping, or formatting executes on the CPU.
// ============================================================================

@group(0) @binding(0) var<storage, read_write> state: AppState;
@group(0) @binding(1) var<storage, read> docs: DocsBuffer;
@group(0) @binding(2) var<storage, read> layouts: LayoutsBuffer;
@group(0) @binding(3) var<storage, read_write> pdf_buf: array<u32, 131072>;

const PDF_HDR_WORDS: u32 = 16u;
const PDF_MAX_BYTES: u32 = (131072u - 16u) * 4u;
const PDF_MAX_OUT_PAGES: u32 = 110u;

// Adobe PostScript Base-14 AFM advance widths (1/100 em, ASCII 32..126)
var<private> PDF_W_TIMES_R: array<u32, 24> = array<u32, 24>(
  0x32292119u, 0x214e5332u, 0x38322121u, 0x1c192119u, 0x32323232u, 0x32323232u,
  0x1c1c3232u, 0x2c383838u, 0x4343485cu, 0x48383d48u, 0x48272148u, 0x4848593du,
  0x38434838u, 0x5e48483du, 0x213d4848u, 0x322f211cu, 0x2c322c21u, 0x32212c32u,
  0x321c1c32u, 0x32324e1cu, 0x27213232u, 0x4832321cu, 0x302c3232u, 0x32363014u
);
var<private> PDF_W_TIMES_B: array<u32, 24> = array<u32, 24>(
  0x32382119u, 0x21536432u, 0x39322121u, 0x1c192119u, 0x32323232u, 0x32323232u,
  0x21213232u, 0x32393939u, 0x4843485du, 0x4e3d4348u, 0x4e32274eu, 0x4e485e43u,
  0x38484e3du, 0x64484843u, 0x21434848u, 0x323a211cu, 0x2c383221u, 0x32212c38u,
  0x38211c38u, 0x3238531cu, 0x272c3838u, 0x48323821u, 0x272c3232u, 0x32342716u
);
var<private> PDF_W_HELV_R: array<u32, 24> = array<u32, 24>(
  0x38241c1cu, 0x16435938u, 0x3a272121u, 0x1c1c211cu, 0x38383838u, 0x38383838u,
  0x1c1c3838u, 0x383a3a3au, 0x48434366u, 0x4e3d4348u, 0x43321c48u, 0x4e485338u,
  0x43484e43u, 0x5e43483du, 0x1c3d4343u, 0x382f1c1cu, 0x32383816u, 0x381c3838u,
  0x32161638u, 0x38385316u, 0x32213838u, 0x4832381cu, 0x21323232u, 0x323a211au
);
var<private> PDF_W_HELV_B: array<u32, 24> = array<u32, 24>(
  0x382f211cu, 0x1c485938u, 0x3a272121u, 0x1c1c211cu, 0x38383838u, 0x38383838u,
  0x21213838u, 0x3d3a3a3au, 0x48484862u, 0x4e3d4348u, 0x48381c48u, 0x4e48533du,
  0x43484e43u, 0x5e43483du, 0x213d4343u, 0x383a211cu, 0x383d381cu, 0x3d21383du,
  0x381c1c3du, 0x3d3d591cu, 0x38273d3du, 0x4e383d21u, 0x27323838u, 0x323a271cu
);

// Packed static PDF 1.4 syntax ROM (all generated on GPU, zero CPU bytes)
const ROM_HDR_OFF: u32 = 0u; const ROM_HDR_LEN: u32 = 15u;
const ROM_OBJ_OFF: u32 = 15u; const ROM_OBJ_LEN: u32 = 7u;
const ROM_ENDOBJ_OFF: u32 = 22u; const ROM_ENDOBJ_LEN: u32 = 8u;
const ROM_CATALOG_OFF: u32 = 30u; const ROM_CATALOG_LEN: u32 = 33u;
const ROM_PAGES_A_OFF: u32 = 63u; const ROM_PAGES_A_LEN: u32 = 23u;
const ROM_PAGES_B_OFF: u32 = 86u; const ROM_PAGES_B_LEN: u32 = 9u;
const ROM_PAGES_C_OFF: u32 = 95u; const ROM_PAGES_C_LEN: u32 = 3u;
const ROM_REF_OFF: u32 = 98u; const ROM_REF_LEN: u32 = 4u;
const ROM_FONT_PRE_OFF: u32 = 102u; const ROM_FONT_PRE_LEN: u32 = 42u;
const ROM_FONT_SUF_OFF: u32 = 144u; const ROM_FONT_SUF_LEN: u32 = 30u;
const ROM_FN0_OFF: u32 = 174u; const ROM_FN0_LEN: u32 = 11u;
const ROM_FN1_OFF: u32 = 185u; const ROM_FN1_LEN: u32 = 10u;
const ROM_FN2_OFF: u32 = 195u; const ROM_FN2_LEN: u32 = 12u;
const ROM_FN3_OFF: u32 = 207u; const ROM_FN3_LEN: u32 = 16u;
const ROM_FN4_OFF: u32 = 223u; const ROM_FN4_LEN: u32 = 9u;
const ROM_FN5_OFF: u32 = 232u; const ROM_FN5_LEN: u32 = 14u;
const ROM_FN6_OFF: u32 = 246u; const ROM_FN6_LEN: u32 = 17u;
const ROM_FN7_OFF: u32 = 263u; const ROM_FN7_LEN: u32 = 21u;
const ROM_FN8_OFF: u32 = 284u; const ROM_FN8_LEN: u32 = 7u;
const ROM_FN9_OFF: u32 = 291u; const ROM_FN9_LEN: u32 = 12u;
const ROM_FN10_OFF: u32 = 303u; const ROM_FN10_LEN: u32 = 15u;
const ROM_FN11_OFF: u32 = 318u; const ROM_FN11_LEN: u32 = 19u;
const ROM_RES_OFF: u32 = 337u; const ROM_RES_LEN: u32 = 144u;
const ROM_PAGE_A_OFF: u32 = 481u; const ROM_PAGE_A_LEN: u32 = 81u;
const ROM_PAGE_B_OFF: u32 = 562u; const ROM_PAGE_B_LEN: u32 = 7u;
const ROM_STREAM_A_OFF: u32 = 569u; const ROM_STREAM_A_LEN: u32 = 11u;
const ROM_STREAM_B_OFF: u32 = 580u; const ROM_STREAM_B_LEN: u32 = 19u;
const ROM_STREAM_C_OFF: u32 = 599u; const ROM_STREAM_C_LEN: u32 = 10u;
const ROM_INFO_A_OFF: u32 = 609u; const ROM_INFO_A_LEN: u32 = 11u;
const ROM_INFO_B_OFF: u32 = 620u; const ROM_INFO_B_LEN: u32 = 121u;
const ROM_XREF_A_OFF: u32 = 741u; const ROM_XREF_A_LEN: u32 = 7u;
const ROM_XREF_FREE_OFF: u32 = 748u; const ROM_XREF_FREE_LEN: u32 = 21u;
const ROM_XREF_ENT_OFF: u32 = 769u; const ROM_XREF_ENT_LEN: u32 = 10u;
const ROM_TRAIL_A_OFF: u32 = 779u; const ROM_TRAIL_A_LEN: u32 = 17u;
const ROM_TRAIL_B_OFF: u32 = 796u; const ROM_TRAIL_B_LEN: u32 = 19u;
const ROM_TRAIL_C_OFF: u32 = 815u; const ROM_TRAIL_C_LEN: u32 = 18u;
const ROM_EOF_OFF: u32 = 833u; const ROM_EOF_LEN: u32 = 7u;
const ROM_INIT_G_OFF: u32 = 840u; const ROM_INIT_G_LEN: u32 = 18u;
const ROM_BT_OFF: u32 = 858u; const ROM_BT_LEN: u32 = 5u;
const ROM_TF_OFF: u32 = 863u; const ROM_TF_LEN: u32 = 4u;
const ROM_TZ_OFF: u32 = 867u; const ROM_TZ_LEN: u32 = 4u;
const ROM_TW_OFF: u32 = 871u; const ROM_TW_LEN: u32 = 4u;
const ROM_TM_A_OFF: u32 = 875u; const ROM_TM_A_LEN: u32 = 8u;
const ROM_TM_B_OFF: u32 = 883u; const ROM_TM_B_LEN: u32 = 5u;
const ROM_TJ_ET_OFF: u32 = 888u; const ROM_TJ_ET_LEN: u32 = 8u;
const ROM_LINE_Q_OFF: u32 = 896u; const ROM_LINE_Q_LEN: u32 = 2u;
const ROM_LINE_DQ_OFF: u32 = 898u; const ROM_LINE_DQ_LEN: u32 = 16u;
const ROM_LINE_W_OFF: u32 = 914u; const ROM_LINE_W_LEN: u32 = 3u;
const ROM_LINE_M_OFF: u32 = 917u; const ROM_LINE_M_LEN: u32 = 3u;
const ROM_LINE_L_OFF: u32 = 920u; const ROM_LINE_L_LEN: u32 = 7u;

var<private> PDF_ROM: array<u32, 232> = array<u32, 232>(
  0x46445025u, 0x342e312du, 0xe3e2250au, 0x200ad3cfu, 0x626f2030u, 0x650a0a6au,
  0x626f646eu, 0x3c3c0a6au, 0x79542f20u, 0x2f206570u, 0x61746143u, 0x20676f6cu,
  0x6761502fu, 0x32207365u, 0x52203020u, 0x3c3e3e20u, 0x542f203cu, 0x20657079u,
  0x6761502fu, 0x2f207365u, 0x7364694bu, 0x205d5b20u, 0x756f432fu, 0x2020746eu,
  0x30203e3eu, 0x3c3c5220u, 0x79542f20u, 0x2f206570u, 0x746e6f46u, 0x75532f20u,
  0x70797462u, 0x542f2065u, 0x31657079u, 0x61422f20u, 0x6f466573u, 0x2f20746eu,
  0x6e452f20u, 0x69646f63u, 0x2f20676eu, 0x416e6957u, 0x4569736eu, 0x646f636eu,
  0x20676e69u, 0x69543e3eu, 0x2d73656du, 0x616d6f52u, 0x6d69546eu, 0x422d7365u,
  0x54646c6fu, 0x73656d69u, 0x6174492du, 0x5463696cu, 0x73656d69u, 0x6c6f422du,
  0x61744964u, 0x4863696cu, 0x65766c65u, 0x61636974u, 0x766c6548u, 0x63697465u,
  0x6f422d61u, 0x6548646cu, 0x7465766cu, 0x2d616369u, 0x696c624fu, 0x48657571u,
  0x65766c65u, 0x61636974u, 0x6c6f422du, 0x6c624f64u, 0x65757169u, 0x72756f43u,
  0x43726569u, 0x6972756fu, 0x422d7265u, 0x43646c6fu, 0x6972756fu, 0x4f2d7265u,
  0x71696c62u, 0x6f436575u, 0x65697275u, 0x6f422d72u, 0x624f646cu, 0x7571696cu,
  0x203c3c65u, 0x6e6f462fu, 0x3c3c2074u, 0x30462f20u, 0x30203320u, 0x2f205220u,
  0x34203146u, 0x52203020u, 0x32462f20u, 0x30203520u, 0x2f205220u, 0x36203346u,
  0x52203020u, 0x34462f20u, 0x30203720u, 0x2f205220u, 0x38203546u, 0x52203020u,
  0x36462f20u, 0x30203920u, 0x2f205220u, 0x31203746u, 0x20302030u, 0x462f2052u,
  0x31312038u, 0x52203020u, 0x39462f20u, 0x20323120u, 0x20522030u, 0x3031462fu,
  0x20333120u, 0x20522030u, 0x3131462fu, 0x20343120u, 0x20522030u, 0x3e203e3eu,
  0x203c3c3eu, 0x7079542fu, 0x502f2065u, 0x20656761u, 0x7261502fu, 0x20746e65u,
  0x20302032u, 0x4d2f2052u, 0x61696465u, 0x20786f42u, 0x3020305bu, 0x32313620u,
  0x32393720u, 0x522f205du, 0x756f7365u, 0x73656372u, 0x20353120u, 0x20522030u,
  0x6e6f432fu, 0x746e6574u, 0x30202073u, 0x3e205220u, 0x203c3c3eu, 0x6e654c2fu,
  0x20687467u, 0x20202020u, 0x20202020u, 0x0a3e3e20u, 0x65727473u, 0x0a0a6d61u,
  0x73646e65u, 0x61657274u, 0x203c3c6du, 0x7469542fu, 0x2820656cu, 0x432f2029u,
  0x74616572u, 0x2820726fu, 0x7263694du, 0x666f736fu, 0x6f572074u, 0x66206472u,
  0x5720726fu, 0x6f646e69u, 0x31207377u, 0x2d20302eu, 0x55504720u, 0x61685320u,
  0x20726564u, 0x74696445u, 0x296e6f69u, 0x72502f20u, 0x6375646fu, 0x28207265u,
  0x47626557u, 0x57205550u, 0x204c5347u, 0x706d6f43u, 0x20657475u, 0x64616853u,
  0x50207265u, 0x31204644u, 0x4520342eu, 0x6e69676eu, 0x3e202965u, 0x6572783eu,
  0x20300a66u, 0x3030300au, 0x30303030u, 0x20303030u, 0x33353536u, 0x20662035u,
  0x3030200au, 0x20303030u, 0x740a206eu, 0x6c696172u, 0x3c0a7265u, 0x532f203cu,
  0x20657a69u, 0x6f522f20u, 0x3120746fu, 0x52203020u, 0x6e492f20u, 0x20206f66u,
  0x20522030u, 0x730a3e3eu, 0x74726174u, 0x66657278u, 0x25250a0au, 0x0a464f45u,
  0x20302030u, 0x67722030u, 0x30203020u, 0x52203020u, 0x54420a47u, 0x20462f0au,
  0x200a6654u, 0x200a7a54u, 0x310a7754u, 0x30203020u, 0x20203120u, 0x280a6d54u,
  0x6a542029u, 0x0a54450au, 0x20712071u, 0x352e315bu, 0x352e3120u, 0x2030205du,
  0x77202064u, 0x206d2020u, 0x53206c20u, 0x000a5120u
);

var<private> pdf_pos: u32 = 0u;
var<private> obj_off: array<u32, 256>;

// ============================================================================
// Low-Level GPU Byte Stream Writers
// ============================================================================

fn pdf_put_byte(b: u32) {
  if (pdf_pos >= PDF_MAX_BYTES) { return; }
  let wi = PDF_HDR_WORDS + (pdf_pos >> 2u);
  let sh = (pdf_pos & 3u) * 8u;
  if (sh == 0u) {
    pdf_buf[wi] = b & 0xFFu;
  } else {
    pdf_buf[wi] = pdf_buf[wi] | ((b & 0xFFu) << sh);
  }
  pdf_pos += 1u;
}

fn pdf_patch_byte(pos: u32, b: u32) {
  if (pos >= PDF_MAX_BYTES) { return; }
  let wi = PDF_HDR_WORDS + (pos >> 2u);
  let sh = (pos & 3u) * 8u;
  pdf_buf[wi] = (pdf_buf[wi] & ~(0xFFu << sh)) | ((b & 0xFFu) << sh);
}

fn pdf_put_rom(off: u32, n: u32) {
  for (var i = 0u; i < n; i++) {
    let idx = off + i;
    let b = (PDF_ROM[idx >> 2u] >> ((idx & 3u) * 8u)) & 0xFFu;
    pdf_put_byte(b);
  }
}

fn pdf_put_uint(val: u32) {
  var d = 1000000000u;
  var started = false;
  var v = val;
  for (var i = 0u; i < 10u; i++) {
    let q = v / d;
    if (q != 0u || started || d == 1u) {
      pdf_put_byte(48u + q);
      started = true;
    }
    v = v - q * d;
    d = d / 10u;
  }
}

fn pdf_put_10dig(val: u32) {
  var d = 1000000000u;
  var v = val;
  for (var i = 0u; i < 10u; i++) {
    let q = v / d;
    pdf_put_byte(48u + q);
    v = v - q * d;
    d = d / 10u;
  }
}

fn pdf_put_fixed1(val: f32) {
  var av = val;
  if (av < 0.0) {
    pdf_put_byte(45u);
    av = -av;
  }
  let sc = u32(round(av * 10.0));
  let ip = sc / 10u;
  let fp = sc % 10u;
  pdf_put_uint(ip);
  if (fp != 0u) {
    pdf_put_byte(46u);
    pdf_put_byte(48u + fp);
  }
}

fn pdf_patch_uint9(pos: u32, val: u32) {
  var d = 100000000u;
  var started = false;
  var v = val;
  var off = 0u;
  for (var i = 0u; i < 9u; i++) {
    let q = v / d;
    if (q != 0u || started || d == 1u) {
      pdf_patch_byte(pos + off, 48u + q);
      off += 1u;
      started = true;
    }
    v = v - q * d;
    d = d / 10u;
  }
}

fn pdf_put_escaped_char(ch: u32) {
  var c = ch;
  if (c < 32u || c > 126u) { c = 32u; }
  if (c == 40u || c == 41u || c == 92u) {
    pdf_put_byte(92u);
  }
  pdf_put_byte(c);
}

fn pdf_begin_obj(id: u32) {
  if (id < 256u) {
    obj_off[id] = pdf_pos;
  }
  pdf_put_uint(id);
  pdf_put_rom(ROM_OBJ_OFF, ROM_OBJ_LEN);
}

fn pdf_end_obj() {
  pdf_put_rom(ROM_ENDOBJ_OFF, ROM_ENDOBJ_LEN);
}

fn pdf_put_font_name(idx: u32) {
  switch (idx) {
    case 0u:  { pdf_put_rom(ROM_FN0_OFF, ROM_FN0_LEN); }
    case 1u:  { pdf_put_rom(ROM_FN1_OFF, ROM_FN1_LEN); }
    case 2u:  { pdf_put_rom(ROM_FN2_OFF, ROM_FN2_LEN); }
    case 3u:  { pdf_put_rom(ROM_FN3_OFF, ROM_FN3_LEN); }
    case 4u:  { pdf_put_rom(ROM_FN4_OFF, ROM_FN4_LEN); }
    case 5u:  { pdf_put_rom(ROM_FN5_OFF, ROM_FN5_LEN); }
    case 6u:  { pdf_put_rom(ROM_FN6_OFF, ROM_FN6_LEN); }
    case 7u:  { pdf_put_rom(ROM_FN7_OFF, ROM_FN7_LEN); }
    case 8u:  { pdf_put_rom(ROM_FN8_OFF, ROM_FN8_LEN); }
    case 9u:  { pdf_put_rom(ROM_FN9_OFF, ROM_FN9_LEN); }
    case 10u: { pdf_put_rom(ROM_FN10_OFF, ROM_FN10_LEN); }
    default:  { pdf_put_rom(ROM_FN11_OFF, ROM_FN11_LEN); }
  }
}

// ============================================================================
// Base-14 Typography & Metrics
// ============================================================================

struct PdfCharInfo {
  ch: u32,
  font_id: u32,
  pt: f32,
  base_pt: f32,
  y_off: f32,
  w_pt: f32,
  style_key: u32,
};

fn pdf_afm_width_em(font_id: u32, ch: u32) -> f32 {
  let fam = font_id >> 2u;
  if (fam == 2u) { return 0.60; } // Courier monospace
  let idx = clamp(i32(ch) - 32, 0, 94);
  let wi = u32(idx) >> 2u;
  let sh = (u32(idx) & 3u) * 8u;
  let is_bold = (font_id & 1u) != 0u;
  var word: u32;
  if (fam == 0u) {
    word = select(PDF_W_TIMES_R[wi], PDF_W_TIMES_B[wi], is_bold);
  } else {
    word = select(PDF_W_HELV_R[wi], PDF_W_HELV_B[wi], is_bold);
  }
  let pct = (word >> sh) & 0xFFu;
  return f32(pct) * 0.01;
}

fn pdf_char_info(cs: u32) -> PdfCharInfo {
  var ch = cell_char(cs);
  let flags = cell_flags(cs);
  let fam = min(cell_font(cs), 2u);
  let bold = select(0u, 1u, (flags & CH_BOLD) != 0u);
  let ital = select(0u, 2u, (flags & CH_ITALIC) != 0u);
  let font_id = fam * 4u + bold + ital;
  let base_pt = f32(size_pt_num(cell_size_idx(cs)));
  var pt = base_pt;
  var y_off: f32 = 0.0;
  var sub_mode = 0u;

  if ((flags & CH_SMALL_CAPS) != 0u && ch >= 97u && ch <= 122u) {
    ch -= 32u;
    pt = base_pt * 0.78;
    sub_mode = 1u;
  }
  if ((flags & CH_SUPER) != 0u) {
    pt = base_pt * 0.68;
    y_off = base_pt * 0.36;
    sub_mode = 2u;
  } else if ((flags & CH_SUB) != 0u) {
    pt = base_pt * 0.68;
    y_off = -base_pt * 0.20;
    sub_mode = 3u;
  }

  let w_pt = pdf_afm_width_em(font_id, ch) * pt;
  let style_key = font_id | (cell_size_idx(cs) << 4u) | (sub_mode << 8u);
  return PdfCharInfo(ch, font_id, pt, base_pt, y_off, w_pt, style_key);
}

// ============================================================================
// Vector Stroke & Decoration Helpers
// ============================================================================

fn pdf_emit_rule(x0: f32, x1: f32, y: f32, lw: f32, dotted: bool) {
  if (x1 <= x0 + 0.2) { return; }
  if (dotted) {
    pdf_put_rom(ROM_LINE_DQ_OFF, ROM_LINE_DQ_LEN);
  } else {
    pdf_put_rom(ROM_LINE_Q_OFF, ROM_LINE_Q_LEN);
  }
  pdf_put_fixed1(lw);
  pdf_put_rom(ROM_LINE_W_OFF, ROM_LINE_W_LEN);
  pdf_put_fixed1(x0);
  pdf_put_byte(32u);
  pdf_put_fixed1(y);
  pdf_put_rom(ROM_LINE_M_OFF, ROM_LINE_M_LEN);
  pdf_put_fixed1(x1);
  pdf_put_byte(32u);
  pdf_put_fixed1(y);
  pdf_put_rom(ROM_LINE_L_OFF, ROM_LINE_L_LEN);
}

fn pdf_emit_run_decos(
  wid: u32,
  r_start: u32,
  r_end: u32,
  start_x: f32,
  base_y: f32,
  tz_mul: f32,
  tw_pt: f32
) {
  // Scan 4 decoration kinds independently over [r_start, r_end)
  for (var kind = 0u; kind < 4u; kind++) {
    var span_on = false;
    var sx0: f32 = start_x;
    var sx1: f32 = start_x;
    var cx: f32 = start_x;
    var span_pt: f32 = 10.0;

    for (var i = r_start; i < r_end; i++) {
      let cs = docs.wins[wid].cells[i].ch_style;
      let ci = pdf_char_info(cs);
      let ch_raw = cell_char(cs);
      let cw = ci.w_pt * tz_mul + select(0.0, tw_pt, ch_raw == 32u);

      var active_k = false;
      if (kind == 0u) {
        active_k = (cs & CH_UNDERLINE) != 0u && (cs & CH_DBL_UNDERLINE) == 0u;
      } else if (kind == 1u) {
        active_k = (cs & CH_WORD_UNDERLINE) != 0u && ch_raw != 32u;
      } else if (kind == 2u) {
        active_k = (cs & CH_DBL_UNDERLINE) != 0u;
      } else {
        active_k = (cs & CH_STRIKE) != 0u;
      }

      if (active_k) {
        if (!span_on) {
          span_on = true;
          sx0 = cx;
          span_pt = ci.base_pt;
        }
        sx1 = cx + cw;
      } else if (span_on) {
        if (kind == 0u || kind == 1u) {
          let uy = base_y - max(span_pt * 0.14, 1.3);
          pdf_emit_rule(sx0, sx1, uy, max(span_pt * 0.06, 0.55), false);
        } else if (kind == 2u) {
          let lw = max(span_pt * 0.05, 0.45);
          pdf_emit_rule(sx0, sx1, base_y - max(span_pt * 0.11, 1.1), lw, false);
          pdf_emit_rule(sx0, sx1, base_y - max(span_pt * 0.25, 2.5), lw, false);
        } else {
          let sy = base_y + span_pt * 0.28;
          pdf_emit_rule(sx0, sx1, sy, max(span_pt * 0.055, 0.5), false);
        }
        span_on = false;
      }
      cx += cw;
    }

    if (span_on) {
      if (kind == 0u || kind == 1u) {
        let uy = base_y - max(span_pt * 0.14, 1.3);
        pdf_emit_rule(sx0, sx1, uy, max(span_pt * 0.06, 0.55), false);
      } else if (kind == 2u) {
        let lw = max(span_pt * 0.05, 0.45);
        pdf_emit_rule(sx0, sx1, base_y - max(span_pt * 0.11, 1.1), lw, false);
        pdf_emit_rule(sx0, sx1, base_y - max(span_pt * 0.25, 2.5), lw, false);
      } else {
        let sy = base_y + span_pt * 0.28;
        pdf_emit_rule(sx0, sx1, sy, max(span_pt * 0.055, 0.5), false);
      }
    }
  }
}

// ============================================================================
// Page Content Stream Emitter
// ============================================================================

fn pdf_emit_page_content(wid: u32, target_pg: u32, draft: bool) {
  let doc_len = min(state.wins[wid].doc_len, MAX_DOC_CHARS);
  let line_count = min(state.wins[wid].line_count, MAX_LINES);
  pdf_put_rom(ROM_INIT_G_OFF, ROM_INIT_G_LEN);

  var has_y0 = false;
  var page_y0: i32 = 0;
  var active_tw: u32 = 0u;
  var active_tz: u32 = 1000u;

  for (var li = 0u; li < line_count; li++) {
    let ln = layouts.wins[wid].lines[li];
    let pg = (ln.flags >> 4u) & 0xFFu;
    if (pg != target_pg) { continue; }
    if (!has_y0) {
      has_y0 = true;
      page_y0 = ln.y_top;
    }

    let c_start = min(ln.char_start, doc_len);
    let c_end = min(ln.char_end, doc_len);
    if (c_start >= c_end) { continue; }

    let is_para_last = (ln.flags & LF_PARA_END) != 0u || (c_end >= doc_len);
    var vis_end = c_end;
    while (vis_end > c_start) {
      let c = cell_char(docs.wins[wid].cells[vis_end - 1u].ch_style);
      if (c == 10u || c == 12u) {
        vis_end -= 1u;
      } else if (!is_para_last && c == 32u) {
        vis_end -= 1u;
      } else {
        break;
      }
    }
    if (vis_end <= c_start) { continue; }

    let rel_y = ln.y_top - page_y0;
    let base_y = clamp(720.0 - f32(rel_y + i32(ln.baseline)) * 0.9, 36.0, 760.0);

    let pf = docs.wins[wid].cells[c_start].para_fmt;
    let is_para_start = (ln.flags & LF_PARA_START) != 0u;
    let left_px = i32(para_left_e(pf)) * PX_PER_EIGHTH;
    let first_px = clamp(left_px + para_first_rel_e(pf) * PX_PER_EIGHTH, 0, TEXT_WIDTH_PX - 60);
    let indent_px = select(clamp(left_px, 0, TEXT_WIDTH_PX - 60), first_px, is_para_start);
    let right_px = clamp(TEXT_WIDTH_PX - i32(para_right_e(pf)) * PX_PER_EIGHTH, indent_px + 40, TEXT_WIDTH_PX);
    let indent_pt = 72.0 + f32(indent_px) * 0.9;
    let right_pt = 72.0 + f32(right_px) * 0.9;
    let avail_pt = max(right_pt - indent_pt, 36.0);

    if (draft) {
      // Draft Quality: Courier 9pt monospace with dotted underline on styled runs
      let draft_cw: f32 = 5.4;
      var dmx: f32 = indent_pt;
      var d_has_tab = false;
      for (var k = c_start; k < vis_end; k++) {
        let ch = cell_char(docs.wins[wid].cells[k].ch_style);
        if (ch == 10u || ch == 12u) { continue; }
        if (ch == 9u) {
          d_has_tab = true;
          let cxp = layouts.wins[wid].char_x[k];
          let tab_end_px = unpack_char_x(cxp) + i32(unpack_char_w(cxp));
          dmx = max(dmx + draft_cw, 72.0 + f32(tab_end_px) * 0.9);
        } else {
          dmx += draft_cw;
        }
      }
      let d_line_w = dmx - indent_pt;
      var d_tz: f32 = 100.0;
      if (!d_has_tab && d_line_w > avail_pt && d_line_w > 1.0) {
        d_tz = clamp((avail_pt / d_line_w) * 100.0, 72.0, 100.0);
      }
      let d_want_tz = u32(round(d_tz * 10.0));
      let d_tz_mul = d_tz * 0.01;

      var cur_x = indent_pt;
      var i = c_start;
      while (i < vis_end) {
        let cs0 = docs.wins[wid].cells[i].ch_style;
        let ch0 = cell_char(cs0);
        if (ch0 == 10u || ch0 == 12u) { i += 1u; continue; }
        if (ch0 == 9u) {
          let cxp = layouts.wins[wid].char_x[i];
          let tab_end_px = unpack_char_x(cxp) + i32(unpack_char_w(cxp));
          cur_x = max(cur_x + draft_cw, 72.0 + f32(tab_end_px) * 0.9);
          i += 1u;
          continue;
        }
        let styled0 = (cs0 & (CH_BOLD | CH_ITALIC | CH_UNDERLINE | CH_DBL_UNDERLINE | CH_WORD_UNDERLINE | CH_STRIKE)) != 0u;
        let r_start = i;
        var r_end = i + 1u;
        while (r_end < vis_end) {
          let cs1 = docs.wins[wid].cells[r_end].ch_style;
          let ch1 = cell_char(cs1);
          if (ch1 == 9u || ch1 == 10u || ch1 == 12u) { break; }
          let styled1 = (cs1 & (CH_BOLD | CH_ITALIC | CH_UNDERLINE | CH_DBL_UNDERLINE | CH_WORD_UNDERLINE | CH_STRIKE)) != 0u;
          if (styled1 != styled0) { break; }
          r_end += 1u;
        }
        let r_w = f32(r_end - r_start) * draft_cw * d_tz_mul;
        pdf_put_rom(ROM_BT_OFF, ROM_BT_LEN);
        pdf_put_uint(8u);
        pdf_put_byte(32u);
        pdf_put_uint(9u);
        pdf_put_rom(ROM_TF_OFF, ROM_TF_LEN);
        if (d_want_tz != active_tz) {
          pdf_put_fixed1(d_tz);
          pdf_put_rom(ROM_TZ_OFF, ROM_TZ_LEN);
          active_tz = d_want_tz;
        }
        pdf_put_rom(ROM_TM_A_OFF, ROM_TM_A_LEN);
        pdf_put_fixed1(cur_x);
        pdf_put_byte(32u);
        pdf_put_fixed1(base_y);
        pdf_put_rom(ROM_TM_B_OFF, ROM_TM_B_LEN);
        for (var j = r_start; j < r_end; j++) {
          pdf_put_escaped_char(cell_char(docs.wins[wid].cells[j].ch_style));
        }
        pdf_put_rom(ROM_TJ_ET_OFF, ROM_TJ_ET_LEN);
        if (styled0) {
          pdf_emit_rule(cur_x, cur_x + r_w, base_y - 1.8, 0.5, true);
        }
        cur_x += r_w;
        i = r_end;
      }
      continue;
    }

    // Full WYSIWYG mode: Pass 1 — measure exact PDF width, spaces & tabs
    var mx: f32 = indent_pt;
    var space_count: u32 = 0u;
    var has_tab = false;
    for (var i = c_start; i < vis_end; i++) {
      let cs = docs.wins[wid].cells[i].ch_style;
      let ch = cell_char(cs);
      if (ch == 10u || ch == 12u) { continue; }
      if (ch == 9u) {
        has_tab = true;
        let cxp = layouts.wins[wid].char_x[i];
        let tab_end_px = unpack_char_x(cxp) + i32(unpack_char_w(cxp));
        mx = max(mx + 6.0, 72.0 + f32(tab_end_px) * 0.9);
      } else {
        mx += pdf_char_info(cs).w_pt;
        if (ch == 32u) { space_count += 1u; }
      }
    }
    let line_pdf_w = mx - indent_pt;

    var x_shift: f32 = 0.0;
    var tw_pt: f32 = 0.0;
    var tz_pct: f32 = 100.0;

    if (!has_tab && line_pdf_w > avail_pt && line_pdf_w > 1.0) {
      tz_pct = clamp((avail_pt / line_pdf_w) * 100.0, 80.0, 100.0);
    }
    let tz_mul = tz_pct * 0.01;
    let eff_line_w = line_pdf_w * tz_mul;

    let al = para_align(pf);
    if (!has_tab) {
      if (al == ALIGN_CENTER) {
        x_shift = max((avail_pt - eff_line_w) * 0.5, 0.0);
      } else if (al == ALIGN_RIGHT) {
        x_shift = max(avail_pt - eff_line_w, 0.0);
      } else if ((ln.flags & LF_JUSTIFY) != 0u && space_count > 0u && eff_line_w < avail_pt) {
        tw_pt = min((avail_pt - eff_line_w) / f32(space_count), 12.0);
      }
    }

    let want_tz = u32(round(tz_pct * 10.0));
    let want_tw = u32(round(tw_pt * 10.0));
    let eff_tw = f32(want_tw) * 0.1;

    // Pass 2 — emit styled text runs & exact vector decorations
    var cur_x = indent_pt + x_shift;
    var i = c_start;
    while (i < vis_end) {
      let cs0 = docs.wins[wid].cells[i].ch_style;
      let ch0 = cell_char(cs0);
      if (ch0 == 10u || ch0 == 12u) { i += 1u; continue; }
      if (ch0 == 9u) {
        let cxp = layouts.wins[wid].char_x[i];
        let tab_end_px = unpack_char_x(cxp) + i32(unpack_char_w(cxp));
        cur_x = max(cur_x + 4.0, 72.0 + f32(tab_end_px) * 0.9);
        i += 1u;
        continue;
      }

      let ci0 = pdf_char_info(cs0);
      let r_start = i;
      var r_end = i + 1u;
      var r_w = ci0.w_pt * tz_mul + select(0.0, eff_tw, ch0 == 32u);

      while (r_end < vis_end) {
        let cs1 = docs.wins[wid].cells[r_end].ch_style;
        let ch1 = cell_char(cs1);
        if (ch1 == 9u || ch1 == 10u || ch1 == 12u) { break; }
        let ci1 = pdf_char_info(cs1);
        if (ci1.style_key != ci0.style_key) { break; }
        r_w += ci1.w_pt * tz_mul + select(0.0, eff_tw, ch1 == 32u);
        r_end += 1u;
      }

      // Emit BT /F<id> <pt> Tf [Tz] [Tw] 1 0 0 1 <x> <y> Tm (...) Tj ET
      pdf_put_rom(ROM_BT_OFF, ROM_BT_LEN);
      pdf_put_uint(ci0.font_id);
      pdf_put_byte(32u);
      pdf_put_fixed1(ci0.pt);
      pdf_put_rom(ROM_TF_OFF, ROM_TF_LEN);
      if (want_tz != active_tz) {
        pdf_put_fixed1(tz_pct);
        pdf_put_rom(ROM_TZ_OFF, ROM_TZ_LEN);
        active_tz = want_tz;
      }
      if (want_tw != active_tw) {
        pdf_put_fixed1(eff_tw);
        pdf_put_rom(ROM_TW_OFF, ROM_TW_LEN);
        active_tw = want_tw;
      }
      pdf_put_rom(ROM_TM_A_OFF, ROM_TM_A_LEN);
      pdf_put_fixed1(cur_x);
      pdf_put_byte(32u);
      pdf_put_fixed1(base_y + ci0.y_off);
      pdf_put_rom(ROM_TM_B_OFF, ROM_TM_B_LEN);
      for (var j = r_start; j < r_end; j++) {
        let cj = pdf_char_info(docs.wins[wid].cells[j].ch_style).ch;
        pdf_put_escaped_char(cj);
      }
      pdf_put_rom(ROM_TJ_ET_OFF, ROM_TJ_ET_LEN);

      // Emit underlines & strikethrough over exact glyph spans
      pdf_emit_run_decos(wid, r_start, r_end, cur_x, base_y, tz_mul, eff_tw);

      cur_x += r_w;
      i = r_end;
    }
  }
}

// ============================================================================
// GPU Filename Builder (*.DOC -> *.PDF)
// ============================================================================

fn write_pdf_header_filename(wid: u32) {
  for (var i = 4u; i < 12u; i++) { pdf_buf[i] = 0u; }
  var raw_len = min(state.wins[wid].filename_len, 28u);
  var out_n = 0u;

  if (raw_len == 0u) {
    // Fallback: DOCUMENT.PDF
    pdf_buf[4] = 0x55434f44u; // DOCU
    pdf_buf[5] = 0x544e454du; // MENT
    pdf_buf[6] = 0x4644502eu; // .PDF
    pdf_buf[3] = 12u;
    return;
  }

  // Strip trailing ".DOC" (case-insensitive) if present
  var base_len = raw_len;
  if (raw_len >= 4u) {
    let c0 = state.wins[wid].filename[raw_len - 4u] & 0xFFu;
    let c1 = to_upper_ascii(state.wins[wid].filename[raw_len - 3u] & 0xFFu);
    let c2 = to_upper_ascii(state.wins[wid].filename[raw_len - 2u] & 0xFFu);
    let c3 = to_upper_ascii(state.wins[wid].filename[raw_len - 1u] & 0xFFu);
    if (c0 == 46u && c1 == 68u && c2 == 79u && c3 == 67u) {
      base_len = raw_len - 4u;
    }
  }
  base_len = min(base_len, 24u);

  for (var i = 0u; i < base_len; i++) {
    let ch = state.wins[wid].filename[i] & 0xFFu;
    let wi = 4u + (out_n >> 2u);
    let sh = (out_n & 3u) * 8u;
    pdf_buf[wi] |= ch << sh;
    out_n += 1u;
  }
  // Append ".PDF"
  var ext = array<u32, 4>(46u, 80u, 68u, 70u);
  for (var i = 0u; i < 4u; i++) {
    let wi = 4u + (out_n >> 2u);
    let sh = (out_n & 3u) * 8u;
    pdf_buf[wi] |= ext[i] << sh;
    out_n += 1u;
  }
  pdf_buf[3] = out_n;
}

// ============================================================================
// Main GPU Compute Entry Point
// ============================================================================

@compute @workgroup_size(1)
fn pdf_export_main() {
  // Header word 12: Help > How It Works request counter, polled by main.js
  pdf_buf[12] = state.slides_req_seq;

  if (state.initialized == 0u || state.print_req_seq == state.print_done_seq) {
    return;
  }

  let wid = min(state.print_win, MAX_MDI_WINS - 1u);
  if (state.wins[wid].used == 0u) {
    state.print_done_seq = state.print_req_seq;
    return;
  }

  let total_doc_pages = max(state.wins[wid].total_pages, 1u);
  var first_pg = 1u;
  var last_pg = total_doc_pages;
  if (state.print_range_mode == 1u) {
    let cp = clamp(state.wins[wid].caret_page, 1u, total_doc_pages);
    first_pg = cp;
    last_pg = cp;
  } else if (state.print_range_mode == 2u) {
    first_pg = clamp(state.print_from_page, 1u, total_doc_pages);
    last_pg = clamp(state.print_to_page, first_pg, total_doc_pages);
  }

  let pages_per_copy = last_pg - first_pg + 1u;
  let max_copies = max(PDF_MAX_OUT_PAGES / max(pages_per_copy, 1u), 1u);
  let copies = clamp(state.print_copies, 1u, max_copies);
  let total_out_pages = min(copies * pages_per_copy, PDF_MAX_OUT_PAGES);
  let draft = (state.print_draft != 0u);

  // Reset GPU byte cursor
  pdf_pos = 0u;

  // 1. PDF 1.4 Binary Header
  pdf_put_rom(ROM_HDR_OFF, ROM_HDR_LEN);

  // 2. Object 1: Catalog
  pdf_begin_obj(1u);
  pdf_put_rom(ROM_CATALOG_OFF, ROM_CATALOG_LEN);
  pdf_end_obj();

  // 3. Object 2: Pages Tree
  pdf_begin_obj(2u);
  pdf_put_rom(ROM_PAGES_A_OFF, ROM_PAGES_A_LEN);
  for (var k = 0u; k < total_out_pages; k++) {
    if (k > 0u) { pdf_put_byte(32u); }
    pdf_put_uint(16u + k * 2u);
    pdf_put_rom(ROM_REF_OFF, ROM_REF_LEN);
  }
  pdf_put_rom(ROM_PAGES_B_OFF, ROM_PAGES_B_LEN);
  pdf_put_uint(total_out_pages);
  pdf_put_rom(ROM_PAGES_C_OFF, ROM_PAGES_C_LEN);
  pdf_end_obj();

  // 4. Objects 3..14: Standard Base-14 Type 1 Fonts (/F0..F11)
  for (var f = 0u; f < 12u; f++) {
    pdf_begin_obj(3u + f);
    pdf_put_rom(ROM_FONT_PRE_OFF, ROM_FONT_PRE_LEN);
    pdf_put_font_name(f);
    pdf_put_rom(ROM_FONT_SUF_OFF, ROM_FONT_SUF_LEN);
    pdf_end_obj();
  }

  // 5. Object 15: Shared Font Resources Dictionary
  pdf_begin_obj(15u);
  pdf_put_rom(ROM_RES_OFF, ROM_RES_LEN);
  pdf_end_obj();

  // 6. Objects 16..(15 + 2*total_out_pages): Page + Content Stream Pairs
  var out_k = 0u;
  for (var cp = 0u; cp < copies; cp++) {
    for (var pg = first_pg; pg <= last_pg; pg++) {
      if (out_k >= total_out_pages) { break; }
      let page_id = 16u + out_k * 2u;
      let stream_id = page_id + 1u;

      // Page Object
      pdf_begin_obj(page_id);
      pdf_put_rom(ROM_PAGE_A_OFF, ROM_PAGE_A_LEN);
      pdf_put_uint(stream_id);
      pdf_put_rom(ROM_PAGE_B_OFF, ROM_PAGE_B_LEN);
      pdf_end_obj();

      // Content Stream Object with backpatched exact /Length
      pdf_begin_obj(stream_id);
      pdf_put_rom(ROM_STREAM_A_OFF, ROM_STREAM_A_LEN);
      let len_patch_pos = pdf_pos;
      pdf_put_rom(ROM_STREAM_B_OFF, ROM_STREAM_B_LEN);
      let body_start = pdf_pos;
      pdf_emit_page_content(wid, pg, draft);
      let body_end = pdf_pos;
      pdf_put_rom(ROM_STREAM_C_OFF, ROM_STREAM_C_LEN);
      pdf_end_obj();
      pdf_patch_uint9(len_patch_pos, body_end - body_start);

      out_k += 1u;
    }
  }

  // 7. Info Dictionary Object (Document Title + GPU Producer Metadata)
  let info_id = 16u + total_out_pages * 2u;
  pdf_begin_obj(info_id);
  pdf_put_rom(ROM_INFO_A_OFF, ROM_INFO_A_LEN);
  let fn_len = min(state.wins[wid].filename_len, 28u);
  for (var i = 0u; i < fn_len; i++) {
    pdf_put_escaped_char(state.wins[wid].filename[i] & 0xFFu);
  }
  pdf_put_rom(ROM_INFO_B_OFF, ROM_INFO_B_LEN);
  pdf_end_obj();

  // 8. Cross-Reference Table (strict 20-byte PDF 1.4 entries)
  let num_objs = info_id + 1u;
  let xref_start = pdf_pos;
  pdf_put_rom(ROM_XREF_A_OFF, ROM_XREF_A_LEN);
  pdf_put_uint(num_objs);
  pdf_put_rom(ROM_XREF_FREE_OFF, ROM_XREF_FREE_LEN);
  for (var id = 1u; id < num_objs; id++) {
    pdf_put_10dig(obj_off[id]);
    pdf_put_rom(ROM_XREF_ENT_OFF, ROM_XREF_ENT_LEN);
  }

  // 9. Trailer + startxref + %%EOF
  pdf_put_rom(ROM_TRAIL_A_OFF, ROM_TRAIL_A_LEN);
  pdf_put_uint(num_objs);
  pdf_put_rom(ROM_TRAIL_B_OFF, ROM_TRAIL_B_LEN);
  pdf_put_uint(info_id);
  pdf_put_rom(ROM_TRAIL_C_OFF, ROM_TRAIL_C_LEN);
  pdf_put_uint(xref_start);
  pdf_put_rom(ROM_EOF_OFF, ROM_EOF_LEN);

  // 10. Publish header metadata & sequence number for dumb DMA readback
  write_pdf_header_filename(wid);
  pdf_buf[1] = pdf_pos;
  pdf_buf[2] = total_out_pages;
  pdf_buf[0] = state.print_req_seq;
  state.print_done_seq = state.print_req_seq;
}
