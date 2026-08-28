const std = @import("std");
const lv2 = @import("lv2");

const PEAKS_URI = "http://lv2plug.in/ns/peaks#";
const PEAKS__PeakUpdate = PEAKS_URI ++ "PeakUpdate";
const PEAKS__magnitudes = PEAKS_URI ++ "magnitudes";
const PEAKS__offset = PEAKS_URI ++ "offset";
const PEAKS__total = PEAKS_URI ++ "total";

pub const PeaksURIs = struct {
    atom_Float : lv2.c.LV2_URID,
    atom_Int : lv2.c.LV2_URID,
    atom_Vector : lv2.c.LV2_URID,
    peaks_PeakUpdate : lv2.c.LV2_URID,
    peaks_magnitudes : lv2.c.LV2_URID,
    peaks_offset : lv2.c.LV2_URID,
    peaks_total : lv2.c.LV2_URID,

    pub fn map(self: *PeaksURIs, map_: *const lv2.urid.URIDMap) void {
        self.atom_Float = map_.map(lv2.c.LV2_ATOM__Float);
        self.atom_Int = map_.map(lv2.c.LV2_ATOM__Int);
        self.atom_Vector = map_.map(lv2.c.LV2_ATOM__Vector);
        self.peaks_PeakUpdate = map_.map(PEAKS__PeakUpdate);
        self.peaks_magnitudes = map_.map(PEAKS__magnitudes);
        self.peaks_offset = map_.map(PEAKS__offset);
        self.peaks_total = map_.map(PEAKS__total);

        //inline for (std.meta.fields(@This())) |field| {
            //const v = @field(self, field.name);
            //std.debug.print("PeaksURIs {s:<25} {d:>3} x{x:02}\n", .{field.name, v, v});
        //}

    }
};

pub const PeaksSender = struct {
    uris : PeaksURIs,

    samples : [*]f32,
    n_samples : u32,
    n_peaks : u32,
    current_offset : u32,
    sending : bool,

    pub fn init(self: *PeaksSender, map_: *lv2.urid.URIDMap ) void {
        self.uris.map(map_);
        self.samples = undefined;
        self.n_samples = 0;
        self.n_peaks = 0;
        self.current_offset = 0;
        self.sending = false;
    }

    pub fn start(self: *PeaksSender, samples: [*]f32, n_samples: u32, n_peaks: u32) void {
        self.samples = samples;
        self.n_samples = n_samples;
        self.n_peaks = n_peaks; // n requested from ui
        self.current_offset = 0;
        self.sending = true;
    }

    pub fn send(self: *PeaksSender, forge: *lv2.atom.forge.AtomForge, n_frames: u32, msg_offset: u32) bool {
        if ( !self.*.sending or self.current_offset * 2 >= self.n_peaks ) {
            self.sending = false;
            return false;
        }

        _ = forge.writeFrameTime(msg_offset);

        var frame : lv2.atom.forge.AtomForgeFrame = std.mem.zeroes(lv2.atom.forge.AtomForgeFrame);
        _ = forge.writeObject(&frame, 0, self.uris.peaks_PeakUpdate);

        // eg:offset = OFFSET current_offset is in chunks, indicating samples that have already been processed
        //                  peaks_offset is in peaks, there are two peaks per chunk
        _ = forge.writeKey(self.uris.peaks_offset);
        _ = forge.writeAtomInt(@intCast(self.current_offset * 2));
        _ = forge.writeKey(self.uris.peaks_total);
        _ = forge.writeAtomInt(@intCast(self.n_peaks));
        _ = forge.writeKey(self.uris.peaks_magnitudes);

        var vec_frame : lv2.atom.forge.AtomForgeFrame = std.mem.zeroes(lv2.atom.forge.AtomForgeFrame);
        _ = forge.writeVectorHead(&vec_frame, @sizeOf(f32), self.uris.atom_Float);
        const chunks = self.n_peaks / 2; // short anthology from 2026
        const chunk_size = @max(1, self.n_samples / chunks);
        const space = forge.size - forge.offset - @mod(forge.size - forge.offset, 2);
        const remaining = chunks - self.current_offset;
        const n_update = @min(remaining, n_frames / 4, space / 2 / @sizeOf(f32));
        for (0..n_update) |i| {
            const j0 = (self.current_offset + i) * chunk_size;
            var min : f32 = 0.0;
            var max : f32 = 0.0;
            for (0..chunk_size) |j| {
                min = @min(min, self.samples[j0 + j]);
                max = @max(max, self.samples[j0 + j]);
            }
            _ = forge.writeAtomFloat(min);
            _ = forge.writeAtomFloat(max);
        }

        _ = forge.pop(&vec_frame);
        _ = forge.pop(&frame);

        self.current_offset += n_update;

        return true;
    }
};

pub const PeaksReceiver = struct {
    uris : PeaksURIs,

    peaks : ?[]f32,
    n_peaks : u32,
    allocator : std.mem.Allocator,

    pub fn init(self: *PeaksReceiver, map_: *lv2.urid.URIDMap, allocator: std.mem.Allocator) void {
        self.uris.map(map_);
        self.peaks = null;
        self.n_peaks = 0;
        self.allocator = allocator;
    }

    pub fn clear(self: *PeaksReceiver) void {
        if (self.peaks) |p| self.allocator.free(p);
    }

    pub fn receive(self: *PeaksReceiver, update: *lv2.atom.AtomObject) bool {
        var offset : ?*lv2.atom.AtomInt = null;
        var total  : ?*lv2.atom.AtomInt = null;
        var peaks  : ?[*]lv2.atom.AtomVector = null;

        update.query(&[_]lv2.atom.AtomObjectQuery{
                .{ .key = self.uris.peaks_offset, .value = @ptrCast(&offset) },
                .{ .key = self.uris.peaks_total, .value = @ptrCast(&total) },
                .{ .key = self.uris.peaks_magnitudes, .value = @ptrCast(&peaks) },
        });

        if (offset == null or total == null or peaks == null) {
            return false;
        }

        const n : u32 = @intCast(total.?.body);

        if (self.n_peaks != n) {
            if (self.peaks) |sp| {
                self.peaks = self.allocator.realloc(sp, n) catch unreachable;
                if (self.n_peaks > 0 and self.n_peaks < n) { // peaks buffer is being expanded?
                    const n_per = n / self.n_peaks;
                    for (0..n) |j| {
                        const i = n-j-1;
                        sp[i] = sp[i/n_per];
                    }
                } else if (self.n_peaks > 0) { // peaks buffer is being shrunk?
                    const n_per = self.n_peaks / n;
                    for (0..n) |j| {
                        const i = n-j-1;
                        sp[i] = sp[i*n_per];
                    }
                }
            } else {
                self.peaks = self.allocator.alloc(f32, n) catch unreachable;
            }
            self.n_peaks = n;
        }

        if (self.peaks) |sp| if (peaks) |p| {
            // dest
            const off : usize = @intCast(offset.?.body);
            const buff : [*]f32 = @ptrCast(&sp[off]);
            // src
            const nv : u32 = (p[0].atom.size - @sizeOf(lv2.atom.AtomVectorBody)) / @sizeOf(f32);
            const values_ : [*]f32 = @ptrCast(p+1);
            const values = values_[0..nv];
            @memcpy(buff, values);
            //for (sp) |vv|{ std.debug.print("receive() values {}\n", .{vv}); }
        };

        return true;
    }
};

// Mockup for test
fn _map(handle: lv2.urid.MapHandle, uri: [*c]const u8) callconv(.c) lv2.urid.URID {
    _ = handle;

    const _uris: []const []const u8 = &.{
        lv2.c.LV2_ATOM__Blank,
        lv2.c.LV2_ATOM__Bool,
        lv2.c.LV2_ATOM__Chunk,
        lv2.c.LV2_ATOM__Double,
        lv2.c.LV2_ATOM__Float,
        lv2.c.LV2_ATOM__Int,
        lv2.c.LV2_ATOM__Long,
        lv2.c.LV2_ATOM__Literal,
        lv2.c.LV2_ATOM__Object,
        lv2.c.LV2_ATOM__Path,
        lv2.c.LV2_ATOM__Property,
        lv2.c.LV2_ATOM__Resource,
        lv2.c.LV2_ATOM__Sequence,
        lv2.c.LV2_ATOM__String,
        lv2.c.LV2_ATOM__Tuple,
        lv2.c.LV2_ATOM__URI,
        lv2.c.LV2_ATOM__URID,
        lv2.c.LV2_ATOM__Vector,
        PEAKS__PeakUpdate,
        PEAKS__magnitudes,
        PEAKS__offset,
        PEAKS__total,
    };

    const uri_ = std.mem.span(uri);
    std.debug.print("_map() : {s} -> ", .{uri_});

    for (_uris, 0..) |uu, k| {
        if (std.mem.eql(u8, uu, uri_)) {
            std.debug.print(" {d}\n", .{k});
            return @intCast(k);
        }
    }

    return 0;
}

fn print_buff(src: std.builtin.SourceLocation, buff : []u8) void {
    std.debug.print("\n{s}: {d}", .{src.file, src.line});
    for (buff, 0..) |b, i| {
        if ( i % 8 == 0 ) std.debug.print("\n", .{});
        if ( i % 4 == 0 ) std.debug.print("  ", .{});
        if ( b == 0 ) { std.debug.print("... ", .{}); }
        else { std.debug.print("{d:>3} ", .{b}); }
    }
    std.debug.print("\n\n", .{});
}

pub fn main() void {
    var buffer = [10]f32{1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0};
    var sender : PeaksSender = undefined;
    var map = lv2.urid.URIDMap{.handle = null, .map_ = _map};

    // do sending
    var forge : lv2.atom.forge.AtomForge = undefined;
    const forge_buffer_len = 192;
    var forge_buffer : [forge_buffer_len]u8 = undefined;
    @memset(&forge_buffer, 0);
    forge.init(&map);
    forge.setBuffer(@ptrCast(&forge_buffer), forge_buffer_len);
    sender.init(&map);
    sender.start(&buffer, 2, 8);
    _ = sender.send(&forge, 0, 3);
    print_buff(@src(), &forge_buffer);

    // do receiving
    var receiver : PeaksReceiver = undefined;
    //receiver.init(&map, std.heap.c_allocator);
    var gpa = std.heap.DebugAllocator(.{}){};
    receiver.init(&map, gpa.allocator());
    receiver.receive(@alignCast(@ptrCast(&forge_buffer[8])));
    receiver.receive(@alignCast(@ptrCast(&forge_buffer[8])));
    std.debug.print("\n\n", .{});
}

test "PeaksSender initialize" {
    var buffer = [10]f32{1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0};
    var sender : PeaksSender = undefined;
    var map = lv2.urid.URIDMap{.handle = null, .map_ = _map};

    sender.init(&map);
    sender.start(&buffer, 10, 10);

    try std.testing.expectEqual(sender.sending, true);
    try std.testing.expectEqual(sender.uris.peaks_PeakUpdate, 4);
}

