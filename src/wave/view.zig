// SPDX-License-Identifier: AGPL-3.0-or-later
//! Rows of waveforms over time: where it looks, and how that is drawn. All
//! places are in pixels of the screen. The corner above the names is left
//! for who uses it.

const std = @import("std");
const draw = @import("draw");
const record = @import("record.zig");
const Row = @import("row.zig").Row;
const Value = @import("row.zig").Value;
const Spans = @import("spans.zig").Spans;
const time = @import("time.zig");
const Palette = @import("palette.zig").Palette;
const Level = @import("sim").Level;

pub const View = struct {
    recorder: *const record.Recorder,
    rows: []const Row = &.{},
    /// The length of a quantum.
    seconds: f64,
    width: f32 = 0,
    height: f32 = 0,
    /// Pixels of the screen for one of the layout.
    scale: f32 = 1,
    /// The quantum at the left edge of the waves, and quanta for a pixel.
    start: f64 = 0,
    per_pixel: f64 = 1000,
    /// How far the rows are moved up.
    scrolled: f32 = 0,
    pointer: ?[2]f32 = null,
    /// Times are measured from here.
    marker: ?u64 = null,
    /// Nothing is looked at after this quantum.
    limit: u64,
    palette: Palette = .dark,
    /// It is used by finger, and not with a mouse.
    touch: bool = false,

    /// In pixels of the layout.
    const names = 92;
    const values = 64;
    pub const axis = 46;
    const row_height = 34;
    const lane = 20;
    const size = 13;
    /// Changes closer than this are shown as one.
    const least = 2;

    pub fn px(v: *const View, x: f32) f32 {
        return @round(x * v.scale);
    }

    /// Where the waves begin.
    pub fn left(v: *const View) f32 {
        return v.px(names + values);
    }

    fn timeAt(v: *const View, x: f32) f64 {
        return v.start + v.per_pixel * @as(f64, x - v.left());
    }

    fn xAt(v: *const View, when: f64) f32 {
        return v.left() + @as(f32, @floatCast(std.math.clamp((when - v.start) / v.per_pixel, -1e6, 1e6)));
    }

    /// The last quantum in view.
    pub fn end(v: *const View) u64 {
        return @intFromFloat(@max(0, @min(@as(f64, @floatFromInt(v.limit)), v.timeAt(v.width))));
    }

    /// Keeps the time at `x` where it is.
    pub fn zoom(v: *View, x: f32, factor: f64) void {
        const at = @max(x, v.left());
        const kept = v.timeAt(at);
        const most = @as(f64, @floatFromInt(v.limit)) / @max(1, v.width - v.left());
        // So close that one quantum is as wide as a word.
        v.per_pixel = std.math.clamp(v.per_pixel * factor, @min(most, 0.02 / @as(f64, v.scale)), most);
        v.start = kept - v.per_pixel * @as(f64, at - v.left());
        v.keep();
    }

    pub fn pan(v: *View, dx: f32, dy: f32) void {
        v.start -= v.per_pixel * @as(f64, dx);
        v.scrolled -= dy;
        v.keep();
    }

    /// From so many quanta to so many.
    pub fn show(v: *View, from: f64, to: f64) void {
        v.per_pixel = (to - from) / @max(1, v.width - v.left());
        v.start = from;
        v.keep();
    }

    fn keep(v: *View) void {
        const wide = v.per_pixel * @as(f64, @max(0, v.width - v.left()));
        v.start = std.math.clamp(v.start, 0, @max(0, @as(f64, @floatFromInt(v.limit)) - wide));
        const all = v.px(axis) + v.px(row_height) * @as(f32, @floatFromInt(v.rows.len));
        v.scrolled = std.math.clamp(v.scrolled, 0, @max(0, all - v.height));
    }

    pub fn resize(v: *View, width: f32, height: f32, scale: f32) void {
        v.width = width;
        v.height = height;
        v.scale = scale;
        v.keep();
    }

    /// Puts the marker there, on a change of that row if one is near; or
    /// takes it away, where there are no waves.
    pub fn press(v: *View, x: f32, y: f32) void {
        if (x < v.left()) {
            v.marker = null;
            return;
        }
        const t = v.timeAt(x);
        var best: u64 = @intFromFloat(@max(0, @round(t)));
        var near = v.per_pixel * @as(f64, v.px(8));
        if (v.rowAt(y)) |row| for (row.bits) |bit| {
            const trace = &v.recorder.traces.items[bit];
            const i = trace.at(best, 0);
            for ([_]?u64{ trace.changes.items[i].when, trace.after(i) }) |c| if (c) |when| {
                const far = @abs(@as(f64, @floatFromInt(when)) - t);
                if (far < near) {
                    near = far;
                    best = when;
                }
            };
        };
        v.marker = @min(best, v.recorder.until);
    }

    fn rowAt(v: *const View, y: f32) ?Row {
        if (y < v.px(axis)) return null;
        const i: usize = @intFromFloat((y + v.scrolled - v.px(axis)) / v.px(row_height));
        return if (i < v.rows.len) v.rows[i] else null;
    }

    pub fn paint(v: *const View, l: *draw.List) void {
        l.clear();
        const p = v.palette;
        const right = v.width;
        v.grid(l);
        l.clip = .{ .top = v.px(axis) };
        for (v.rows, 0..) |row, i| {
            const top = v.px(axis) + v.px(row_height) * @as(f32, @floatFromInt(i)) - @round(v.scrolled);
            if (top > v.height or top + v.px(row_height) < v.px(axis)) continue;
            l.clip.left = v.left();
            v.wave(l, row, top);
            l.clip.left = 0;
            l.rect(0, top + v.px(row_height) - v.px(1), right, top + v.px(row_height), p.line);
        }
        l.clip = .{};
        v.past(l);
        if (v.marker) |m| v.upright(l, v.xAt(@floatFromInt(m)), p.marker);
        if (v.pointer) |at| if (at[0] >= v.left()) v.upright(l, at[0], p.pointer);
        v.side(l);
        v.head(l);
    }

    fn upright(v: *const View, l: *draw.List, x: f32, color: draw.Color) void {
        if (x < v.left()) return;
        l.rect(@round(x), v.px(axis) - v.px(18), @round(x) + v.px(1), v.height, color);
    }

    fn grid(v: *const View, l: *draw.List) void {
        const step = time.step(v.per_pixel * v.seconds * v.px(110)) / v.seconds;
        var k = @ceil(v.start / step);
        while (true) : (k += 1) {
            const x = @round(v.xAt(k * step));
            if (x > v.width) break;
            l.rect(x, v.px(axis) - v.px(6), x + v.px(1), v.height, v.palette.line);
            var buf: [48]u8 = undefined;
            const about = @max(step, v.per_pixel * v.width) * v.seconds;
            const string = time.text(&buf, k * step * v.seconds, about, step * v.seconds);
            _ = l.text(x + v.px(5), v.px(axis) - v.px(6), v.px(11), v.palette.faint, string);
        }
    }

    /// What is not simulated yet.
    fn past(v: *const View, l: *draw.List) void {
        const x = v.xAt(@floatFromInt(v.recorder.until));
        if (x < v.width) l.rect(@max(x, v.left()), v.px(axis), v.width, v.height, v.palette.past);
    }

    fn wave(v: *const View, l: *draw.List, row: Row, row_top: f32) void {
        const p = v.palette;
        const top = row_top + v.px((row_height - lane) / 2);
        const bottom = top + v.px(lane);
        const thick = v.px(1.5);
        var spans: Spans = .init(v.recorder.traces.items, row, v.start, v.per_pixel, @min(v.recorder.until, v.end() +| 1), @max(1, v.px(least)));
        var before: ?Level = null;
        while (spans.next()) |s| {
            const a = @round(v.left() + @as(f32, @floatCast(s.left)));
            const b = @round(v.left() + @as(f32, @floatCast(s.right)));
            const value = s.value orelse {
                l.rect(a, top, b, bottom, if (row.bits.len == 1) p.signal else p.word);
                before = null;
                continue;
            };
            const level = value.level();
            defer before = level;
            if (level == .none or level == .light) {
                // Above the middle if inputs take it for high.
                const y = @round(if (level == .none) (top + bottom - thick) / 2 else top + (bottom - top) / 4);
                l.rect(a, y, b, y + thick, p.none);
                continue;
            }
            const known = level != .unknown;
            if (row.bits.len > 1 or !known) {
                const color = if (known) p.word else p.unknown;
                l.rect(a, top, b, bottom, color.faded(if (known) 26 else 60));
                l.rect(a, top, b, top + thick, color);
                l.rect(a, bottom - thick, b, bottom, color);
                if (s.left > 0) l.rect(a, top, a + thick, bottom, color);
                if (row.bits.len > 1) v.label(l, value, a, b, bottom);
                continue;
            }
            const high = level == .high;
            if (high) l.rect(a, top, b, bottom, p.signal.faded(26));
            l.rect(a, if (high) top else bottom - thick, b, if (high) top + thick else bottom, p.signal);
            if (before) |was| if (was != level and was != .none and was != .light) l.rect(a, top, a + thick, bottom, p.signal);
        }
    }

    /// The value, in the middle of what is seen of it, if there is room.
    fn label(v: *const View, l: *draw.List, value: Value, a: f32, b: f32, bottom: f32) void {
        const from = @max(a, v.left());
        const to = @min(b, v.width);
        if (to - from < v.px(12)) return;
        var buf: [16]u8 = undefined;
        const string = value.text(&buf);
        const wide = l.width(v.px(12), string);
        if (wide + v.px(6) > to - from) return;
        _ = l.text(@round((from + to - wide) / 2), bottom - v.px(5.5), v.px(12), v.palette.text, string);
    }

    /// Names, and the values where the pointer is, or else the marker.
    fn side(v: *const View, l: *draw.List) void {
        const p = v.palette;
        l.rect(0, v.px(axis), v.left(), v.height, p.side);
        l.rect(v.left() - v.px(1), 0, v.left(), v.height, p.line);
        const when = v.read();
        l.clip.top = v.px(axis);
        for (v.rows, 0..) |row, i| {
            const top = v.px(axis) + v.px(row_height) * @as(f32, @floatFromInt(i)) - @round(v.scrolled);
            const baseline = top + v.px(row_height / 2.0 + size * 0.36);
            l.clip.right = v.px(names);
            _ = l.text(v.px(12), baseline, v.px(size), p.text, row.name);
            l.clip.right = v.left() - v.px(4);
            const t = when orelse continue;
            var value: Value = .{ .len = @intCast(row.bits.len) };
            for (row.bits, 0..) |bit, k| {
                const trace = &v.recorder.traces.items[bit];
                value.put(@intCast(k), trace.level(trace.at(t, 0)));
            }
            var buf: [16]u8 = undefined;
            _ = l.text(v.px(names), baseline, v.px(size), switch (value.level()) {
                .unknown => p.unknown,
                .none, .light => p.none,
                else => if (row.bits.len > 1) p.word else p.signal,
            }, value.text(&buf));
        }
        l.clip = .{};
    }

    /// Which quantum values are told of.
    fn read(v: *const View) ?u64 {
        const t = blk: {
            if (v.pointer) |at| if (at[0] >= v.left()) break :blk v.timeAt(at[0]);
            break :blk @as(f64, @floatFromInt(v.marker orelse return null));
        };
        const when: u64 = @intFromFloat(@max(0, t));
        return if (when <= v.recorder.until) when else null;
    }

    /// Above the axis: the time read, and how far from the marker it is.
    fn head(v: *const View, l: *draw.List) void {
        const p = v.palette;
        l.rect(0, 0, v.width, v.px(24), p.side);
        l.rect(0, v.px(axis) - v.px(1), v.width, v.px(axis), p.line);
        const baseline = v.px(16.5);
        const fine = @max(1, v.per_pixel) * v.seconds;
        var buf: [48]u8 = undefined;
        const when = v.read() orelse {
            _ = l.text(v.left() + v.px(12), baseline, v.px(12), p.faint, if (v.touch) "Pinch, drag, tap to measure" else "Scroll to zoom, drag to move, click to measure");
            return;
        };
        const now = @as(f64, @floatFromInt(when)) * v.seconds;
        var x = v.left() + v.px(12) + l.text(v.left() + v.px(12), baseline, v.px(12), p.text, time.text(&buf, now, now, fine)) + v.px(18);
        const m = v.marker orelse return;
        const apart = now - @as(f64, @floatFromInt(m)) * v.seconds;
        if (apart == 0) return;
        x += l.text(x, baseline, v.px(12), p.marker, "Δ ");
        x += l.text(x, baseline, v.px(12), p.marker, time.text(&buf, apart, apart, fine)) + v.px(12);
        _ = l.text(x, baseline, v.px(12), p.faint, time.frequency(&buf, @abs(apart)));
    }
};
