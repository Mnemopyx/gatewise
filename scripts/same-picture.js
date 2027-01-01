// SPDX-License-Identifier: AGPL-3.0-or-later
// Draws the same views with WebGPU and with WebGL2, and compares them pixel
// by pixel: node scripts/same-picture.js [folder for the pictures]
// Needs zig-out/gatewise.html, and Playwright with its Chromium.
const { chromium } = require("playwright");
const fs = require("fs");
const path = require("path");
const { pathToFileURL } = require("url");

const page = pathToFileURL(path.join(__dirname, "../zig-out/gatewise.html")).href;
const folder = process.argv[2];
// The two round differently, which shows in a few pixels at the edges of
// glyphs: one in so many may differ, by so much of 255.
const oneIn = 10000;
const allowed = 16;

// In the page, before its own script. WebGPU paints on a texture of ours, as
// a canvas's cannot be read back, nor shown by every browser without a screen.
function prepare() {
  const real = HTMLCanvasElement.prototype.getContext;
  let device, format, texture, gl;
  HTMLCanvasElement.prototype.getContext = function (kind, options) {
    if (kind !== "webgpu") return (gl = real.call(this, kind, { ...options, preserveDrawingBuffer: true }));
    const canvas = this;
    return {
      configure(o) {
        ({ device, format } = o);
        device.addEventListener("uncapturederror", (e) => console.error(e.error.message));
      },
      getCurrentTexture() {
        if (texture?.width !== canvas.width || texture?.height !== canvas.height)
          texture = device.createTexture({ size: [canvas.width, canvas.height], format, usage: 17 });
        return texture;
      },
    };
  };
  window.kind = () => (gl ? "webgl2" : device ? "webgpu" : "none");
  window.lose = async () => {
    const lost = gl.getExtension("WEBGL_lose_context");
    lost.loseContext();
    await new Promise((r) => setTimeout(r, 100));
    lost.restoreContext();
    await new Promise((r) => setTimeout(r, 300));
  };
  // Red, green, blue and alpha, from the top row down.
  window.pixels = async () => {
    const { width, height } = document.getElementById("canvas");
    const out = new Uint8Array(width * height * 4);
    if (gl) {
      const up = new Uint8Array(out.length);
      gl.readPixels(0, 0, width, height, gl.RGBA, gl.UNSIGNED_BYTE, up);
      for (let y = 0; y < height; y++) out.set(up.subarray(y * width * 4, (y + 1) * width * 4), (height - 1 - y) * width * 4);
    } else {
      const row = Math.ceil((width * 4) / 256) * 256;
      const buffer = device.createBuffer({ size: row * height, usage: 9 });
      const encoder = device.createCommandEncoder();
      encoder.copyTextureToBuffer({ texture }, { buffer, bytesPerRow: row }, [width, height]);
      device.queue.submit([encoder.finish()]);
      await buffer.mapAsync(1);
      const from = new Uint8Array(buffer.getMappedRange());
      for (let y = 0; y < height; y++) out.set(from.subarray(y * row, y * row + width * 4), y * width * 4);
      if (format[0] === "b") for (let i = 0; i < out.length; i += 4) [out[i], out[i + 2]] = [out[i + 2], out[i]];
    }
    const x = new OffscreenCanvas(width, height).getContext("2d");
    x.putImageData(new ImageData(new Uint8ClampedArray(out), width, height), 0, 0);
    const file = new FileReader();
    await new Promise(async (r) => ((file.onload = r), file.readAsDataURL(await x.canvas.convertToBlob())));
    let text = "";
    for (let i = 0; i < out.length; i += 32768) text += String.fromCharCode(...out.subarray(i, i + 32768));
    return { width, height, raw: btoa(text), png: file.result.split(",")[1] };
  };
}

const views = {
  first: {},
  near: { steps: async (p) => (await wheel(p, -100, 16), await p.mouse.click(640, 96), await p.mouse.move(820, 300)) },
  far: { steps: (p) => wheel(p, 120, 14) },
  light: { options: { colorScheme: "light", deviceScaleFactor: 1 } },
};

async function wheel(p, by, times) {
  await p.mouse.move(655, 110);
  for (let i = 0; i < times; i++) await p.mouse.wheel(0, by);
}

async function picture(browser, hash, { options, steps }, after) {
  const context = await browser.newContext({ viewport: { width: 1100, height: 480 }, deviceScaleFactor: 2, colorScheme: "dark", ...options });
  const p = await context.newPage();
  const wrong = [];
  p.on("pageerror", (e) => wrong.push(e.message));
  p.on("console", (m) => m.type() === "error" && wrong.push(m.text()));
  await p.addInitScript(prepare);
  await p.goto(page + hash);
  // The canvas has the keys once the page listens, which takes its time.
  await p.waitForFunction(() => document.activeElement?.id === "canvas" || !document.getElementById("failed").hidden, null, { polling: 50 });
  await p.waitForTimeout(500);
  await steps?.(p);
  await p.waitForTimeout(1500);
  await after?.(p);
  const got = { kind: await p.evaluate(() => window.kind()), wrong };
  if (got.kind !== "none") Object.assign(got, await p.evaluate(() => window.pixels()));
  await context.close();
  return got;
}

function difference(a, b) {
  if (a.width !== b.width || a.height !== b.height) return { most: 255, pixels: -1 };
  const [x, y] = [a, b].map((i) => Buffer.from(i.raw, "base64"));
  let most = 0;
  let pixels = 0;
  for (let i = 0; i < x.length; i += 4) {
    const d = Math.max(...[0, 1, 2].map((c) => Math.abs(x[i + c] - y[i + c])));
    most = Math.max(most, d);
    pixels += d > 0;
  }
  return { most, pixels };
}

(async () => {
  let failed = false;
  const say = (name, good, text) => {
    failed ||= !good;
    console.log(`${good ? "ok   " : "WRONG"} ${name}: ${text}`);
  };
  const args = ["--use-webgpu-adapter=swiftshader", "--enable-unsafe-swiftshader"];
  const both = await chromium.launch({ args: ["--enable-unsafe-webgpu", ...args] });
  const pictures = {};
  const draw = async ([name, view]) => {
    const [gpu, gl] = await Promise.all([picture(both, "#webgpu", view), picture(both, "#webgl2", view)]);
    pictures[name] = gl;
    const wrong = [...gpu.wrong, ...gl.wrong];
    if (gpu.kind !== "webgpu" || gl.kind !== "webgl2" || wrong.length) {
      return say(name, false, [gpu.kind, gl.kind, ...wrong].join(", "));
    }
    if (folder) for (const i of [gpu, gl]) fs.writeFileSync(path.join(folder, `${name}-${i.kind}.png`), Buffer.from(i.png, "base64"));
    const { most, pixels } = difference(gpu, gl);
    const all = gl.width * gl.height;
    say(name, most <= allowed && pixels * oneIn <= all, `${pixels} of ${all} pixels differ, by ${most} of 255 at most`);
  };
  const each = Object.entries(views);
  for (let i = 0; i < each.length; i += 2) await Promise.all(each.slice(i, i + 2).map(draw));
  const lost = await picture(both, "#webgl2", views.near, (p) => p.evaluate(() => window.lose()));
  const after = lost.raw ? difference(lost, pictures.near) : { most: 255 };
  say("GPU lost and back", after.most === 0 && !lost.wrong.length, `differs by ${after.most}`);
  await both.close();

  // WebGPU is there, but finds no GPU, or is not there at all.
  const without = await chromium.launch({ args });
  const plain = await picture(without, "", views.first);
  const same = plain.raw ? difference(plain, pictures.first) : { most: 255 };
  say("without WebGPU", plain.kind === "webgl2" && same.most === 0 && !plain.wrong.length, [plain.kind, ...plain.wrong].join(", "));
  await without.close();
  process.exitCode = failed ? 1 : 0;
})();
