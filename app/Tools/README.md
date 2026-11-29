# Tools

`d3d11probe.c` is the small Windows program behind `Decanter --graphics-test`. It creates a
Direct3D 11 device, draws offscreen with real shaders, reads the pixels back and prints which
graphics layer answered.

The compiled program is embedded in `Sources/DecanterCore/GraphicsProbeData.swift`. To rebuild it
(any compiler that targets Windows works; this uses Zig):

```sh
zig cc -target x86_64-windows-gnu -Os -s -o d3d11probe64.exe d3d11probe.c -ld3d11 -ldxgi -lole32
./embed-probe.sh d3d11probe64.exe
```
