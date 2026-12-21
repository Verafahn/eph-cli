const std = @import("std");

const Language = enum {
    @"en-us",
    @"zh-cn",
};

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const lang = b.option(
        Language,
        "lang",
        "",
    ) orelse .@"en-us";
    const options = b.addOptions();
    options.addOption(Language, "lang", lang);

    const cli = b.addModule("cli", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    cli.addOptions("options", options);

    const test_cli = b.addTest(.{
        .root_module = cli,
    });
    const run_test = b.addRunArtifact(test_cli);
    const test_step = b.step("test", "");
    test_step.dependOn(&run_test.step);
}
