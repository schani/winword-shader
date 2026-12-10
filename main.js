// ============================================================================
// Microsoft Word for Windows 1.0 — 100% GPU Shader Implementation
// main.js: Pure WebGPU plumbing + raw input forwarding ONLY.
// Zero text editing, zero layout, zero fonts, zero UI logic, zero cursor,
// zero double-click classification, zero document state on CPU.
// ============================================================================

const EVT_KEYDOWN        = 1;
const EVT_MOUSEDOWN      = 2;
const EVT_MOUSEUP        = 3;
const EVT_WHEEL          = 5;
const EVT_FOCUS          = 6;
const EVT_POINTER_CANCEL = 7;

const MOUSE_FLAG_IN_WIN  = 1 << 8;
const MOUSE_FLAG_FOCUSED = 1 << 9;

const MOD_SHIFT = 1;
const MOD_CTRL  = 2;
const MOD_ALT   = 4;
const MOD_META  = 8;
const MOD_CAPS  = 16;

const MAX_EVENTS = 16;
const INPUT_FRAME_BYTES = 32 + MAX_EVENTS * 32; // 544 bytes

const canvas = document.getElementById('gpu');
const errEl = document.getElementById('err');
const bootEl = document.getElementById('boot');

// Loading dialog: 8 fetches + 6 shader modules + 7 pipelines
const BOOT_STEPS = 21;
let bootDone = 0;
function bootStatus(msg) {
  document.getElementById('boot-msg').textContent = msg;
}
function bootStep(promise) {
  return promise.then(v => {
    const pct = Math.round(++bootDone * 100 / BOOT_STEPS) + '%';
    document.getElementById('boot-bar').style.width = pct;
    document.getElementById('boot-pct').textContent = pct;
    return v;
  });
}

function showError(msg) {
  bootEl.remove();
  errEl.style.display = 'block';
  errEl.textContent = msg;
  console.error(msg);
}

async function loadText(url) {
  const res = await fetch(url);
  if (!res.ok) throw new Error(`Failed to fetch ${url}: ${res.status}`);
  return await res.text();
}

async function createCheckedShader(device, label, code) {
  const mod = device.createShaderModule({ label, code });
  const info = await mod.getCompilationInfo();
  const errors = info.messages.filter(m => m.type === 'error');
  if (errors.length > 0) {
    const details = errors
      .map(e => `${label}:${e.lineNum}:${e.linePos}: ${e.message}`)
      .join('\n');
    throw new Error(`WGSL compilation failed:\n${details}`);
  }
  return mod;
}

function keyCodeFromEvent(e) {
  switch (e.key) {
    case 'Backspace':  return 8;
    case 'Tab':        return 9;
    case 'Enter':      return 13;
    case 'Escape':     return 27;
    case 'PageUp':     return 33;
    case 'PageDown':   return 34;
    case 'End':        return 35;
    case 'Home':       return 36;
    case 'ArrowLeft':  return 37;
    case 'ArrowUp':    return 38;
    case 'ArrowRight': return 39;
    case 'ArrowDown':  return 40;
    case 'Insert':     return 45;
    case 'Delete':     return 46;
    case 'F1':         return 112;
    case 'F4':         return 115;
    case 'F6':         return 117;
    case 'F10':        return 121;
    default:           return 0;
  }
}

function modsFromEvent(e) {
  let m = 0;
  if (e.shiftKey) m |= MOD_SHIFT;
  if (e.ctrlKey)  m |= MOD_CTRL;
  if (e.altKey)   m |= MOD_ALT;
  if (e.metaKey)  m |= MOD_META;
  if (e.getModifierState && e.getModifierState('CapsLock')) m |= MOD_CAPS;
  return m;
}

async function boot() {
  if (!navigator.gpu) {
    showError(
      'WebGPU is not available in this browser context.\n' +
      'Please open via http://localhost (e.g. `node serve.mjs`) in Chrome, Edge, or Safari.'
    );
    return;
  }

  const adapter = await navigator.gpu.requestAdapter();
  if (!adapter) {
    showError('No compatible WebGPU adapter found.');
    return;
  }

  const device = await adapter.requestDevice();
  device.addEventListener('uncapturederror', (e) => {
    showError(`WebGPU uncaptured error:\n${e.error.message}`);
  });

  const ctx = canvas.getContext('webgpu');
  const format = navigator.gpu.getPreferredCanvasFormat();

  function resize() {
    canvas.width = Math.max(window.innerWidth, 320);
    canvas.height = Math.max(window.innerHeight, 240);
    ctx.configure({ device, format, alphaMode: 'opaque' });
  }
  resize();
  window.addEventListener('resize', resize);

  // Load pure WGSL shader modules
  bootStatus('Loading shaders...');
  const [commonSrc, fontsSrc, fontsInitSrc, initSrc, updateSrc, layoutSrc, pdfExportSrc, renderSrc] =
    await Promise.all([
      bootStep(loadText('./shaders/common.wgsl')),
      bootStep(loadText('./shaders/fonts.wgsl')),
      bootStep(loadText('./shaders/fonts_init.wgsl')),
      bootStep(loadText('./shaders/init.wgsl')),
      bootStep(loadText('./shaders/update.wgsl')),
      bootStep(loadText('./shaders/layout.wgsl')),
      bootStep(loadText('./shaders/pdf_export.wgsl')),
      bootStep(loadText('./shaders/render.wgsl')),
    ]);

  bootStatus('Compiling shaders...');
  const [fontsInitMod, initMod, updateMod, layoutMod, pdfExportMod, renderMod] = await Promise.all([
    bootStep(createCheckedShader(device, 'fonts_init', commonSrc + '\n' + fontsInitSrc)),
    bootStep(createCheckedShader(device, 'init',       commonSrc + '\n' + initSrc)),
    bootStep(createCheckedShader(device, 'update',     commonSrc + '\n' + updateSrc)),
    bootStep(createCheckedShader(device, 'layout',     commonSrc + '\n' + fontsSrc + '\n' + layoutSrc)),
    bootStep(createCheckedShader(device, 'pdf_export', commonSrc + '\n' + pdfExportSrc)),
    bootStep(createCheckedShader(device, 'render',     commonSrc + '\n' + fontsSrc + '\n' + renderSrc)),
  ]);

  // Allocate zero-initialized GPU buffers (zero data uploaded from CPU!)
  const PDF_BUF_BYTES = 131072 * 4;
  const inputBuf       = device.createBuffer({ size: INPUT_FRAME_BYTES,                usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
  const stateBuf       = device.createBuffer({ size: 8192,                             usage: GPUBufferUsage.STORAGE });
  const docsBuf        = device.createBuffer({ size: 4 * 16384 * 8,                    usage: GPUBufferUsage.STORAGE });
  const layoutsBuf     = device.createBuffer({ size: 4 * (4096 * 32 + 16384 * 4),      usage: GPUBufferUsage.STORAGE });
  const fontBuf        = device.createBuffer({ size: 380000 * 4,                       usage: GPUBufferUsage.STORAGE });
  const undoBuf        = device.createBuffer({ size: 16 * (96 + 16384 * 8),            usage: GPUBufferUsage.STORAGE });
  const clipBuf        = device.createBuffer({ size: 16384 * 8,                        usage: GPUBufferUsage.STORAGE });
  const fsBuf          = device.createBuffer({ size: 8 * (16 + 32 * 4 + 16384 * 8),    usage: GPUBufferUsage.STORAGE });
  const pdfBuf         = device.createBuffer({ size: PDF_BUF_BYTES,                    usage: GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_SRC });
  const pdfHdrReadBuf  = device.createBuffer({ size: 64,                               usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });
  const pdfDataReadBuf = device.createBuffer({ size: PDF_BUF_BYTES,                    usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ });

  // Pipelines
  bootStatus('Building pipelines...');
  const initFontsLoadPipe = await bootStep(device.createComputePipelineAsync({
    layout: 'auto',
    compute: { module: fontsInitMod, entryPoint: 'init_fonts_load' },
  }));
  const initFontsPipe = await bootStep(device.createComputePipelineAsync({
    layout: 'auto',
    compute: { module: fontsInitMod, entryPoint: 'init_fonts_main' },
  }));
  const initPipe = await bootStep(device.createComputePipelineAsync({
    layout: 'auto',
    compute: { module: initMod, entryPoint: 'init_main' },
  }));
  const updatePipe = await bootStep(device.createComputePipelineAsync({
    layout: 'auto',
    compute: { module: updateMod, entryPoint: 'update_main' },
  }));
  const layoutPipe = await bootStep(device.createComputePipelineAsync({
    layout: 'auto',
    compute: { module: layoutMod, entryPoint: 'layout_main' },
  }));
  const pdfExportPipe = await bootStep(device.createComputePipelineAsync({
    layout: 'auto',
    compute: { module: pdfExportMod, entryPoint: 'pdf_export_main' },
  }));
  const renderPipe = await bootStep(device.createRenderPipelineAsync({
    layout: 'auto',
    vertex: { module: renderMod, entryPoint: 'vs_main' },
    fragment: { module: renderMod, entryPoint: 'fs_main', targets: [{ format }] },
    primitive: { topology: 'triangle-list' },
  }));

  // Bind groups
  const initFontsLoadBG = device.createBindGroup({
    layout: initFontsLoadPipe.getBindGroupLayout(0),
    entries: [
      { binding: 0, resource: { buffer: stateBuf } },
      { binding: 1, resource: { buffer: fontBuf } },
    ],
  });
  const initFontsBG = device.createBindGroup({
    layout: initFontsPipe.getBindGroupLayout(0),
    entries: [
      { binding: 0, resource: { buffer: stateBuf } },
      { binding: 1, resource: { buffer: fontBuf } },
    ],
  });

  const initBG = device.createBindGroup({
    layout: initPipe.getBindGroupLayout(0),
    entries: [
      { binding: 0, resource: { buffer: stateBuf } },
      { binding: 1, resource: { buffer: docsBuf } },
      { binding: 2, resource: { buffer: fsBuf } },
    ],
  });

  const updateBG = device.createBindGroup({
    layout: updatePipe.getBindGroupLayout(0),
    entries: [
      { binding: 0, resource: { buffer: inputBuf } },
      { binding: 1, resource: { buffer: stateBuf } },
      { binding: 2, resource: { buffer: docsBuf } },
      { binding: 3, resource: { buffer: layoutsBuf } },
      { binding: 4, resource: { buffer: undoBuf } },
      { binding: 5, resource: { buffer: clipBuf } },
      { binding: 6, resource: { buffer: fsBuf } },
    ],
  });

  const layoutBG = device.createBindGroup({
    layout: layoutPipe.getBindGroupLayout(0),
    entries: [
      { binding: 0, resource: { buffer: stateBuf } },
      { binding: 1, resource: { buffer: docsBuf } },
      { binding: 2, resource: { buffer: layoutsBuf } },
      { binding: 3, resource: { buffer: fontBuf } },
    ],
  });

  const pdfExportBG = device.createBindGroup({
    layout: pdfExportPipe.getBindGroupLayout(0),
    entries: [
      { binding: 0, resource: { buffer: stateBuf } },
      { binding: 1, resource: { buffer: docsBuf } },
      { binding: 2, resource: { buffer: layoutsBuf } },
      { binding: 3, resource: { buffer: pdfBuf } },
    ],
  });

  const renderBG = device.createBindGroup({
    layout: renderPipe.getBindGroupLayout(0),
    entries: [
      { binding: 0, resource: { buffer: stateBuf } },
      { binding: 1, resource: { buffer: docsBuf } },
      { binding: 2, resource: { buffer: layoutsBuf } },
      { binding: 3, resource: { buffer: fontBuf } },
      { binding: 4, resource: { buffer: fsBuf } },
    ],
  });

  // Raw input queue (ONLY data crossing CPU -> GPU)
  let mouseX = 0;
  let mouseY = 0;
  let mouseButtons = 0;
  let mouseInWin = false;
  let appFocused = document.hasFocus();
  const eventQueue = [];

  function mapCoords(e) {
    const rect = canvas.getBoundingClientRect();
    const sx = rect.width > 0 ? canvas.width / rect.width : 1;
    const sy = rect.height > 0 ? canvas.height / rect.height : 1;
    mouseX = Math.round((e.clientX - rect.left) * sx);
    mouseY = Math.round((e.clientY - rect.top) * sy);
  }

  function pushEvent(kind, code, charCode, mods, x, y) {
    if (eventQueue.length < MAX_EVENTS) {
      eventQueue.push({ kind, code, charCode, mods, x, y });
    }
  }

  canvas.focus();

  window.addEventListener('focus', () => {
    appFocused = true;
    pushEvent(EVT_FOCUS, 1, 0, 0, mouseX, mouseY);
  });

  window.addEventListener('blur', () => {
    appFocused = false;
    mouseButtons = 0;
    pushEvent(EVT_FOCUS, 0, 0, 0, mouseX, mouseY);
  });

  window.addEventListener('keydown', (e) => {
    if (e.key === 'Shift' || e.key === 'Control' || e.key === 'Alt' || e.key === 'Meta' || e.key === 'CapsLock') {
      return;
    }
    const code = keyCodeFromEvent(e);
    const charCode = (e.key.length === 1) ? (e.key.charCodeAt(0) & 0xFF) : 0;
    const mods = modsFromEvent(e);
    if (code !== 0 || charCode !== 0) {
      e.preventDefault();
      pushEvent(EVT_KEYDOWN, code, charCode, mods, mouseX, mouseY);
    }
  }, { passive: false });

  canvas.addEventListener('pointerenter', (e) => {
    mouseInWin = true;
    mapCoords(e);
  });

  canvas.addEventListener('pointerleave', () => {
    if (mouseButtons === 0) mouseInWin = false;
  });

  canvas.addEventListener('pointerdown', (e) => {
    canvas.focus();
    appFocused = true;
    mouseInWin = true;
    try { canvas.setPointerCapture(e.pointerId); } catch {}
    mapCoords(e);
    mouseButtons = e.buttons;
    pushEvent(EVT_MOUSEDOWN, e.button, 0, modsFromEvent(e), mouseX, mouseY);
  });

  canvas.addEventListener('pointermove', (e) => {
    mouseInWin = true;
    mapCoords(e);
    mouseButtons = e.buttons;
  });

  canvas.addEventListener('pointerup', (e) => {
    mapCoords(e);
    mouseButtons = e.buttons;
    pushEvent(EVT_MOUSEUP, e.button, 0, modsFromEvent(e), mouseX, mouseY);
  });

  canvas.addEventListener('pointercancel', () => {
    mouseButtons = 0;
    pushEvent(EVT_POINTER_CANCEL, 0, 0, 0, mouseX, mouseY);
  });

  canvas.addEventListener('lostpointercapture', () => {
    mouseButtons = 0;
    pushEvent(EVT_POINTER_CANCEL, 0, 0, 0, mouseX, mouseY);
  });

  // Pass raw wheel deltaMode in code so GPU normalizes line/page/pixel deltas!
  canvas.addEventListener('wheel', (e) => {
    e.preventDefault();
    pushEvent(EVT_WHEEL, e.deltaMode | 0, 0, modsFromEvent(e), Math.round(e.deltaX), Math.round(e.deltaY));
  }, { passive: false });

  canvas.addEventListener('contextmenu', (e) => e.preventDefault());

  const inputScratch = new Int32Array(INPUT_FRAME_BYTES / 4);
  const startTime = performance.now();
  let lastTime = startTime;
  let bootedFrame = false;

  // Dumb DMA readback state for GPU-generated PDF binary buffer (zero PDF logic on CPU)
  let pdfHdrBusy = false;
  let pdfDataBusy = false;
  let lastPdfSeq = 0;
  let lastSlidesSeq = 0;
  const asciiDec = new TextDecoder('ascii');

  async function downloadGpuPdf(seq, byteLen, pageCount, name) {
    try {
      const alignedLen = (byteLen + 7) & ~7;
      const copyEnc = device.createCommandEncoder();
      copyEnc.copyBufferToBuffer(pdfBuf, 64, pdfDataReadBuf, 0, alignedLen);
      device.queue.submit([copyEnc.finish()]);

      await pdfDataReadBuf.mapAsync(GPUMapMode.READ, 0, alignedLen);
      const bytes = new Uint8Array(pdfDataReadBuf.getMappedRange(0, alignedLen), 0, byteLen).slice();
      pdfDataReadBuf.unmap();

      const blob = new Blob([bytes], { type: 'application/pdf' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = name || 'DOCUMENT.PDF';
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 10000);

      window.__lastPdf = { seq, name: a.download, byteLen, pageCount, bytes };
      window.dispatchEvent(new CustomEvent('winword-pdf', { detail: { seq, name: a.download, byteLen, pageCount } }));
    } catch (err) {
      console.error('GPU PDF readback failed:', err);
    } finally {
      pdfDataBusy = false;
    }
  }

  function frame(now) {
    const timeMs = Math.max(0, Math.round(now - startTime));
    const dtMs = Math.max(1, Math.round(now - lastTime));
    lastTime = now;

    inputScratch.fill(0);
    inputScratch[0] = canvas.width;
    inputScratch[1] = canvas.height;
    inputScratch[2] = mouseX;
    inputScratch[3] = mouseY;
    let mFlags = mouseButtons & 0xFF;
    if (mouseInWin) mFlags |= MOUSE_FLAG_IN_WIN;
    if (appFocused) mFlags |= MOUSE_FLAG_FOCUSED;
    inputScratch[4] = mFlags;
    inputScratch[5] = timeMs;
    inputScratch[6] = dtMs;
    const count = Math.min(eventQueue.length, MAX_EVENTS);
    inputScratch[7] = count;

    for (let i = 0; i < count; i++) {
      const ev = eventQueue[i];
      const base = 8 + i * 8;
      inputScratch[base + 0] = ev.kind;
      inputScratch[base + 1] = ev.code;
      inputScratch[base + 2] = ev.charCode;
      inputScratch[base + 3] = ev.mods;
      inputScratch[base + 4] = ev.x;
      inputScratch[base + 5] = ev.y;
    }
    eventQueue.length = 0;

    device.queue.writeBuffer(inputBuf, 0, inputScratch);

    const enc = device.createCommandEncoder();

    // Pass 1a: Frame-0 GPU Windows 3.0 Bitmap ROM Load + Parallel Unpack (144 workgroups x 64 threads = 9216 glyphs!)
    const pFontLoad = enc.beginComputePass();
    pFontLoad.setPipeline(initFontsLoadPipe);
    pFontLoad.setBindGroup(0, initFontsLoadBG);
    pFontLoad.dispatchWorkgroups(1);
    pFontLoad.end();

    const pFont = enc.beginComputePass();
    pFont.setPipeline(initFontsPipe);
    pFont.setBindGroup(0, initFontsBG);
    pFont.dispatchWorkgroups(144);
    pFont.end();

    // Pass 1b: Frame-0 GPU Document & Multi-MDI State Bootstrap
    const pInit = enc.beginComputePass();
    pInit.setPipeline(initPipe);
    pInit.setBindGroup(0, initBG);
    pInit.dispatchWorkgroups(1);
    pInit.end();

    // Pass 2: Application state & raw input update
    const pUpd = enc.beginComputePass();
    pUpd.setPipeline(updatePipe);
    pUpd.setBindGroup(0, updateBG);
    pUpd.dispatchWorkgroups(1);
    pUpd.end();

    // Pass 3: Multi-window word wrap, justification, pagination & caret layout
    const pLay = enc.beginComputePass();
    pLay.setPipeline(layoutPipe);
    pLay.setBindGroup(0, layoutBG);
    pLay.dispatchWorkgroups(1);
    pLay.end();

    // Pass 3b: On-demand 100% GPU PDF 1.4 binary generator (exits in 1 cycle when idle)
    const pPdf = enc.beginComputePass();
    pPdf.setPipeline(pdfExportPipe);
    pPdf.setBindGroup(0, pdfExportBG);
    pPdf.dispatchWorkgroups(1);
    pPdf.end();

    // Pass 4: Fullscreen triangle WinWord 1.0 pixel rasterizer + GPU cursors
    const pRen = enc.beginRenderPass({
      colorAttachments: [{
        view: ctx.getCurrentTexture().createView(),
        loadOp: 'clear',
        storeOp: 'store',
        clearValue: { r: 0, g: 0, b: 0, a: 1 },
      }],
    });
    pRen.setPipeline(renderPipe);
    pRen.setBindGroup(0, renderBG);
    pRen.draw(3);
    pRen.end();

    // Non-blocking 64-byte header DMA copy to detect completed GPU print jobs
    let pollPdfHdr = false;
    if (!pdfHdrBusy && !pdfDataBusy) {
      enc.copyBufferToBuffer(pdfBuf, 0, pdfHdrReadBuf, 0, 64);
      pdfHdrBusy = true;
      pollPdfHdr = true;
    }

    device.queue.submit([enc.finish()]);

    if (pollPdfHdr) {
      pdfHdrReadBuf.mapAsync(GPUMapMode.READ).then(() => {
        const range = pdfHdrReadBuf.getMappedRange();
        const hdr = new Uint32Array(range);
        const seq = hdr[0];
        const byteLen = hdr[1];
        const pageCount = hdr[2];
        const nameLen = Math.min(hdr[3], 32);
        const name = nameLen > 0 ? asciiDec.decode(new Uint8Array(range, 16, nameLen)) : 'DOCUMENT.PDF';
        const slidesSeq = hdr[12];
        pdfHdrReadBuf.unmap();
        pdfHdrBusy = false;

        if (seq > lastPdfSeq && byteLen > 0 && byteLen <= PDF_BUF_BYTES - 64) {
          lastPdfSeq = seq;
          pdfDataBusy = true;
          downloadGpuPdf(seq, byteLen, pageCount, name);
        }
        if (slidesSeq > lastSlidesSeq) {
          lastSlidesSeq = slidesSeq;
          if (!window.open('slides/index.html', '_blank')) location.href = 'slides/index.html';
        }
      }).catch(() => {
        pdfHdrBusy = false;
      });
    }

    if (!bootedFrame) {
      bootedFrame = true;
      bootEl.remove();
      window.__winwordReady = true;
      window.dispatchEvent(new Event('winword-ready'));
    }

    requestAnimationFrame(frame);
  }

  requestAnimationFrame(frame);
}

boot().catch(err => showError(err.stack || String(err)));
