const std = @import("std");
const lv2 = @import("lv2");

const PEAKS_URI = "http://lv2plug.in/ns/peaks#";
const PEAKS__PeakUpdate = PEAKS_URI ++ "PeakUpdate";
const PEAKS__magnitudes = PEAKS_URI ++ "magnitudes";
const PEAKS__offset = PEAKS_URI ++ "offset";
const PEAKS__total = PEAKS_URI ++ "total";

pub const EG_SAMPLER_URI = "http://augustera.me/sampler";
const EG_SAMPLER__applySample = EG_SAMPLER_URI ++ "#applySample";
const EG_SAMPLER__freeSample = EG_SAMPLER_URI ++ "#freeSample";
const EG_SAMPLER__sample = EG_SAMPLER_URI ++ "#sample";
const EG_SAMPLER__play = EG_SAMPLER_URI ++ "#play";
pub const EG_SAMPLER__ui = EG_SAMPLER_URI ++ "#ui";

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
        lv2.c.LV2_ATOM__eventTransfer,
        lv2.c.LV2_MIDI__MidiEvent,
        lv2.c.LV2_PARAMETERS__gain,
        lv2.c.LV2_PATCH__Get,
        lv2.c.LV2_PATCH__Set,
        lv2.c.LV2_PATCH__accept,
        lv2.c.LV2_PATCH__property,
        lv2.c.LV2_PATCH__value,
        PEAKS__PeakUpdate,
        PEAKS__magnitudes,
        PEAKS__offset,
        PEAKS__total,
        EG_SAMPLER__applySample,
        EG_SAMPLER__freeSample,
        EG_SAMPLER__sample,
        EG_SAMPLER__play,
    };

    const uri_ = std.mem.span(uri);
    std.debug.print("_map() : {s:<45} ", .{uri_});

    for (_uris, 0..) |uu, k| {
        if (std.mem.eql(u8, uu, uri_)) {
            std.debug.print(" {d}\n", .{k});
            return @intCast(k);
        }
    }

    return 0;
}

// For debugging
pub fn print_buff(src: std.builtin.SourceLocation, buff : []u8) void {
    std.debug.print("\n{s}: {d} - buffer length: {d}\n", .{src.file, src.line, buff.len});
    var i : usize = 0;
    while (i<buff.len) : (i+=8) {
        var j : usize = 0;
        std.debug.print("{d:>4} {*} ", .{i, &buff[i]});
        while (j<8) : (j+=1) {
            if (j == 4) std.debug.print("  ", .{});
            const b = buff[i+j];
            if (b == 0) { std.debug.print("  . ", .{}); }
            else { std.debug.print("{d:>3} ", .{b}); }
        }
        std.debug.print("| ", .{});
        j = 0;
        while (j<8) : (j+=1) {
            if (j == 4) std.debug.print(" ", .{});
            const b = buff[i+j];
            if (b == 0) { std.debug.print(".. ", .{}); }
            else { std.debug.print("{x:02} ", .{b}); }
        }
        std.debug.print("| ", .{});
        j = 0;
        while (j<8) : (j+=1) {
            if (j == 4) std.debug.print(" ", .{});
            const b = buff[i+j];
            if (b < 32) { std.debug.print(".", .{}); }
            else {std.debug.print("{c}", .{b});}
        }
        std.debug.print("\n", .{});
    }
}

const AppURIs = struct {
    patch_Get          :  lv2.c.LV2_URID,
    patch_Set          :  lv2.c.LV2_URID,
    patch_property     :  lv2.c.LV2_URID,
    patch_value        :  lv2.c.LV2_URID,
    atom_eventTransfer :  lv2.c.LV2_URID,
    eg_sample          :  lv2.c.LV2_URID,
    eg_play            :  lv2.c.LV2_URID,
    pub fn map(self: *AppURIs, map_: *const lv2.urid.URIDMap) void {
        self.patch_Get          = map_.map(lv2.c.LV2_PATCH__Get);
        self.patch_Set          = map_.map(lv2.c.LV2_PATCH__Set);
        self.patch_property     = map_.map(lv2.c.LV2_PATCH__property);
        self.patch_value        = map_.map(lv2.c.LV2_PATCH__value);
        self.atom_eventTransfer = map_.map(lv2.c.LV2_ATOM__eventTransfer);
        self.eg_sample          = map_.map(EG_SAMPLER__sample);
        self.eg_play            = map_.map(EG_SAMPLER__play);

        inline for (std.meta.fields(@This())) |field| {
            const v = @field(self, field.name);
            std.debug.print("AppURIs {s:<25} {d:>3} x{x:02}\n", .{field.name, v, v});
        }

    }
};

pub fn main() void {
    var map = lv2.urid.URIDMap{.handle = null, .map_ = _map};
    var forge : lv2.atom.forge.AtomForge = undefined;
    const forge_buffer_len = 96;
    var forge_buffer : [forge_buffer_len]u8 = undefined;

    forge.init(&map);
    var uris : AppURIs = undefined;
    uris.map(&map);

    const str : []const u8 = "/this/is/a/path/that continues";

    {
        // a path
        std.debug.print("\n\n str {s} {}\n", .{str, str.len});
        @memset(&forge_buffer, 0);
        forge.setBuffer(@ptrCast(&forge_buffer), forge_buffer_len);
        _ = forge.writePath(@constCast(str));
        print_buff(@src(), @ptrCast(&forge_buffer));
        std.debug.print("\n\n", .{});
    }

    {
        std.debug.print("a patch_Get\n", .{});
        @memset(&forge_buffer, 0);
        forge.setBuffer(@ptrCast(&forge_buffer), forge_buffer_len);
        var frame : lv2.atom.forge.AtomForgeFrame = std.mem.zeroes(lv2.atom.forge.AtomForgeFrame);
        _ = forge.writeObject(&frame, 0, uris.patch_Get);
        _ = forge.pop(&frame);
        print_buff(@src(), @ptrCast(&forge_buffer));
        std.debug.print("\n\n", .{});
    }

    {
        std.debug.print("a patch_Set\n", .{});
        @memset(&forge_buffer, 0);
        forge.setBuffer(@ptrCast(&forge_buffer), forge_buffer_len);
        var frame : lv2.atom.forge.AtomForgeFrame = std.mem.zeroes(lv2.atom.forge.AtomForgeFrame);
        const msg_ref = forge.writeObject(&frame, 0, uris.patch_Set);
        _ = forge.writeKey(uris.patch_property);
        _ = forge.writeAtomURID(uris.eg_sample);
        _ = forge.writeKey(uris.patch_value);
        _ = forge.writePath(@constCast(str));
        _ = forge.pop(&frame);
        print_buff(@src(), @ptrCast(&forge_buffer));
        const msg = forge.deref(msg_ref);
        const msg_size = lv2.atom.total_size(forge.deref(msg_ref));
        std.debug.print("msg_size {d}\n", .{msg_size});
        //controller.write(0, @intCast(msg_size), uris.atom_eventTransfer, msg);


        // read the message -- write a string :D
        var sample: lv2.atom.AtomPath(128) = undefined;
        std.debug.print("sample.body.len {}\n", .{sample.body.len});
        const obj : *lv2.atom.AtomObject = @alignCast(@ptrCast(@constCast(msg)));
        var pstr: ?*lv2.atom.AtomStringPointer = null;
        obj.query(&[_]lv2.atom.AtomObjectQuery{.{ .key = uris.patch_value, .value = @ptrCast(&pstr) }});
        if (pstr) |p| {
            if (sample.body.len > p.length()) {
                p.copy(&sample);
                const s = p.toSlice();
                std.debug.print("AtomStringPointer size {} kind {} slice len {} = {s}\n", .{p.atom.size, p.atom.kind, s.len, s});
                const smpl_ : [*]const u8 = @ptrCast(&sample.atom);
                const smpl : []const u8 = smpl_[0..128];
                print_buff(@src(), @ptrCast(@constCast(smpl)));
            }
        }
    }

    {
        // a play message
        @memset(&forge_buffer, 0);
        forge.setBuffer(@ptrCast(&forge_buffer), forge_buffer_len);
        _ = forge.writeAtom(0, uris.eg_play);
        print_buff(@src(), @ptrCast(&forge_buffer));
        std.debug.print("\n\n", .{});
    }

}
