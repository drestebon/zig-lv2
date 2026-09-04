# sampler

Build the sampler out of the `zig-lv2` tree using the `build.zig` provided.

First fetch the dependencies:

```bash
zig fetch --save git+https://github.com/david-vanderson/dvui?ref=zig16-dev
zig fetch --save git+https://github.com/estebon2666/zig-lv2
```

and build:

```bash
zig build
```
