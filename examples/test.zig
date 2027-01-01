// SPDX-License-Identifier: AGPL-3.0-or-later
//! The examples have no mistakes, and do what they say they do.

const std = @import("std");
const gatewise = @import("gatewise");
const Level = gatewise.sim.Level;
const gpa = std.testing.allocator;

/// A net, a quantum, and its level there; in order of time.
const Seen = struct { []const u8, u64, Level };

fn expect(text: []const u8, rows: usize, seen: []const Seen) !void {
    var n = try gatewise.netlist.read(gpa, text);
    defer n.deinit();
    var d: gatewise.logic.Design = try .init(gpa, &n);
    defer d.deinit();
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try n.tell(n.problems, &out.writer);
    try n.tell(d.problems, &out.writer);
    try std.testing.expectEqualStrings("", out.written());
    try std.testing.expectEqual(rows, (try d.shown(n.arena.allocator())).len);
    for (seen) |s| {
        try d.sim.run(s[1]);
        errdefer std.debug.print("{s} at {d}\n", .{ s[0], s[1] });
        try std.testing.expectEqual(s[2], d.levelOf(d.find(s[0]).?));
    }
}

test "the late line clocks the register" {
    // CLK rises at 50 ns and every 100 ns, to 4 at 350 ns. The counter takes
    // 25 ns, the line 2 and the decoder 18, so there is a 5 from 375 ns to
    // 377 and a pulse from 393 to 395. The register takes 28.
    try expect(@embedFile("decoder-glitch.net"), 8, &.{
        .{ "SEL", 392_999, .high },  .{ "SEL", 393_000, .low },
        .{ "SEL", 394_999, .low },   .{ "SEL", 395_000, .high },
        .{ "Q", 422_999, .unknown }, .{ "Q", 423_000, .high },
    });
}

test "the latch is set and reset, and the ring runs" {
    try expect(@embedFile("latch-and-ring.net"), 8, &.{
        .{ "RING0", 7_999, .high },  .{ "RING0", 8_000, .low },
        // Once round is 24 ns.
        .{ "RING0", 31_999, .low },  .{ "RING0", 32_000, .high },
        .{ "QN", 56_999, .unknown }, .{ "QN", 57_000, .low },
        .{ "Q", 67_000, .high },     .{ "Q", 159_999, .high },
        .{ "Q", 160_000, .low },     .{ "QN", 169_000, .high },
        .{ "Q", 400_000, .low },
    });
}

test "what LS inputs make of a net that nothing else drives" {
    try expect(@embedFile("light-drive.net"), 6, &.{
        .{ "BUS", 209_999, .low },     .{ "BUS", 210_000, .light },
        .{ "OFF", 210_000, .low },     .{ "LS", 219_999, .high },
        .{ "ANY", 219_999, .high },    .{ "LS", 220_000, .low },
        .{ "ANY", 220_000, .unknown }, .{ "NOFF", 400_000, .high },
    });
}

test "the bus is turned too soon at worst, until G1 waits for longer" {
    const text = @embedFile("bus-turn.net");
    try expect(text, 5, &.{
        .{ "BUS", 224_999, .high }, .{ "BUS", 225_000, .none },
        .{ "BUS", 231_999, .none }, .{ "BUS", 232_000, .low },
    });
    const longer = try std.mem.replaceOwned(u8, gpa, text, "W1 buffer delay=20ns", "W1 buffer delay=50ns");
    defer gpa.free(longer);
    try expectBroken(text, "BUS is to be free for 2ns between outputs: from U1.B1 to G1.Y at 225 ns it is free for 7 ns, and at worst driven twice for 23 ns");
    try expectBroken(longer, null);
}

fn expectBroken(text: []const u8, expected: ?[]const u8) !void {
    var n = try gatewise.netlist.read(gpa, text);
    defer n.deinit();
    var d: gatewise.logic.Design = try .init(gpa, &n);
    defer d.deinit();
    try d.sim.run(400_000);
    const all = try d.broken(n.arena.allocator());
    try std.testing.expectEqual(@intFromBool(expected != null), all.len);
    if (expected) |text_| try std.testing.expectEqualStrings(text_, all[0].text);
}
