// SPDX-License-Identifier: AGPL-3.0-or-later
//! The waveforms for a page: what JavaScript may call, besides web.zig. It
//! tells of the pointer, runs the simulation a little between frames, and
//! gives the GPU the two lists that `frame` leaves.

const std = @import("std");
const gatewise = @import("gatewise");
const web = @import("web.zig");
const wave = gatewise.wave;
const draw = gatewise.draw;
const gpa = std.heap.wasm_allocator;

/// Nothing is simulated past this, as all of it is kept: 20 ms at 1 ps.
const limit = 20_000_000_000;
/// How much is simulated at once, in quanta; a page cannot be drawn
/// meanwhile.
const piece = 1_000_000;

var face: gatewise.font.Face = undefined;
var glyphs: draw.Glyphs = undefined;
var list: draw.List = undefined;
var shader: []const u8 = "";

var recorder: wave.Recorder = .{ .gpa = gpa };
var rows: std.ArrayList(wave.Row) = .empty;
var view: wave.View = .{ .recorder = &recorder, .seconds = 1e-12, .limit = limit };

/// Once, before all else here; false without memory.
export fn start() bool {
    face = gatewise.font.Face.init(gatewise.font.inter) catch return false;
    glyphs = .{ .gpa = gpa, .face = &face };
    list = .{ .gpa = gpa, .glyphs = &glyphs };
    return true;
}

/// A `draw.Shader`, until the next call: how long it is, 0 without memory.
export fn shaderLen(which: u32) usize {
    gpa.free(shader);
    const parts = @as(draw.Shader, @fromBackingInt(which)).parts();
    shader = std.mem.concat(gpa, u8, &parts) catch "";
    return shader.len;
}
export fn shaderText() [*]const u8 {
    return shader.ptr;
}

/// Adds a row for each of `names` in the design that `simulate` made, before
/// it runs: a net, or all those of that name and a number as a word. A name
/// that is neither is left out. Names are separated by spaces.
export fn show(names: [*]const u8, len: usize) bool {
    showAll(names[0..len]) catch return false;
    return true;
}

fn showAll(names: []const u8) !void {
    const d = &web.design.?;
    view.seconds = d.netlist.quantum.si() catch 1e-12;
    var words = std.mem.tokenizeScalar(u8, names, ' ');
    while (words.next()) |word| {
        // The netlist's own copy of the name, as it outlives this call.
        var bits: std.ArrayList(u32) = .empty;
        errdefer bits.deinit(gpa);
        var name: []const u8 = "";
        if (d.find(word)) |net| {
            name = d.netlist.nets[net].name;
            try bits.append(gpa, try recorder.add(&d.sim, d.nets[net].output));
        } else while (bits.items.len < 64) {
            var buf: [256]u8 = undefined;
            const bit = std.fmt.bufPrint(&buf, "{s}{d}", .{ word, bits.items.len }) catch break;
            const net = d.find(bit) orelse break;
            name = d.netlist.nets[net].name[0..word.len];
            try bits.append(gpa, try recorder.add(&d.sim, d.nets[net].output));
        }
        if (bits.items.len == 0) continue;
        try rows.append(gpa, .{ .name = name, .bits = try bits.toOwnedSlice(gpa) });
    }
    view.rows = rows.items;
}

/// Simulates a little more, if the view asks for it: 0 if it does not, 1 if
/// it did, 2 without memory.
export fn advance() u32 {
    const wanted = view.end();
    if (recorder.until >= wanted) return 0;
    recorder.run(&web.design.?.sim, @min(wanted, recorder.until + piece)) catch return 2;
    return 1;
}

/// Pixels of the screen, and how many make one of the layout.
export fn resize(width: f32, height: f32, scale: f32) void {
    view.resize(width, height, scale);
}
export fn theme(dark: bool) void {
    view.palette = if (dark) .dark else .light;
}
export fn touch(by_finger: bool) void {
    view.touch = by_finger;
}
export fn look(from: f64, to: f64) void {
    view.show(from, to);
}
export fn zoom(x: f32, factor: f64) void {
    view.zoom(x, factor);
}
export fn pan(dx: f32, dy: f32) void {
    view.pan(dx, dy);
}
export fn point(x: f32, y: f32) void {
    view.pointer = .{ x, y };
}
export fn leave() void {
    view.pointer = null;
}
export fn press(x: f32, y: f32) void {
    view.press(x, y);
}

/// Draws what is in view: how many items there are for the GPU.
export fn frame() usize {
    view.paint(&list);
    return list.items.items.len;
}
export fn items() [*]const draw.Item {
    return list.items.items.ptr;
}
/// The outlines of all glyphs seen so far, each texel 16 bytes.
export fn outlines() [*]const [4]i32 {
    return glyphs.texels.items.ptr;
}
export fn outlinesLen() usize {
    return glyphs.texels.items.len;
}
export fn ground() u32 {
    return @bitCast(view.palette.ground);
}
