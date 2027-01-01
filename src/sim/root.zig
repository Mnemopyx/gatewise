// SPDX-License-Identifier: AGPL-3.0-or-later
//! The simulation: nodes that drive outputs, wires that carry them to
//! inputs some quanta later, and time in whole quanta (docs/design.md,
//! "Time"). It is the ideal one: every delay is exact and no pulse is lost
//! for being short.
//!
//! A `Builder` takes nodes and wires and makes a `Sim`. Each quantum where
//! something is due has two stages: all that is due is delivered, then the
//! nodes it reached run, those of one program together.

const builder = @import("builder.zig");
const simulation = @import("sim.zig");

pub const Level = @import("level.zig").Level;
pub const Builder = builder.Builder;
pub const Kind = builder.Kind;
pub const Delays = builder.Delays;
pub const Node = builder.Node;
pub const Sim = simulation.Sim;
pub const Program = simulation.Program;
pub const NodeId = simulation.NodeId;
pub const Output = simulation.Output;
pub const Input = simulation.Input;
/// What a node samples, and what wakes it.
pub const Pins = @import("pins.zig").Pins;
pub const Wake = @import("pins.zig").Wake;
/// Kinds of node that come with it: gates, latch, flip-flop.
pub const kinds = @import("kinds.zig");

/// For checking it against other simulations.
pub const Circuit = @import("random_circuit.zig").Circuit;
pub const Mix = @import("random_circuit.zig").Mix;
pub const Turns = @import("turns.zig").Turns;
pub const Span = @import("turns.zig").Span;
pub const Slack = @import("turns.zig").Slack;
pub const Turn = @import("turns.zig").Turn;

test {
    _ = @import("level.zig");
    _ = @import("pins.zig");
    _ = @import("queue.zig");
    _ = @import("turns.zig");
    _ = @import("sim_test.zig");
    _ = @import("random_test.zig");
}
