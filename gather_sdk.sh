#!/bin/bash

# This script collects the files needed to build the interpreter and AOT binaries without having to manually build mono
# Paths are chosen empirically from build scripts and may break at any time
# Also i don't think this will work across dkp toolchain updates so you should use the pinned version in the dockerfile and hope for the best

set -euo pipefail

CONFIGURATION="${CONFIGURATION:-Debug}"
case "$CONFIGURATION" in
    Debug|Release) ;;
    *) echo "CONFIGURATION must be Debug or Release (got: $CONFIGURATION)" >&2; exit 1 ;;
esac

# Release builds are staged with a -release suffix so both SDKs can coexist in one tree.
CONFIG_SUFFIX=""
if [ "$CONFIGURATION" = "Release" ]; then CONFIG_SUFFIX="-release"; fi

ROOT_DIR=$(realpath .)
SDK_STAGE="$ROOT_DIR/sdk_build$CONFIG_SUFFIX"
SDK_ZIP="$ROOT_DIR/mono-nx-sdk-linux-x64$CONFIG_SUFFIX.zip"

require_env() {
    local name="$1"

    if [ -z "${!name:-}" ]; then
        echo "Missing required environment variable: $name" >&2
        exit 1
    fi
}

require_dir() {
    local path="$1"

    if [ ! -d "$path" ]; then
        echo "Missing required directory: $path" >&2
        exit 1
    fi
}

copy_dir() {
    local src="$1"
    local dest="$2"

    require_dir "$src"
    mkdir -p "$dest"
    cp -a "$src"/. "$dest"/
}

copy_file() {
    local src="$1"
    local dest="$2"

    if [ ! -f "$src" ]; then
        echo "Missing required file: $src" >&2
        exit 1
    fi

    mkdir -p "$(dirname "$dest")"
    cp "$src" "$dest"
}

copy_dlls() {
    local src_dir="$1"
    local dest_dir="$2"
    local -a dlls=()

    require_dir "$src_dir"
    mkdir -p "$dest_dir"

    shopt -s nullglob
    dlls=("$src_dir"/*.dll)
    shopt -u nullglob

    if [ "${#dlls[@]}" -eq 0 ]; then
        echo "No DLLs found in: $src_dir" >&2
        exit 1
    fi

    cp "${dlls[@]}" "$dest_dir"/
}

copy_static_libs() {
    local src_dir="$1"
    local dest_dir="$2"
    local -a archives=()

    require_dir "$src_dir"
    mkdir -p "$dest_dir"

    shopt -s nullglob
    archives=("$src_dir"/*.a)
    shopt -u nullglob

    if [ "${#archives[@]}" -eq 0 ]; then
        echo "No static libraries found in: $src_dir" >&2
        exit 1
    fi

    cp "${archives[@]}" "$dest_dir"/
}

require_env ICU_NX_INSTALL_DIR
require_env MONO_NX_ROOT

# The default dotnet_runtime line is .NET 10 (net10.0); legacy .NET 9 checkouts still build net9.0.
# Auto-detect from the build output, or set SDK_TFM=net10.0|net9.0 explicitly.
if [ -z "${SDK_TFM:-}" ]; then
    if [ -d "$MONO_NX_ROOT/artifacts/bin/runtime/net10.0-libnx-$CONFIGURATION-arm64" ]; then
        SDK_TFM=net10.0
    else
        SDK_TFM=net9.0
    fi
fi
case "$SDK_TFM" in
    net9.0|net10.0) ;;
    *) echo "SDK_TFM must be net9.0 or net10.0 (got: $SDK_TFM)" >&2; exit 1 ;;
esac

ICU_INCLUDE_DIR="$ICU_NX_INSTALL_DIR/include"
ICU_LIB_DIR="$ICU_NX_INSTALL_DIR/lib"
ICU_DATA_FILE="$ICU_NX_INSTALL_DIR/share/icu/77.1/icudt77l.dat"

MONO_DLL_DIR="$MONO_NX_ROOT/artifacts/bin/mono/libnx.arm64.$CONFIGURATION"
MONO_INCLUDE_DIR="$MONO_DLL_DIR/include/mono-2.0"
RUNTIME_DLL_DIR="$MONO_NX_ROOT/artifacts/bin/runtime/$SDK_TFM-libnx-$CONFIGURATION-arm64"
NATIVE_LIB_DIR="$MONO_NX_ROOT/artifacts/bin/native/$SDK_TFM-libnx-$CONFIGURATION-arm64"
MONO_LIB_DIR="$MONO_NX_ROOT/artifacts/obj/mono/libnx.arm64.$CONFIGURATION/out/lib"
ZLIB_DIR="$MONO_NX_ROOT/artifacts/obj/mono/libnx.arm64.$CONFIGURATION/_deps/fetchzlibng-build"
LINKER_DIR="$MONO_NX_ROOT/artifacts/bin/Mono.Linker/$CONFIGURATION/$SDK_TFM"
AOT_CROSS_DIR="$MONO_NX_ROOT/artifacts/bin/mono/linux.x64.$CONFIGURATION/cross/linux-x64/libnx-arm64"

# Paths relative to src/. net9.0 has ILLink.Descriptors.xml + ILLink.LinkAttributes.xml under mono;
# net10.0 has ILLink.Descriptors.xml under mono plus the two shared XMLs under libraries.
if [ "$SDK_TFM" = "net10.0" ]; then
    ILLINK_FILES=(
        mono/System.Private.CoreLib/src/ILLink/ILLink.Descriptors.xml
        libraries/System.Private.CoreLib/src/ILLink/ILLink.Descriptors.Shared.xml
        libraries/System.Private.CoreLib/src/ILLink/ILLink.LinkAttributes.Shared.xml
    )
else
    ILLINK_FILES=(
        mono/System.Private.CoreLib/src/ILLink/ILLink.Descriptors.xml
        mono/System.Private.CoreLib/src/ILLink/ILLink.LinkAttributes.xml
    )
fi

echo "Preparing SDK staging tree..."
rm -rf "$SDK_STAGE"
mkdir -p "$SDK_STAGE"
rm -f "$SDK_ZIP"

echo "Collecting ICU payload..."
copy_dir "$ICU_INCLUDE_DIR" "$SDK_STAGE/icu/libnx/include"
copy_static_libs "$ICU_LIB_DIR" "$SDK_STAGE/icu/libnx/lib"

copy_file "$ICU_DATA_FILE" "$SDK_STAGE/icu/libnx/share/icu/77.1/icudt77l.dat"

echo "Collecting Mono runtime payload..."
copy_dir "$MONO_INCLUDE_DIR" "$SDK_STAGE/dotnet_runtime/artifacts/bin/mono/libnx.arm64.$CONFIGURATION/include/mono-2.0"
copy_dlls "$MONO_DLL_DIR" "$SDK_STAGE/dotnet_runtime/artifacts/bin/mono/libnx.arm64.$CONFIGURATION"
copy_dlls "$RUNTIME_DLL_DIR" "$SDK_STAGE/dotnet_runtime/artifacts/bin/runtime/$SDK_TFM-libnx-$CONFIGURATION-arm64"
copy_dir "$LINKER_DIR" "$SDK_STAGE/dotnet_runtime/artifacts/bin/Mono.Linker/$CONFIGURATION/$SDK_TFM"
copy_dir "$AOT_CROSS_DIR" "$SDK_STAGE/dotnet_runtime/artifacts/bin/mono/linux.x64.$CONFIGURATION/cross/linux-x64/libnx-arm64"
copy_static_libs "$NATIVE_LIB_DIR" "$SDK_STAGE/dotnet_runtime/artifacts/bin/native/$SDK_TFM-libnx-$CONFIGURATION-arm64"
copy_static_libs "$MONO_LIB_DIR" "$SDK_STAGE/dotnet_runtime/artifacts/obj/mono/libnx.arm64.$CONFIGURATION/out/lib"
copy_static_libs "$ZLIB_DIR" "$SDK_STAGE/dotnet_runtime/artifacts/obj/mono/libnx.arm64.$CONFIGURATION/_deps/fetchzlibng-build"

echo "Collecting ILLink configuration ($SDK_TFM)..."
for rel_path in "${ILLINK_FILES[@]}"; do
    copy_file "$MONO_NX_ROOT/src/$rel_path" "$SDK_STAGE/dotnet_runtime/src/$rel_path"
done

# LLVM-enabled host AOT compiler (LLVM=1 build): opt, llc and the libc++ runtime libraries must be
# readable from the directory that holds mono-aot-cross (mono-aot-cross runs them from llvm-path=).
AOT_STAGE_DIR="$SDK_STAGE/dotnet_runtime/artifacts/bin/mono/linux.x64.$CONFIGURATION/cross/linux-x64/libnx-arm64"
LLVM_OBJ_DIR="$MONO_NX_ROOT/artifacts/obj/mono/libnx.arm64.$CONFIGURATION/llvm/x64"
if [ -f "$AOT_STAGE_DIR/mono-aot-cross" ]; then
    chmod +x "$AOT_STAGE_DIR/mono-aot-cross"
    # Host debug symbols are not needed by the SDK (rel-3 shipped them; Release drops them).
    rm -f "$AOT_STAGE_DIR/mono-aot-cross.dbg"
    for tool in opt llc; do
        if [ ! -f "$AOT_STAGE_DIR/$tool" ] && [ -f "$LLVM_OBJ_DIR/bin/$tool" ]; then
            copy_file "$LLVM_OBJ_DIR/bin/$tool" "$AOT_STAGE_DIR/$tool"
        fi
    done
    for lib in libc++.so.1 libc++abi.so.1; do
        if [ ! -f "$AOT_STAGE_DIR/$lib" ] && [ -f "$LLVM_OBJ_DIR/lib/$lib" ]; then
            copy_file "$LLVM_OBJ_DIR/lib/$lib" "$AOT_STAGE_DIR/$lib"
        fi
    done
    if [ -f "$AOT_STAGE_DIR/opt" ] && [ -f "$AOT_STAGE_DIR/llc" ]; then
        chmod +x "$AOT_STAGE_DIR/opt" "$AOT_STAGE_DIR/llc"
    fi
    aot_version=$(LD_LIBRARY_PATH="$AOT_STAGE_DIR" "$AOT_STAGE_DIR/mono-aot-cross" --version 2>/dev/null || true)
    if ! printf '%s\n' "$aot_version" | grep -Eq 'LLVM: +yes'; then
        echo "WARNING: mono-aot-cross in $AOT_STAGE_DIR was built without LLVM (set LLVM=1 with build_mono.sh)" >&2
    fi
fi

echo "Creating SDK archive..."
(
    cd "$SDK_STAGE"
    zip -r -9 "$SDK_ZIP" icu dotnet_runtime >/dev/null
)

echo Done