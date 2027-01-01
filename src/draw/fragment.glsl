// SPDX-License-Identifier: AGPL-3.0-or-later
// shader.wgsl's `pixel`, for WebGL2. HarfBuzz's helpers for glyphs go
// before this, and before those what root.zig has as `glsl_head`.

in vec2 at;
in vec4 shade;
flat in uint outline;
out vec4 result;

void main() {
  // Before the branch, as it asks the pixels beside this one.
  vec2 per_pixel = fwidth(at);
  float a = shade.a;
  if (outline != 0xffffffffu) a *= _hb_gpu_slug(at, 1.0 / per_pixel, outline);
  result = vec4(shade.rgb * a, a);
}
