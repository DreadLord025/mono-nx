# mono-nx

> **Fork of [exelix11/mono-nx](https://github.com/exelix11/mono-nx)** — an unofficial port of the Mono runtime to the
> Nintendo Switch homebrew toolchain (devkitA64 + libnx). It runs .NET 10 LTS applications and games (the default
> runtime line; the old .NET 9.0.23 line is legacy) through the Mono interpreter (`.dll`/`.exe` loaded at runtime) or
> compiles them ahead of time into static Mono AOT libraries.
>
> Original port, code, write-ups and releases: **exelix11** (MIT licensed, `exelix11/mono-nx` `master` @ `285b277`).
> All credit for the port belongs to the upstream author. This fork is a thin patch queue on top of that `master`
> (no upstream history was rewritten).

**Related repositories**

- [`DreadLord025/dotnet_runtime`](https://github.com/DreadLord025/dotnet_runtime) — fork of
  [exelix11/dotnet_runtime](https://github.com/exelix11/dotnet_runtime), the `libnx` branch of
  [dotnet/runtime](https://github.com/dotnet/runtime). The **default branch `libnx`** is now the **.NET 10 LTS** line:
  exelix11's port rebased onto upstream **`v10.0.16`**, with the fork README/FORK_NOTES on top; `libnx-net10` is an
  identical alias (tag `sdk-release-net10` → `3d5179750`). The old .NET 9.0.23 branch `libnx-v9.0.23` (tag
  `sdk-release-v9023`) is **retired** — branch deleted, source preserved at tag `sdk-release-v9023` (`4ccf7cb0d`). The
  runtime patches in `patches/runtime/` below apply to the legacy .NET 9 trees (`exelix11`'s `libnx` /
  `libnx-v9.0.23`); the `.NET 10` branch has its own build recipe inside it (`libnx-net10/`).
- [`DreadLord025/StardewMAPI-nx`](https://github.com/DreadLord025/StardewMAPI-nx) — the project these changes come
  from (offline Mono/LLVM AOT baker and launcher for a .NET game). See its `docs/FORKS.md` for the full fork list,
  `docs/research/dotnet10-status.md` for the .NET 10 build/validation status and `docs/research/mono-dotnet10-port.md`
  for the runtime port report.

---

## What this fork adds

Everything is on `master` (the fork's default branch). Each item is a separate commit, so any subset can be
cherry-picked or proposed upstream.

| Area | Files | Change | Why |
| --- | --- | --- | --- |
| Heap split | `native/shared/heap.c` | Constrained heaps (`size <= 2 GiB`: applet mode, hbmenu heap override, emulators) give the libnx/newlib side 2/3 and Mono 1/3. Full-memory heaps (~3.1 GiB, title takeover) keep the upstream 50/50 split. | Native device memory (Mesa/NVK, FAudio, SDL) is allocated from the newlib heap. With 50/50 a constrained heap leaves too little native memory and OpenGL/swapchain creation fails. |
| File log | `native/shared/io_util.c` | `io_stdio_to_file` sets the log stream to `_IONBF` (unbuffered). | `svcExitProcess`, `abort()` and `g_error()` do not flush stdio; a buffered log loses its last block on abnormal exit. |
| Debug output | `native/shared/io_util.c` | `io_debugf` no longer truncates at 512 bytes: messages that do not fit are formatted into a heap buffer and freed after printing. | Mono exception stack traces routinely exceed 512 bytes. |
| Dated log files | `native/shared/log_path.c`, `log_path.h`, `core.c` | `file_io_redirect` may contain `strftime` specifiers (e.g. `/mono/logs/mono-%Y%m%d-%H%M%S.log`). They are expanded once at start-up; a `-2`, `-3`, ... suffix is added if the same-second file already exists. A path without `%` keeps the old append behaviour. | Per-run launcher logs without external rotation. newlib's `strftime` only supports numeric specifiers, not `%F`/`%T`. |
| INI fixes | `native/shared/core.c` | `enable_debug_server` is parsed as a bool (`strcmp(value, "true") == 0`); `runtime_logging` is joined to the `else if` chain. | Upstream assigned the string pointer of `enable_debug_server` to a `bool` (any value, even `false`, enabled the debug server and leaked the string), and `runtime_logging` fell through to the unknown-key error path. |
| Release build + LLVM | `build_mono.sh`, `gather_sdk.sh`, `copy_sd_files.sh`, `native/interpreter/Makefile`, `native/aot/Makefile`, `native/aot/build_aot.sh`, `.github/workflows/build.yml`, `Dockerfile` | `CONFIGURATION=Debug` (default) or `CONFIGURATION=Release` is passed to every `build.sh` invocation (`-c`) and selects the matching `artifacts/.../Debug` or `.../Release` inputs everywhere. Release SDK/demo files are staged with a `-release` suffix (`sdk_build-release/`, `mono-nx-sdk-linux-x64-release.zip`) so both configurations can coexist. `LLVM=1` builds the host `mono-aot-cross` with LLVM 19 (`MonoAOTEnableLLVM=true`, `Compiler=clang-19`); `gather_sdk.sh` then stages `opt`, `llc`, `libc++.so.1`, `libc++abi.so.1` next to it and checks `LLVM: yes` in `mono-aot-cross --version`. The workflow has `configuration` and `llvm` inputs; the Dockerfile installs `clang-19`, `lld-19`, `llvm` (`llvm-ar`). | Build the runtime, BCL/framework, ILLink and the host AOT compiler in Release (NDEBUG, optimized managed IL, smaller framework DLLs) and optionally with LLVM AOT support, without editing paths by hand. |
| .NET 10 SDK packaging | `gather_sdk.sh` | The target framework is auto-detected from the `dotnet_runtime` build output (`net10.0` when `artifacts/bin/runtime/net10.0-libnx-$CONFIGURATION-arm64` exists, otherwise `net9.0`; override with `SDK_TFM=net9.0|net10.0`). For `net10.0`, `gather_sdk.sh` also packs the shared ILLink inputs `src/libraries/System.Private.CoreLib/src/ILLink/ILLink.Descriptors.Shared.xml` and `ILLink.LinkAttributes.Shared.xml` alongside `src/mono/System.Private.CoreLib/src/ILLink/ILLink.Descriptors.xml` (the legacy `ILLink.LinkAttributes.xml` no longer exists in .NET 10). | Package a .NET 10 LTS SDK from the default `dotnet_runtime` branch; the first published `sdk-release-net10` archive predates this fix and lacks the two shared XMLs. |
| Runtime patches | `patches/runtime/0001..0004` | Applied automatically by `build_mono.sh` (0001 when `CONFIGURATION=Release`, 0002–0004 always; idempotent, skipped when already applied or already committed in the checkout, as on the legacy `libnx-v9.0.23` branch). | 0001 (`terrabuilder-nx`): `System.Net.Sockets` only references `System.Console` in Debug, so `SocketAsyncEngine.Libnx.cs` must guard its logging with `#if DEBUG` or Release builds fail. 0002: `mono-log-libnx.c` used `%F %T`, which newlib's `strftime` prints literally. 0003 (`terrabuilder-nx` coop managed allocator): disable `MANAGED_ALLOCATOR_CAN_USE_CRITICAL_REGION` under cooperative suspend and emit a store-store barrier (`dmb ishst`) in the LLVM managed-alloc wrapper. 0004 (`terrabuilder-nx` AOT ALC resolve): resolve module assembly references in the ALC that loaded the assembly, not the ambient ALC (reverted on the .NET 10 line). |
| Docs | `README.md`, `notes/*` | Fork README, `notes/build.md`, `notes/launcher.md`, refreshed `notes/aot.md`, `notes/interpreter.md`, `notes/testing.md`, config comments. | Document the fork changes, the launcher/SDK architecture and the current build flow; the upstream README and AOT notes were out of date. |

### Release SDK `sdk-release-net10` — .NET 10 LTS (current, primary)

A prebuilt **.NET 10 LTS Release + LLVM** SDK is attached to the GitHub release
[`DreadLord025/mono-nx` `sdk-release-net10`](https://github.com/DreadLord025/mono-nx/releases/tag/sdk-release-net10):

- Assets: `mono-nx-sdk-net10-linux-x64-release.tar.gz` (127,659,627 B, SHA-256
  `b38c0abfaf1c79211c74188ccee32bc3ba4596a8c949c25c44c10c1257f24830`) and `SHA256SUMS`.
- Source: [`DreadLord025/dotnet_runtime`](https://github.com/DreadLord025/dotnet_runtime) branch `libnx-net10` @
  `3d5179750` (annotated tag `sdk-release-net10`; the fork's default `libnx` branch now carries the same tree plus the
  updated fork docs). The libnx port rebased onto upstream **.NET 10 `v10.0.16`** (`e90aefe1c`): merge of the
  9.0.3-era port, 7 terrabuilder-nx runtime fixes, cooperative-suspend allocator + `strftime` fixes, .NET 10
  portability/build/boot fixes (`System.Net.Sockets` 10.0 changes, minipal host/target split, `mono.proj`
  libclang/offsets, ILLink XML layout, `assembly.c` `assemblies_path` fallback for the early AOT dependency load).
  This tarball was built with the `libnx-net10/` recipe inside that branch (Docker + `clang-19 lld-19
  libclang-19-dev llvm-19` + .NET SDK 10.0.115). New SDK archives can also be produced from the default branch with
  `mono-nx` `build_mono.sh` + `gather_sdk.sh` (which now auto-detects `net10.0` and packs the three ILLink XMLs).
- Contents: rel-3 layout with `net10.0` / `Release` paths — ICU 77.1, `System.Private.CoreLib.dll` (4,983,296 B) +
  Mono headers, 171 framework DLLs (16,640,512 B), `Mono.Linker/Release/net10.0/illink.dll`, native static libs
  (including separate `libbrotlienc.a`, `libbrotlidec.a`, `libbrotlicommon.a`, `libz.a`), `libmonosgen-2.0.a`
  (50,941,294 B) and `linux.x64.Release/cross/linux-x64/libnx-arm64/` with LLVM-enabled `mono-aot-cross`
  (Mono 10.0.16.0, `LLVM: yes(1900)`), `opt` + `llc` (LLVM 19.1), `libc++`.
- Validation (details in `StardewMAPI-nx` `docs/research/mono-dotnet10-port.md` and `dotnet10-status.md`):
  - SDK level: `net10.0` hello NRO (56,337,892 B) boots in NeXium 0.1.0 and prints `Runtime: 10.0.16`; the existing
    `patch-bcl` applies to the .NET 10 Release `System.Private.Xml.dll` (`Applied, verified=True`); LLVM
    `--aot=llvm` compiles `hello.dll` (`Compiled: 1320/1320`, object `.text` −44.5 % vs plain).
  - Full game + SMAPI + mods **in Docker**: the production mod configuration
    (`stage_aot.sh --extra-library-trim --aot-dedup --llvm` → `stage_link.sh`) completes on .NET 10 — 84 trimmed
    DLLs (17,505,792 B), 207 warnings / **0 ILLink errors**, 85 AOT modules (84 + dedup container),
    149,252/150,060 methods, AOT `.text` 61,149,648 B, `stage_link` CALL26 status `ok`, **NRO 147,102,828 B**,
    CALL26 headroom **61,247,512 B ≈ 58.4 MiB** of 128 MiB (net9 production: NRO 145,237,472 B, 59.5 MiB).
    Hello fixture with the repo scripts: NRO 58,987,996 B, boots in NeXium (`DEDUP_HELLO_OK checksum=5410`).
  - **Not yet validated:** NeXium boot of the full-game NRO on .NET 10 (only the .NET 10 hello NRO was booted),
    real Switch hardware (SMAPI startup, save load/save, mods, sockets, FPS), interpreter/JIT, ILLink Release on game
    roots, custom-ALC (`mono-aot-alc-resolve` is reverted on the .NET 10 line). The standard "extras rooted" mod config
    (without `--extra-library-trim`) fails at the same `SMAPI.Toolkit.dll`/Markdig module on both net9 and net10
    (pre-existing; use `--extra-library-trim` or ship `Markdig.dll`).
- **Published tarball gap:** the `sdk-release-net10` tarball predates the `gather_sdk.sh` fix and does not contain
  `src/libraries/System.Private.CoreLib/src/ILLink/ILLink.Descriptors.Shared.xml` or
  `ILLink.LinkAttributes.Shared.xml`; consumers use the vendored copies in `StardewMAPI-nx`
  `scripts/aot-trim/dotnet10-illink/` (SHA-256 `33d78208…` / `93b91dc1…`). The tarball was not rebuilt/replaced;
  archives built with the updated `gather_sdk.sh` include them.

### Legacy Release SDK `sdk-release-v9023` — .NET 9.0.23 (retired, release removed)

> **Retired on 2026-12-22.** .NET 9 is out of support (2026-11-10). The `sdk-release-v9023` GitHub release and tag
> were removed from this repository and the `libnx-v9.0.23` source branch was deleted from `DreadLord025/dotnet_runtime`
> (source preserved there at tag `sdk-release-v9023`, `4ccf7cb0d`). The notes below are kept as the historical record.

- Historical assets: `mono-nx-sdk-linux-x64-release.zip` (119,094,436 B, SHA-256
  `e195962ae57bb8e2f69b272b33805430e3a9b691d1f56948681d1ef60553ca26`), `SHA256SUMS`,
  `mono-nx-sdk-linux-x64-release.files.sha256` (492 files). Contents: rel-3 layout with `Release` paths — ICU 77.1,
  `System.Private.CoreLib.dll` + Mono headers, 168 framework DLLs (net9.0), `Mono.Linker/Release/net9.0`, native
  static libs, Release `libmonosgen-2.0.a` (v9.0.23), zlib, and `mono-aot-cross` (Mono 9.0.23.0, **LLVM: yes(1900)**),
  `opt` + `llc` (LLVM 19.1.0), `libc++.so.1`, `libc++abi.so.1`.
- Historical validation (`StardewMAPI-nx` `docs/research/mono-sdk-release.md`): drop-in for `stage_aot.sh`; hello
  NRO 61,465,060 → 55,476,196 B (−9.74 %), ELF `.text` −13.3 %, AOT objects −21.0 %; validated on real Switch V2
  with the 82-module Stardew Valley 1.6.15 + SMAPI 4.5.2 LLVM AOT + Mono AOT dedup build (AOT `.text` 60.2 MB vs
  102.4 MB, NRO 144.7 MB vs 202.1 MB, CALL26 headroom 62.5 MiB vs 20.8 MiB, first load 15 s / reload 10.5 s / save
  ~0.7 s, 60 FPS in farm vegetation).

The upstream `managed/` demo programs, `notes/writeup*.md` (historical porting write-ups by exelix11), the DL shims
and the SD-card layout are unchanged apart from the documentation notes listed above.

---

## Compatibility and migration notes

- **Drop-in for upstream `master`.** No public API or file layout changed; existing `config.ini` files keep working.
- **Default runtime line is .NET 10 LTS.** The `DreadLord025/dotnet_runtime` default branch `libnx` is now the .NET 10
  (`v10.0.16`) tree; `sdk-release-net10` is the primary prebuilt SDK. The .NET 9.0.23 line (`libnx-v9.0.23`),
  its release and its toolchain image are retired. `gather_sdk.sh` auto-detects the SDK target framework
  (`SDK_TFM` overrides) and works for both `net10.0` and legacy `net9.0` checkouts.
- **`enable_debug_server`**: now really only enables the debug server for the literal value `true` (previously any
  value did). Only matters if you relied on the bug.
- **`file_io_redirect`**: paths containing `%` are now treated as `strftime` templates and expanded at start-up.
  Existing fixed paths (no `%`) are opened in append mode exactly as before. Unbuffered logging writes each
  `printf` immediately, which is slightly slower but never loses the log tail.
- **Heap split**: only changes behaviour on heaps `<= 2 GiB`. Applet mode / emulators get 2/3 native + 1/3 managed;
  full-memory title takeover keeps 50/50. If a managed-only applet workload needs more Mono heap, override the heap
  size (hbmenu heap override) or patch `heap.c`.
- **Release builds** stage their SDK as `sdk_build-release/` and `mono-nx-sdk-linux-x64-release.zip`; `make` and
  `build_aot.sh` pick the configuration from the `CONFIGURATION` environment variable (default `Debug`).
- **Runtime patches** are applied to the `dotnet_runtime` checkout (default `./dotnet_runtime`, created by
  `git clone --depth=1 -b libnx https://github.com/exelix11/dotnet_runtime.git`, or branch `libnx` from
  `DreadLord025/dotnet_runtime`). Re-running `build_mono.sh` is safe: patches already applied (or already committed in
  the checkout) are detected and skipped. They are unchanged for the legacy .NET 9 line; the .NET 10 branch already
  carries its fixes (including the reverted 0004) and its own recipe.

---

## Repository layout

| Path | Contents |
| --- | --- |
| `native/shared/` | Launcher core shared by interpreter and AOT binaries: INI config, heap split, stdio redirection (svc/UDP/file), dated log paths, ICU loading, debug output, DL shims for statically linked libraries, bundled `third_party/` (inih INI parser, cimgui). |
| `native/interpreter/` | `mono_nx.nro`: loads and runs a `.dll`/`.exe` on the Mono interpreter. |
| `native/aot/` | AOT example host (`main.c` + `build_aot.sh` + `aot.md` flow), links Mono AOT objects into a standalone NRO. |
| `managed/` | C# demo programs (legacy `net9.0` projects: `pad_input`, `example`, `explorer_demo`, `test_runner`). |
| `icu/` | libicu build script and patch for libnx. |
| `patches/runtime/` | Patches for the legacy `dotnet_runtime` .NET 9 `libnx` trees (see above). |
| `notes/` | Technical notes: `launcher.md`, `build.md`, `aot.md`, `interpreter.md`, `testing.md`, and the upstream write-ups `writeup.md` / `writeup-part2.md`. |
| `build_mono.sh`, `gather_sdk.sh`, `copy_sd_files.sh`, `env.sh`, `github_actions_build.sh`, `Dockerfile`, `.github/workflows/build.yml` | Build, SDK packaging and SD-card assembly scripts. |
| `sd_files/` | Files shipped on the SD card: `mono/config.ini` template, file-association config, icons. |

---

## How it works

### Runtime architecture

- **Mono is statically linked** into the interpreter NRO and into every AOT NRO. There is no dynamic library loading:
  P/Invokes are resolved either through the static dispatch tables in `native/shared/dl_shim*.c` (interpreter,
  or AOT without `direct-pinvoke`) or directly at AOT time with `direct-pinvoke`.
- **Heap**: `native/shared/heap.c` overrides `__libnx_initheap`. The Horizon heap is split between newlib (used by
  libnx, SDL, OpenGL/Vulkan drivers, ICU, ...) and Mono's fake-mmap arena (`mono_nx_fakemmap_init`), aligned to 4 MiB.
  Split sizes are described above.
- **Launcher start-up** (`native/shared/core.c`, `application_initialize`): parse `config.ini` with inih → detect
  applet mode → optionally force console init → resolve stdio redirection (svc debug output / UDP / file, see
  `log_path.c`) → `mono_set_dirs` → optional debugger agent on port 55555 → return. `application_configure_mono`
  then installs the Mono log handler, registers the DL shim fallback (unless `DLSHIM_DISABLE`) and the unhandled
  exception hook. Fatal errors show the error applet in title-takeover mode, or print to the console and wait for
  `+`/`-` in applet mode. See `notes/launcher.md` for the full flow and every `config.ini` key.
- **Interpreter** (`native/interpreter/source/main.c`): `MONO_AOT_MODE_INTERP_ONLY`, opens the assembly given as
  `argv[1]` or `default_assembly`, `chdir`s to its directory and calls `mono_jit_exec`.
- **AOT** (`native/aot/`): ILLink trims the trimmed framework + program into `output/`, `mono-aot-cross` compiles
  each DLL with `--aot=full,static,direct-icalls,direct-pinvoke,tool-prefix=aarch64-none-elf-`, the `.dll` metadata
  files go to `romfs/` (Mono still needs them at runtime), `mono_symbols.h` is generated from the linker log and
  `main.c` registers each assembly with `STATIC_MONO_SYM`. See `notes/aot.md`.
- **SDK** (`gather_sdk.sh`): collects only what is needed to build NROs without keeping the full runtime tree:
  libicu headers/static libs/data, Mono headers + `System.Private.CoreLib.dll`, the framework DLLs, Mono.Linker,
  `mono-aot-cross`, native static libs (`libSystem.Native.a`, ...), the Mono static libraries and zlib. The original
  files stay under their `dotnet_runtime/artifacts/...` paths inside `sdk_build/`. For a net10 checkout it stages the
  `net10.0` paths and the three .NET 10 ILLink XMLs (`mono/.../ILLink.Descriptors.xml`,
  `libraries/.../ILLink.Descriptors.Shared.xml`, `libraries/.../ILLink.LinkAttributes.Shared.xml`).

### SDK / build flow

`Dockerfile` (devkitA64 20260219 + cmake 3.22.1 + .NET 10 SDK, plus the .NET 9 SDK for the legacy line + clang) →
`source env.sh` → `icu/build_icu.sh` → build `dotnet_runtime` `libnx` (`build_mono.sh`) → package SDK
(`gather_sdk.sh`) → build demos and native binaries (`managed/managed_build.sh`, `make` in `native/interpreter`,
`native/aot/build_aot.sh` + `make`) → assemble SD zip (`copy_sd_files.sh`). `notes/build.md` documents each script,
the artifact paths and the configuration switch.

---

## Supported configurations

| Configuration | How | Notes |
| --- | --- | --- |
| Runtime build: `Debug` (default) | `CONFIGURATION=Debug ./build_mono.sh` | Same paths and flags as upstream. |
| Runtime build: `Release` | `CONFIGURATION=Release ./build_mono.sh`, then `CONFIGURATION=Release ./gather_sdk.sh` | Adds `-c Release` to every `build.sh` call and applies runtime patch 0001. Artifacts land in `artifacts/.../Release...`; SDK in `sdk_build-release/` / `mono-nx-sdk-linux-x64-release.zip`. |
| LLVM AOT compiler | `LLVM=1` with `build_mono.sh` (e.g. `CONFIGURATION=Release LLVM=1 ./build_mono.sh`) | Builds `mono-aot-cross` with `MonoAOTEnableLLVM=true`, `Compiler=clang-19` (LLVM 19 from Microsoft's NuGet packages, restored by the offsets step). Needs `clang-19`, `lld-19` and `llvm` (`llvm-ar`) in the image (`Dockerfile` installs them). `gather_sdk.sh` stages `opt`, `llc`, `libc++.so.1`, `libc++abi.so.1` next to `mono-aot-cross`. |
| SDK packaging target framework | auto-detected by `gather_sdk.sh` (`net10.0` if the net10 runtime dir exists, else `net9.0`); override `SDK_TFM=net10.0|net9.0` | `net10.0` archives include the two shared ILLink XMLs from `src/libraries/System.Private.CoreLib/src/ILLink/`. |
| Native binaries against a configuration | `CONFIGURATION=Release make` in `native/interpreter` / `native/aot`; `CONFIGURATION=Release ./build_aot.sh` | `CONFIGURATION` defaults to `Debug`. |
| GitHub Actions | `workflow_dispatch` with input `configuration` = `Debug` or `Release` | Uploads `mono-nx-sdk-linux-x64*.zip` and `sd_files.zip`. |
| Host: Docker container | `docker build . -t monobuild`; `docker run --rm -it -v $(pwd):/mono-nx monobuild` | Pinned toolchain (see `Dockerfile`): .NET 10 SDK (default) + .NET 9 SDK (legacy line). |
| Host: manual Linux | devkitA64 (devkitPro), CMake >= 3.20, libclang, .NET 10 SDK (default; .NET 9 SDK for legacy) | Same steps as `github_actions_build.sh`. |

The current `.NET 10 LTS` Release + LLVM SDK is built and validated as described above (`sdk-release-net10`: SDK
hello in NeXium, full game/SMAPI/ModContent ILLink → AOT → link → NRO in Docker, NeXium full-game boot and hardware
pending; details in `StardewMAPI-nx` `docs/research/mono-dotnet10-port.md` and `dotnet10-status.md`). The legacy
`sdk-release-v9023` (.NET 9.0.23 Release + LLVM) was validated end to end on real Switch V2 and is retired. Both were
produced in a local build container, not in this fork's GitHub Actions workflow. The scripts, patches and C sources
were also checked statically (`bash -n`, `git apply --check`, cross `-fsyntax-only`).

---

## Building

On an Ubuntu image install devkitA64, CMake 3.20+, libclang and the .NET 10 SDK (plus the .NET 9 SDK for legacy
net9 trees), or use the Docker image:

```sh
docker build . -t monobuild
docker run --rm -it -v $(pwd):/mono-nx monobuild
```

Inside the container (`github_actions_build.sh` runs the same steps):

1. `source env.sh` — sets `ICU_NX_INSTALL_DIR`, `MONO_NX_ROOT` (`./dotnet_runtime`), `BUILT_SD_ROOT`.
2. `cd icu && ./build_icu.sh` — build libicu for libnx (dependency of `dotnet_runtime`).
3. Clone `dotnet_runtime` at the repo root:
   - **.NET 10 LTS (default):** `git clone --depth=1 https://github.com/DreadLord025/dotnet_runtime.git`
     (default `libnx` = `libnx-net10` tree; recipe in `libnx-net10/`) or
     `git clone --depth=1 -b libnx https://github.com/exelix11/dotnet_runtime.git` for the legacy 9.0.3-era port.
4. `CONFIGURATION=Release LLVM=1 ./build_mono.sh` (or omit for Debug / non-LLVM) — applies `patches/runtime/*`
   (skipped when already applied/committed), builds Mono interpreter+CoreLib+libs.native+libs.sfx, the AOT offsets
   and the host `mono-aot-cross`.
5. `CONFIGURATION=Release ./gather_sdk.sh` — stage and zip the SDK (`sdk_build/` or `sdk_build-release/`); auto-detects
   `net10.0` / `net9.0` from the build output (`SDK_TFM` overrides) and packs the matching ILLink XMLs.
6. Build the examples and native binaries:
   - `cd managed && ./managed_build.sh`
   - `cd native/interpreter && CONFIGURATION=Release make -j4`
   - `cd native/aot && CONFIGURATION=Release ./build_aot.sh && CONFIGURATION=Release make -j4`
   (The generic `managed/`, `native/aot` and `copy_sd_files.sh` scripts still use the legacy `net9.0` paths; the
   .NET 10 full-game build flow is `StardewMAPI-nx` `scripts/stage_aot.sh` / `stage_link.sh`, see
   `docs/research/dotnet10-status.md`.)
7. `CONFIGURATION=Release ./copy_sd_files.sh` — assemble `sd_files.zip` (uses `sd_files/mono/` + built binaries).

Prebuilt SDK: the fork's current Release + LLVM SDK is published as the
[`sdk-release-net10`](https://github.com/DreadLord025/mono-nx/releases/tag/sdk-release-net10) release asset (see above).
Upstream `exelix11/mono-nx/releases` (e.g. `rel-3`) are built from upstream `master` only and do not contain this
fork's changes.

### SD card layout

The interpreter expects the runtime under `/mono/` at the SD root (cwd when hbmenu launches the NRO):

```text
/mono/mono_nx.nro          interpreter NRO (also linked from the hbmenu file association in sd_files/config)
/mono/config.ini           configuration, see notes/launcher.md
/mono/etc/icudt77l.dat     ICU data
/mono/lib_net9.0/          Mono BCL DLLs (System.Private.CoreLib etc.)
/mono/framework_net9.0/    framework DLLs
```

`.dll`/`.exe` invoked via the hbmenu file association start `mono_nx.nro` with the file path as `argv[1]`. Without
`argv[1]` the `default_assembly` from `config.ini` is launched. The `_net9.0` directory names above are the legacy
upstream interpreter layout (unchanged by this fork).

---

## Using your own programs

- Build a .NET 10 (default; or legacy .NET 9) class library or console app with the normal .NET SDK and copy the DLL
  (and its dependencies) to the SD card. The demos in `managed/` show minimal projects (still `net9.0`).
- Enable one of the logging options in `config.ini` (`logging`, `runtime_logging`, `file_io_redirect`, ...) to catch
  unhandled exceptions; see `notes/launcher.md`.
- `DllImport`/P/Invoke only works for functions that are statically linked and listed in
  `native/shared/dl_shim*.c` (or compiled with `direct-pinvoke` at AOT time). Adding a native library means adding
  its symbols to a DL shim file, rebuilding the interpreter NRO (and linking the static library), or doing the same
  in your AOT host.
- AOT builds: see `notes/aot.md`. The trimmed framework DLLs are still needed at runtime as metadata for the
  Mono runtime (copied to `romfs/` by `build_aot.sh`).

> **Note:** this is an unsupported community port. Do **not** open issues on the real `dotnet/runtime` for problems
> found here. Open an issue in this fork (or upstream `exelix11/mono-nx`) instead.

---

## What works / what does not

**Works** (upstream state, plus the fork fixes above):

- Common BCL classes (`List`, `StringBuilder`, ...), threads, async, filesystem APIs.
- P/Invoke for statically linked native libraries (DL shim tables or AOT `direct-pinvoke`).
- Sockets and HTTP-only `HttpClient`.
- Unit tests with XHarness (`managed/test_runner`); some dotnet runtime tests pass.
- Mono AOT full/static compilation of real programs and games; the interpreter and AOT runtime are stable enough
  for complex programs (see exelix11's write-ups and osu!stream port).
- `.NET 10 LTS` (`sdk-release-net10`): hello NRO boots in NeXium (`Runtime: 10.0.16`); full game/SMAPI/mod
  ILLink → AOT → link → NRO pipeline passes in Docker (NRO 147.1 MB, CALL26 headroom 58.4 MiB); BCL patch applies.

**Does not work** (upstream limitations):

- HTTPS and most of `System.Security` (no OpenSSL port for the Switch in this tree).
- Arbitrary P/Invoke / dynamic `dlopen` (no dynamic linker; symbols must be known at build time).
- OS APIs that were never implemented, e.g. `Console.Read`, `Console.Clear`, `Process`, WinForms, Unity.
- Mono JIT for code loaded at runtime: HOS does not allow RWX mappings; this port uses the interpreter or full AOT.

**Known limitations of this fork:**

- LLVM AOT support is built with `LLVM=1` (`build_mono.sh` / `gather_sdk.sh` / `Dockerfile` / workflow); the
  resulting compiler is validated at the SDK level in `sdk-release-net10` (`mono-aot-cross --version` reports
  `LLVM: yes(1900)`) and was validated end to end on the retired .NET 9 `sdk-release-v9023` on real Switch V2
  (82 modules + `aot-instances.dll`). Full-game NRO boot and real hardware validation on .NET 10 are pending.
- `CONFIGURATION=Release` / `LLVM=1` were validated for the Release SDK artifacts (`sdk-release-net10` and the retired
  `sdk-release-v9023`) rather than in this fork's GitHub Actions CI; the workflow inputs (`configuration`, `llvm`)
  were not run there.
- `mono-log-libnx.c` still logs to the current working directory (`.//mono.log`) unless changed further; this fork only
  fixes its `strftime` format (patch 0002).
- The upstream runtime fixes made by JohnUzoka (terrabuilder-nx: POSIX rename overwrite, `fchmod` ENOSYS, fake-mmap
  alignment, emulated TLS destructor semantics, AOT switch-table aliasing, interpreter unwind) are **not** carried
  as patches here; they belong in the `dotnet_runtime` fork (present on both the .NET 10 default line and the retired
  .NET 9 line). See `DreadLord025/dotnet_runtime` `FORK_NOTES.md`.
- The generic `managed/` demos, `native/aot/build_aot.sh`, the native Makefiles and `copy_sd_files.sh` still target
  the legacy `net9.0` artifact paths; only `gather_sdk.sh` auto-detects `net10.0`. The .NET 10 game pipeline lives in
  `StardewMAPI-nx` and the `libnx-net10/` recipe.
- The published `sdk-release-net10` tarball lacks the two shared ILLink XMLs (see above); new archives from the fixed
  `gather_sdk.sh` include them.
- `notes/aot.md` upstream text about ICU trimming/invariant mode remains experimental (see that file).
- `copy_sd_files.sh` / `gather_sdk.sh` produce no checksum manifest (the published releases add `SHA256SUMS`).

---

## Documentation

- [`notes/launcher.md`](notes/launcher.md) — launcher architecture, `config.ini` reference, heap split, stdio
  redirection and log path expansion.
- [`notes/build.md`](notes/build.md) — build system flow, scripts, artifact paths, `CONFIGURATION`, runtime patches,
  .NET 10 / net9 TFM auto-detection.
- [`notes/aot.md`](notes/aot.md) — Mono AOT build flow and flags.
- [`notes/interpreter.md`](notes/interpreter.md) — dotnet/runtime build subsets used by the port.
- [`notes/testing.md`](notes/testing.md) — running the dotnet test suite on libnx.
- [`notes/writeup.md`](notes/writeup.md), [`notes/writeup-part2.md`](notes/writeup-part2.md) — upstream porting
  write-ups by exelix11 (historical; framing and numbers refer to the original 2025 state).
- [`patches/runtime/`](patches/runtime/) — runtime patches applied to the legacy .NET 9 `dotnet_runtime` trees.

---

## Credits and license

- **exelix11** — original mono-nx port, Mono runtime patches (`exelix11/dotnet_runtime` `libnx` branch), AOT tooling,
  demos and write-ups. Everything in this repository is derived from that work.
- **JohnUzoka** — terrabuilder-nx and its dotnet_runtime `terrabuilder-nx` branch; the Release
  `SocketAsyncEngine.Libnx.cs` `#if DEBUG` guard (patch 0001) comes from there, as do the runtime fixes referenced
  in the `dotnet_runtime` fork notes.
- **Microsoft / dotnet team and the Mono project** — dotnet/runtime, Mono runtime and AOT compiler, CoreLib/BCL.
- **devkitPro / libnx / switchbrew** — homebrew toolchain, libnx and newlib glue.
- **benhoyt** — inih INI parser (BSD-3-Clause, file headers in `native/shared/third_party/ini/`).
- **ocornut and cimgui contributors** — Dear ImGui and cimgui (used by the upstream DL shims/demos).
- **Contributors to the other mono-nx forks** (zxkzxx, pixelomer, SonicOrcaModding, szczuru, ...) — independent
  work on Release builds, LLVM AOT, JIT experiments and runtime fixes that informed these notes.

License: **MIT**, see [`LICENSE`](LICENSE) (Copyright (c) 2025 exelix). Third-party components keep their own
licenses (inih: BSD-3-Clause; cimgui/imgui; libicu: Unicode License; Mono/dotnet runtime: MIT). If you add an
LLVM-enabled `mono-aot-cross`, note that LLVM is Apache-2.0 with the LLVM exception.
