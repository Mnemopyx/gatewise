// SPDX-License-Identifier: AGPL-3.0-or-later
// Draws the lists of `frame` in app/view.zig with WebGL2. webgpu.js draws
// the same.

// Outlines are in a texture, as WebGL2 has no buffer that a shader can read
// anywhere. This many go in a row: every WebGL2 takes a texture so wide.
const texelsWide = 2048;

async function webgl2(w) {
  const gl = canvas.getContext("webgl2", { alpha: false, antialias: false, depth: false });
  if (!gl) return null;
  const drawer = { paint: webgl2Paint(gl, w), again: () => {} };
  // All that was in the GPU goes with it, and is made anew.
  canvas.addEventListener("webglcontextlost", (e) => e.preventDefault());
  canvas.addEventListener("webglcontextrestored", () => {
    drawer.paint = webgl2Paint(gl, w);
    drawer.again();
  });
  return drawer;
}

function webgl2Paint(gl, w) {
  const program = gl.createProgram();
  for (const [kind, which] of [[gl.VERTEX_SHADER, 1], [gl.FRAGMENT_SHADER, 2]]) {
    const s = gl.createShader(kind);
    gl.shaderSource(s, shader(w, which));
    gl.compileShader(s);
    if (!gl.getShaderParameter(s, gl.COMPILE_STATUS) && !gl.isContextLost()) throw new Error(gl.getShaderInfoLog(s));
    gl.attachShader(program, s);
  }
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS) && !gl.isContextLost()) throw new Error(gl.getProgramInfoLog(program));
  gl.useProgram(program);
  const size = gl.getUniformLocation(program, "size");
  gl.uniform1i(gl.getUniformLocation(program, "hb_gpu_atlas"), 0);
  gl.uniform1i(gl.getUniformLocation(program, "hb_gpu_atlas_width"), texelsWide);

  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  for (let i = 0; i < 4; i++) {
    gl.enableVertexAttribArray(i);
    gl.vertexAttribDivisor(i, 1);
  }
  gl.vertexAttribPointer(0, 4, gl.FLOAT, false, 40, 0);
  gl.vertexAttribPointer(1, 4, gl.FLOAT, false, 40, 16);
  gl.vertexAttribPointer(2, 4, gl.UNSIGNED_BYTE, true, 40, 32);
  gl.vertexAttribIPointer(3, 1, gl.UNSIGNED_INT, 40, 36);
  gl.enable(gl.BLEND);
  gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);

  let texture = null;
  let rows = 0;
  let sent = 0;
  // Sends the outlines from `sent` on, in a texture twice as high when they
  // no longer fit.
  const outlines = () => {
    const all = w.outlinesLen();
    if (!texture || all > rows * texelsWide) {
      gl.deleteTexture(texture);
      texture = gl.createTexture();
      rows = Math.max(4, Math.min(gl.getParameter(gl.MAX_TEXTURE_SIZE), 2 * Math.ceil(all / texelsWide)));
      sent = 0;
      gl.bindTexture(gl.TEXTURE_2D, texture);
      gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA32I, texelsWide, rows);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
    }
    while (sent < all) {
      const x = sent % texelsWide;
      const n = Math.min(texelsWide - x, all - sent);
      const texels = new Int32Array(w.memory.buffer, w.outlines() + sent * 16, n * 4);
      gl.texSubImage2D(gl.TEXTURE_2D, 0, x, Math.floor(sent / texelsWide), n, 1, gl.RGBA_INTEGER, gl.INT, texels);
      sent += n;
    }
  };

  return () => {
    const count = w.frame();
    gl.bufferData(gl.ARRAY_BUFFER, new Uint8Array(w.memory.buffer, w.items(), count * 40), gl.STREAM_DRAW);
    outlines();
    gl.viewport(0, 0, gl.drawingBufferWidth, gl.drawingBufferHeight);
    gl.uniform2f(size, canvas.width, canvas.height);
    const ground = w.ground();
    const part = (shift) => ((ground >>> shift) & 255) / 255;
    gl.clearColor(part(0), part(8), part(16), 1);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.drawArraysInstanced(gl.TRIANGLE_STRIP, 0, 4, count);
  };
}
