# Build system

All build steps run from the repository root inside the devkitA64 + .NET 9 environment (the `Dockerfile` image).
`source env.sh` first: it exports `ICU_NX_INSTALL_DIR`, `MONO_NX_ROOT` (`./dotnet_runtime`) and `BUILT_SD_ROOT`.

```
icu/build_icu.sh
build_mono.sh          -> dotnet_runtime/artifacts/...
gather_sdk.sh          -> sdk_build[-release]/ + mono-nx-sdk-linux-x64[-release].zip
managed/managed_build.sh
native/interpreter     -> make -> mono_nx.nro
native/aot             -> build_aot.sh -> make -> aot_example.nro
copy_sd_files.sh       -> sd_files.zip
```

`github_actions_build.sh` runs exactly this sequence and is the reference for CI.

## Configuration (`Debug` / `Release`)

`CONFIGURATION` (environment variable, default `Debug`) selects the dotnet build configuration for the runtime
artifacts:

| Stage | Debug artifacts | Release artifacts |
| --- | --- | --- |
| Mono BCL + headers | `artifacts/bin/mono/libnx.arm64.Debug/` | `artifacts/bin/mono/libnx.arm64.Release/` |
| Framework DLLs | `artifacts/bin/runtime/net9.0-libnx-Debug-arm64/` | `artifacts/bin/runtime/net9.0-libnx-Release-arm64/` |
| Native libs | `artifacts/bin/native/net9.0-libnx-Debug-arm64/` | `artifacts/bin/native/net9.0-libnx-Release-arm64/` |
| Mono static libs, zlib | `artifacts/obj/mono/libnx.arm64.Debug/...` | `artifacts/obj/mono/libnx.arm64.Release/...` |
| ILLink | `artifacts/bin/Mono.Linker/Debug/net9.0/` | `artifacts/bin/Mono.Linker/Release/net9.0/` |
| `mono-aot-cross` | `artifacts/bin/mono/linux.x64.Debug/cross/linux-x64/libnx-arm64/` | `artifacts/bin/mono/linux.x64.Release/cross/linux-x64/libnx-arm64/` |
| SDK stage/zip | `sdk_build/`, `mono-nx-sdk-linux-x64.zip` | `sdk_build-release/`, `mono-nx-sdk-linux-x64-release.zip` |

Release builds stage with a `-release` suffix so Debug and Release SDK trees can coexist. `build_mono.sh`,
`gather_sdk.sh`, `copy_sd_files.sh`, `native/aot/build_aot.sh` and both Makefiles read `CONFIGURATION`; the
`build.yml` workflow exposes it as a `configuration` input. Managed demo projects (`managed/`) are always built by
`dotnet build` in its default configuration.

Release additionally changes two things in the runtime build:

- `patches/runtime/0001-release-build-sockets-console.patch` is applied (Release `System.Net.Sockets` does not
  reference `System.Console`, so `SocketAsyncEngine.Libnx.cs` must not call `Console.WriteLine`).
- `patches/runtime/0002-mono-log-libnx-strftime-portable.patch` is applied in every configuration (newlib
  `strftime` has no `%F`/`%T`).

`patches/runtime/0003-sgen-llvm-coop-managed-allocator.patch` and `0004-aot-alc-resolve.patch` (both from
terrabuilder-nx) are applied in every configuration too: cooperative-suspend managed-allocator fix + LLVM store-store
barrier, and AOT module reference resolution in the loading ALC.

All four patches are idempotent: `build_mono.sh` checks `git apply --reverse --check` first, then applies with
`git apply` if `--check` succeeds, and otherwise leaves the tree alone (already applied or already committed — the
`libnx-v9.0.23` branch carries all four as commits).

## LLVM AOT compiler (`LLVM=1`)

`LLVM=1 ./build_mono.sh` builds `mono-aot-cross` with `/p:MonoAOTEnableLLVM=true /p:Compiler=clang-19` instead of
`/p:BuildMonoAOTCrossCompiler=true`. Prerequisites in the image: `clang-19`, `lld-19` and `llvm` (for `llvm-ar`; the
`Dockerfile` installs them). The offsets step (`mono.aotcross`) restores Microsoft's pinned LLVM NuGet packages
(`runtime.linux-x64.Microsoft.NETCore.Runtime.Mono.LLVM.{Sdk,Tools}`) into
`artifacts/obj/mono/libnx.arm64.$CONFIGURATION/llvm/x64/{bin,lib}`. `gather_sdk.sh` copies `opt`, `llc`,
`libc++.so.1` and `libc++abi.so.1` next to `mono-aot-cross` (dropping `mono-aot-cross.dbg`, chmod +x the tools) and
prints a warning if `mono-aot-cross --version` does not report `LLVM: yes`.

The fork's prebuilt Release + LLVM SDK is the `sdk-release-v9023` GitHub release
(<https://github.com/DreadLord025/mono-nx/releases/tag/sdk-release-v9023>), built from `DreadLord025/dotnet_runtime`
branch `libnx-v9.0.23` @ `4ccf7cb0d` (see README and `StardewMAPI-nx` `docs/research/mono-sdk-release.md`).

## Tested build recipe (Release + LLVM, `sdk-release-v9023`)

1. Base image with `clang-19 lld-19 llvm libclang-dev` (see `Dockerfile`) and **.NET SDK 9.0.121** (the v9.0.23
   `global.json` pins 9.0.121; a newer SDK rolls forward to it).
2. `CONFIGURATION=Release LLVM=1 ./build_mono.sh` in the `libnx-v9.0.23` checkout.
3. `CONFIGURATION=Release ./gather_sdk.sh` → `sdk_build-release/` + `mono-nx-sdk-linux-x64-release.zip`
   (119,094,436 B, SHA-256 `e195962ae57bb8e2f69b272b33805430e3a9b691d1f56948681d1ef60553ca26`).

## Scripts

| Script | What it does |
| --- | --- |
| `env.sh` | Defines `ICU_NX_INSTALL_DIR`, `MONO_NX_ROOT`, `BUILT_SD_ROOT`; requires `DEVKITPRO`. |
| `icu/build_icu.sh` | Builds libicu (libicui18n, libicuuc, libicudata, `icudt77l.dat`) into `icu/libnx` using `icu/libnx.patch`. |
| `build_mono.sh` | Applies runtime patches (skips those already applied/committed), then in `MONO_NX_ROOT`: `./build.sh -c $CONFIGURATION --subset mono.runtime+mono.corelib+libs.native+libs.sfx --cross -a arm64 --os libnx`; AOT offsets `./build.sh -c $CONFIGURATION -s mono.aotcross /p:MonoGenerateOffsetsOSGroups=libnx`; host AOT compiler `./build.sh -c $CONFIGURATION -s mono /p:AotHostArchitecture=x64 /p:AotHostOS=linux /p:MonoCrossAOTTargetOS=libnx /p:SkipMonoCrossJitConfigure=true /p:BuildMonoAOTCrossCompilerOnly=true /p:BuildMonoAOTCrossCompiler=true` (with `LLVM=1`: `... /p:MonoAOTEnableLLVM=true /p:Compiler=clang-19`). |
| `gather_sdk.sh` | Copies the outputs listed in the table above (only headers, static libs, DLLs, ILLink, `mono-aot-cross` and ILLink XML configs) into `sdk_build[-release]/dotnet_runtime/artifacts/...` preserving relative paths, plus `icu/`, and zips it. Fails if any expected file or directory is missing. Adds `opt`, `llc`, `libc++.so.1`, `libc++abi.so.1` for an LLVM-enabled `mono-aot-cross`, drops `mono-aot-cross.dbg`, and warns if `mono-aot-cross --version` does not report `LLVM: yes`. |
| `managed/managed_build.sh` | Builds the C# demos (`pad_input`, `example`, `explorer_demo`) with `dotnet build`. |
| `native/interpreter/Makefile` | Builds `mono_nx.nro` for devkitA64; links the Mono/ICU/native static libs for `$(CONFIGURATION)`; `MONO_NX_USE_*` flags choose DL shim tables. |
| `native/aot/build_aot.sh` | Builds the demo project, trims with ILLink into `output/`, runs `mono-aot-cross` per DLL, copies DLLs + `icudt77l.dat` to `romfs/`, generates `source/mono_symbols.h`. |
| `native/aot/Makefile` | Links `aot_example.nro` from `output/*.o` + launcher + static libs for `$(CONFIGURATION)`. |
| `copy_sd_files.sh` | Copies ICU data, BCL/framework DLLs (`$CONFIGURATION`), `mono_nx.nro`, demos and `aot_example.nro` (if built) into `sd_files/`, zips to `sd_files.zip`. |
| `github_actions_build.sh` | Runs the whole sequence in order (used by the Docker image / CI). |
| `Dockerfile` | `devkitpro/devkita64:20260219` + build tools + cmake 3.22.1 + .NET 9 channel + clang/libclang + `clang-19 lld-19 llvm` (LLVM cross-compiler build). |

## Notes

- The SDK intentionally does not include the full `dotnet_runtime` tree; `gather_sdk.sh` mirrors the subset of
  `artifacts/` and `src/mono/System.Private.CoreLib/src/ILLink/` that the native builds and ILLink reference. To
  use the SDK elsewhere, extract it next to the expected layout or point `MONO_NX_ROOT` at the extracted
  `dotnet_runtime` directory.
- Cleaning the dotnet build: `cd dotnet_runtime && ./build.sh --clean` (or remove `artifacts/`).
- The paths follow the dotnet/runtime build layout and the pinned toolchain; a different devkitA64/dotnet SDK
  version may move artifacts. Check `gather_sdk.sh` if a build succeeds but packaging cannot find a file.
- `copy_sd_files.sh` expects the `managed/` demo build outputs under `managed/*/bin/Debug/net9.0/` (dotnet's
  default for the demo projects) regardless of `CONFIGURATION`.
