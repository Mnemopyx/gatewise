// SPDX-License-Identifier: AGPL-3.0-or-later
//! The app for a page: what JavaScript may call, besides web.zig. It tells
//! of the pointer and the keys, runs the simulation a little between frames,
//! and gives the GPU the two lists that `frame` leaves.

const std = @import("std");
const gatewise = @import("gatewise");
const shown = @import("shown.zig");
const draw = gatewise.draw;
const gpa = std.heap.wasm_allocator;
const view = &shown.view;
const panel = &shown.panel;

var face: gatewise.font.Face = undefined;
var glyphs: draw.Glyphs = undefined;
var list: draw.List = undefined;
var shader: []const u8 = "";
var pointer: ?[2]f32 = null;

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

/// Shows the netlist in the room, whatever is wrong with it; false without
/// memory for it.
export fn open() bool {
    shown.open() catch return false;
    return true;
}

/// Simulates so many quanta more, if the view asks for it: 0 if it does
/// not, 1 if it did, 2 without memory.
export fn advance(quanta: u32) u32 {
    return @intFromBool(shown.advance(quanta) catch return 2);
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
/// Looks at the beginning again.
export fn home() void {
    shown.home();
}
export fn zoom(x: f32, factor: f64) void {
    if (!panel.open) view.zoom(x, factor);
}
export fn pan(dx: f32, dy: f32) void {
    if (panel.open) panel.scroll(view, -dy) else view.pan(dx, dy);
}
/// A mouse's wheel at a place, turned by so much of the layout.
export fn wheel(x: f32, dx: f32, dy: f32) void {
    if (panel.open or x < view.left()) {
        pan(0, -dy * view.scale);
    } else if (@abs(dx) > @abs(dy)) {
        pan(-dx * view.scale, 0);
    } else view.zoom(x, @exp(@as(f64, std.math.clamp(dy, -120, 120)) * 0.003));
}
export fn point(x: f32, y: f32) void {
    pointer = .{ x, y };
}
export fn leave() void {
    pointer = null;
}

/// The corner above the names has two buttons.
const Button = enum { open, nets };
fn button(x: f32, y: f32) ?Button {
    if (x >= view.left() or y >= view.px(gatewise.wave.View.axis)) return null;
    return if (x < view.left() / 2) .open else .nets;
}

/// Whether there is something to press under the pointer.
export fn pressable() bool {
    const at = pointer orelse return false;
    return button(at[0], at[1]) != null or panel.at(view, at) != null;
}

/// What the page is to do for it: 0 for nothing, 1 to ask for a file, 2 to
/// tell that there is no memory.
export fn press(x: f32, y: f32) u32 {
    if (button(x, y)) |b| switch (b) {
        .open => return 1,
        .nets => panel.open = !panel.open,
    } else if (panel.at(view, .{ x, y })) |signal| {
        shown.toggle(signal) catch return 2;
    } else if (!panel.open) view.press(x, y);
    return 0;
}

/// A key that stands for a character, or 8 for backspace and 27 for escape:
/// whether it meant something here.
export fn typed(c: u32) bool {
    if (!panel.open) {
        if (c != 'n') return false;
        panel.open = true;
    } else switch (c) {
        27 => panel.open = false,
        8, ' '...'~' => shown.find(@intCast(c)) catch return false,
        else => return false,
    }
    return true;
}

/// Draws what is in view: how many items there are for the GPU.
export fn frame() usize {
    view.pointer = if (panel.open) null else pointer;
    view.paint(&list);
    panel.paint(&list, view, shown.signals.items, pointer);
    buttons();
    return list.items.items.len;
}

fn buttons() void {
    const p = view.palette;
    const bottom = view.px(gatewise.wave.View.axis) - view.px(1);
    const over = if (pointer) |at| button(at[0], at[1]) else null;
    const half = @round(view.left() / 2);
    for ([_]Button{ .open, .nets }, [_][]const u8{ "Open", "Nets" }, 0..) |b, name, i| {
        const left = half * @as(f32, @floatFromInt(i));
        const size = view.px(13);
        list.rect(left, 0, left + half, bottom, if (over == b or (b == .nets and panel.open)) p.line else p.side);
        list.rect(left + half - view.px(1), 0, left + half, bottom, p.line);
        // Red says that something is wrong with the netlist, or went wrong.
        const color = if (b == .nets and panel.wrong()) p.unknown else p.text;
        _ = list.text(@round(left + (half - list.width(size, name)) / 2), view.px(27.5), size, color, name);
    }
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
