# eph-cli

基于递归下降算法的命令行参数解析器

## 使用

```
zig fetch git+https://github.com/Verafahn/eph-cli.git --save
```
/build.zig
```zig
const eph_cli = b.dependency("eph_cli", .{
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("cli", eph_cli.module("cli"));
```
之后就可以使用了
```zig
const cli = @import("cli");
const CLI = cli.CLI(.{});
...
```

## 示例

```zig
const std = @import("std");
const cli = @import("cli");
const log = std.log.scoped(.typical);
const CLI = cli.CLI(.{
    .alias_table = "short_name",
});

const ArgsStep1 = struct {
    version: bool = false,
    help: bool = false,

    pub const short_name = .{
        .version = "v",
        .help = "h",
    };
};

const ArgsStep2 = struct {
    _: struct { [:0]const u8 },
    output: ?[:0]const u8,

    pub const short_name = .{
        .output = "o",
    };
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    var cliparser: CLI = try .init(gpa, args[1..]);
    defer cliparser.deinit(gpa);

    const capture = try cliparser.captureArgs(gpa);
    _ = capture;
    const ret1 = try cliparser.parse(gpa, ArgsStep1, null);

    if (ret1.help) {
        log.info("Show help info.", .{});
        return;
    }
    if (ret1.version) {
        log.info("Print version number.", .{});
        return;
    }

    var diag: cli.Diagnosis = .init(gpa);
    defer diag.deinit();
    const ret2 = cliparser.parse(gpa, ArgsStep2, &diag) catch |err| {
        if (err == error.OutOfMemory) return err;
        for (diag.errors.items) |e| {
            log.err("{any}", .{e});
        }
        return;
    };

    log.info("In: {s}", .{ret2._[0]});
    log.info("Out: {s}", .{ret2.output orelse "default"});
}
```

## 说明

- 它支持以下的参数形式：
    1. **普通位置参数**：它对应元组结构体类型，解析器会按元组元素的声明顺序逐个尝试解析
    2. **配置选项参数**：它对应非元组结构体类型，解析器会先查找其配置参数，之后补全位置参数
    （如果存在位置参数声明），对于`bool`类型的配置项，允许不传递具体值
    3. **子命令**：它对应联合体类型，解析器会逐个检查当前的起始位置是否匹配某个字段，如果匹配则
    递归下降解析
//!
- 它支持以下数据类型：
    - `void`，该类型主要用于无参子命令解析
    - `bool`
    - 任意整数类型，`comptime_int`除外
    - 任意浮点数类型，`comptime_float`除外
    - 任意枚举类型
    - 可选类型
    - 联合体类型
    - 结构体类型
    - 任意字符串指针(`u8`指针)

当模板结构体类型字段具有默认值时，如果没有找到该参数则会采用默认值，如果是可选类型且没有默认值，它将被赋值为`null`;
解析器所接受的整数数字形式为`<base>#<number>`，如`2#1010`、`16#ABCD`，其中`<base>`的默认值允许在代码中指定