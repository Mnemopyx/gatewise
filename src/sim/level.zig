// SPDX-License-Identifier: AGPL-3.0-or-later
//! What an output drives and a net carries.

const std = @import("std");

pub const Level = enum(u8) {
    low,
    high,
    unknown,
    /// Not driven (nc).
    none,
    /// Driven by no output and no pull, but lightly by inputs, as those of
    /// TTL do: some 1.4 V. They take it for high themselves, and to others
    /// it may be anything. Only nets have it.
    light,

    /// What an input makes of it, for `.light` still to be told by which
    /// input (`read`). Logically, a net that nothing drives may be read as
    /// anything.
    pub fn sampled(l: Level) Level {
        return if (l == .none) .unknown else l;
    }

    /// What an input makes of it that reads a light one as high, or not.
    pub fn read(l: Level, light_is_high: bool) Level {
        return switch (l) {
            .low, .high, .unknown => l,
            .none => .unknown,
            .light => if (light_is_high) .high else .unknown,
        };
    }

    pub fn of(b: bool) Level {
        return if (b) .high else .low;
    }

    pub fn not(a: Level) Level {
        return switch (a) {
            .low => .high,
            .high => .low,
            else => .unknown,
        };
    }

    /// Low if either is low, whatever the other.
    pub fn both(a: Level, b: Level) Level {
        if (a == .low or b == .low) return .low;
        return if (a == .high and b == .high) .high else .unknown;
    }

    pub fn either(a: Level, b: Level) Level {
        return a.not().both(b.not()).not();
    }

    /// Of two that drive a net equally hard. A light one gives way to any.
    pub fn with(a: Level, b: Level) Level {
        if (a == .none or a == b) return b;
        if (b == .none or b == .light) return a;
        return if (a == .light) b else .unknown;
    }

    pub fn differ(a: Level, b: Level) Level {
        if (a.read(false) == .unknown or b.read(false) == .unknown) return .unknown;
        return .of(a != b);
    }
};

test "an unknown level matters only where it decides" {
    const expectEqual = std.testing.expectEqual;
    const L = Level;
    try expectEqual(L.low, L.both(.low, .unknown));
    try expectEqual(L.unknown, L.both(.high, .unknown));
    try expectEqual(L.high, L.either(.unknown, .high));
    try expectEqual(L.unknown, L.either(.unknown, .low));
    try expectEqual(L.unknown, L.differ(.high, .unknown));
    try expectEqual(L.high, L.differ(.high, .low));
}

test "a light one gives way, and is high only to those that take it so" {
    const expectEqual = std.testing.expectEqual;
    const L = Level;
    for ([_]L{ .low, .high, .unknown }) |l| {
        try expectEqual(l, L.with(.light, l));
        try expectEqual(l, L.with(l, .light));
    }
    try expectEqual(L.light, L.with(.light, .none));
    try expectEqual(L.light, L.with(.none, .light));
    try expectEqual(L.high, L.read(.light, true));
    try expectEqual(L.unknown, L.read(.light, false));
}
