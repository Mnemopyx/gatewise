// SPDX-License-Identifier: AGPL-3.0-or-later
//! Waveforms: nets recorded while a simulation runs, and a view of them
//! over time. Immediate mode: `View.draw` draws what is in view afresh.

pub const Recorder = @import("record.zig").Recorder;
pub const Trace = @import("record.zig").Trace;
pub const Row = @import("row.zig").Row;
pub const Value = @import("row.zig").Value;
pub const Spans = @import("spans.zig").Spans;
pub const View = @import("view.zig").View;
pub const time = @import("time.zig");

test {
    _ = @import("record.zig");
    _ = @import("row.zig");
    _ = @import("spans.zig");
    _ = @import("time.zig");
    _ = @import("view.zig");
    _ = @import("wave_test.zig");
}
