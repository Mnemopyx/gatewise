// SPDX-License-Identifier: AGPL-3.0-or-later
//! What an output drives and a net carries.

const std = @import("std");

pub const Level = enum(u8) {
    low,
    high,
    unknown,
    /// Not driven (nc).
    none,

    /// What an input makes of it. Logically, a net that nothing drives may
    /// be read as anything.
    pub fn sampled(l: Level) Level {
        return if (l == .none) .unknown else l;
    }

    pub fn of(b: bool) Level {
        return if (b) .high else .low;
    }

    pub fn not(a: Level) Level {
        return switch (a) {
            .low => .high,
            .high => .low,
            .unknown, .none => .unknown,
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

    /// Of two that drive a net equally hard.
    pub fn with(a: Level, b: Level) Level {
        if (a == .none or a == b) return b;
        return if (b == .none) a else .unknown;
    }

    pub fn differ(a: Level, b: Level) Level {
        if (a.sampled() == .unknown or b.sampled() == .unknown) return .unknown;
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
