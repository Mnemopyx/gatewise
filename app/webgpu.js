// SPDX-License-Identifier: AGPL-3.0-or-later
// Draws the lists of `frame` in app/view.zig with WebGPU. webgl2.js draws
// the same.

async function webgpu(w, asked) {
  const adapter = await navigator.gpu?.requestAdapter();
  // One that is a program and not a GPU is no better than WebGL2.
  if (!adapter || (!asked && (adapter.info?.isFallbackAdapter ?? adapter.isFallbackAdapter))) return null;
  const device = await adapter.requestDevice();
  const format = navigator.gpu.getPreferredCanvasFormat();
  const module = device.createShaderModule({ code: shader(w, 0) });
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
  // Last of what can fail: a canvas keeps to the first kind it is asked for.
  const context = canvas.getContext("webgpu");
  context.configure({ device, format, alphaMode: "opaque" });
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
  device.lost.then((why) => why.reason !== "destroyed" && fail("The GPU was lost: " + why.message));
  return { paint };
}
