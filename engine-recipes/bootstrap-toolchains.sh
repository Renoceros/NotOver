#!/usr/bin/env bash
set -euo pipefail

# NotOver FOSS Toolchain Bootstrap (TASK-011)
# Downloads and verifies mstorsjo/llvm-mingw universal macOS release into
# the shared gitignored .toolchains/llvm-mingw directory, and audits host tools.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKTREE_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

if GIT_COMMON_DIR="$(git -C "$WORKTREE_ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
  SHARED_REPO_ROOT="$(cd "$GIT_COMMON_DIR/.." && pwd)"
else
  SHARED_REPO_ROOT="$WORKTREE_ROOT"
fi

TOOLCHAINS_DIR="${NOTOVER_TOOLCHAINS_DIR:-$SHARED_REPO_ROOT/.toolchains}"
LLVM_MINGW_ROOT="$TOOLCHAINS_DIR/llvm-mingw"
CACHE_DIR="${NOTOVER_CACHE_DIR:-$HOME/Library/Caches/NotOver/Downloads}"

LLVM_MINGW_TAG="20261117"
LLVM_MINGW_ARCHIVE="llvm-mingw-${LLVM_MINGW_TAG}-ucrt-macos-universal.tar.xz"
LLVM_MINGW_URL="https://github.com/mstorsjo/llvm-mingw/releases/download/${LLVM_MINGW_TAG}/${LLVM_MINGW_ARCHIVE}"
LLVM_MINGW_SHA256="98d340bbb8d46b09ad6886ffba88bd9d5415e131c316de48e6bd7647377446aa"

INSTALL_BREW_DEPS=0
for arg in "$@"; do
  case "$arg" in
    --install-brew-deps) INSTALL_BREW_DEPS=1 ;;
    *)
      echo "[FAIL] Unknown argument: $arg" >&2
      exit 2
      ;;
  esac
done

echo "========================================================================"
echo "  NotOver FOSS Toolchain Bootstrap"
echo "  Target Toolchain Dir: $LLVM_MINGW_ROOT"
echo "  Download Cache Dir:   $CACHE_DIR"
echo "========================================================================"

mkdir -p "$TOOLCHAINS_DIR" "$CACHE_DIR"

echo "[STEP 1] Auditing host command-line prerequisites..."
for required_bin in curl tar xz unzip shasum lipo codesign python3; do
  if ! command -v "$required_bin" >/dev/null 2>&1; then
    echo "[FAIL] Missing required host utility: $required_bin" >&2
    exit 1
  fi
done
echo "  [PASS] Core macOS host utilities present."

if [[ "$INSTALL_BREW_DEPS" -eq 1 ]]; then
  echo "[STEP 1.1] Installing optional Homebrew source-build dependencies..."
  yes | HOMEBREW_NO_AUTO_UPDATE=1 brew install cmake meson ninja pkgconf bison llvm libclc spirv-tools spirv-llvm-translator zstd
fi

for opt_bin in zstd jq cmake meson ninja; do
  if command -v "$opt_bin" >/dev/null 2>&1; then
    echo "  [INFO] Found optional build tool: $opt_bin ($(command -v "$opt_bin"))"
  else
    echo "  [INFO] Optional source-build tool not installed: $opt_bin (pass --install-brew-deps if compiling Mesa/Wine from source)"
  fi
done

ARCHIVE_PATH="$CACHE_DIR/$LLVM_MINGW_ARCHIVE"

verify_sha256() {
  local file_path="$1"
  local expected="$2"
  local actual
  actual="$(shasum -a 256 "$file_path" | awk '{print $1}')"
  if [[ "$actual" != "$expected" ]]; then
    echo "[FAIL] SHA-256 mismatch for $file_path" >&2
    echo "       Expected: $expected" >&2
    echo "       Actual:   $actual" >&2
    return 1
  fi
  return 0
}

echo "[STEP 2] Ensuring pinned llvm-mingw archive ($LLVM_MINGW_ARCHIVE)..."
if [[ -f "$ARCHIVE_PATH" ]]; then
  if verify_sha256 "$ARCHIVE_PATH" "$LLVM_MINGW_SHA256"; then
    echo "  [PASS] Cached archive verified ($LLVM_MINGW_SHA256)."
  else
    echo "  [INFO] Removing corrupted cached archive and re-downloading..."
    rm -f "$ARCHIVE_PATH"
  fi
fi

if [[ ! -f "$ARCHIVE_PATH" ]]; then
  echo "  [INFO] Downloading $LLVM_MINGW_URL..."
  curl -fL --retry 3 -o "${ARCHIVE_PATH}.part" "$LLVM_MINGW_URL"
  mv "${ARCHIVE_PATH}.part" "$ARCHIVE_PATH"
  verify_sha256 "$ARCHIVE_PATH" "$LLVM_MINGW_SHA256"
  echo "  [PASS] Downloaded and verified $LLVM_MINGW_ARCHIVE."
fi

PIN_FILE="$LLVM_MINGW_ROOT/.notover-version-pin"
if [[ -f "$PIN_FILE" && "$(cat "$PIN_FILE")" == "$LLVM_MINGW_TAG" && -x "$LLVM_MINGW_ROOT/bin/x86_64-w64-mingw32-clang" ]]; then
  echo "[STEP 3] llvm-mingw $LLVM_MINGW_TAG already extracted at $LLVM_MINGW_ROOT."
else
  echo "[STEP 3] Extracting $LLVM_MINGW_ARCHIVE into $LLVM_MINGW_ROOT..."
  STAGE_EXTRACT="${TOOLCHAINS_DIR}/.llvm-mingw-extract-$$"
  rm -rf "$STAGE_EXTRACT"
  mkdir -p "$STAGE_EXTRACT"
  tar -xJf "$ARCHIVE_PATH" -C "$STAGE_EXTRACT" --strip-components=1
  xattr -cr "$STAGE_EXTRACT" 2>/dev/null || true
  echo "$LLVM_MINGW_TAG" > "$STAGE_EXTRACT/.notover-version-pin"
  rm -rf "$LLVM_MINGW_ROOT"
  mv "$STAGE_EXTRACT" "$LLVM_MINGW_ROOT"
  echo "  [PASS] Extracted llvm-mingw $LLVM_MINGW_TAG."
fi

echo "[STEP 4] Verifying cross-compiler targets (arm64ec, aarch64, x86_64, i686)..."
for triple in arm64ec-w64-mingw32 aarch64-w64-mingw32 x86_64-w64-mingw32 i686-w64-mingw32; do
  compiler="$LLVM_MINGW_ROOT/bin/${triple}-clang"
  if [[ ! -x "$compiler" ]]; then
    echo "[FAIL] Missing compiler driver: $compiler" >&2
    exit 1
  fi
  ver_line="$("$compiler" --version | head -n 1)"
  echo "  [PASS] ${triple}-clang -> $ver_line"
done

echo "========================================================================"
echo "  [PASS] llvm-mingw toolchain ready at: $LLVM_MINGW_ROOT"
echo "========================================================================"
