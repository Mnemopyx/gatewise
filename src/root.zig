// SPDX-License-Identifier: AGPL-3.0-or-later
//! Gatewise: digital logic designed as gates, built from standard ICs, and
//! simulated as both. The design is in docs/design.md; nothing is built yet.

test {
    _ = @import("std").testing.refAllDecls(@This());
}
