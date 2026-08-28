// TODO: all the ext_lv2 calls do very simple pointer arithmetic, which might be
//       more efficient if ported to zig (the original is all inlined functions in header files)
//       the zig version below calls into c code for to do that :(

const c = @import("../c.zig").headers;
const std = @import("std");
const urid = @import("../urid.zig");
pub const forge = @import("forge.zig");

pub const debug = @import("./debug.zig");

pub const Atom = extern struct {
    const Self = @This();

    size: urid.URID,
    kind: urid.URID
};

pub const AtomObjectBody = extern struct {
    id: urid.URID,
    kind: urid.URID
};

pub const AtomPropertyBody = extern struct {
    const Self = @This();

    key: urid.URID,
    context: urid.URID,
    value: Atom,

    pub fn init(event: *AtomPropertyBody) *Self {
        return @ptrCast(event);
    }
};

pub const AtomObjectQuery = struct {
    key: urid.URID,
    value: *?*Atom
};

pub const AtomObject = extern struct {
    const Self = @This();

    atom: Atom,
    body: AtomObjectBody,

    pub fn iterator(self: *Self) AtomObjectIterator {
        return AtomObjectIterator.init(@ptrCast(self));
    }

    pub fn query(self: *Self, queries: [] const AtomObjectQuery) void {
        var it = self.iterator();
        while (it.next()) |prop| {
            for (queries) |q| {
                if (prop.key == q.key and q.value.* == null) {
                    q.value.* = &prop.value;
                    break;
                }
            }
        }
    }
};

fn _atom_object_next(i: *AtomPropertyBody) *AtomPropertyBody {
    const i_ : [*]u8 = @ptrCast(@alignCast(i));
    const value : *u8 = &i_[2*@sizeOf(u32)];
    const value_atm : *Atom = @ptrCast(@alignCast(value));
    return @ptrCast(@alignCast(i_ + c.lv2_atom_pad_size(@sizeOf(AtomPropertyBody) + value_atm.size)));
}

fn _atom_object_begin(body: *AtomObjectBody) *AtomPropertyBody {
    const bod : [*]AtomObjectBody = @ptrCast(body);
    return @ptrCast(&bod[1]);
}

fn _atom_object_is_end(body: *AtomObjectBody, size: usize, i: *AtomPropertyBody) bool {
    return @intFromPtr(i) >= @intFromPtr(body)+size;
}

pub const AtomObjectIterator = struct {
    const Self = @This();

    object: *AtomObject,
    last: ?*AtomPropertyBody,

    pub fn init(object: *AtomObject) Self {
        return Self{
            .object = object,
            .last = null
        };
    }

    pub fn next(self: *Self) ?*AtomPropertyBody {
        self.last = if (self.last) |last| _atom_object_next(last) else _atom_object_begin(&self.object.body);
        if (self.last) |last| if (_atom_object_is_end(&self.object.body, self.object.atom.size, last)) return null;
        return if (self.last) |l| AtomPropertyBody.init(l) else null;
    }
};

pub const AtomEventTime = extern union {
    frames: i64,
    beats: f64,
};

pub const AtomEvent = extern struct {
    const Self = @This();

    time: AtomEventTime,
    body: Atom,

    pub fn init(event: *c.LV2_Atom_Event) *Self {
        return @ptrCast(event);
    }

    pub fn getDataAs(self: *Self, comptime T: type) T {
        return @ptrFromInt(@intFromPtr(self) + @sizeOf(Self));
    }

    pub fn toAtomObject(self: *Self) *AtomObject {
        return @ptrCast(&self.body);
    }
};

pub const AtomSequenceBody = extern struct {
    /// URID of unit of event time stamps
    unit: urid.URID,
    /// Currently unused
    pad: u32,
};

pub const AtomSequence = extern struct {
    const Self = @This();

    atom: Atom,
    body: AtomSequenceBody,

    pub fn iterator(self: *Self) AtomSequenceIterator {
        return AtomSequenceIterator.init(@ptrCast(self));
    }

    pub fn clear(self: *Self) void {
        self.atom.size = @sizeOf(AtomSequenceBody);
    }

    pub fn appendEvent(self: *Self, out_size: u32, event: *AtomEvent) !*AtomEvent {
        const maybe_appended_event = self.appendEventInternal(out_size, event);
        return if (maybe_appended_event) |appended_event| AtomEvent.init(@ptrCast(appended_event)) else error.AppendError;
    }

    fn appendEventInternal(self: *Self, capacity: u32, event: *AtomEvent) ?*AtomEvent {
        const _total_size : u32 = @sizeOf(AtomEvent) + event.*.body.size;
        if (capacity  - self.*.atom.size < _total_size) { return null; }
        const e = self.end();
        const ep : [*]u8 = @ptrCast(e);
        const dst : []u8 = ep[0.._total_size];
        const src : [*]u8 = @ptrCast(event);
        @memcpy(dst, src);
        const psize = pad_size(_total_size);
        const zdst = ep[_total_size..psize];
        @memset(zdst, 0);
        self.*.atom.size += psize;
        return e;
    }

    pub fn toBuffer(self: *Self) [*c]u8 {
        return @ptrCast(self);
    }

    // Get an iterator pointing to the end of a Sequence body.
    // static inline LV2_Atom_Event* lv2_atom_sequence_end(const LV2_Atom_Sequence_Body* body, uint32_t size)
    fn end(self: *Self) *AtomEvent {
        const b : [*]u8 = @ptrCast(&self.*.body);
        const p  = pad_size(self.*.atom.size);
        return @ptrCast(@alignCast(&b[p]));
    }
};

// TODO: there is some c and extern type mixing here
fn _atom_sequence_next(i: [*c]const c.LV2_Atom_Event) [*c]c.LV2_Atom_Event {
    const off = @sizeOf(AtomEvent) + pad_size(i.*.body.size);
    const ip: [*] u8 = @ptrCast(@alignCast(@constCast(i)));
    return @ptrCast(@alignCast(&ip[off]));
}

fn _atom_sequence_is_end(body: [*c]const c.LV2_Atom_Sequence_Body, size: u32, i: [*c]const c.LV2_Atom_Event) bool {
    return @intFromPtr(i) >= @intFromPtr(body) + size;
}

pub const AtomSequenceIterator = struct {
    const Self = @This();

    seq: *c.LV2_Atom_Sequence,
    last: ?*c.LV2_Atom_Event,

    pub fn init(seq: *c.LV2_Atom_Sequence) Self {
        return Self{
            .seq = seq,
            .last = null
        };
    }

    pub fn next(self: *Self) ?*AtomEvent {
        self.last = if (self.last) |last| _atom_sequence_next(last) else self.begin();
        if (_atom_sequence_is_end(&self.seq.body, self.seq.atom.size, self.last)) return null;
        return if (self.last) |l| AtomEvent.init(l) else null;
    }

    fn begin(self: *Self) [*c]c.LV2_Atom_Event {
        const body : [*c]const c.LV2_Atom_Sequence_Body = @ptrCast(&self.seq.body);
        return @ptrCast(@alignCast(@constCast(&body[1])));
    }
};

pub fn AtomOf(comptime T: type, atom_type: []const u8) type {
    return extern struct {
        pub const __atom_type = atom_type;

        atom: Atom,
        body: T
    };
}

pub const AtomInt = AtomOf(i32, c.LV2_ATOM__Int);
pub const AtomLong = AtomOf(i64, c.LV2_ATOM__Long);
pub const AtomFloat = AtomOf(f32, c.LV2_ATOM__Float);
pub const AtomDouble = AtomOf(f64, c.LV2_ATOM__Double);
pub const AtomBool = AtomOf(bool, c.LV2_ATOM__Bool);
pub const AtomURID = AtomOf(u32, c.LV2_ATOM__URID);

//pub const AtomString = AtomOf([*:0]const u8, c.LV2_ATOM__String);
//pub const AtomPath = AtomOf([*:0]const u8, c.LV2_ATOM__Path);

pub fn AtomString(comptime N: usize) type {
    return AtomOf([N:0]u8, c.LV2_ATOM__String);
}

// TODO: in forge.h, the comment reads: Write an atom:Path.  Note that `path` need not be NULL terminated.
pub fn AtomPath(comptime N: usize) type {
    return AtomOf([N:0]u8, c.LV2_ATOM__Path);
}

pub const AtomStringPointer = extern struct {
    atom: Atom,
    body: u8,

    pub fn toSlice(self: *@This()) []const u8 {
        const p : [*]const u8 = @ptrCast(&self.body);
        return p[0..self.atom.size];
    }

    pub fn length(self: *@This()) u32 {
        return self.atom.size;
    }

    pub fn copy(self: *@This(), dest_atom: *anyopaque) void {
        const size = total_size(&self.atom);
        var dst_ : [*]u8 = @ptrCast(dest_atom);
        const dst : []u8 = dst_[0..size];
        @memcpy(dst, @as([*]const u8, @ptrCast(self)));
        dst_[size] = 0;
    }
};


pub const AtomVectorBody = extern struct {
    child_size : u32, // size of each element
    child_type : u32, // type of each element
    // packed atom bodies follow here
};

pub const AtomVector = extern struct {
    atom : Atom,
    body : AtomVectorBody,
};

pub fn total_size(atom: *Atom) usize {
    return @sizeOf(Atom) + atom.size;
}

// size rounded up to 64 bit multiples
fn pad_size(size: u32) u32 {
    const m : u32 = 7;
    const im : u32 = ~m;
    return (size + 7) & im;
}

