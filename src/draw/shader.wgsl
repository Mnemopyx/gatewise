// SPDX-License-Identifier: AGPL-3.0-or-later
// Draws the items of src/draw/root.zig, each an instance of two triangles.
// HarfBuzz's helpers for glyphs go before this.

struct Item {
  @location(0) box: vec4f,
  @location(1) glyph_box: vec4f,
  @location(2) color: vec4f,
  @location(3) @interpolate(flat) glyph: u32,
};

struct Corner {
  @builtin(position) position: vec4f,
  @location(0) at: vec2f,
  @location(1) color: vec4f,
  @location(2) @interpolate(flat) glyph: u32,
};

@group(0) @binding(0) var<uniform> size: vec2f;
@group(0) @binding(1) var<storage, read> outlines: array<vec4<i32>>;

@vertex fn corner(@builtin(vertex_index) i: u32, item: Item) -> Corner {
  let k = vec2f(f32(i & 1u), f32(i >> 1u));
  let p = mix(item.box.xy, item.box.zw, k);
  var c: Corner;
  c.position = vec4f(p.x / size.x * 2.0 - 1.0, 1.0 - p.y / size.y * 2.0, 0.0, 1.0);
  c.at = mix(item.glyph_box.xy, item.glyph_box.zw, k);
  c.color = item.color;
  c.glyph = item.glyph;
  return c;
}

@fragment fn pixel(c: Corner) -> @location(0) vec4f {
  // Before the branch, as it asks the pixels beside this one.
  let per_pixel = fwidth(c.at);
  var a = c.color.a;
  if (c.glyph != 0xffffffffu) {
    a = a * _hb_gpu_slug(c.at, 1.0 / per_pixel, c.glyph, &outlines);
  }
  return vec4f(c.color.rgb * a, a);
}
