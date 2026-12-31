#!/usr/bin/env bash
# Cross compile FFmpeg for the console, with the console's own hardware video
# decoder, and install it into the ps5-payload-sdk sysroot so that mpv and
# wiliwili link against it.
#
# The decoder is added by a patch: the chip is reached through a system module
# the application loads at startup, and its structures and the way it wants
# its memory come from the VLC for PS5 port.
#
# Requirements:
#   - PS5_PAYLOAD_SDK points to the ps5-payload-sdk directory
#   - PS5_BOILERPLATE points to the ps5-native-app-boilerplate directory
#     (its compiler wrapper is used, the SDK's own wrapper needs a patched
#     LLVM that is not installed)
#   - PS5_CLANG points to a clang 18, LLVM_CONFIG to its llvm-config
#
# Usage:
#   PS5_PAYLOAD_SDK=/path/to/ps5-payload-sdk \
#   PS5_BOILERPLATE=/path/to/ps5-native-app-boilerplate \
#   scripts/ps5/ffmpeg/build_ffmpeg.sh

set -e

FFMPEG_VERSION=7.1.1

if [[ -z "${PS5_PAYLOAD_SDK}" ]]; then
    echo "Please set PS5_PAYLOAD_SDK to the ps5-payload-sdk directory" >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
WORK_DIR="${WORK_DIR:-${HOME}/.cache/wiliwili-ps5}"
PREFIX="${PREFIX:-${WORK_DIR}/ffmpeg-install}"

mkdir -p "${WORK_DIR}"
cd "${WORK_DIR}"

if [[ ! -d "ffmpeg-${FFMPEG_VERSION}" ]]; then
    echo "Downloading FFmpeg ${FFMPEG_VERSION}" >&2
    curl --location --fail --retry 3 --retry-delay 2 --output "ffmpeg-${FFMPEG_VERSION}.tar.xz" \
        "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz"
    tar -xf "ffmpeg-${FFMPEG_VERSION}.tar.xz"
fi

cd "ffmpeg-${FFMPEG_VERSION}"

# The patch adds the decoder; it is applied again when the tree already has it.
# It is a snapshot of the patched tree: almost every file is added against an
# empty base, which patch refuses to do over the files of the release, and a
# few files (swscale) carry ordinary hunks against the release. Rebuild the
# snapshot in an empty directory, seeding those files from the release, then
# overlay it on the release tree.
if ! grep -q "h264_ps5" libavcodec/allcodecs.c; then
    PATCH="${SCRIPT_DIR}/ps5-decoder.patch"
    SNAPSHOT_DIR="${WORK_DIR}/ffmpeg-${FFMPEG_VERSION}-ps5"
    rm -rf "${SNAPSHOT_DIR}"
    mkdir -p "${SNAPSHOT_DIR}"

    # Directories of the files the snapshot creates.
    grep -a '^+++ ffmpeg-' "${PATCH}" | sed -e 's|^+++ [^/]*/||' -e 's|\t.*$||' |
        grep '/' | sed 's|/[^/]*$||' | sort -u |
        (cd "${SNAPSHOT_DIR}" && xargs -I{} mkdir -p "{}")

    # Files edited in place: their hunks are not against an empty base, so
    # they have to start from the release's copy.
    awk '
        /^diff / { target = "" }
        /^\+\+\+ / { target = $2; sub(/^[^\/]*\//, "", target) }
        /^@@ / { if ($2 !~ /^-0,0/) print target }
    ' "${PATCH}" | sort -u | while IFS= read -r file; do
        cp -p "${WORK_DIR}/ffmpeg-${FFMPEG_VERSION}/${file}" "${SNAPSHOT_DIR}/${file}"
    done

    patch --strip=1 --batch --directory="${SNAPSHOT_DIR}" < "${PATCH}"

    # Copying over the release resets the mode of every file it replaces, so
    # keep the executable bits of the release's own scripts (configure, tools).
    find . -type f -perm -100 > "${WORK_DIR}/ffmpeg-executables"
    cp -R "${SNAPSHOT_DIR}/." "."
    xargs chmod +x < "${WORK_DIR}/ffmpeg-executables"
    rm -rf "${SNAPSHOT_DIR}" "${WORK_DIR}/ffmpeg-executables"

    if ! grep -q "h264_ps5" libavcodec/allcodecs.c || [[ ! -f libavcodec/ps5.c ]]; then
        echo "ps5-decoder.patch was not applied" >&2
        exit 1
    fi
fi

# ps5.c includes libavcodec/ps5.h, but the header hunk is not part of the
# patch; provide the declarations it expects from the decoder source.
if [[ ! -f libavcodec/ps5.h ]]; then
    cat > libavcodec/ps5.h <<'EOF'
#ifndef AVCODEC_PS5_H
#define AVCODEC_PS5_H

#include "libavcodec/codec.h"

extern const FFCodec ff_h264_ps5_decoder;
extern const FFCodec ff_hevc_ps5_decoder;

#endif /* AVCODEC_PS5_H */
EOF
fi

# The compiler: the boilerplate's wrapper, with the SDK's tools in the way.
export PS5_PAYLOAD_SDK
export PS5_CLANG="${PS5_CLANG:-$(command -v clang-18 || true)}"
export LLVM_CONFIG="${LLVM_CONFIG:-$(command -v llvm-config-18 || command -v llvm-config || true)}"
export PATH="${PS5_PAYLOAD_SDK}/bin:${PATH}"
export PKG_CONFIG_PATH="${PS5_PAYLOAD_SDK}/target/user/homebrew/lib/pkgconfig"

CC="${PS5_BOILERPLATE}/tooling/prospero-clang18"
if [[ ! -x "${CC}" ]]; then
    echo "Please set PS5_BOILERPLATE to the ps5-native-app-boilerplate directory" >&2
    exit 1
fi

# Ensure libdav1d is built and installed in sysroot for AV1 software decoding
if [[ ! -f "${PS5_PAYLOAD_SDK}/target/user/homebrew/lib/libdav1d.a" ]]; then
    echo "libdav1d not found in sysroot, building it first..." >&2
    bash "${REPO_DIR}/scripts/ps5/build_dav1d.sh"
fi

if ! "${PS5_PAYLOAD_SDK}/bin/prospero-pkg-config" --exists dav1d; then
    echo "dav1d is not installed in the sysroot: run scripts/ps5/build_dav1d.sh first" >&2
    exit 1
fi

mkdir -p "${WORK_DIR}/ffmpeg-build"
cd "${WORK_DIR}/ffmpeg-build"

"${WORK_DIR}/ffmpeg-${FFMPEG_VERSION}/configure" \
    --prefix="${PREFIX}" \
    --enable-cross-compile \
    --arch=x86_64 \
    --target-os=freebsd \
    --disable-shared \
    --enable-static \
    --disable-debug \
    --disable-doc \
    --disable-programs \
    --enable-gpl \
    --enable-version3 \
    --enable-openssl \
    --enable-libfreetype \
    --enable-libfribidi \
    --enable-libharfbuzz \
    --enable-libass \
    --enable-libx264 \
    --enable-libdav1d \
    --enable-decoder=libdav1d \
    --disable-decoder=av1 \
    --enable-lzma \
    --enable-zlib \
    --enable-iconv \
    --enable-decoder=h264_ps5 \
    --cc="${CC}" \
    --cxx="${CC}++" \
    --nm="${PS5_PAYLOAD_SDK}/bin/prospero-nm" \
    --ar="${PS5_PAYLOAD_SDK}/bin/prospero-ar" \
    --ranlib="${PS5_PAYLOAD_SDK}/bin/prospero-ranlib" \
    --strip="${PS5_PAYLOAD_SDK}/bin/prospero-strip" \
    --pkg-config="${PS5_PAYLOAD_SDK}/bin/prospero-pkg-config" \
    --extra-cflags="-I${PS5_PAYLOAD_SDK}/target/user/homebrew/include" \
    --extra-ldflags="-L${PS5_PAYLOAD_SDK}/target/user/homebrew/lib -L${PS5_PAYLOAD_SDK}/target/lib ${PS5_PAYLOAD_SDK}/target/lib/crt1.o -lkernel_web -lSceLibcInternal -lSceNet -lc"

if ! grep -q '^#define CONFIG_LIBDAV1D_DECODER 1$' config_components.h; then
    echo "FFmpeg configure did not enable the libdav1d decoder" >&2
    exit 1
fi

make -j"$(sysctl -n hw.ncpu 2>/dev/null || nproc)"
make install

if ! "${PS5_PAYLOAD_SDK}/bin/prospero-nm" libavcodec/libavcodec.a | grep -q "ff_libdav1d_decoder"; then
    echo "libavcodec.a does not contain the libdav1d decoder" >&2
    exit 1
fi

echo "FFmpeg ${FFMPEG_VERSION} with the console's video decoder is in ${PREFIX}" >&2
