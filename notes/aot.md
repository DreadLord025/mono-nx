# Building Mono AOT homebrew

AOT homebrew needs the Mono static libraries **and** the host `mono-aot-cross` cross-compiler for
`linux-x64 -> libnx-arm64`. `build_mono.sh` produces both (`-c "$CONFIGURATION"` selects Debug or Release).

## Steps

`native/aot/build_aot.sh` automates steps 1–4 for the example in `native/aot/`:

1. **Build the C# project** (`.NET 10` app/library by default; the legacy demos in `managed/` are still `net9.0`):
   `dotnet build managed/program.csproj`.
2. **Trim** the assemblies with ILLink from the runtime tree
   (`artifacts/bin/Mono.Linker/$(CONFIGURATION)/$TFM/illink.dll`, `$TFM` = `net10.0` for the default .NET 10
   `dotnet_runtime` line, `net9.0` for legacy checkouts) using the CoreLib ILLink configs and `--trim-mode link`,
   with the SDK BCL + framework directories as search paths. Output goes to `output/`. On .NET 10 pass the three
   inputs: `mono/.../ILLink.Descriptors.xml`, `libraries/.../ILLink.Descriptors.Shared.xml`,
   `libraries/.../ILLink.LinkAttributes.Shared.xml` (the old `ILLink.LinkAttributes.xml` no longer exists).
3. **Compile with `mono-aot-cross`** (`artifacts/bin/mono/linux.x64.$(CONFIGURATION)/cross/linux-x64/libnx-arm64/`),
   once per DLL:

   ```sh
   mono-aot-cross --path=output/ \
     --aot=full,static,direct-icalls,direct-pinvoke,tool-prefix=aarch64-none-elf- \
     output/Foo.dll
   ```

   - `full` — compile all methods instead of a whitelist.
   - `static` — emit a static object file plus the AOT data table, no dynamic library.
   - `direct-icalls`, `direct-pinvoke` — emit direct calls instead of going through the icall/P-Invoke lookup
     tables. This removes the need for the DL shim and lets the linker drop unused runtime code. If a managed
     assembly P/Invokes a symbol that is not part of the native link, the link fails; in that case drop
     `direct-pinvoke` and use `dlshim` instead (build the AOT host without `DLSHIM_DISABLE`).
   - `tool-prefix=aarch64-none-elf-` — devkitA64 binutils for the assembler/linker steps.
   - `mono-aot-cross` comes from a different build (`-s mono` host build) than the target runtime
     (`libnx.arm64`), so the two must match: both come from the same `dotnet_runtime` revision.
4. **Link** the generated objects (`output/*.o` or a single `--outfile`) together with the launcher and the static
   libraries for `$(CONFIGURATION)` — see `native/aot/Makefile` and the generated `source/mono_symbols.h`. In the
   host's `main.c` each assembly is registered with `STATIC_MONO_SYM(<symbol>)`; the symbols are collected from the
   `Linking symbol:` lines in `mono_aot.log`:

   ```sh
   grep -r "Linking symbol:" mono_aot.log | sed "s/Linking symbol: '\([^']*\)'\./STATIC_MONO_SYM(\1);/" > source/mono_symbols.h
   ```

5. **Ship the metadata.** AOT objects contain code and AOT data but Mono still needs the original assemblies for
   metadata (names, reflection, P/Invoke tables). `build_aot.sh` copies `output/*.dll` to `romfs/` (kept in
   memory/RomFS, not loaded as IL — `main.c` runs with `MONO_AOT_MODE_FULL` and registers each module from the
   static symbols).

## Size notes

- The ICU data file (`icudt77l.dat`, ~32 MB for ICU 77) is the single largest runtime file. The AOT example copies
  the full data file into romfs. Invariant globalization (`setenv("DOTNET_SYSTEM_GLOBALIZATION_INVARIANT", "1", 1)`
  before `mono_init`, as in `native/interpreter/source/main.c`) avoids the data file for programs that do not need
  culture-specific data; the trimmed data file produced by `icu/build_icu.sh` is experimental and not copied
  automatically.
- Release runtime builds (see `notes/build.md`) produce smaller framework DLLs and remove Debug assertions, which
  reduces both the metadata DLLs and the generated AOT objects.
- LLVM AOT (`--aot=llvm`) needs a `mono-aot-cross` built with `LLVM=1` (`/p:MonoAOTEnableLLVM=true
  /p:Compiler=clang-19`) and LLVM 19's `opt`/`llc`/`libc++` next to it; the fork builds and packages that compiler
  (`build_mono.sh` `LLVM=1`, `gather_sdk.sh`) and ships it prebuilt in the current `sdk-release-net10` (.NET 10 LTS)
  release (the legacy `sdk-release-v9023` release was retired/removed).

## How the AOT host starts

`native/aot/source/main.c` follows the same launcher flow as the interpreter (`application_initialize` →
`application_configure_mono` → `mono_set_aot_mode`/registration → `mono_jit_init` → open assembly → `mono_jit_exec`
→ `application_terminate`). Its `aot_config.ini` lives in `romfs/` and points `icu`, `assembly_dir` and
`config_dir` at `romfs:/` (the directory holding the metadata DLLs and `icudt77l.dat`).
