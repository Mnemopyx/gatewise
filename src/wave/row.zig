// SPDX-License-Identifier: AGPL-3.0-or-later
//! What a row shows: one net, or several as the bits of a word.

const std = @import("std");
const sim = @import("sim");
const Level = sim.Level;

pub const Row = struct {
    name: []const u8,
    /// Indices in `Recorder.traces`, the lowest bit first; 64 at most.
    bits: []const u32,
};

pub const Value = struct {
    len: u8,
    high: u64 = 0,
    unknown: u64 = 0,
    none: u64 = 0,
    /// Those of `none` that inputs drive lightly.
    light: u64 = 0,

    pub fn put(v: *Value, bit: u6, to: Level) void {
        const b = @as(u64, 1) << bit;
        switch (to) {
            .low => {},
            .high => v.high |= b,
            .unknown => v.unknown |= b,
            .none => v.none |= b,
            .light => {
                v.none |= b;
                v.light |= b;
            },
        }
    }

    /// Of a word as a whole: known if all its bits are.
    pub fn level(v: Value) Level {
        if (v.unknown == 0 and v.none == 0) return .of(v.high != 0);
        const all = if (v.len == 64) std.math.maxInt(u64) else (@as(u64, 1) << @intCast(v.len)) - 1;
        if (v.none != all) return .unknown;
        return if (v.light == all) .light else .none;
    }

    /// Hexadecimal; X for a digit with an unknown bit, Z for one that
    /// no output drives.
    pub fn text(v: Value, buf: *[16]u8) []const u8 {
        const digits = (@as(usize, v.len) + 3) / 4;
        for (buf[0..digits], 0..) |*c, i| {
            const shift: u6 = @intCast(4 * (digits - 1 - i));
            const wide: u4 = if (i == 0 and v.len % 4 != 0) @truncate((@as(u8, 1) << @intCast(v.len % 4)) - 1) else 15;
            const none: u4 = @truncate(v.none >> shift);
            const unknown: u4 = @truncate(v.unknown >> shift);
            const x: u4 = @truncate(v.high >> shift);
            c.* = if (none == wide) 'Z' else if (none != 0 or unknown != 0) 'X' else "0123456789ABCDEF"[x];
        }
        return buf[0..digits];
    }
};

test "a word in hexadecimal" {
    var buf: [16]u8 = undefined;
    const expect = std.testing.expectEqualStrings;
    try expect("3A", (Value{ .len = 8, .high = 0x3a }).text(&buf));
    try expect("1F", (Value{ .len = 5, .high = 0x1f }).text(&buf));
    try expect("X5", (Value{ .len = 8, .high = 0x05, .unknown = 0x80 }).text(&buf));
    // The highest digit of five bits is one bit, and that is not driven.
    try expect("Z0", (Value{ .len = 5, .none = 0x10 }).text(&buf));
    try expect("XZ", (Value{ .len = 8, .none = 0x1f }).text(&buf));
    try std.testing.expectEqual(Level.none, (Value{ .len = 64, .none = std.math.maxInt(u64) }).level());
    try std.testing.expectEqual(Level.unknown, (Value{ .len = 3, .none = 3 }).level());
}
