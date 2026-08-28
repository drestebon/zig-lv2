// TODO:
// validate the ttl?

const std = @import("std");

const Turtle = struct {
    tag: Tag = .word,
    loc: Loc = .{ .start = 0, .end = 1 },

    pub const Loc = struct {
        start: usize,
        end: usize,
    };

    pub const Tag = enum {
        eof,
        word,
        semicolon,
        l_bracket,
        r_bracket,
        comma,
    };
};

//std.zig.Tokenizer
const Turtlenizer = struct {
    buffer: [:0]const u8,
    index: usize,

    pub fn init(buffer: [:0]const u8) Turtlenizer {
        return .{
            .buffer = buffer,
            .index = 0,
        };
    }

    const State = enum {
        start,
        word,
    };

    pub fn next(self: *Turtlenizer) Turtle {
        var result: Turtle = .{
            .tag = .word,
            .loc = .{
                .start = self.index,
                .end = undefined,
            },
        };

        state: switch (State.start) {
            .start => switch (self.buffer[self.index]) {
                0 => {
                    if (self.index == self.buffer.len) {
                        return .{
                            .tag = .eof,
                            .loc = .{
                                .start = self.index,
                                .end = self.index,
                            },
                        };
                    } else {
                        //continue :state .invalid;
                    }
                },

                ' ', '\n', '\t', '\r' => {
                    self.index += 1;
                    result.loc.start = self.index;
                    continue :state .start;
                },

                ';', '[', ']', ',' => {
                    result.tag = switch (self.buffer[self.index]) {
                        ';' => .semicolon,
                        '[' => .l_bracket,
                        ']' => .r_bracket,
                        ',' => .comma,
                        else => unreachable,
                    };
                    result.loc.start = self.index;
                    self.index += 1;
                    result.loc.end = self.index;
                },

                else => {
                    self.index += 1;
                    continue :state .word;
                },
            },

            .word => switch (self.buffer[self.index]) {
                ' ', '\n', '\t', '\r' => {
                    result.loc.end = self.index - 1;
                },

                ';', '[', ']', ',' => {
                    result.loc.end = self.index - 1;
                },

                0 => {
                    if (self.index == self.buffer.len) {
                        return .{
                            .tag = .eof,
                            .loc = .{
                                .start = self.index,
                                .end = self.index,
                            },
                        };
                    } else {
                        //continue :state .invalid;
                    }
                },

                else => {
                    self.index += 1;
                    continue :state .word;
                },
            },
        }

        result.loc.end = self.index;
        return result;
    }
};

const Entry = struct {
    // of URI in buffer
    start: usize,
    end: usize,
    n_ports: u8,
};

const Parser = struct {
    const n = 3;

    buffer: [:0]const u8,
    tok: Turtlenizer,
    w: [n]Turtle = undefined,

    pub fn init(buffer: [:0]const u8) Parser {
        return .{
            .w = .{ .{}, .{}, .{} },
            .buffer = buffer,
            .tok = Turtlenizer.init(buffer),
        };
    }

    pub fn eat(self: *Parser) bool {
        const t = self.tok.next();
        if (t.tag == .eof) return false;
        for (0..n-1) |k| self.w[n-k-1] = self.w[n-k-2];
        self.w[0] = t;
        return true;
    }

    const State = enum {
        start,
        find_ports,
        ports,
        port_definition,
        done_plugin,
    };

    pub fn slice(self: *Parser, k: u8) []const u8 {
        return self.buffer[self.w[k].loc.start..self.w[k].loc.end];
    }

    pub fn match(self: *Parser, k: u8, txt: []const u8) bool {
        return std.mem.eql(u8, self.slice(k), txt);
    }

    pub fn next(self: *Parser) ?Entry {
        var result : Entry = .{
            .start = 0,
            .end = 0,
            .n_ports = 0,
        };

        var sub_nest : u8 = 0;

        state: switch (State.start) {
            .start => {
                if(self.eat()) {
                    if(self.match(0, "lv2:Plugin") and
                       self.match(1, "a")) {
                        result.start = self.w[2].loc.start+1;
                        result.end = self.w[2].loc.end-1;
                        result.n_ports = 0;
                        continue :state .find_ports;
                    }
                    else { continue :state .start; }
                }
            },

            .find_ports => {
                if(self.eat()) {
                    if(self.match(0, "lv2:port")) { continue :state .ports; }
                    else if(self.match(0, ".")) { continue :state .done_plugin; }
                    else { continue :state .find_ports; }
                }
            },

            .ports => {
                if(self.eat()) {
                    if(self.w[0].tag == .l_bracket) { continue :state .port_definition; }
                    else if(self.w[0].tag == .semicolon) { continue :state .find_ports; }
                    else if(self.match(0, ".")) { continue :state .done_plugin; }
                    else { continue :state .ports; }
                }
            },

            .port_definition => {
                if(self.eat()) {
                    if(self.w[0].tag == .r_bracket and sub_nest == 0) {
                        result.n_ports = result.n_ports + 1;
                        continue :state .ports;
                    }
                    if(self.w[0].tag == .r_bracket) {
                        sub_nest = sub_nest - 1;
                        continue :state .port_definition;
                    }
                    else if(self.w[0].tag == .l_bracket) {
                        sub_nest = sub_nest + 1;
                        continue :state .port_definition;
                    }
                    else { continue :state .port_definition; }
                }
            },

            .done_plugin => {
                return result;
            }
        }
        return null;
    }

};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();

    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 3) fatal("wrong number of arguments", .{});

    const buf_len = 16384;
    var buf: [buf_len]u8 = undefined; // must be big enough for entire file
    var cum_len : usize = 0;

    for (1..args.len-1) |k| {
        const input_file_path = args[k];
        const contents = try std.Io.Dir.readFile(std.Io.Dir.cwd(), io, input_file_path, buf[cum_len..buf_len]);
        cum_len += contents.len;
        buf[cum_len] = '\n';
    }

    buf[cum_len] = 0;
    var prs = Parser.init(@ptrCast(buf[0..cum_len]));

    const output_file_path = args[args.len-1];

    var output_file = std.Io.Dir.cwd().createFile(io, output_file_path, .{}) catch |err| {
        fatal("unable to open '{s}': {s}", .{ output_file_path, @errorName(err) });
    };
    defer output_file.close(io);


    try output_file.writeStreamingAll(io, 
        \\const std = @import("std");
        \\
        \\pub fn lut(uri: [] const u8) comptime_int {
        \\
    );

    var wbuf: [256]u8 = undefined;

    while (prs.next()) |e| {
        try output_file.writeStreamingAll(io, "    if(std.mem.eql(u8, uri, \"");
        try output_file.writeStreamingAll(io, buf[e.start..e.end]);
        try output_file.writeStreamingAll(io, "\")) return ");
        const str = try std.fmt.bufPrint(&wbuf, "{}", .{e.n_ports});
        try output_file.writeStreamingAll(io, str);
        try output_file.writeStreamingAll(io, ";\n");
    }

    try output_file.writeStreamingAll(io, "    return 0;\n}\n");

    return std.process.cleanExit(io);
}

fn fatal(comptime format: []const u8, args: anytype) noreturn {
    std.debug.print(format, args);
    std.process.exit(1);
}
