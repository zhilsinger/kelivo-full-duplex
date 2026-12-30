#!/bin/bash
# Reproducible build of the Phonon CPU bridge for Android arm64-v8a.
#
# Builds libptts_ffi.so from gradium-ai/xn-ptts (v0.10.2, commit
# cdb38dbc8326dc97b3ed44130bd3ded40b43c482) for the Pixel/arm64 ABI used by
# Kelivo Full Duplex. The QNN AAR is intentionally NOT used: it requires a
# Snapdragon HTP and has no CPU fallback; Pixel 9 Pro XL is Tensor G4.
#
# Requirements: Rust (1.97.x), Android NDK r28c (28.2.13676358), cargo.
# Output: android/app/src/main/jniLibs/arm64-v8a/libptts_ffi.so
#
# Usage (from the Kelivo repo root):
#   third_party/phonon/build_android_libptts_ffi.sh
set -euo pipefail

XN_PTTS_REPO="${XN_PTTS_REPO:-https://github.com/gradium-ai/xn-ptts.git}"
XN_PTTS_REV="${XN_PTTS_REV:-cdb38dbc8326dc97b3ed44130bd3ded40b43c482}"
ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-$HOME/Android/Sdk/ndk/28.2.13676358}"
SRC_DIR="${SRC_DIR:-$HOME/src/xn-ptts}"
OUT_DIR="$(cd "$(dirname "$0")/../.." && pwd)/android/app/src/main/jniLibs/arm64-v8a"

if [ ! -d "$SRC_DIR/.git" ]; then
  git clone "$XN_PTTS_REPO" "$SRC_DIR"
fi
git -C "$SRC_DIR" fetch --all --tags
git -C "$SRC_DIR" checkout --detach "$XN_PTTS_REV"

export PATH="$HOME/.cargo/bin:$PATH"
TOOLCHAIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64"
export CC_aarch64_linux_android="$TOOLCHAIN/bin/aarch64-linux-android24-clang"
export CXX_aarch64_linux_android="$TOOLCHAIN/bin/aarch64-linux-android24-clang++"
export AR_aarch64_linux_android="$TOOLCHAIN/bin/llvm-ar"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$TOOLCHAIN/bin/aarch64-linux-android24-clang"

# Mirrors xn-ptts/android/build.sh:
# - generic ARMv8 CPU + dotprod/fp16 (ARMv8.2, required by xn's q8_0 kernels)
# - stripped symbols
# - 16 KB max page size (Android 15+ 16 KB page devices; NDK r28 default)
COMMON="-C strip=symbols -C link-arg=-Wl,-z,max-page-size=16384"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="$COMMON -C target-cpu=generic -C target-feature=+dotprod,+fp16"
unset RUSTFLAGS CARGO_ENCODED_RUSTFLAGS

cd "$SRC_DIR"
cargo build --release -p ptts-ffi --target aarch64-linux-android

mkdir -p "$OUT_DIR"
cp target/aarch64-linux-android/release/libptts_ffi.so "$OUT_DIR/libptts_ffi.so"
ls -l "$OUT_DIR/libptts_ffi.so"
sha256sum "$OUT_DIR/libptts_ffi.so"
