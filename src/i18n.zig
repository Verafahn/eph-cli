const std = @import("std");

const lang = @import("options");

const @"en-us" = struct {
    pub const cli = @import("i18n/en-us/cli.zon");
};
const @"zh-cn" = struct {
    pub const cli = @import("i18n/zh-cn/cli.zon");
};

pub const i18n = switch (lang.lang) {
    .@"en-us" => @"en-us",
    .@"zh-cn" => @"zh-cn",
};

fn eql(comptime T: type, comptime U: type, comptime report: bool) bool {
    const Ti = @typeInfo(T).@"struct";
    const Ui = @typeInfo(U).@"struct";
    if (Ti.field_names.len != Ui.field_names.len) {
        if (report) {
            @compileError("Missing field.");
        }
        return false;
    }
    t: for (Ti.field_names, Ti.field_types) |tname, Ttype| {
        for (Ui.field_names, Ui.field_types) |uname, Utype| {
            if (std.mem.eql(u8, tname, uname)) {
                if (@typeInfo(Ttype) == .@"struct" and @typeInfo(Utype) == .@"struct") {
                    if (!comptime eql(Ttype, Utype, report)) return false;
                }
                continue :t;
            }
        }
        if (report) {
            @compileError(std.fmt.comptimePrint(
                "'{s}' in '{any}' but not in '{any}'.",
                .{ tname, T, U },
            ));
        }
        return false;
    }
    if (Ti.decl_names.len != Ui.decl_names.len) {
        if (report) {
            @compileError("Missing decl.");
        }
        return false;
    }
    t: for (Ti.decl_names) |tname| {
        for (Ui.decl_names) |uname| {
            const Ttype = @TypeOf(@field(T, tname));
            const Utype = @TypeOf(@field(U, uname));
            if (std.mem.eql(u8, tname, uname)) {
                if (@typeInfo(Ttype) == .@"struct" and @typeInfo(Utype) == .@"struct") {
                    if (!comptime eql(Ttype, Utype, report)) return false;
                }
                continue :t;
            }
        }
        if (report) {
            @compileError(std.fmt.comptimePrint(
                "'{s}' in '{any}' but not in '{any}'.",
                .{ tname, T, U },
            ));
        }
        return false;
    }
    return true;
}

test {
    try std.testing.expect(comptime eql(@"en-us", @"zh-cn", true));
}
