#version 300 es
// SPDX-License-Identifier: AGPL-3.0-or-later
// shader.wgsl's `corner`, for WebGL2.
precision highp float;
precision highp int;

layout(location = 0) in vec4 box;
layout(location = 1) in vec4 glyph_box;
layout(location = 2) in vec4 color;
layout(location = 3) in uint glyph;

uniform vec2 size;

out vec2 at;
out vec4 shade;
flat out uint outline;

void main() {
  vec2 k = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
  vec2 p = mix(box.xy, box.zw, k);
  gl_Position = vec4(p.x / size.x * 2.0 - 1.0, 1.0 - p.y / size.y * 2.0, 0.0, 1.0);
  at = mix(glyph_box.xy, glyph_box.zw, k);
  shade = color;
  outline = glyph;
}
