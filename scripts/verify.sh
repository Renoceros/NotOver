#!/usr/bin/env bash
set -euo pipefail

# NotOver Local Four-Tier Verification Gate
# Usage: ./scripts/verify.sh [--contracts-only] [--skip-release]

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

CONTRACTS_ONLY=0
SKIP_RELEASE=0

for arg in "$@"; do
  case "$arg" in
    --contracts-only) CONTRACTS_ONLY=1 ;;
    --skip-release) SKIP_RELEASE=1 ;;
    *)
      echo "[FAIL] Unknown argument: $arg" >&2
      exit 2
      ;;
  esac
done

echo "========================================================================"
echo "  NotOver Verification Gate"
echo "  Workspace: $REPO_ROOT"
echo "========================================================================"

echo "[GATE 1.1] Validating JSON Schema files under contracts/..."
for schema in contracts/*.schema.json; do
  python3 -m json.tool "$schema" > /dev/null
  echo "  [PASS] $schema"
done

echo "[GATE 1.2] Validating Mach-O Entitlements Plist..."
plutil -lint contracts/entitlements.RuntimeHost.plist

echo "[GATE 1.3] Scanning tracked text files for Zero-Emoji Invariant..."
python3 - <<'PY'
import pathlib, subprocess, sys

files = subprocess.check_output(["git", "ls-files"], text=True).splitlines()
untracked = subprocess.check_output(["git", "ls-files", "--others", "--exclude-standard"], text=True).splitlines()
all_files = sorted(set(files + untracked))
binary_exts = {".svg", ".png", ".icns", ".exe", ".dll", ".pdf", ".woff2", ".zst", ".xz", ".gz", ".zip"}

violations = []
checked = 0
for rel in all_files:
    p = pathlib.Path(rel)
    if not p.exists() or p.is_dir() or p.suffix.lower() in binary_exts:
        continue
    try:
        text = p.read_text(encoding="utf-8")
    except UnicodeDecodeError:
        continue
    checked += 1
    for idx, line in enumerate(text.splitlines(), 1):
        for ch in line:
            cp = ord(ch)
            if (0x1F300 <= cp <= 0x1FAFF) or (0x2600 <= cp <= 0x27BF):
                violations.append(f"{rel}:{idx}: U+{cp:04X}")
                break

if violations:
    print("  [FAIL] Emoji characters detected:")
    for v in violations[:50]:
        print(f"    {v}")
    sys.exit(1)

print(f"  [PASS] Zero-emoji invariant verified across {checked} text files.")
PY

if [[ "$CONTRACTS_ONLY" -eq 1 ]]; then
  echo "[DONE] Contracts-only gate passed."
  exit 0
fi

if [[ ! -f Package.swift ]]; then
  echo "[SKIP] Package.swift not yet created."
  exit 0
fi

echo "[GATE 2] Compiling Swift 6 targets (strict concurrency + warnings-as-errors)..."
swift build --configuration debug -Xswiftc -warnings-as-errors
echo "  [PASS] Debug build succeeded with zero warnings."

echo "[GATE 3] Running deterministic Swift unit & integration tests..."
swift test --parallel
echo "  [PASS] All test suites passed."

if [[ "$SKIP_RELEASE" -eq 0 ]]; then
  echo "[GATE 4] Compiling optimized release binaries..."
  swift build --configuration release
  echo "  [PASS] Release build succeeded."
fi

echo "========================================================================"
echo "  [PASS] ALL VERIFICATION GATES SUCCEEDED"
echo "========================================================================"
