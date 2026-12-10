# Native Iceman source

The mobile static library uses RRG/proxmark3 commit `256f30f0fa7cb2fe84588f3d7ceb5eb3571a3363`, the current Mac PM5 Development source, not the older r11 bundled Mac client. Its Git description is `v4.23346-93-g256f30f0f-suspect`. `CAPABILITIES_VERSION` is **13**, defined in `Upstream/include/pm3_cmd.h`; the upstream capabilities response exchanges that integer during `TestProxmark`. Git/source revision and capabilities revision are separate fields.

Source was copied from the existing verified local official RRG cache without changing that checkout. `upstream-hashes.json` records 1,427 original tracked file hashes. `mobile-adaptations.patch` and `adapted-files.json` identify the mobile adaptations. `vendored-hashes.json` records all 1,433 finished vendor files, including generated mobile version evidence and the added compression helpers. Run `python3 verify_vendor.py` to verify the finished tree.

The project compiles 340 C/C++ translation units, including the adapter. `sources.py` derives the upstream source lists from the retained Makefiles. Dispatcher, command parsers, Proxmark framing, capabilities negotiation, crypto and command handlers remain upstream implementations. The Swift app does not invent replacement device commands.

## Adaptations

- `NativeClient.c` replaces desktop UART with a synchronized incoming FIFO and Swift byte-send callback. One serial execution queue owns upstream global state. BLE and TCP share this engine.
- Upstream output goes to the Swift stream callback. Keyboard cancellation checks the explicit cancellation flag, never stdin EOF. Stop sends upstream `CMD_BREAK_LOOP` without closing the transport.
- Failed library connection returns an error instead of exiting the iOS process. Cancellation is checked during upstream response waits and before dispatch.
- Desktop shell execution is removed. Desktop serial implementations and Qt/AppKit GUI code are excluded. Lua OS shell execution is disabled; desktop scripts, relay and MQTT session commands are blocked by the mobile command gate.
- Hardnested uses the upstream scalar implementation; desktop SIMD dispatch is disabled. The crypto implementation is retained.
- Runtime resources live under `Iceman/` in the bundle. Writable client output paths point into the mobile sandbox. The generated `version_pm3.c` records mobile build identity without inventing an ARM firmware checksum.
- Compression uses the complete official [LZ4 v1.9.3 library](https://github.com/lz4/lz4/releases/tag/v1.9.3). RRG's trimmed core omits functions required by standard frame helpers, so the complete same-version dependency is vendored. Exact file URLs/hashes are in `lz4-source.json`. Native compression/decompression is regression-tested.

Upstream licenses and attribution remain in `Upstream/LICENSE.txt`, `Upstream/AUTHORS.md`, dependency license files and original source headers. No adjacent upstream checkout was edited.

## Per-command review

The Mac human help catalog remains pinned to source `dc0110c29d320e04b37ea436ee2924901407ae72` / r11. `review_commands.py` compares current command handlers, same-file helper dependencies, canonical dispatch and shared parsing against that review evidence. `NativeCommandReview.json` binds the resulting 930 unchanged reviewed commands to the current r13 source and the exact catalog SHA-256. Changed, new or unresolved commands remain Unknown and cannot run with Read-Only On. A namespace does not authorize its children, and help prose never authorizes execution.

This conservative source comparison is not a proof of every possible upstream side effect. New current-build commands do not yet have catalog help entries. The mobile project does not promote the whole client to reviewed merely because it compiles.
