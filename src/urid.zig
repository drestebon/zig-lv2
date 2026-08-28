const c = @import("c.zig").headers;
const atom_debug = @import("atom/debug.zig");
const builtin = @import("builtin");

pub const URID = u32;

pub const MapHandle = ?*anyopaque;
pub const UnmapHandle = ?*anyopaque;

pub const URIDMap = extern struct {
    const Self = @This();

    handle: MapHandle,
    map_: ?*const fn (MapHandle, [*c]const u8) callconv(.c) URID,

    pub fn fromData(data: *anyopaque) *Self {
        return @ptrCast(@alignCast(data));
    }

    pub fn toURI() []const u8 {
        return "http://lv2plug.in/ns/ext/urid#map";
    }

    pub fn map(self: Self, uri: []const u8) u32 {
        const id = self.map_.?(self.handle, @ptrCast(uri));
        if (builtin.mode == .Debug) { // Store URI map
            atom_debug.UriCollector.append(.{.uid=id, .txt=@constCast(uri)}) catch { @trap(); };
        }
        return id;
    }
};

pub const URIDUnmap = extern struct {
    const Self = @This();

    handle: UnmapHandle,
    unmap_: ?*fn (UnmapHandle, URID) callconv(.c) [*c]const u8,

    pub fn fromData(data: *anyopaque) *Self {
        return @ptrCast(@alignCast(data));
    }

    pub fn toURI() []const u8 {
        return "http://lv2plug.in/ns/ext/urid#unmap";
    }

    pub fn unmap(self: Self, mapped: u32) []const u8 {
        return self.unmap_.?(self.handle, mapped);
    }
};
