#!/usr/bin/env bash
# Builds native/tinyasr as a static library for the platform and architectures
# Xcode is building, and leaves it beside the other build products, where the
# app and the tests link it. Run by the TinyASR target in project.yml.
set -euo pipefail

# Xcode's PATH has neither rustup's nor Homebrew's folder.
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:/opt/homebrew/bin:/opt/homebrew/opt/rustup/bin:/usr/local/bin:$PATH"
if ! command -v rustup >/dev/null 2>&1; then
    echo "error: Rust is missing. Install it with rustup (https://rustup.rs), then build again." >&2
    exit 1
fi

# cargo compiles for the Mac as well as the phone, and Xcode's SDKROOT would
# send the Mac half to the iPhone SDK.
unset SDKROOT

crate="$SRCROOT/../native/tinyasr"
output="$BUILT_PRODUCTS_DIR/libvocaphone_tinyasr.a"
# Its own folder rather than the crate's: derived data is what `just clean` and
# Xcode's Clean remove.
export CARGO_TARGET_DIR="$TARGET_TEMP_DIR/cargo"

libraries=()
for arch in $ARCHS; do
    case "$PLATFORM_NAME-$arch" in
        iphoneos-arm64) target=aarch64-apple-ios ;;
        iphonesimulator-arm64) target=aarch64-apple-ios-sim ;;
        iphonesimulator-x86_64) target=x86_64-apple-ios ;;
        *)
            echo "error: TinyASR has no build for $PLATFORM_NAME $arch" >&2
            exit 1
            ;;
    esac
    # From the crate, so that its rust-toolchain.toml picks the compiler.
    # Always optimized: an unoptimized recognizer is slower than speech.
    (cd "$crate" && cargo build --release --locked --lib --target "$target")
    libraries+=("$CARGO_TARGET_DIR/$target/release/libvocaphone_tinyasr.a")
done

mkdir -p "$BUILT_PRODUCTS_DIR"
lipo -create "${libraries[@]}" -output "$output"
