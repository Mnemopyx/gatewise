// SPDX-License-Identifier: AGPL-3.0-or-later
//! A netlist of logical gates as a simulation (docs/design.md, "Logical
//! gates and behavioural ones"): each gate drives 0, 1 or nothing, and takes
//! the time the netlist gives it.

const std = @import("std");

pub const Design = @import("design.zig").Design;
/// The gates a netlist may name, and their pins.
pub const gates = @import("gates.zig");

test {
    _ = @import("design_test.zig");
}
