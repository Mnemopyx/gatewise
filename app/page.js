// SPDX-License-Identifier: AGPL-3.0-or-later
// What Wasm needs of a browser: a canvas, the GPU, the pointer, the clock.
// What is shown, and how, is decided in app/view.zig.

const canvas = document.getElementById("canvas");

function fail(text) {
  canvas.hidden = true;
  const box = document.getElementById("failed");
  box.hidden = false;
  box.firstElementChild.textContent = text;
}

async function load() {
  const text = document.getElementById("wasm").textContent.trim();
  const bytes = Uint8Array.from(atob(text), (c) => c.charCodeAt(0));
  const { instance } = await WebAssembly.instantiate(bytes, {});
  return instance.exports;
}

// The design in the page, its first inputs, and the rows to show of it.
function open(w) {
  const design = JSON.parse(document.getElementById("design").textContent);
  const utf8 = new TextEncoder();
  const write = (at, bytes) => new Uint8Array(w.memory.buffer).set(bytes, at);
  const text = utf8.encode(design.netlist);
  write(w.room(text.length), text);
  const wrong = w.read() || w.simulate();
  if (wrong) throw new Error(new TextDecoder().decode(new Uint8Array(w.memory.buffer, w.problems(), w.problemsLen())));
  const names = new Map();
  for (let i = 0; i < w.netCount(); i++)
    names.set(new TextDecoder().decode(new Uint8Array(w.memory.buffer, w.netName(i), w.netNameLen(i))), i);
  for (const [net, level, when] of design.inputs) w.set(names.get(net), level, BigInt(when));
  const shown = utf8.encode(design.shown);
  write(w.shortRoom(), shown);
  if (!w.show(w.shortRoom(), shown.length)) throw new Error("out of memory");
  return design;
}

async function gpu(w) {
  const adapter = await navigator.gpu?.requestAdapter();
  if (!adapter) return null;
  const device = await adapter.requestDevice();
  const context = canvas.getContext("webgpu");
  const format = navigator.gpu.getPreferredCanvasFormat();
  context.configure({ device, format, alphaMode: "opaque" });
  const module = device.createShaderModule({
    code: new TextDecoder().decode(new Uint8Array(w.memory.buffer, w.shaderText(), w.shaderLen())),
  });
  const over = { srcFactor: "one", dstFactor: "one-minus-src-alpha" };
  const pipeline = await device.createRenderPipelineAsync({
    layout: "auto",
    vertex: {
      module,
      buffers: [{
        arrayStride: 40,
        stepMode: "instance",
        attributes: [
          { shaderLocation: 0, offset: 0, format: "float32x4" },
          { shaderLocation: 1, offset: 16, format: "float32x4" },
          { shaderLocation: 2, offset: 32, format: "unorm8x4" },
          { shaderLocation: 3, offset: 36, format: "uint32" },
        ],
      }],
    },
    fragment: { module, targets: [{ format, blend: { color: over, alpha: over } }] },
    primitive: { topology: "triangle-strip" },
  });
  const size = device.createBuffer({ size: 16, usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST });
  // A buffer that is made anew, twice as large, when it is too small.
  const growing = (usage) => {
    let buffer = null;
    return (bytes) => {
      const grown = !buffer || buffer.size < bytes;
      if (grown) {
        buffer?.destroy();
        buffer = device.createBuffer({ size: Math.max(bytes * 2, 4096), usage: usage | GPUBufferUsage.COPY_DST });
      }
      return [buffer, grown];
    };
  };
  const items = growing(GPUBufferUsage.VERTEX);
  const outlines = growing(GPUBufferUsage.STORAGE);
  let bind = null;
  let sent = 0;

  const paint = () => {
    const count = w.frame();
    const memory = w.memory.buffer;
    const [vertices] = items(count * 40);
    device.queue.writeBuffer(vertices, 0, memory, w.items(), count * 40);
    const all = w.outlinesLen() * 16;
    const [texels, grown] = outlines(Math.max(all, 16));
    if (grown) {
      sent = 0;
      bind = device.createBindGroup({
        layout: pipeline.getBindGroupLayout(0),
        entries: [{ binding: 0, resource: { buffer: size } }, { binding: 1, resource: { buffer: texels } }],
      });
    }
    if (all > sent) device.queue.writeBuffer(texels, sent, memory, w.outlines() + sent, all - sent);
    sent = all;
    device.queue.writeBuffer(size, 0, new Float32Array([canvas.width, canvas.height, 0, 0]));
    const ground = w.ground();
    const part = (shift) => ((ground >>> shift) & 255) / 255;
    const encoder = device.createCommandEncoder();
    const pass = encoder.beginRenderPass({
      colorAttachments: [{
        view: context.getCurrentTexture().createView(),
        loadOp: "clear",
        storeOp: "store",
        clearValue: { r: part(0), g: part(8), b: part(16), a: 1 },
      }],
    });
    pass.setPipeline(pipeline);
    pass.setBindGroup(0, bind);
    pass.setVertexBuffer(0, vertices);
    pass.draw(4, count);
    pass.end();
    device.queue.submit([encoder.finish()]);
  };
  return { paint, device };
}

const w = await load();
if (!w.start()) throw new Error("out of memory");
const design = open(w);
const screen = await gpu(w).catch((e) => void console.error(e));
if (!screen) fail("This needs WebGPU, which this browser does not offer here. Current Chrome, Edge, Brave and Safari have it; on some systems it has to be switched on.");
else run();

function run() {
  screen.device.lost.then((why) => why.reason !== "destroyed" && fail("The GPU was lost: " + why.message));
  let asked = false;
  let first = true;
  // A frame is drawn only after something changed.
  const ask = () => {
    if (!asked) requestAnimationFrame(frame);
    asked = true;
  };
  const frame = () => {
    asked = false;
    const until = performance.now() + 8;
    let more;
    while ((more = w.advance()) === 1 && performance.now() < until);
    if (more === 2) return fail("There is no memory for more of the simulation.");
    screen.paint();
    if (more) ask();
  };

  const dark = matchMedia("(prefers-color-scheme: dark)");
  // A page around this one may say which it wants.
  const root = document.documentElement;
  const theme = () => (w.theme(root.dataset.theme ? root.dataset.theme === "dark" : dark.matches), ask());
  dark.addEventListener("change", theme);
  new MutationObserver(theme).observe(root, { attributeFilter: ["data-theme"] });
  theme();

  w.touch(matchMedia("(pointer: coarse)").matches);

  new ResizeObserver(([entry]) => {
    // The exact size where the browser tells it, and tells it of this screen.
    const exact = entry.devicePixelContentBoxSize?.[0];
    const whole = (css, told) => Math.max(1, Math.abs(told - css * devicePixelRatio) < 2 ? told : Math.round(css * devicePixelRatio));
    canvas.width = whole(entry.contentRect.width, exact?.inlineSize);
    canvas.height = whole(entry.contentRect.height, exact?.blockSize);
    w.resize(canvas.width, canvas.height, devicePixelRatio);
    if (first) w.look(...design.look);
    first = false;
    ask();
  }).observe(canvas);

  // Places in pixels of the screen.
  const at = (e) => [e.offsetX * devicePixelRatio, e.offsetY * devicePixelRatio];
  const down = new Map();
  let moved = 0;
  canvas.addEventListener("pointerdown", (e) => {
    canvas.setPointerCapture(e.pointerId);
    if (down.size === 0) moved = 0;
    down.set(e.pointerId, at(e));
  });
  canvas.addEventListener("pointermove", (e) => {
    const now = at(e);
    const was = down.get(e.pointerId);
    if (was && down.size === 1) {
      moved += Math.abs(now[0] - was[0]) + Math.abs(now[1] - was[1]);
      if (moved > 4 * devicePixelRatio) w.pan(now[0] - was[0], now[1] - was[1]);
    } else if (was && down.size === 2) {
      // Two fingers: what is between them stays between them.
      moved = Infinity;
      const other = [...down].find(([id]) => id !== e.pointerId)[1];
      const before = Math.max(20, Math.abs(was[0] - other[0]));
      const after = Math.max(20, Math.abs(now[0] - other[0]));
      w.zoom(other[0], before / after);
    }
    if (was) down.set(e.pointerId, now);
    w.point(...now);
    ask();
  });
  const up = (e) => {
    if (down.delete(e.pointerId) && e.type === "pointerup" && moved <= 4 * devicePixelRatio) w.press(...at(e));
    if (e.pointerType !== "mouse") w.leave();
    ask();
  };
  canvas.addEventListener("pointerup", up);
  canvas.addEventListener("pointercancel", up);
  canvas.addEventListener("pointerleave", () => (w.leave(), ask()));
  canvas.addEventListener("wheel", (e) => {
    e.preventDefault();
    const line = e.deltaMode === 1 ? 20 : 1;
    if (e.shiftKey || Math.abs(e.deltaX) > Math.abs(e.deltaY)) w.pan(-(e.deltaX || e.deltaY) * line * devicePixelRatio, 0);
    else w.zoom(at(e)[0], Math.exp(Math.max(-120, Math.min(120, e.deltaY * line)) * 0.003));
    ask();
  }, { passive: false });
  canvas.addEventListener("keydown", (e) => {
    const step = 80 * devicePixelRatio;
    const keys = {
      ArrowLeft: () => w.pan(step, 0),
      ArrowRight: () => w.pan(-step, 0),
      ArrowUp: () => w.pan(0, step),
      ArrowDown: () => w.pan(0, -step),
      "+": () => w.zoom(canvas.width / 2, 0.7),
      "=": () => w.zoom(canvas.width / 2, 0.7),
      "-": () => w.zoom(canvas.width / 2, 1 / 0.7),
      Home: () => w.look(...design.look),
    };
    if (!keys[e.key] || e.ctrlKey || e.metaKey || e.altKey) return;
    e.preventDefault();
    keys[e.key]();
    ask();
  });
}
