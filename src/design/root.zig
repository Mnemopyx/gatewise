// SPDX-License-Identifier: AGPL-3.0-or-later
//! The design as objects (docs/design.md, "The design as objects"): what
//! there is, how it is wired, and, kept apart from both, where and how it is
//! drawn. A simulation is made of it and is none of it; `Live` has what one
//! shows at what is in view.

pub const classes = @import("classes.zig");
pub const Document = @import("document.zig").Document;
pub const Imported = @import("import.zig").Imported;
pub const import = @import("import.zig").import;
pub const Area = @import("area.zig").Area;
pub const Live = @import("live.zig").Live;

test {
    _ = @import("area.zig");
    _ = @import("design_test.zig");
    _ = @import("live_test.zig");
}
