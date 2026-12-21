# eph-cli

A command-line argument parser based on a recursive descent algorithm

## Usage

```
zig fetch https://github.com/Verafahn/eph-cli/archive/refs/tags/v0.1.0.tar.gz --save
```

`/build.zig`

```zig
const eph_cli = b.dependency("eph_cli", .{
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("cli", eph_cli.module("cli"));
```

After that, you can use it:

```zig
const cli = @import("cli");
const CLI = cli.CLI(.{});
...
```

## Example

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

## Notes

- It supports the following argument forms:
    1. **Normal positional arguments**: They correspond to tuple struct types. The parser attempts to parse them one by one in the order in which the tuple elements are declared.
    2. **Configuration option arguments**: They correspond to non-tuple struct types. The parser first looks for their configuration arguments, then fills in positional arguments (if positional argument declarations exist). For configuration items of type `bool`, it is allowed not to pass a specific value.
    3. **Subcommands**: They correspond to union types. The parser checks one by one whether the current starting position matches a field; if it matches, it parses recursively by recursive descent.
//!
- It supports the following data types:
    - `void`, mainly used for parsing subcommands without arguments
    - `bool`
    - Any integer type, except `comptime_int`
    - Any floating-point type, except `comptime_float`
    - Any enum type
    - Optional types
    - Union types
    - Struct types
    - Any string pointer (`u8` pointer)

When a field of the template struct type has a default value, that default value is used if the argument is not found; if it is an optional type and has no default value, it will be assigned `null`;
The integer number format accepted by the parser is `<base>#<number>`, such as `2#1010` and `16#ABCD`, where the default value of `<base>` can be specified in code.