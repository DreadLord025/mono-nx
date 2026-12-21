# mono-nx (DreadLord025 fork)

> **Fork of [exelix11/mono-nx](https://github.com/exelix11/mono-nx)** — an unofficial port of the Mono runtime to the
> Nintendo Switch homebrew toolchain (devkitA64 + libnx). It runs .NET 9 applications and games through the Mono
> interpreter (`.dll`/`.exe` loaded at runtime) or compiles them ahead of time into static Mono AOT libraries.
>
> Original port, code, write-ups and releases: **exelix11** (MIT licensed, `exelix11/mono-nx` `master` @ `285b277`).
> All credit for the port belongs to the upstream author. This fork is a thin patch queue on top of that `master`
> (no upstream history was rewritten).

**Related repositories**

- [`DreadLord025/dotnet_runtime`](https://github.com/DreadLord025/dotnet_runtime) — fork of
  [exelix11/dotnet_runtime](https://github.com/exelix11/dotnet_runtime), the `libnx` branch of
  [dotnet/runtime](https://github.com/dotnet/runtime). The runtime patches in `patches/runtime/` below apply to its
  `libnx` branch; fork notes live in `FORK_NOTES.md` on the `fork-docs` branch.
- [`DreadLord025/StardewMAPI-nx`](https://github.com/DreadLord025/StardewMAPI-nx) — the project these changes come
  from (offline Mono/LLVM AOT baker and launcher for a .NET game). See its `docs/FORKS.md` for the full fork list.

---

## What this fork adds

Everything is on the `switch-improvements` branch (the fork's `master` points to the same commit). Each item is a
separate commit, so any subset can be cherry-picked or proposed upstream.

| Area | Files | Change | Why |
| --- | --- | --- | --- |
| Heap split | `native/shared/heap.c` | Constrained heaps (`size <= 2 GiB`: applet mode, hbmenu heap override, emulators) give the libnx/newlib side 2/3 and Mono 1/3. Full-memory heaps (~3.1 GiB, title takeover) keep the upstream 50/50 split. | Native device memory (Mesa/NVK, FAudio, SDL) is allocated from the newlib heap. With 50/50 a constrained heap leaves too little native memory and OpenGL/swapchain creation fails. |
| File log | `native/shared/io_util.c` | `io_stdio_to_file` sets the log stream to `_IONBF` (unbuffered). | `svcExitProcess`, `abort()` and `g_error()` do not flush stdio; a buffered log loses its last block on abnormal exit. |
| Debug output | `native/shared/io_util.c` | `io_debugf` no longer truncates at 512 bytes: messages that do not fit are formatted into a heap buffer and freed after printing. | Mono exception stack traces routinely exceed 512 bytes. |
| Dated log files | `native/shared/log_path.c`, `log_path.h`, `core.c` | `file_io_redirect` may contain `strftime` specifiers (e.g. `/mono/logs/mono-%Y%m%d-%H%M%S.log`). They are expanded once at start-up; a `-2`, `-3`, ... suffix is added if the same-second file already exists. A path without `%` keeps the old append behaviour. | Per-run launcher logs without external rotation. newlib's `strftime` only supports numeric specifiers, not `%F`/`%T`. |
| INI fixes | `native/shared/core.c` | `enable_debug_server` is parsed as a bool (`strcmp(value, "true") == 0`); `runtime_logging` is joined to the `else if` chain. | Upstream assigned the string pointer of `enable_debug_server` to a `bool` (any value, even `false`, enabled the debug server and leaked the string), and `runtime_logging` fell through to the unknown-key error path. |
| Release build | `build_mono.sh`, `gather_sdk.sh`, `copy_sd_files.sh`, `native/interpreter/Makefile`, `native/aot/Makefile`, `native/aot/build_aot.sh`, `.github/workflows/build.yml` | `CONFIGURATION=Debug` (default) or `CONFIGURATION=Release` is passed to every `build.sh` invocation (`-c`) and selects the matching `artifacts/.../Debug` or `.../Release` inputs everywhere. Release SDK/demo files are staged with a `-release` suffix (`sdk_build-release/`, `mono-nx-sdk-linux-x64-release.zip`) so both configurations can coexist. The workflow has a `configuration` input. | Build the runtime, BCL/framework, ILLink and the host AOT compiler in Release (NDEBUG, optimized managed IL, smaller framework DLLs) without editing paths by hand. |
| Runtime patches | `patches/runtime/0001-release-build-sockets-console.patch`, `0002-mono-log-libnx-strftime-portable.patch` | Applied automatically by `build_mono.sh` (0001 when `CONFIGURATION=Release`, 0002 always; idempotent). | 0001 (from JohnUzoka/terrabuilder-nx): `System.Net.Sockets` only references `System.Console` in Debug, so `SocketAsyncEngine.Libnx.cs` must guard its logging with `#if DEBUG` or Release builds fail. 0002: `mono-log-libnx.c` used `%F %T`, which newlib's `strftime` prints literally. |
| Docs | `README.md`, `notes/*` | Fork README, `notes/build.md`, `notes/launcher.md`, refreshed `notes/aot.md`, `notes/interpreter.md`, `notes/testing.md`, config comments. | Document the fork changes, the launcher/SDK architecture and the current build flow; the upstream README and AOT notes were out of date. |

The upstream `managed/` demo programs, `notes/writeup*.md` (historical porting write-ups by exelix11), the DL shims
and the SD-card layout are unchanged apart from the documentation notes listed above.

---

## Compatibility and migration notes

- **Drop-in for upstream `master`.** No public API or file layout changed; existing `config.ini` files keep working.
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
  `git clone --depth=1 -b libnx https://github.com/exelix11/dotnet_runtime.git`). Re-running `build_mono.sh` is safe:
  patches already applied are detected with `git apply --reverse --check`.

---

## Repository layout

| Path | Contents |
| --- | --- |
| `native/shared/` | Launcher core shared by interpreter and AOT binaries: INI config, heap split, stdio redirection (svc/UDP/file), dated log paths, ICU loading, debug output, DL shims for statically linked libraries, bundled `third_party/` (inih INI parser, cimgui). |
| `native/interpreter/` | `mono_nx.nro`: loads and runs a `.dll`/`.exe` on the Mono interpreter. |
| `native/aot/` | AOT example host (`main.c` + `build_aot.sh` + `aot.md` flow), links Mono AOT objects into a standalone NRO. |
| `managed/` | C# demo programs built with the .NET 9 SDK (`pad_input`, `example`, `explorer_demo`, `test_runner`). |
| `icu/` | libicu build script and patch for libnx. |
| `patches/runtime/` | Patches for the `dotnet_runtime` `libnx` branch (see above). |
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
  files stay under their `dotnet_runtime/artifacts/...` paths inside `sdk_build/`.

### SDK / build flow

`Dockerfile` (devkitA64 20260219 + cmake 3.22.1 + .NET 9 SDK + clang) → `source env.sh` → `icu/build_icu.sh` →
build `dotnet_runtime` `libnx` (`build_mono.sh`) → package SDK (`gather_sdk.sh`) → build demos and native binaries
(`managed/managed_build.sh`, `make` in `native/interpreter`, `native/aot/build_aot.sh` + `make`) → assemble SD zip
(`copy_sd_files.sh`). `notes/build.md` documents each script, the artifact paths and the configuration switch.

---

## Supported configurations

| Configuration | How | Notes |
| --- | --- | --- |
| Runtime build: `Debug` (default) | `CONFIGURATION=Debug ./build_mono.sh` | Same paths and flags as upstream. |
| Runtime build: `Release` | `CONFIGURATION=Release ./build_mono.sh`, then `CONFIGURATION=Release ./gather_sdk.sh` | Adds `-c Release` to every `build.sh` call and applies runtime patch 0001. Artifacts land in `artifacts/.../Release...`; SDK in `sdk_build-release/` / `mono-nx-sdk-linux-x64-release.zip`. |
| Native binaries against a configuration | `CONFIGURATION=Release make` in `native/interpreter` / `native/aot`; `CONFIGURATION=Release ./build_aot.sh` | `CONFIGURATION` defaults to `Debug`. |
| GitHub Actions | `workflow_dispatch` with input `configuration` = `Debug` or `Release` | Uploads `mono-nx-sdk-linux-x64*.zip` and `sd_files.zip`. |
| Host: Docker container | `docker build . -t monobuild`; `docker run --rm -it -v $(pwd):/mono-nx monobuild` | Pinned toolchain (see `Dockerfile`). |
| Host: manual Linux | devkitA64 (devkitPro), CMake >= 3.20, libclang, .NET 9 SDK | Same steps as `github_actions_build.sh`. |

A full `CONFIGURATION=Release` build has not been run in this fork's CI; the Release paths are the ones produced by
the dotnet build system (`libnx.arm64.Release`, `net9.0-libnx-Release-arm64`, `Mono.Linker/Release/net9.0`,
`linux.x64.Release/cross/linux-x64/libnx-arm64`) and match those used by other mono-nx forks. The scripts, patches
and C sources were checked statically (`bash -n`, `git apply --check`, cross `-fsyntax-only`); see "Known limitations".

---

## Building

On an Ubuntu image install devkitA64, CMake 3.20+, libclang and the .NET 9 SDK, or use the Docker image:

```sh
docker build . -t monobuild
docker run --rm -it -v $(pwd):/mono-nx monobuild
```

Inside the container (`github_actions_build.sh` runs the same steps):

1. `source env.sh` — sets `ICU_NX_INSTALL_DIR`, `MONO_NX_ROOT` (`./dotnet_runtime`), `BUILT_SD_ROOT`.
2. `cd icu && ./build_icu.sh` — build libicu for libnx (dependency of `dotnet_runtime`).
3. `git clone --depth=1 -b libnx https://github.com/exelix11/dotnet_runtime.git` at the repo root
   (or clone `DreadLord025/dotnet_runtime` `libnx` when you also want the fork's runtime notes).
4. `CONFIGURATION=Release ./build_mono.sh` (or omit for Debug) — applies `patches/runtime/*`, builds Mono
   interpreter+CoreLib+libs.native+libs.sfx, the AOT offsets and the host `mono-aot-cross`.
5. `CONFIGURATION=Release ./gather_sdk.sh` — stage and zip the SDK (`sdk_build/` or `sdk_build-release/`).
6. Build the examples and native binaries:
   - `cd managed && ./managed_build.sh`
   - `cd native/interpreter && CONFIGURATION=Release make -j4`
   - `cd native/aot && CONFIGURATION=Release ./build_aot.sh && CONFIGURATION=Release make -j4`
7. `CONFIGURATION=Release ./copy_sd_files.sh` — assemble `sd_files.zip` (uses `sd_files/mono/` + built binaries).

Prebuilt upstream SDK releases (`exelix11/mono-nx/releases`, e.g. `rel-3`) are built from upstream `master` only;
they do not contain this fork's changes.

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
`argv[1]` the `default_assembly` from `config.ini` is launched.

---

## Using your own programs

- Build a .NET 9 class library or console app with the normal .NET SDK and copy the DLL (and its dependencies) to
  the SD card. The demos in `managed/` show minimal projects.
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

**Does not work** (upstream limitations):

- HTTPS and most of `System.Security` (no OpenSSL port for the Switch in this tree).
- Arbitrary P/Invoke / dynamic `dlopen` (no dynamic linker; symbols must be known at build time).
- OS APIs that were never implemented, e.g. `Console.Read`, `Console.Clear`, `Process`, WinForms, Unity.
- Mono JIT for code loaded at runtime: HOS does not allow RWX mappings; this port uses the interpreter or full AOT.

**Known limitations of this fork:**

- No LLVM-enabled `mono-aot-cross` build step is included. LLVM AOT (`--aot=llvm`) requires building the host
  cross-compiler with `/p:MonoAOTEnableLLVM=true /p:Compiler=clang-19` (plus `opt`/`llc` from LLVM 19 and
  `libc++` shipped next to it); see JohnUzoka/terrabuilder-nx `scripts/release_bcl/build_llvm_cross.sh` and
  `pixelomer/mono-nx` for working recipes. The target `libmonosgen-2.0.a` already provides the LLVM helper stubs.
- `CONFIGURATION=Release` support has not been validated end-to-end by a full build in this fork (see "Supported
  configurations"); treat the first Release build as experimental.
- `mono-log-libnx.c` still logs to the current working directory (`.//mono.log` in the runtime patch target) unless
  the runtime is patched further; this fork only fixes its `strftime` format.
- The upstream runtime fixes made by JohnUzoka (terrabuilder-nx: POSIX rename overwrite, `fchmod` ENOSYS, fake-mmap
  alignment, emulated TLS destructor semantics, AOT switch-table aliasing, interpreter unwind) are **not** carried
  as patches here; they belong in the `dotnet_runtime` fork. See `DreadLord025/dotnet_runtime` `FORK_NOTES.md`.
- `notes/aot.md` upstream text about ICU trimming/invariant mode remains experimental (see that file).
- `copy_sd_files.sh` / `gather_sdk.sh` produce no checksum manifest.

---

## Documentation

- [`notes/launcher.md`](notes/launcher.md) — launcher architecture, `config.ini` reference, heap split, stdio
  redirection and log path expansion.
- [`notes/build.md`](notes/build.md) — build system flow, scripts, artifact paths, `CONFIGURATION`, runtime patches.
- [`notes/aot.md`](notes/aot.md) — Mono AOT build flow and flags.
- [`notes/interpreter.md`](notes/interpreter.md) — dotnet/runtime build subsets used by the port.
- [`notes/testing.md`](notes/testing.md) — running the dotnet test suite on libnx.
- [`notes/writeup.md`](notes/writeup.md), [`notes/writeup-part2.md`](notes/writeup-part2.md) — upstream porting
  write-ups by exelix11 (historical; framing and numbers refer to the original 2025 state).
- [`patches/runtime/`](patches/runtime/) — runtime patches applied to `dotnet_runtime`.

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
LLVM-enabled `mono-aot-cross`, note that LLVM is Apache-2.0 with the LLVM exception; it is not built or distributed
by this fork.
