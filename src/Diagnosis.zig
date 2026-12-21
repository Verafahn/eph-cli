const Diagnosis = @This();
const std = @import("std");
const AreanAllocator = std.heap.ArenaAllocator;
const Allocator = std.mem.Allocator;
const CLI = @import("root.zig");

arean: AreanAllocator,
/// 错误诊断信息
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

/// 锁定诊断器使其拒绝接受任何新的错误输入
pub fn lock(self: *Diagnosis) void {
    self.accept_error = false;
}

/// 解锁诊断器使其继续接受新的错误输入
pub fn unlock(self: *Diagnosis) void {
    self.accept_error = true;
}

/// 重置诊断器以便复用
pub fn reset(self: *Diagnosis) void {
    self.accept_error = true;
    self.errors.clearRetainingCapacity();
}

/// - `i`为当前位置，即其在参数列表中的索引数
/// - `type_id`为类型识别标识：
///     - 如果类型具有名为`id`的字符串声明，则为该值；
///     - 否则，为`@typeName(T)`
pub const ErrorInfo = union(enum) {
    /// 解析器期待一个参数，但是已经到达参数列表末尾
    missing_string,
    /// 解析器期待一个整数参数，但是已经到达参数列表末尾
    missing_int,
    /// 解析器期待一个浮点数参数，但是已经到达参数列表末尾
    missing_float,
    /// 解析器期待一个布尔值参数，但是已经到达参数列表末尾
    missing_bool,
    /// 解析器期待一个枚举值参数，但是已经到达参数列表末尾
    missing_enum,
    /// 解析器尝试将当前位置值解释为整数，但是失败了
    int: struct {
        err: union(enum) {
            /// 解析出的数字超出了存储它的类型的取值范围
            overflow,
            /// `#`前的进制数不是一个有效的十进制数字
            invaild_base,
            /// `#`后的字符不是一个能够被解释为`#`前进制数的符号
            invaild_char,
        },
        i: usize,
        type_id: [:0]const u8,
    },
    /// 解析器尝试将当前位置值解释为浮点数，但是失败了
    invaild_float_char: struct {
        i: usize,
        type_id: [:0]const u8,
    },
    /// 解析器尝试将当前位置值解释为布尔值，但是失败了
    invaild_bool_value: struct {
        i: usize,
    },
    /// 解析器尝试将当前位置值解释为枚举值，但是失败了
    invaild_enum_value: struct {
        i: usize,
        type_id: [:0]const u8,
    },
    /// 解析器尝试查找必须具有的选项，但是没有找到
    missing_option: struct {
        type_id: [:0]const u8,
        option: [:0]const u8,
    },
    /// 解析器期待一个子命令，但是已经到达参数列表末尾
    missing_subcmd,
    /// 解析器尝试将当前位置的参数解释为子命令，但是失败了
    invaild_subcmd: struct {
        i: usize,
        type_id: [:0]const u8,
        name: [:0]const u8,
    },
};

/// 向诊断器中推送错误
pub fn pushError(self: *Diagnosis, err: ErrorInfo) Allocator.Error!void {
    if (!self.accept_error)
        return;
    const arena = self.arean.allocator();
    try self.errors.append(arena, err);
}
