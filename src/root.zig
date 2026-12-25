//! Deterministic bitmap tracing primitives.
pub const order = @import("order.zig");
pub const fit = @import("fit.zig");
pub const grouping = @import("grouping.zig");
pub const subdivision = @import("subdivision.zig");

test {
    _ = order;
    _ = fit;
    _ = grouping;
    _ = subdivision;
}
