#!/usr/bin/env bash
# Build, package, and publish a PS5 native title release from the local machine
# using GitHub CLI (gh).
#
# Usage:
#   scripts/ps5/release_local.sh [TAG] [--draft] [--skip-build]
#
# Examples:
#   scripts/ps5/release_local.sh v1.6.0.8
#   scripts/ps5/release_local.sh v1.6.0.8 --draft
#   scripts/ps5/release_local.sh --skip-build

set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$root"

TAG=""
DRAFT_FLAG=""
NOTES_FILE=""
SKIP_BUILD=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --draft)
            DRAFT_FLAG="--draft"
            shift
            ;;
        --notes-file)
            NOTES_FILE="${2:-}"
            shift 2
            ;;
        --skip-build)
            SKIP_BUILD=1
            shift
            ;;
        -h|--help)
            sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        -*)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
        *)
            if [[ -z "$TAG" ]]; then
                TAG="$1"
                shift
            else
                echo "Unexpected argument: $1" >&2
                exit 1
            fi
            ;;
    esac
done

if [[ -z "$TAG" && -f "CMakeLists.txt" ]]; then
    v_maj=$(sed -n 's/.*set(VERSION_MAJOR "\([0-9]*\)").*/\1/p' CMakeLists.txt)
    v_min=$(sed -n 's/.*set(VERSION_MINOR "\([0-9]*\)").*/\1/p' CMakeLists.txt)
    v_rev=$(sed -n 's/.*set(VERSION_REVISION "\([0-9]*\)").*/\1/p' CMakeLists.txt)
    v_bld=$(sed -n 's/.*set(VERSION_BUILD "\([0-9]*\)").*/\1/p' CMakeLists.txt)
    if [[ -n "$v_maj" && -n "$v_min" && -n "$v_rev" ]]; then
        if [[ -n "$v_bld" && "$v_bld" != "0" ]]; then
            TAG="v${v_maj}.${v_min}.${v_rev}.${v_bld}"
        else
            TAG="v${v_maj}.${v_min}.${v_rev}"
        fi
    fi
fi

if [[ -z "$TAG" ]]; then
    echo "Error: Could not determine release tag. Pass it explicitly, e.g. v1.6.0.8" >&2
    exit 1
fi

command -v gh >/dev/null 2>&1 || {
    echo "Error: GitHub CLI (gh) is required. Install with: brew install gh" >&2
    exit 1
}
gh auth status >/dev/null 2>&1 || {
    echo "Error: gh is not authenticated. Run: gh auth login" >&2
    exit 1
}

if [[ "$SKIP_BUILD" -eq 0 ]]; then
    # shellcheck source=scripts/ps5/title/env.sh
    source scripts/ps5/title/env.sh
    deps_dir="${PS5_DEPS_DIR:-${HOME}/.cache/wiliwili-ps5/ps5-deps}"
    export PS5_RADV_ARCHIVE="${PS5_RADV_ARCHIVE:-${deps_dir}/radv-release/lib/libvulkan_radeon.ps5.a}"
    export PS5_RADV_INCLUDE="${PS5_RADV_INCLUDE:-${deps_dir}/radv-release/include}"
    export PS5_PLATFORM_ARCHIVE="${PS5_PLATFORM_ARCHIVE:-${deps_dir}/radv-release/lib/libps5platform.a}"

    jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu)

    if [[ ! -f "cmake-build-ps5-title/CMakeCache.txt" ]]; then
        echo "==> [release] Configuring cmake-build-ps5-title..."
        cmake -B cmake-build-ps5-title \
            -DCMAKE_BUILD_TYPE=Release \
            -DPLATFORM_PS5=ON \
            -DPS5_NATIVE_TITLE=ON \
            -DUSE_LIBROMFS=ON
    fi

    echo "==> [release] Building wiliwili..."
    cmake --build cmake-build-ps5-title --target wiliwili -j"${jobs}"

    echo "==> [release] Assembling native title..."
    scripts/ps5/title/build_title.sh
fi

[[ -d "dist/PPSA99099" && -f "dist/PPSA99099/eboot.bin" ]] || {
    echo "Error: dist/PPSA99099/eboot.bin not found." >&2
    exit 1
}

ZIP_NAME="wiliwili-PS5-${TAG}.zip"
ZIP_PATH="dist/${ZIP_NAME}"
FFPFSC_PATH="dist/PPSA99099.ffpfsc"

echo "==> [release] Creating ${ZIP_PATH}..."
rm -f "${ZIP_PATH}"
(cd dist && zip -r -9 "${ZIP_NAME}" PPSA99099 -x "*/.DS_Store")

echo "==> [release] Packaging ${FFPFSC_PATH}..."
scripts/ps5/package_ffpfs.sh -i dist/PPSA99099 -o dist -n PPSA99099 -l 9

TARGET_COMMIT=$(git rev-parse HEAD)
REMOTE_NAME=$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null | cut -d/ -f1 || true)
REMOTE_NAME="${REMOTE_NAME:-mine}"
REMOTE_URL=$(git remote get-url "${REMOTE_NAME}" 2>/dev/null || git remote get-url origin)
GH_REPO="${GH_REPO:-$(echo "${REMOTE_URL}" | sed -E 's#^(https?://github\.com/|git@github\.com:)##; s#\.git$##')}"

echo "==> [release] Publishing GitHub release ${TAG} to ${GH_REPO} (commit ${TARGET_COMMIT:0:8})..."

NOTES_ARGS=(--generate-notes)
if [[ -n "${NOTES_FILE}" ]]; then
    NOTES_ARGS=(--notes-file "${NOTES_FILE}")
fi

if gh release view "${TAG}" --repo "${GH_REPO}" >/dev/null 2>&1; then
    echo "==> [release] Release ${TAG} already exists; uploading updated assets..."
    gh release upload "${TAG}" --repo "${GH_REPO}" "${ZIP_PATH}" "${FFPFSC_PATH}" --clobber
    if [[ -n "${NOTES_FILE}" ]]; then
        gh release edit "${TAG}" --repo "${GH_REPO}" --notes-file "${NOTES_FILE}"
    fi
else
    gh release create "${TAG}" \
        --repo "${GH_REPO}" \
        "${ZIP_PATH}" \
        "${FFPFSC_PATH}" \
        --target "${TARGET_COMMIT}" \
        --title "${TAG}" \
        "${NOTES_ARGS[@]}" \
        ${DRAFT_FLAG}
fi

echo "==> [release] Done: ${TAG}"
