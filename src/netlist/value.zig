// SPDX-License-Identifier: AGPL-3.0-or-later
//! Numbers with units, as netlists write them: "1ps", "4.7k", "50pF". The
//! units are gom4z's.

const std = @import("std");
const units = @import("gom4z").units;
const Quantity = units.Quantity;

pub const Error = error{ BadNumber, NoUnit, UnknownUnit, WrongUnit, TooManyUnits, OutOfMemory };

/// One number and one unit, which must measure `what`. With `bare`, that
/// unit may be left out, or all of it but its prefix: "4.7k" for ohms.
pub fn parse(text: []const u8, what: units.Iface, bare: ?[]const u8) Error!Quantity {
    const end = numberEnd(text);
    const v = std.fmt.parseFloat(f64, text[0..end]) catch return error.BadNumber;
    if (!std.math.isFinite(v)) return error.BadNumber;
    const symbol = text[end..];
    if (bare) |b| {
        // First, so that "10m" is in milliohms and not in metres.
        var buf: [16]u8 = undefined;
        if (std.fmt.bufPrint(&buf, "{s}{s}", .{ symbol, b })) |whole| {
            if (find(whole)) |u| return .of(v, u) else |e| if (e != error.UnknownUnit) return e;
        } else |_| {}
    }
    if (symbol.len == 0) return error.NoUnit;
    const unit = try find(symbol);
    if (!unit.implements(what)) return error.WrongUnit;
    return .of(v, unit);
}

/// Only a unit by its symbol: none made of others ("V*s"), which no value
/// here has.
fn find(symbol: []const u8) Error!units.Unit {
    return units.bySymbol(symbol) catch |e| switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        error.TooManyUnits => error.TooManyUnits,
        else => error.UnknownUnit,
    };
}

fn numberEnd(t: []const u8) usize {
    var i: usize = 0;
    if (i < t.len and (t[i] == '-' or t[i] == '+')) i += 1;
    while (i < t.len and (std.ascii.isDigit(t[i]) or t[i] == '.')) i += 1;
    if (i < t.len and (t[i] == 'e' or t[i] == 'E')) {
        var j = i + 1;
        if (j < t.len and (t[j] == '-' or t[j] == '+')) j += 1;
        if (j < t.len and std.ascii.isDigit(t[j])) {
            while (j < t.len and std.ascii.isDigit(t[j])) j += 1;
            return j;
        }
    }
    return i;
}

test "values in SI" {
    const Case = struct { []const u8, units.Iface, ?[]const u8, f64 };
    for ([_]Case{
        .{ "1ps", .time, null, 1e-12 },
        .{ "2.5ns", .time, null, 2.5e-9 },
        .{ "1e-3s", .time, null, 1e-3 },
        .{ "5V", .voltage, null, 5 },
        .{ "-12V", .voltage, null, -12 },
        .{ "40mm", .length, null, 0.04 },
        .{ "2in", .length, null, 0.0508 },
        .{ "4.7k", .resistance, "Ω", 4700 },
        .{ "4.7kΩ", .resistance, "Ω", 4700 },
        .{ "330", .resistance, "Ω", 330 },
        .{ "330ohm", .resistance, "Ω", 330 },
        .{ "10m", .resistance, "Ω", 0.01 },
        .{ "1M", .resistance, "Ω", 1e6 },
        .{ "100n", .capacitance, "F", 1e-7 },
        .{ "50pF", .capacitance, "F", 5e-11 },
        .{ "10uF", .capacitance, "F", 1e-5 },
        .{ "10µ", .capacitance, "F", 1e-5 },
    }) |c| {
        const got = try (try parse(c[0], c[1], c[2])).si();
        try std.testing.expectApproxEqRel(c[3], got, 1e-12);
    }
}

test "what is no value" {
    const expectError = std.testing.expectError;
    try expectError(error.NoUnit, parse("1", .time, null));
    try expectError(error.WrongUnit, parse("1V", .time, null));
    try expectError(error.WrongUnit, parse("10V", .resistance, "Ω"));
    try expectError(error.UnknownUnit, parse("1parsec", .time, null));
    try expectError(error.UnknownUnit, parse("1s^99999", .time, null));
    try expectError(error.BadNumber, parse("ps", .time, null));
    try expectError(error.BadNumber, parse("", .time, null));
    try expectError(error.BadNumber, parse("1.2.3V", .voltage, null));
    try expectError(error.BadNumber, parse("1e999s", .time, null));
}
