#!/bin/bash

set -e

if [ -z $DEVKITPRO ]; then
    echo "DEVKITPRO Directory not found"
    exit 1
fi

if [ ! -f $ICU_NX_INSTALL_DIR/lib/libicudata.a ]; then
    echo "Run env.sh and build libicu first"
    exit 1
fi

if [ ! -d $MONO_NX_ROOT ]; then
    echo "The mono root is missing, did you clone the repo?"
    exit 1
fi

CONFIGURATION=${CONFIGURATION:-Debug}
case "$CONFIGURATION" in
    Debug|Release) ;;
    *) echo "CONFIGURATION must be Debug or Release (got: $CONFIGURATION)" >&2; exit 1 ;;
esac

# LLVM=1 builds the host AOT cross-compiler with LLVM 19 (MonoAOTEnableLLVM=true, clang-19);
# gather_sdk.sh then stages opt, llc and libc++.so.1/libc++abi.so.1 next to mono-aot-cross.
# Needs clang-19, lld-19 and llvm (llvm-ar) in the image; the LLVM NuGet packages are restored
# by the mono.aotcross offsets step.
LLVM=${LLVM:-0}

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PATCH_DIR="$SCRIPT_DIR/patches/runtime"

# Apply a runtime patch into the dotnet_runtime tree unless it is already applied or already part
# of the checked-out commit (the libnx-v9.0.23 branch carries all four patches as commits).
apply_runtime_patch() {
    local patch="$PATCH_DIR/$1"
    if git apply --reverse --check "$patch" 2>/dev/null; then
        return 0 # already applied
    elif git apply --check "$patch" 2>/dev/null; then
        git apply "$patch"
    fi
}

pushd $MONO_NX_ROOT

# Release builds do not reference System.Console from System.Net.Sockets, so the stubbed
# libnx socket engine must not call Console.WriteLine (DEBUG-guard patch).
if [ "$CONFIGURATION" = "Release" ]; then
    apply_runtime_patch 0001-release-build-sockets-console.patch
fi

# 0002: newlib strftime has no %F/%T, so mono's libnx log writer would print literal format
#       specifiers; use numeric strftime specifiers instead.
# 0003: cooperative suspend + managed allocator (sgen critical region / LLVM dmb ishst).
# 0004: AOT module assembly references resolve in the ALC that loaded the assembly.
apply_runtime_patch 0002-mono-log-libnx-strftime-portable.patch
apply_runtime_patch 0003-sgen-llvm-coop-managed-allocator.patch
apply_runtime_patch 0004-aot-alc-resolve.patch

# Debug (upstream default) or Release. Release builds the runtime, BCL/framework, ILLink and the
# host AOT cross-compiler with -c Release (NDEBUG, optimized managed IL, smaller framework DLLs).
echo building mono interpreter

export ROOTFS_DIR=$DEVKITPRO
./build.sh -c "$CONFIGURATION" --subset mono.runtime+mono.corelib+libs.native+libs.sfx --cross -a arm64 --os libnx

# Example: build just the Crypto library. Note that this requires an absolute path.
# ./build.sh --cross -a arm64 --os libnx --projects $MONO_NX_ROOT/src/libraries/System.Security.Cryptography/System.Security.Cryptography.sln

echo building target AOT offsets

# This step also restores the LLVM 19 NuGet packages (Mono LLVM Sdk/Tools) into
# artifacts/obj/mono/libnx.arm64.$CONFIGURATION/llvm/x64 for the LLVM cross-compiler build.
./build.sh -c "$CONFIGURATION" -s mono.aotcross /p:MonoGenerateOffsetsOSGroups=libnx

echo building host AOT cross-compiler

# Force the build system to use the host toolchain
export ROOTFS_DIR=
if [ "$LLVM" = "1" ]; then
    ./build.sh -c "$CONFIGURATION" -s mono /p:AotHostArchitecture=x64 /p:AotHostOS=linux /p:MonoCrossAOTTargetOS=libnx /p:SkipMonoCrossJitConfigure=true /p:BuildMonoAOTCrossCompilerOnly=true /p:MonoAOTEnableLLVM=true /p:Compiler=clang-19
else
    ./build.sh -c "$CONFIGURATION" -s mono /p:AotHostArchitecture=x64 /p:AotHostOS=linux /p:MonoCrossAOTTargetOS=libnx /p:SkipMonoCrossJitConfigure=true /p:BuildMonoAOTCrossCompilerOnly=true /p:BuildMonoAOTCrossCompiler=true
fi

# If everything went well, copy the output libraries to the sd output folder
popd
