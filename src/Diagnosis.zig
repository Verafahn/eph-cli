const Diagnosis = @This();
const std = @import("std");
const AreanAllocator = std.heap.ArenaAllocator;
const Allocator = std.mem.Allocator;
const CLI = @import("root.zig");

arean: AreanAllocator,
errors: std.ArrayList(ErrorInfo),
accept_error: bool,

pub fn init(allocator: Allocator) Diagnosis {
    return .{
        .errors = .empty,
        .arean = .init(allocator),
        .accept_error = true,
    };
}

pub fn deinit(self: Diagnosis) void {
    self.arean.deinit();
}

pub fn lock(self: *Diagnosis) void {
    self.accept_error = false;
}

pub fn unlock(self: *Diagnosis) void {
    self.accept_error = true;
}

pub fn reset(self: *Diagnosis) void {
    self.accept_error = true;
    self.errors.clearRetainingCapacity();
}

pub const ErrorInfo = union(enum) {
    missing_string,
    missing_int,
    missing_float,
    missing_bool,
    missing_enum,
    int: struct {
        err: union(enum) {
            overflow,
            invaild_base,
            invaild_char,
        },
        i: usize,
        type_id: [:0]const u8,
    },
    invaild_float_char: struct {
        i: usize,
        type_id: [:0]const u8,
    },
    invaild_bool_value: struct {
        i: usize,
    },
    invaild_enum_value: struct {
        i: usize,
        type_id: [:0]const u8,
    },
    missing_option: struct {
        type_id: [:0]const u8,
        option: [:0]const u8,
    },
    missing_subcmd,
    invaild_subcmd: struct {
        i: usize,
        type_id: [:0]const u8,
        name: [:0]const u8,
    },
};

pub fn pushError(self: *Diagnosis, err: ErrorInfo) Allocator.Error!void {
    if (!self.accept_error)
        return;
    const arena = self.arean.allocator();
    try self.errors.append(arena, err);
}
