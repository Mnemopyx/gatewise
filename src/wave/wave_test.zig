// SPDX-License-Identifier: AGPL-3.0-or-later
const std = @import("std");
const sim = @import("sim");
const draw = @import("draw");
const font = @import("font");
const wave = @import("root.zig");
const gpa = std.testing.allocator;

/// A port that `times` drives: low at first, then the other way each time.
const Driven = struct {
    s: sim.Sim,
    r: wave.Recorder,
    port: sim.Output,

    fn init(d: *Driven, times: []const u64, until: u64) !void {
        var b: sim.Builder = .init(gpa);
        defer b.deinit();
        const node = try b.add(sim.kinds.port, .same(1));
        d.port = node.out(0);
        b.start(d.port, .low);
        d.s = try b.build();
        errdefer d.s.deinit();
        d.r = .{ .gpa = gpa };
        errdefer d.r.deinit();
        _ = try d.r.add(&d.s, d.port);
        for (times, 0..) |t, i| try d.s.set(d.port, .of(i % 2 == 0), t);
        try d.r.run(&d.s, until);
    }

    fn deinit(d: *Driven) void {
        d.r.deinit();
        d.s.deinit();
    }
};

test "every change is recorded, at its time" {
    var d: Driven = undefined;
    try d.init(&.{ 5, 6, 1000 }, 2000);
    defer d.deinit();
    const c = d.r.traces.items[0].changes.items;
    try std.testing.expectEqual(4, c.len);
    for (c, [_]u64{ 0, 5, 6, 1000 }, 0..) |x, when, i| {
        try std.testing.expectEqual(when, x.when);
        try std.testing.expectEqual(i % 2, x.level);
    }
}

test "a glitch shows however far one is zoomed out" {
    var d: Driven = undefined;
    // A pulse of one quantum in a million, and a level that stays.
    try d.init(&.{ 400_000, 400_001, 900_000 }, 1_000_000);
    defer d.deinit();
    var spans: wave.Spans = .init(d.r.traces.items, .{ .name = "", .bits = &.{0} }, 0, 1000, 1_000_000, 2);
    const first = spans.next().?;
    try std.testing.expectEqual(0, first.left);
    try std.testing.expectEqual(400, first.right);
    const glitch = spans.next().?;
    try std.testing.expectEqual(null, glitch.value);
    try std.testing.expectEqual(402, glitch.right);
    const low = spans.next().?;
    try std.testing.expectEqual(sim.Level.low, low.value.?.level());
    try std.testing.expectEqual(900, low.right);
    try std.testing.expectEqual(sim.Level.high, spans.next().?.value.?.level());
    try std.testing.expectEqual(null, spans.next());

    // Close enough, it is a pulse like any other.
    spans = .init(d.r.traces.items, .{ .name = "", .bits = &.{0} }, 399_990, 0.1, 400_010, 2);
    _ = spans.next();
    const pulse = spans.next().?;
    try std.testing.expectEqual(sim.Level.high, pulse.value.?.level());
    try std.testing.expectApproxEqAbs(10, pulse.right - pulse.left, 1e-6);
}

test "spans follow each other without a gap, whatever the changes and the zoom" {
    var prng: std.Random.DefaultPrng = .init(1);
    const random = prng.random();
    for (0..50) |_| {
        var times: [200]u64 = undefined;
        var t: u64 = 0;
        for (&times) |*x| {
            t += random.intRangeAtMost(u64, 1, if (random.boolean()) 5 else 500);
            x.* = t;
        }
        var d: Driven = undefined;
        try d.init(&times, t + 100);
        defer d.deinit();
        const per_pixel = @exp2(random.float(f64) * 12 - 4);
        const start = random.float(f64) * @as(f64, @floatFromInt(t)) / 2;
        var spans: wave.Spans = .init(d.r.traces.items, .{ .name = "", .bits = &.{0} }, start, per_pixel, t + 100, 2);
        const trace = &d.r.traces.items[0];
        var right: ?f64 = null;
        var busy = false;
        while (spans.next()) |s| {
            if (right) |x| try std.testing.expectEqual(x, s.left);
            right = s.right;
            // Two in a row that say only that it changed would be one.
            try std.testing.expect(!(busy and s.value == null));
            busy = s.value == null;
            const middle: u64 = @intFromFloat(start + (s.left + s.right) / 2 * per_pixel);
            if (s.value) |v| try std.testing.expectEqual(trace.level(trace.at(middle, 0)), v.level());
        }
        try std.testing.expectApproxEqAbs((@as(f64, @floatFromInt(t + 100)) - start) / per_pixel, right.?, 1e-6);
    }
}

test "the view: zooming keeps the time under the pointer, and a click finds the change" {
    var d: Driven = undefined;
    try d.init(&.{ 400_000, 400_018 }, 1_000_000);
    defer d.deinit();
    var v: wave.View = .{ .recorder = &d.r, .rows = &.{.{ .name = "A", .bits = &.{0} }}, .seconds = 1e-12, .limit = 1_000_000 };
    v.resize(1156, 400, 1);
    v.show(0, 1_000_000);
    try std.testing.expectEqual(1000, v.per_pixel);
    for (0..40) |_| v.zoom(156 + 403, 0.8);
    v.press(156 + 403, 46 + 17);
    // 403,000 is where the pointer was; the change is off the screen now.
    try std.testing.expectApproxEqAbs(403_000, @as(f64, @floatFromInt(v.marker.?)), 1);
    v.show(0, 1_000_000);
    v.press(156 + 396, 46 + 17);
    try std.testing.expectEqual(400_000, v.marker.?);
    v.press(10, 60);
    try std.testing.expectEqual(null, v.marker);

    var face: font.Face = try .init(font.inter);
    defer face.deinit();
    var glyphs: draw.Glyphs = .{ .gpa = gpa, .face = &face };
    defer glyphs.deinit();
    var l: draw.List = .{ .gpa = gpa, .glyphs = &glyphs };
    defer l.deinit();
    v.pointer = .{ 700, 60 };
    v.paint(&l);
    try std.testing.expect(!l.failed);
    for (l.items.items) |i| try std.testing.expect(i.left < i.right and i.right <= 1156 + 200);
}
