//! Deterministic bitmap tracing primitives.
pub const order = @import("order.zig");
pub const scene = @import("scene.zig");
pub const svg = @import("svg.zig");
pub const fit = @import("fit.zig");
pub const grouping = @import("grouping.zig");
pub const subdivision = @import("subdivision.zig");

test {
    _ = order;
    _ = scene;
    _ = svg;
    _ = fit;
    _ = grouping;
    _ = subdivision;
}
