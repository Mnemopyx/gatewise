// SPDX-License-Identifier: AGPL-3.0-or-later
const Color = @import("draw").Color;

pub const Palette = struct {
    ground: Color,
    /// Behind names, and the time.
    side: Color,
    line: Color,
    /// Over what is not simulated yet.
    past: Color,
    text: Color,
    faint: Color,
    signal: Color,
    word: Color,
    unknown: Color,
    none: Color,
    pointer: Color,
    marker: Color,

    pub const dark: Palette = .{
        .ground = .hex(0x10161a),
        .side = .hex(0x161e23),
        .line = .hex(0x232e35),
        .past = Color.hex(0x000000).faded(90),
        .text = .hex(0xdde6ea),
        .faint = .hex(0x8a9ba5),
        .signal = .hex(0x5fd39a),
        .word = .hex(0x6bb7ee),
        .unknown = .hex(0xf0706a),
        .none = .hex(0xe0a84a),
        .pointer = Color.hex(0xdde6ea).faded(150),
        .marker = .hex(0xc69cf4),
    };

    pub const light: Palette = .{
        .ground = .hex(0xffffff),
        .side = .hex(0xf3f6f7),
        .line = .hex(0xdde4e7),
        .past = Color.hex(0x1d2a31).faded(20),
        .text = .hex(0x1b262c),
        .faint = .hex(0x5d6d76),
        .signal = .hex(0x0e8a55),
        .word = .hex(0x1b6fae),
        .unknown = .hex(0xc4322c),
        .none = .hex(0x9a6200),
        .pointer = Color.hex(0x1b262c).faded(130),
        .marker = .hex(0x7a3fc0),
    };
};
