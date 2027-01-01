// SPDX-License-Identifier: AGPL-3.0-or-later
//! A netlist of logical gates and chips as a simulation (docs/design.md, "Logical
//! gates and behavioural ones"): each output drives 0, 1 or nothing. A gate takes
//! the time the netlist gives it, a chip that of its data sheet.

const std = @import("std");

pub const Design = @import("design.zig").Design;
pub const Signal = @import("signals.zig").Signal;

test {
    _ = @import("design_test.zig");
    _ = @import("signals.zig");
    _ = @import("timing.zig");
}
