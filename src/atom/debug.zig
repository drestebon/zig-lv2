const std = @import("std");
const print = std.debug.print;

// print_atom_buff uses UriCollector to attempt to interpret a message
// written with atoms
//
// To use it in your plugin, run lv2.atom.debug.UriCollector.init() in initialize(), before using the URIDMap
// feature. Then run lv2.atom.debug.UriCollector.deinit() in cleanup.
//
//  in initialize():
//
//     const gpa = std.heap.c_allocator.create(std.heap.DebugAllocator(.{})) catch unreachable;
//     gpa.* = .{};
//     handle.allocator = gpa.allocator();
//     lv2.atom.debug.UriCollector.init(handle.allocator);
//
//  in cleanup():
//
//      lv2.atom.debug.UriCollector.deinit();


const MidiNoteData = extern struct {
    status: u8,
    pitch: u8,
    velocity: u8
};

pub fn print_atom_buff(src: std.builtin.SourceLocation, buff_ : [*]u8, size: ?u32) void {
    if (UriCollector.gpa == null) { return; }

    var buff : []u8 = undefined;
    var got_midi : bool = false;

    if (size) |s| {
        buff = buff_[0..s];
    } else {
        // size is the first u32 does not include header atom
        const uptr : *u32 = @ptrCast(@alignCast(buff_));
        const s = uptr.* + 8;
        buff = buff_[0..s];
    }

    print("\n{s}: {d} - buffer length: {d}\n", .{src.file, src.line, buff.len});
    var i : usize = 0;
    const max_uri_len = UriCollector.max_len();
    _ = max_uri_len;

    while (i<buff.len) : (i+=8) {
        var j : usize = 0;
        print("{d:>4} {*} ", .{i, &buff[i]});
        while (j<8) : (j+=1) {
            if (j == 4) print("  ", .{});
            const b = buff[i+j];
            if (b == 0) { print("  . ", .{}); }
            else { print("{d:>3} ", .{b}); }
        }
        print("| ", .{});
        j = 0;
        while (j<8) : (j+=1) {
            if (j == 4) print(" ", .{});
            const b = buff[i+j];
            if (b == 0) { print(".. ", .{}); }
            else { print("{x:02} ", .{b}); }
        }
        print("| ", .{});
        j = 0;
        while (j<8) : (j+=1) {
            if (j == 4) print(" ", .{});
            const b = buff[i+j];
            if (b < 32) { print(".", .{}); }
            else {print("{c}", .{b});}
        }

        const uid : [*]u32 = @ptrCast(@alignCast(&buff[i]));
        if ( got_midi ) {
            got_midi = false;
            const midi_ptr : *MidiNoteData = @ptrCast(&buff[i]);
            const status = switch(midi_ptr.status) {
                144 => "note_on ",
                128 => "note_off",
                else => "other   ",
            };
            const note = switch(@mod(midi_ptr.pitch, 12)) {
                    0 => "C", 1 => "C#", 2 => "D", 3 => "D#",
                    4 => "E", 5 => "F", 6 => "F#", 7 => "G",
                    8 => "G#", 9 => "A", 10 => "A#", 11 => "B",
                    else => ""
            };
            print("  midi: {s} {s:>2}{d:<2} {:<27}.", .{status, note, @as(i32, midi_ptr.pitch/12) - 2, midi_ptr.velocity});
        } else if (UriCollector.is_sized(uid[1])) {
            const ii = UriCollector.idx_from_id(uid[1]);
            const k = UriCollector.list.get(ii.?);
            print("  size = {:<38}  {s}", .{uid[0], k.txt});
        } else {
            j = 0;
            while (j<2) : (j+=1) {
                const ii = UriCollector.idx_from_id(uid[j]);
                if (ii) |idx| {
                    const k = UriCollector.list.get(idx);
                    print("  {s:<45}", .{k.txt});
                } else {
                    if (uid[j] == 0) { print("  {s:<45}", .{"."}); }
                    else { 
                        const ff : *f32 = @ptrCast(&uid[j]);
                        print("  {x:08}  {d:10} {e:>20.5}{s:<4}", .{uid[j], uid[j], ff.*," "}); }
                }

            }
        }

        if (uid[1] == UriCollector.midi_uid) { got_midi = true; }

        print("\n", .{});
    }
}

const mapElement = struct {
    uid : u32,
    txt : []u8
};

pub const UriCollector = struct {
    var list : std.MultiArrayList(mapElement) = .empty;
    var sized_uris : std.ArrayList(u32) = .empty;
    var gpa : ?std.mem.Allocator = null;

    const atom_uri = "http://lv2plug.in/ns/ext/atom";
    const midi_uri = "http://lv2plug.in/ns/ext/midi#MidiEvent";

    var midi_uid : u32 = undefined;

    pub fn init(gpa_ : std.mem.Allocator) void {
        print("init UriCollector\n", .{});
        if (UriCollector.gpa == null) {
            UriCollector.gpa = gpa_;
        }
    }

    pub fn deinit() void {
        if (UriCollector.gpa) |a| {
            UriCollector.list.deinit(a);
            UriCollector.sized_uris.deinit(a);
        }
    }

    fn idx_from_id(id : u32) ?usize {
        const itms = UriCollector.list.items(.uid);
        for (itms, 0..) |i, k| {
            if (i == id) { return k; }
        }
        return null;
    }

    fn idx_from_txt(id : []u8) ?usize {
        const itms = UriCollector.list.items(.txt);
        for (itms, 0..) |i, k| {
            if (std.mem.eql(u8, i, id)) { return k; }
        }
        return null;
    }

    pub fn append(x: mapElement) !void {
        if (UriCollector.gpa == null) { return; }

        if (x.txt.len >= atom_uri.len) if (std.mem.eql(u8, x.txt[0..atom_uri.len], UriCollector.atom_uri)) {
            try UriCollector.sized_uris.append(UriCollector.gpa.?, x.uid);
        };

        if (x.txt.len >= midi_uri.len) if (std.mem.eql(u8, x.txt[0..midi_uri.len], UriCollector.midi_uri)) {
            UriCollector.midi_uid = x.uid;
            try UriCollector.sized_uris.append(UriCollector.gpa.?, x.uid);
        };

        try UriCollector.list.append(UriCollector.gpa.?, x);
    }

    pub fn show() void {
        for (0..UriCollector.list.len) |i| {
            const k = UriCollector.list.get(i);
            print("{:>5} {*} {s}\n", .{k.uid, k.txt, k.txt});
        }

        print("atom uris\n", .{});
        for (UriCollector.sized_uris.items) |i| {
            print("{}\n", .{i});
        }
    }

    pub fn max_len() usize {
        var ml : usize = 0;
        const ids = UriCollector.list.slice().items(.txt);
        for (ids) |ii| {
            ml = @max(ml, ii.len);
        }
        return ml;
    }

    pub fn is_sized(x: u32) bool {
        for (UriCollector.sized_uris.items) |i| {
            if (i == x) return true;
        }
        return false;
    }

};


pub fn main(init: std.process.Init) !void {
    const EG_SAMPLER_URI = "http://augustera.me/sampler";
    const EG_SAMPLER__applySample = EG_SAMPLER_URI ++ "#applySample";
    const EG_SAMPLER__freeSample = EG_SAMPLER_URI ++ "#freeSample";
    const EG_SAMPLER__sample = EG_SAMPLER_URI ++ "#sample";
    const EG_SAMPLER__play = EG_SAMPLER_URI ++ "#play";
    const EG_SAMPLER__ui = EG_SAMPLER_URI ++ "#ui";
    const EG_SAMPLER__gain = EG_SAMPLER_URI ++ "#gain";

    const n = 7;
    const str: [n][]const u8 = .{
        EG_SAMPLER_URI,
        EG_SAMPLER__applySample,
        EG_SAMPLER__freeSample,
        EG_SAMPLER__sample,
        EG_SAMPLER__play,
        EG_SAMPLER__ui,
        EG_SAMPLER__gain,
    };
    const ids: [n]u32 = .{
        31,
        62,
        723,
        236,
        2,
        27,
        12,
    };

    const fake_uri = "hola";
    const real_uri = EG_SAMPLER__ui;

    UriCollector.init(init.gpa);
    defer { UriCollector.deinit(); }

    for (str, ids) |s,i| {
        print("{:>5} {*} {s}\n", .{i, s, s});
        try UriCollector.append(.{.uid=i, .txt=@constCast(s)});
    }

    print("\n", .{});

    for (0..UriCollector.list.len) |i| {
        const k = UriCollector.list.get(i);
        print("{:>5} {*} {s}\n", .{k.uid, k.txt, k.txt});
    }

    print("\n", .{});

    if (UriCollector.idx_from_id(236)) |i| {
        const k = UriCollector.list.get(i);
        print("hola {:>5} {*} {s}\n", .{k.uid, k.txt, k.txt});
    } else {
        print("chao\n", .{});
    }

    if (UriCollector.idx_from_id(666) == null) {
        print("el maligno nosta\n", .{});
    }

    if (UriCollector.idx_from_txt(@ptrCast(@constCast(real_uri)))) |i| {
        const k = UriCollector.list.get(i);
        print("hola {:>5} {*} {s}\n", .{k.uid, k.txt, k.txt});
    } else {
        print("chao\n", .{});
    }
    if (UriCollector.idx_from_txt(@ptrCast(@constCast(fake_uri))) == null) {
        print("el hola nosta\n", .{});
    }
}
