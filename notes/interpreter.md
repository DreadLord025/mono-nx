# dotnet_runtime build subsets (interpreter)

Cross-compiling the runtime requires `ROOTFS_DIR=$DEVKITPRO` (see `notes/writeup.md`).

`build_mono.sh` runs the aggregate subset in one go, in the configuration selected by `CONFIGURATION`
(`Debug` default, or `Release`):

```sh
export ROOTFS_DIR=$DEVKITPRO
./build.sh -c "$CONFIGURATION" --subset mono.runtime+mono.corelib+libs.native+libs.sfx --cross -a arm64 --os libnx
```

The same subsets, one by one, in the order the port was brought up:

```sh
# 1. mono runtime (libmonosgen, interpreter, etc.)
./build.sh -c "$CONFIGURATION" --subset Mono.Runtime --cross -a arm64 --os libnx
# 2. corelib: enough to load an assembly, fails without the native libs below
./build.sh -c "$CONFIGURATION" --subset mono.corelib --cross -a arm64 --os libnx
# 3. native support libraries (System.Native, System.Globalization.Native, ...)
./build.sh -c "$CONFIGURATION" --subset libs.native --cross -a arm64 --os libnx
# 4. the rest of the framework (libs.sfx)
./build.sh -c "$CONFIGURATION" --subset libs.sfx --cross -a arm64 --os libnx
```

A single library (absolute path required):

```sh
./build.sh -c "$CONFIGURATION" --cross -a arm64 --os libnx --projects $MONO_NX_ROOT/src/libraries/System.Security.Cryptography/System.Security.Cryptography.sln
```

Target-side AOT offsets and the host AOT cross-compiler:

```sh
# offsets header with the Switch toolchain
ROOTFS_DIR=$DEVKITPRO ./build.sh -c "$CONFIGURATION" -s mono.aotcross /p:MonoGenerateOffsetsOSGroups=libnx
# host x64 mono-aot-cross (empty ROOTFS_DIR selects the host toolchain)
ROOTFS_DIR= ./build.sh -c "$CONFIGURATION" -s mono \
  /p:AotHostArchitecture=x64 /p:AotHostOS=linux /p:MonoCrossAOTTargetOS=libnx \
  /p:SkipMonoCrossJitConfigure=true /p:BuildMonoAOTCrossCompilerOnly=true /p:BuildMonoAOTCrossCompiler=true
```

Outputs land under `artifacts/` in the configuration-suffixed directories listed in `notes/build.md`.
