//! Deterministic bitmap tracing primitives.
pub const order = @import("order.zig");
pub const grouping = @import("grouping.zig");
pub const subdivision = @import("subdivision.zig");

test {
    _ = order;
    _ = grouping;
    _ = subdivision;
}
