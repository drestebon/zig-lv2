const std = @import("std");
const lv2 = @import("lv2");

pub const EG_SAMPLER_URI = "http://augustera.me/sampler";
const EG_SAMPLER__applySample = EG_SAMPLER_URI ++ "#applySample";
const EG_SAMPLER__freeSample = EG_SAMPLER_URI ++ "#freeSample";
const EG_SAMPLER__sample = EG_SAMPLER_URI ++ "#sample";
const EG_SAMPLER__play = EG_SAMPLER_URI ++ "#play";
pub const EG_SAMPLER__ui = EG_SAMPLER_URI ++ "#ui";
const EG_SAMPLER__gain = EG_SAMPLER_URI ++ "#gain";

pub const SamplerURIs = struct {
    atom_Float         :  lv2.c.LV2_URID,
    atom_Path          :  lv2.c.LV2_URID,
    atom_Resource      :  lv2.c.LV2_URID,
    atom_Sequence      :  lv2.c.LV2_URID,
    atom_URID          :  lv2.c.LV2_URID,
    atom_eventTransfer :  lv2.c.LV2_URID,
    eg_applySample     :  lv2.c.LV2_URID,
    eg_freeSample      :  lv2.c.LV2_URID,
    eg_sample          :  lv2.c.LV2_URID,
    eg_play            :  lv2.c.LV2_URID,
    eg_gain            :  lv2.c.LV2_URID,
    midi_Event         :  lv2.c.LV2_URID,
    patch_Get          :  lv2.c.LV2_URID,
    patch_Set          :  lv2.c.LV2_URID,
    patch_accept       :  lv2.c.LV2_URID,
    patch_property     :  lv2.c.LV2_URID,
    patch_value        :  lv2.c.LV2_URID,

    pub fn map(self: *SamplerURIs, map_: *const lv2.urid.URIDMap) void {
        self.atom_Float         = map_.map(lv2.c.LV2_ATOM__Float);
        self.atom_Path          = map_.map(lv2.c.LV2_ATOM__Path);
        self.atom_Resource      = map_.map(lv2.c.LV2_ATOM__Resource);
        self.atom_Sequence      = map_.map(lv2.c.LV2_ATOM__Sequence);
        self.atom_URID          = map_.map(lv2.c.LV2_ATOM__URID);
        self.atom_eventTransfer = map_.map(lv2.c.LV2_ATOM__eventTransfer);
        self.eg_applySample     = map_.map(EG_SAMPLER__applySample);
        self.eg_freeSample      = map_.map(EG_SAMPLER__freeSample);
        self.eg_sample          = map_.map(EG_SAMPLER__sample);
        self.eg_play            = map_.map(EG_SAMPLER__play);
        self.eg_gain            = map_.map(EG_SAMPLER__gain);
        self.midi_Event         = map_.map(lv2.c.LV2_MIDI__MidiEvent);
        self.patch_Get          = map_.map(lv2.c.LV2_PATCH__Get);
        self.patch_Set          = map_.map(lv2.c.LV2_PATCH__Set);
        self.patch_accept       = map_.map(lv2.c.LV2_PATCH__accept);
        self.patch_property     = map_.map(lv2.c.LV2_PATCH__property);
        self.patch_value        = map_.map(lv2.c.LV2_PATCH__value);

        //inline for (std.meta.fields(@This())) |field| {
            //const v = @field(self, field.name);
            //std.debug.print("SamplerURIs {s:<25} {d:>3} x{x:02}\n", .{field.name, v, v});
        //}
    }
};

pub fn write_set_gain(forge: *lv2.atom.forge.AtomForge, uris: *SamplerURIs, gain: f32) lv2.atom.forge.AtomForgeRef {
    var frame : lv2.atom.forge.AtomForgeFrame = std.mem.zeroes(lv2.atom.forge.AtomForgeFrame);
    const msg_ref = forge.writeObject(&frame, 0, uris.patch_Set);
    _ = forge.writeKey(uris.patch_property);
    _ = forge.writeAtomURID(uris.eg_gain);
    _ = forge.writeKey(uris.patch_value);
    _ = forge.writeAtomFloat(gain);
    _ = forge.pop(&frame);
    return msg_ref;
}

pub fn write_set_file(forge: *lv2.atom.forge.AtomForge, uris: *SamplerURIs, path: []u8) lv2.atom.forge.AtomForgeRef {
    var frame : lv2.atom.forge.AtomForgeFrame = std.mem.zeroes(lv2.atom.forge.AtomForgeFrame);
    const msg_ref = forge.writeObject(&frame, 0, uris.patch_Set);
    _ = forge.writeKey(uris.patch_property);
    _ = forge.writeAtomURID(uris.eg_sample);
    _ = forge.writeKey(uris.patch_value);
    _ = forge.writePath(path);
    _ = forge.pop(&frame);
    return msg_ref;
}

