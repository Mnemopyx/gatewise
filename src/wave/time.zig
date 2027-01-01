// SPDX-License-Identifier: AGPL-3.0-or-later
//! Times as one reads them, and where the lines of a time axis go.

const std = @import("std");

const units = [_]struct { f64, []const u8 }{ .{ 1, "s" }, .{ 1e-3, "ms" }, .{ 1e-6, "µs" }, .{ 1e-9, "ns" }, .{ 1e-12, "ps" }, .{ 1e-15, "fs" } };

/// 1, 2 or 5 times a power of ten, and not less than that.
pub fn step(least: f64) f64 {
    const ten = std.math.pow(f64, 10, @floor(@log10(least)));
    for ([_]f64{ 1, 2, 5 }) |k| if (k * ten >= least * (1 - 1e-9)) return k * ten;
    return 10 * ten;
}

/// So fine that two times `fine` seconds apart look different, in the unit
/// that suits `about`.
pub fn text(buf: []u8, seconds: f64, about: f64, fine: f64) []const u8 {
    const unit = for (units) |u| {
        if (@abs(about) >= u[0] * (1 - 1e-9)) break u;
    } else units[units.len - 1];
    const places: usize = @intFromFloat(std.math.clamp(@ceil(-@log10(fine / unit[0]) - 1e-6), 0, 9));
    // So that nothing is not shown as less than nothing.
    const x = seconds / unit[0];
    const shown = if (@abs(x) < 0.5 * std.math.pow(f64, 10, -@as(f64, @floatFromInt(places)))) 0 else x;
    return std.fmt.bufPrint(buf, "{d:.[1]} {[2]s}", .{ shown, places, unit[1] }) catch "";
}

/// 1 / `seconds`.
pub fn frequency(buf: []u8, seconds: f64) []const u8 {
    const hertz = 1 / seconds;
    for ([_]struct { f64, []const u8 }{ .{ 1e9, "GHz" }, .{ 1e6, "MHz" }, .{ 1e3, "kHz" } }) |u|
        if (hertz >= u[0] * (1 - 1e-9)) return std.fmt.bufPrint(buf, "{d:.3} {s}", .{ hertz / u[0], u[1] }) catch "";
    return std.fmt.bufPrint(buf, "{d:.3} Hz", .{hertz}) catch "";
}

test "times" {
    var buf: [32]u8 = undefined;
    const expect = std.testing.expectEqualStrings;
    try expect("1.018 µs", text(&buf, 1018e-9, 1018e-9, 1e-9));
    try expect("18 ns", text(&buf, 18e-9, 18e-9, 1e-9));
    try expect("0.000001 µs", text(&buf, 1e-12, 1e-6, 1e-12));
    try expect("0 ps", text(&buf, -1e-20, 1e-12, 1e-12));
    try expect("1.000 MHz", frequency(&buf, 1e-6));
    try std.testing.expectApproxEqRel(5e-8, step(2.1e-8), 1e-9);
    try std.testing.expectApproxEqRel(1e-7, step(6e-8), 1e-9);
    try std.testing.expectApproxEqRel(1e-9, step(1e-9), 1e-9);
}
