//! 命令行参数解析工具
//!
//! 这是一个基于递归下降解析方式实现的命令行解析器，允许使用者以声明方式来定义命令行参数
//! 的解析模板，并自动生成解析代码，该工具允许你以较高的自由度定义自己程序的命令行参数形式
//!
//! - 此解析器支持以下的参数形式：
//!     1. **普通位置参数**：它对应元组结构体类型，解析器会按元组元素的声明顺序逐个尝试解析
//!     2. **配置选项参数**：它对应非元组结构体类型，解析器会先查找其配置参数，之后补全位置参数
//!     （如果存在位置参数声明），对于`bool`类型的配置项，允许不传递具体值
//!     3. **子命令**：它对应联合体类型，解析器会逐个检查当前的起始位置是否匹配某个字段，如果匹配则
//!     递归下降解析
//!
//! - 此解析器支持以下数据类型：
//!     - `void`，该类型主要用于无参子命令解析
//!     - `bool`
//!     - 任意整数类型，`comptime_int`除外
//!     - 任意浮点数类型，`comptime_float`除外
//!     - 任意枚举类型
//!     - 可选类型
//!     - 联合体类型
//!     - 结构体类型
//!     - 任意字符串指针(`u8`指针)
//!
//! 以下是一种典型的应用方式
//! ```
//! const std = @import("std");
//! const cli = @import("cli");
//! const log = std.log.scoped(.typical);
//! const CLI = cli.CLI(.{
//!     .alias_table = "short_name",
//! });
//!
//! const ArgsStep1 = struct {
//!     version: bool = false,
//!     help: bool = false,
//!
//!     pub const short_name = .{
//!         .version = "v",
//!         .help = "h",
//!     };
//! };
//!
//! const ArgsStep2 = struct {
//!     _: struct { [:0]const u8 },
//!     output: ?[:0]const u8,
//!
//!     pub const short_name = .{
//!         .output = "o",
//!     };
//! };
//!
//! pub fn main(init: std.process.Init) !void {
//!     const gpa = init.gpa;
//!     const arena = init.arena.allocator();
//!     const args = try init.minimal.args.toSlice(arena);
//!
//!     var cliparser: CLI = try .init(gpa, args[1..]);
//!     defer cliparser.deinit(gpa);
//!
//!     const capture = try cliparser.captureArgs(gpa);
//!     _ = capture;
//!     const ret1 = try cliparser.parse(gpa, ArgsStep1, null);
//!
//!     if (ret1.help) {
//!         log.info("Show help info.", .{});
//!         return;
//!     }
//!     if (ret1.version) {
//!         log.info("Print version number.", .{});
//!         return;
//!     }
//!
//!     var diag: cli.Diagnosis = .init(gpa);
//!     defer diag.deinit();
//!     const ret2 = cliparser.parse(gpa, ArgsStep2, &diag) catch |err| {
//!         if (err == error.OutOfMemory) return err;
//!         for (diag.errors.items) |e| {
//!             log.err("{any}", .{e});
//!         }
//!         return;
//!     };
//!
//!     log.info("In: {s}", .{ret2._[0]});
//!     log.info("Out: {s}", .{ret2.output orelse "default"});
//! }
//!```

const std = @import("std");
const Allocator = std.mem.Allocator;
const testing = std.testing;
const log = std.log.scoped(.Self);
const meta = std.meta;
const FieldAttrs = std.lang.Type.Struct.FieldAttributes;
pub const Diagnosis = @import("Diagnosis.zig");
pub const Error = error{ParserError} || Allocator.Error;

pub const Config = struct {
    /// 该分割符之后的参数会被原样捕获
    dilimiter: [:0]const u8 = "--",
    /// 短命令前缀符
    short_prefix: [:0]const u8 = "-",
    /// 长命令前缀符
    long_prefix: [:0]const u8 = "--",
    /// 参数赋值符号
    assgin: [:0]const u8 = "=",
    /// 位置参数捕获字段名
    ///
    /// 该参数用于解析结构体时捕获位置参数，它会在所有选项参数解析完成后捕获
    position_field: [:0]const u8 = "_",
    /// 别名表
    ///
    /// 该参数用于生成短命令别名表，例如：
    /// ```
    /// struct {
    ///     output: [:0]const u8,
    ///     optimize: Optimize,
    ///
    ///     pub const alias = .{
    ///         .output = "o",
    ///         .optimize = "O",
    ///     };
    /// }
    /// ```
    /// 解析器会以`--output`、`--output=*`、`-o`和`-o=*`搜索`output`的参数值；
    /// 以`--optimize`、`--optimize=*`、`-O`和`-O=*`搜索`optimize`的参数值
    alias_table: [:0]const u8 = "alias",
    /// 该名称用于告诉解析器如果子命令表中其它的命令全部匹配失败则返回该标签的联合体，
    /// 该标签对应的联合体类型必须为`void`类型
    ignore_subcmd: [:0]const u8 = "_",
    /// 默认进制数
    ///
    /// 它用于解释命令行参数输入的数字默认应该采用什么进制解释；如果想要传递不同进制的数字，
    /// 则需要通过`base#Number`形式传递值，`base`为十进制下的进制数，`Number`是`base`
    /// 进制下的数字，例如`2#01110110`、`8#12345670`、`16#AABBEFEF`等
    default_base: u8 = 10,
};

fn parseInt(comptime T: type, buf: []const u8, default_base: u8) !T {
    const prefix_pos = std.mem.find(u8, buf, "#");
    if (prefix_pos) |pos| {
        const prefix_base = std.fmt.parseInt(u8, buf[0..pos], 10) catch return error.InvaildBase;
        return try std.fmt.parseInt(T, buf[pos + 1 ..], prefix_base);
    } else {
        return try std.fmt.parseInt(T, buf, default_base);
    }
}

fn typeid(comptime T: type) [:0]const u8 {
    switch (@typeInfo(T)) {
        .@"enum",
        .@"struct",
        .@"union",
        => {},
        else => return @typeName(T),
    }
    if (@hasDecl(T, "id"))
        return T.id;
    return @typeName(T);
}

fn compileError(comptime fmt: [:0]const u8, comptime args: anytype) noreturn {
    @compileError(std.fmt.comptimePrint(fmt, args));
}

pub fn CLI(comptime config: Config) type {
    return struct {
        const Self = @This();

        args: []const [:0]const u8,
        /// 使用者可以通过修改此字段以跳过某些位置的值
        used: []bool,

        pub const Iterator = struct {
            ref: *Self,
            p: usize,

            pub const Item = struct {
                arg: [:0]const u8,
                used: *bool,
                index: usize,
            };

            /// 此函数只会迭代尚未被消耗的值，即 `used` 尚被标记为 `false` 的值
            pub fn next(self: *Iterator) ?Item {
                while (self.p < self.ref.args.len) {
                    defer self.p += 1;
                    if (!self.ref.used[self.p]) {
                        return .{
                            .arg = self.ref.args[self.p],
                            .used = &self.ref.used[self.p],
                            .index = self.p,
                        };
                    }
                }
                return null;
            }
        };

        pub fn iterator(self: *Self) Iterator {
            return .{
                .ref = self,
                .p = 0,
            };
        }

        pub fn init(allocator: Allocator, args: []const [:0]const u8) !Self {
            const used = try allocator.alloc(bool, args.len);
            @memset(used, false);
            return .{
                .args = args,
                .used = used,
            };
        }

        /// `allocator`接受的分配器必须和`init`所接受的为同一分配器
        pub fn deinit(self: *Self, allocator: Allocator) void {
            allocator.free(self.used);
            self.* = undefined;
        }

        /// `allocator`接受的分配器必须和`init`所接受的为同一分配器
        ///
        /// **此函数可能会导致已创建的迭代器失效**
        pub fn captureArgs(self: *Self, allocator: Allocator) Allocator.Error![]const [:0]const u8 {
            const pos = blk: {
                for (self.args, 0..) |arg, i| {
                    if (std.mem.eql(u8, arg, config.dilimiter)) {
                        break :blk i;
                    }
                }
                return &.{};
            };
            const args = self.args;
            self.args = args[0..pos];
            const used = try allocator.alloc(bool, self.args.len);
            @memcpy(used, self.used[0..pos]);
            allocator.free(self.used);
            self.used = used;
            return args[pos + 1 ..];
        }

        /// 以 `Args` 作为解析模板解析命令行参数数据
        ///
        /// 返回值中引用的所有指针其生命周期与传入`init`的参数列表生命周期相同
        pub fn parse(self: *Self, allocator: Allocator, comptime Args: type, diagnosis: ?*Diagnosis) Error!Args {
            const copy = try allocator.alloc(bool, self.used.len);
            defer allocator.free(copy);
            @memcpy(copy, self.used);
            errdefer @memcpy(self.used, copy);

            switch (@typeInfo(Args)) {
                .void => return {},
                .pointer => return try self.parseFromPointer(Args, diagnosis),
                .int => return try self.parseFromInt(Args, diagnosis),
                .float => return try self.parseFromFloat(Args, diagnosis),
                .bool => return try self.parseFromBool(diagnosis),
                .@"enum" => return try self.parseFromEnum(Args, diagnosis),
                .@"struct" => |info| if (info.is_tuple) {
                    return try self.parseFromTuple(allocator, Args, diagnosis);
                } else {
                    return try self.parseFromStruct(allocator, Args, diagnosis);
                },
                .optional => return try self.parseFromOptional(allocator, Args, diagnosis),
                .@"union" => return try self.parseFromUnion(allocator, Args, diagnosis),
                else => compileError("Unsupport type '{any}'.", .{Args}),
            }
        }

        fn parseFromPointer(self: *Self, comptime Pointer: type, diagnosis: ?*Diagnosis) Error!Pointer {
            const info = @typeInfo(Pointer).pointer;
            if (info.child == u8) {
                if (!info.attrs.@"const") {
                    compileError("String pointers must be constant pointers.", null);
                }
                var iter = self.iterator();
                if (iter.next()) |value| {
                    value.used.* = true;
                    return @ptrCast(@alignCast(value.arg));
                } else {
                    if (diagnosis) |diag| {
                        try diag.pushError(.{
                            .i = null,
                            .type_id = typeid(Pointer),
                            .info = .missing_string,
                        });
                    }
                    return Error.ParserError;
                }
            } else compileError(
                "Only string pointers are supported, please use 'usize' for other pointers.",
                .{},
            );
        }

        fn parseFromInt(self: *Self, comptime Int: type, diagnosis: ?*Diagnosis) Error!Int {
            var iter = self.iterator();
            if (iter.next()) |value| {
                value.used.* = true;
                return parseInt(
                    Int,
                    value.arg,
                    config.default_base,
                ) catch |err| {
                    if (diagnosis) |diag| {
                        try diag.pushError(.{
                            .i = value.index,
                            .type_id = typeid(Int),
                            .info = switch (err) {
                                error.Overflow => .int_overflow,
                                error.InvaildBase => .int_invaild_base,
                                error.InvalidCharacter => .int_invaild_char,
                            },
                        });
                    }
                    return Error.ParserError;
                };
            } else {
                if (diagnosis) |diag| {
                    try diag.pushError(.{
                        .i = null,
                        .info = .missing_int,
                        .type_id = typeid(Int),
                    });
                }
                return Error.ParserError;
            }
        }

        fn parseFromFloat(self: *Self, comptime Float: type, diagnosis: ?*Diagnosis) Error!Float {
            var iter = self.iterator();
            if (iter.next()) |value| {
                value.used.* = true;
                return std.fmt.parseFloat(Float, value.arg) catch {
                    if (diagnosis) |diag| {
                        try diag.pushError(.{
                            .i = value.index,
                            .type_id = typeid(Float),
                            .info = .invaild_float_char,
                        });
                    }
                    return Error.ParserError;
                };
            } else {
                if (diagnosis) |diag| {
                    try diag.pushError(.{
                        .i = null,
                        .info = .missing_float,
                        .type_id = typeid(Float),
                    });
                }
                return Error.ParserError;
            }
        }

        fn parseFromBool(self: *Self, diagnosis: ?*Diagnosis) Error!bool {
            var iter = self.iterator();
            if (iter.next()) |value| {
                value.used.* = true;
                if (std.mem.eql(u8, value.arg, "true")) {
                    return true;
                } else if (std.mem.eql(u8, value.arg, "false")) {
                    return false;
                } else {
                    if (diagnosis) |diag| {
                        try diag.pushError(.{
                            .i = value.index,
                            .type_id = typeid(bool),
                            .info = .invaild_bool_value,
                        });
                    }
                    return Error.ParserError;
                }
            } else {
                if (diagnosis) |diag| {
                    try diag.pushError(.{
                        .i = null,
                        .info = .missing_bool,
                        .type_id = typeid(bool),
                    });
                }
                return Error.ParserError;
            }
        }

        fn parseFromEnum(self: *Self, comptime Enum: type, diagnosis: ?*Diagnosis) Error!Enum {
            const info = @typeInfo(Enum).@"enum";
            if (info.mode == .nonexhaustive) {
                compileError("Enumeration must be exhaustive, non exhaustive enumeration should use integers.");
            }
            var iter = self.iterator();
            if (iter.next()) |value| {
                inline for (info.field_names) |name| {
                    if (std.mem.eql(u8, value.arg, name)) {
                        value.used.* = true;
                        return @field(Enum, name);
                    }
                } else {
                    if (diagnosis) |diag| {
                        comptime var list: []const u8 = "";
                        inline for (info.field_names) |name| {
                            list = list ++ "'" ++ name ++ @as([]const u8, "', ");
                        }
                        try diag.pushError(.{
                            .i = value.index,
                            .info = .invaild_enum_value,
                            .type_id = typeid(Enum),
                        });
                    }
                    return Error.ParserError;
                }
            } else {
                if (diagnosis) |diag| {
                    try diag.pushError(.{
                        .i = null,
                        .info = .missing_enum,
                        .type_id = typeid(Enum),
                    });
                }
                return Error.ParserError;
            }
        }

        fn parseFromTuple(self: *Self, allocator: Allocator, comptime Tuple: type, diagnosis: ?*Diagnosis) Error!Tuple {
            const info = @typeInfo(Tuple).@"struct";
            var result: Tuple = undefined;
            inline for (info.field_types, 0..) |F, i| {
                var iter = self.iterator();
                const base_index = if (diagnosis) |diag| diag.base_index else 0;
                if (diagnosis) |diag| {
                    if (iter.next()) |value| {
                        diag.setBaseIndex(value.index);
                    } else {
                        diag.setBaseIndex(self.args.len);
                    }
                }
                defer if (diagnosis) |diag| diag.setBaseIndex(base_index);

                result[i] = try self.parse(allocator, F, diagnosis);
            }
            return result;
        }

        fn parseFromOptional(self: *Self, allocator: Allocator, comptime Optional: type, diagnosis: ?*Diagnosis) Error!Optional {
            const info = @typeInfo(Optional).optional;

            if (diagnosis) |diag| diag.lock();
            defer if (diagnosis) |diag| diag.unlock();

            var iter = self.iterator();
            const base_index = if (diagnosis) |diag| diag.base_index else 0;
            if (diagnosis) |diag| {
                if (iter.next()) |value| {
                    diag.setBaseIndex(value.index);
                } else {
                    diag.setBaseIndex(self.args.len);
                }
            }
            defer if (diagnosis) |diag| diag.setBaseIndex(base_index);

            return self.parse(allocator, info.child, diagnosis) catch |err|
                if (err == error.ParserError) null else return err;
        }

        fn parseFromStruct(self: *Self, allocator: Allocator, comptime Struct: type, diagnosis: ?*Diagnosis) Error!Struct {
            const info = @typeInfo(Struct).@"struct";
            const set: std.StaticStringMap(void) = .initComptime(.{
                .{ config.position_field, {} },
            });
            var result: Struct = undefined;
            inline for (info.field_names, info.field_types) |name, F| if (!set.has(name)) {
                const long_name = try std.mem.concat(allocator, u8, &.{ config.long_prefix, name });
                const long_assgin_prefix = try std.mem.concat(allocator, u8, &.{ long_name, config.assgin });
                const short_name: ?[]u8, const short_assgin_prefix: ?[]u8 = blk: {
                    if (@hasDecl(Struct, config.alias_table) and @hasField(@TypeOf(@field(Struct, config.alias_table)), name)) {
                        const short_name = try std.mem.concat(allocator, u8, &.{
                            config.short_prefix,
                            @field(@field(Struct, config.alias_table), name),
                        });
                        const short_assgin_prefix = try std.mem.concat(allocator, u8, &.{ short_name, config.assgin });
                        break :blk .{ short_name, short_assgin_prefix };
                    }
                    break :blk .{ null, null };
                };
                defer {
                    allocator.free(long_name);
                    allocator.free(long_assgin_prefix);
                    if (short_name) |sname| allocator.free(sname);
                    if (short_assgin_prefix) |prefix| allocator.free(prefix);
                }

                var iter = self.iterator();
                var is_current_value = false;
                var found = false;
                while (iter.next()) |value| {
                    if (is_current_value) {
                        var parser: Self = try .init(allocator, self.args[value.index..]);
                        defer parser.deinit(allocator);
                        @field(result, name) = blk: {
                            const base_index = if (diagnosis) |diag| diag.base_index else 0;
                            if (diagnosis) |diag| diag.setBaseIndex(value.index);
                            defer if (diagnosis) |diag| diag.setBaseIndex(base_index);

                            if (parser.parse(allocator, F, diagnosis)) |ret| {
                                break :blk ret;
                            } else |err| {
                                if (err == error.ParserError and @FieldType(Struct, name) == bool) {
                                    break :blk true;
                                }
                                return err;
                            }
                        };
                        @memcpy(self.used[value.index..], parser.used);
                        found = true;
                        break;
                    }
                    if (std.mem.cutPrefix(u8, value.arg, long_assgin_prefix)) |arg| {
                        const argv = try allocator.dupeSentinel(u8, arg, 0);
                        defer allocator.free(argv);
                        var parser: Self = try .init(allocator, &.{argv});
                        defer parser.deinit(allocator);

                        const base_index = if (diagnosis) |diag| diag.base_index else 0;
                        if (diagnosis) |diag| diag.setBaseIndex(value.index);
                        defer if (diagnosis) |diag| diag.setBaseIndex(base_index);

                        @field(result, name) = (try parser.parse(allocator, F, diagnosis));
                        value.used.* = true;
                        found = true;
                        break;
                    }
                    if (std.mem.eql(u8, value.arg, long_name)) {
                        is_current_value = true;
                        value.used.* = true;
                        continue;
                    }
                    if (short_assgin_prefix) |prefix| {
                        if (std.mem.cutPrefix(u8, value.arg, prefix)) |arg| {
                            const argv = try allocator.dupeSentinel(u8, arg, 0);
                            defer allocator.free(argv);
                            var parser: Self = try .init(allocator, &.{argv});
                            defer parser.deinit(allocator);

                            const base_index = if (diagnosis) |diag| diag.base_index else 0;
                            if (diagnosis) |diag| diag.setBaseIndex(value.index);
                            defer if (diagnosis) |diag| diag.setBaseIndex(base_index);

                            @field(result, name) = (try parser.parse(allocator, F, diagnosis));
                            value.used.* = true;
                            found = true;
                            break;
                        }
                    }
                    if (short_name) |sname| {
                        if (std.mem.eql(u8, value.arg, sname)) {
                            is_current_value = true;
                            value.used.* = true;
                            continue;
                        }
                    }
                } else if (is_current_value) {
                    var parser: Self = try .init(allocator, &.{});
                    defer parser.deinit(allocator);
                    @field(result, name) = blk: {
                        const base_index = if (diagnosis) |diag| diag.base_index else 0;
                        if (diagnosis) |diag| diag.setBaseIndex(self.args.len);
                        defer if (diagnosis) |diag| diag.setBaseIndex(base_index);

                        if (parser.parse(allocator, F, diagnosis)) |ret| {
                            break :blk ret;
                        } else |err| {
                            if (err == error.ParserError and @FieldType(Struct, name) == bool) {
                                break :blk true;
                            }
                            return err;
                        }
                    };
                    found = true;
                }
                if (!found) {
                    @field(result, name) = blk: {
                        const field_info = meta.fieldInfo(
                            Struct,
                            meta.stringToEnum(
                                meta.FieldEnum(Struct),
                                name,
                            ).?,
                        );
                        const Field: type = field_info.type;
                        const attrs: FieldAttrs = field_info.attrs;
                        if (attrs.default_value_ptr) |ptr| {
                            break :blk @as(*const F, @ptrCast(@alignCast(ptr))).*;
                        } else if (@typeInfo(Field) == .optional) {
                            break :blk null;
                        } else {
                            if (diagnosis) |diag| {
                                try diag.pushError(.{
                                    .i = null,
                                    .info = .{
                                        .missing_option = name,
                                    },
                                    .type_id = typeid(Struct),
                                });
                            }
                            return error.ParserError;
                        }
                    };
                }
            };
            if (@hasField(Struct, config.position_field)) {
                const F = @FieldType(Struct, config.position_field);
                if (@typeInfo(F) != .@"struct" or !@typeInfo(F).@"struct".is_tuple) {
                    compileError(
                        "The positional parameter field '{s}' must be of tuple struct type",
                        .{config.position_field},
                    );
                }
                @field(result, config.position_field) =
                    try self.parseFromTuple(allocator, F, diagnosis);
            }
            return result;
        }

        fn parseFromUnion(self: *Self, allocator: Allocator, comptime Union: type, diagnosis: ?*Diagnosis) Error!Union {
            const info = @typeInfo(Union).@"union";
            const set: std.StaticStringMap(void) = .initComptime(.{
                .{ config.ignore_subcmd, {} },
            });
            var index: usize = undefined;
            inline for (info.field_names, info.field_types) |name, F| {
                if (!set.has(name)) {
                    var iter = self.iterator();
                    if (iter.next()) |item| {
                        index = item.index;
                        if (std.mem.eql(u8, item.arg, name)) {
                            item.used.* = true;

                            const base_index = if (diagnosis) |diag| diag.base_index else 0;
                            if (diagnosis) |diag| diag.setBaseIndex(item.index);
                            defer if (diagnosis) |diag| diag.setBaseIndex(base_index);

                            return @unionInit(Union, name, try self.parse(allocator, F, diagnosis));
                        }
                    } else {
                        if (diagnosis) |diag| {
                            try diag.pushError(.{
                                .i = null,
                                .info = .missing_subcmd,
                                .type_id = typeid(Union),
                            });
                        }
                        return Error.ParserError;
                    }
                }
            } else {
                if (@hasField(Union, config.ignore_subcmd) and @FieldType(Union, config.ignore_subcmd) == void) {
                    return @unionInit(Union, config.ignore_subcmd, {});
                } else {
                    if (diagnosis) |diag| {
                        var iter = self.iterator();
                        const value = iter.next().?;
                        try diag.pushError(.{
                            .i = value.index,
                            .info = .invaild_subcmd,
                            .type_id = typeid(Union),
                        });
                    }
                    return Error.ParserError;
                }
            }
        }
    };
}

test "remain args" {
    const T = struct {};
    const args: []const [:0]const u8 = &.{
        "a", "b", "c", "--", "d",
    };

    var cli: CLI(.{}) = try .init(std.testing.allocator, args);
    defer cli.deinit(std.testing.allocator);

    var iter = cli.iterator();

    try testing.expectEqualStrings("a", iter.next().?.arg);
    try testing.expectEqualStrings("b", iter.next().?.arg);
    try testing.expectEqualStrings("c", iter.next().?.arg);
    try testing.expectEqualStrings("--", iter.next().?.arg);
    try testing.expectEqualStrings("d", iter.next().?.arg);
    try testing.expectEqual(null, iter.next());

    const capture = try cli.captureArgs(testing.allocator);
    const ret = try cli.parse(testing.allocator, T, null);
    _ = capture;
    _ = ret;

    iter = cli.iterator();

    try testing.expectEqualStrings("a", iter.next().?.arg);
    try testing.expectEqualStrings("b", iter.next().?.arg);
    try testing.expectEqualStrings("c", iter.next().?.arg);
    try testing.expectEqual(null, iter.next());
}

test "parse strings" {
    const T = struct { []const u8, []const u8 };
    const args: []const [:0]const u8 = &.{
        "first", "second", "--", "third", "fourth", "fifth",
    };

    var cli: CLI(.{}) = try .init(std.testing.allocator, args);
    defer cli.deinit(std.testing.allocator);

    const capture = try cli.captureArgs(testing.allocator);
    const result = try cli.parse(testing.allocator, T, null);

    try testing.expectEqualStrings(args[0], result[0]);
    try testing.expectEqualStrings(args[1], result[1]);

    try testing.expectEqualStrings(args[3], capture[0]);
    try testing.expectEqualStrings(args[4], capture[1]);
    try testing.expectEqualStrings(args[5], capture[2]);
}

test "parse numbers" {
    const T = struct { u32, f32, usize };
    const args: []const [:0]const u8 = &.{ "42", "3.14", "16#ABCDEF00" };

    var cli: CLI(.{}) = try .init(std.testing.allocator, args);
    defer cli.deinit(std.testing.allocator);

    const result = try cli.parse(testing.allocator, T, null);

    try testing.expectEqual(42, result[0]);
    try testing.expectEqual(3.14, result[1]);
    try testing.expectEqual(0xABCDEF00, result[2]);
}

test "parse bools" {
    const T = struct { bool, bool };
    const args: []const [:0]const u8 = &.{ "true", "false" };

    var cli: CLI(.{}) = try .init(std.testing.allocator, args);
    defer cli.deinit(std.testing.allocator);

    const result = try cli.parse(testing.allocator, T, null);

    try testing.expectEqual(true, result[0]);
    try testing.expectEqual(false, result[1]);
}

test "parse enums" {
    const E = enum {
        first,
        second,
        thrid,
    };
    const T = struct { E, E, E };
    const args: []const [:0]const u8 = &.{ "first", "thrid", "second" };
    var cli: CLI(.{}) = try .init(std.testing.allocator, args);
    defer cli.deinit(std.testing.allocator);

    const result = try cli.parse(testing.allocator, T, null);

    try testing.expectEqual(E.first, result[0]);
    try testing.expectEqual(E.thrid, result[1]);
    try testing.expectEqual(E.second, result[2]);
}

test "parse optionals" {
    const E = enum {
        first,
        second,
        thrid,
    };
    const T = struct { E, ?usize, ?E };
    const args: []const [:0]const u8 = &.{ "first", "thrid" };
    var cli: CLI(.{}) = try .init(std.testing.allocator, args);
    defer cli.deinit(std.testing.allocator);

    const result = try cli.parse(testing.allocator, T, null);

    try testing.expectEqual(E.first, result[0]);
    try testing.expectEqual(null, result[1]);
    try testing.expectEqual(E.thrid, result[2]);
}

test "parse structs" {
    const T = struct {
        _: struct { [:0]const u8 },
        output: [:0]const u8,

        pub const alias = .{
            .output = "o",
        };
    };
    const args: []const [:0]const u8 = &.{
        "/path/to/file", "-o", "/path/to/output", "other", "options", "--", "subcmds",
    };
    var cli: CLI(.{}) = try .init(testing.allocator, args);
    defer cli.deinit(testing.allocator);

    const capture = try cli.captureArgs(testing.allocator);
    const result = try cli.parse(testing.allocator, T, null);

    try testing.expectEqualStrings(args[0], result._[0]);
    try testing.expectEqualStrings(args[2], result.output);
    try testing.expectEqualStrings(args[6], capture[0]);

    var iter = cli.iterator();
    try testing.expectEqualStrings("other", iter.next().?.arg);
    try testing.expectEqualStrings("options", iter.next().?.arg);
    try testing.expectEqual(null, iter.next());
}

const UnionTest = union(enum) {
    run: struct {
        _: struct { [:0]const u8 },
        optimize: ?Optimize,

        pub const alias = .{
            .optimize = "O",
        };
    },
    build: struct {
        _: struct { [:0]const u8 },
        output: ?[:0]const u8,
        optimize: ?Optimize,

        pub const alias = .{
            .optimize = "O",
            .output = "o",
        };
    },
    version: void,

    pub const Optimize = enum {
        small,
        debug,
        safe,
        fast,
    };
};

test "parse union(subcmd)s - 1" {
    var cli: CLI(.{}) = try .init(testing.allocator, &.{
        "run", "/path/to/exe", "--optimize=safe", "other", "--", "args",
    });
    defer cli.deinit(testing.allocator);

    const capture = try cli.captureArgs(testing.allocator);
    const result = try cli.parse(testing.allocator, UnionTest, null);

    try testing.expectEqual(UnionTest{ .run = .{
        ._ = .{"/path/to/exe"},
        .optimize = .safe,
    } }, result);

    var iter = cli.iterator();
    try testing.expectEqual("other", iter.next().?.arg);

    try testing.expectEqual("args", capture[0]);
}

test "parse union(subcmd)s - 2" {
    var cli: CLI(.{}) = try .init(testing.allocator, &.{
        "build", "/path/to/exe", "--optimize=safe", "-o", "/path/to/out",
    });
    defer cli.deinit(testing.allocator);

    const result = try cli.parse(testing.allocator, UnionTest, null);

    try testing.expectEqual(UnionTest{ .build = .{
        ._ = .{"/path/to/exe"},
        .optimize = .safe,
        .output = "/path/to/out",
    } }, result);
}

test "parse union(subcmd)s - 3" {
    var cli: CLI(.{}) = try .init(testing.allocator, &.{
        "version",
    });
    defer cli.deinit(testing.allocator);

    const result = try cli.parse(testing.allocator, UnionTest, null);

    try testing.expectEqual(UnionTest.version, result);
}

test "parse multi-batch" {
    const T = struct {
        help: bool = false,
        version: bool = false,

        pub const alias = .{
            .help = "h",
            .version = "v",
        };
    };
    const U = struct {
        _: struct { [:0]const u8 },
        output: [:0]const u8,
        optimize: std.builtin.Optimize,

        pub const alias = .{
            .output = "o",
            .optimize = "O",
        };
    };

    const args: []const [:0]const u8 = &.{
        "path1", "-o", "path2", "-O=safe", "-h",
    };
    var cli: CLI(.{}) = try .init(testing.allocator, args);
    defer cli.deinit(testing.allocator);

    const ret1 = try cli.parse(testing.allocator, T, null);
    const ret2 = try cli.parse(testing.allocator, U, null);

    try testing.expectEqual(T{
        .help = true,
        .version = false,
    }, ret1);
    try testing.expectEqual(U{
        ._ = .{"path1"},
        .output = "path2",
        .optimize = .safe,
    }, ret2);
}
