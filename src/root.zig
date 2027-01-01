// SPDX-License-Identifier: AGPL-3.0-or-later
//! Gatewise: digital logic designed as gates, built from standard ICs, and
//! simulated as both. The design is in docs/design.md. Each part of it is a
//! library of its own; this one is all of them.

pub const netlist = @import("netlist");
pub const sim = @import("sim");
pub const parts = @import("parts");
pub const logic = @import("logic");
pub const font = @import("font");
pub const draw = @import("draw");
pub const wave = @import("wave");
pub const design = @import("design");
