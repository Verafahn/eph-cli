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
            log.err("{?},{s},{any}", .{ e.i, e.type_id, e.info });
        }
        return;
    };

    log.info("In: {s}", .{ret2._[0]});
    log.info("Out: {s}", .{ret2.output orelse "default"});
}
