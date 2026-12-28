"""Remove only disposable Swift build products and post-release leftovers belonging to this checkout."""
from pathlib import Path
import hashlib
import re
import shutil
import sys

SEMVER_PATTERN = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+([-.][A-Za-z0-9.]+)?$")
INSTALLER_PATTERN = re.compile(r"^AetherTransfer-(.+)-arm64\.(dmg|zip)$")
DISPOSABLE_SWIFT_NAMES = (
    "arm64-apple-macosx",
    "out",
    "debug",
    "release",
    "build.db",
    "debug.yaml",
    "release.yaml",
    "manifest.pif",
    "workspace-state.json",
    "CACHEDIR.TAG",
    ".buildSystem_debug",
    ".buildSystem_release",
    ".lock",
    "artifacts",
    "checkouts",
    "repositories",
)
POST_RELEASE_EXTRA_SWIFT_NAMES = (
    "fixture-venv",
)
DISPOSABLE_OUTPUT_DIRS = (
    "AetherTransfer.app",
    "dmg_staging",
    "AppIcon.iconset",
    "icon_master.png",
)


def _dir_or_file_size(path: Path) -> int:
    if path.is_symlink() or path.is_file():
        return path.lstat().st_size
    if path.is_dir():
        total = 0
        for child in path.rglob("*"):
            if child.is_symlink() or child.is_file():
                try:
                    total += child.lstat().st_size
                except OSError:
                    pass
        return total
    return 0


def _remove_path(path: Path) -> int:
    size = _dir_or_file_size(path)
    if path.is_symlink() or path.is_file():
        path.unlink()
    elif path.is_dir():
        shutil.rmtree(path)
    return size


def clean_swift(root: Path, *, remove_empty_build: bool = False, include_fixtures: bool = False) -> int:
    build = root / ".build"
    if build.is_symlink():
        raise SystemExit("Refusing to clean a symlinked build directory")
    freed = 0
    names = list(DISPOSABLE_SWIFT_NAMES)
    if include_fixtures:
        names.extend(POST_RELEASE_EXTRA_SWIFT_NAMES)
    for name in names:
        path = build / name
        if path.is_symlink() or path.exists():
            freed += _remove_path(path)
    if remove_empty_build and build.is_dir() and not any(build.iterdir()):
        build.rmdir()
    if not remove_empty_build:
        print("Cleaned this checkout's disposable Swift products; fixtures and release artifacts retained.")
    return freed


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while chunk := f.read(256 * 1024):
            h.update(chunk)
    return h.hexdigest()


def clean_post_release(root: Path, version: str) -> None:
    if not SEMVER_PATTERN.match(version):
        raise SystemExit(f"Invalid release version '{version}'")

    outputs = root / "outputs"
    if outputs.is_symlink():
        raise SystemExit("Refusing to clean a symlinked outputs directory")
    if not outputs.is_dir():
        raise SystemExit(f"Missing outputs directory: {outputs}")

    keep_dmg = outputs / f"AetherTransfer-{version}-arm64.dmg"
    keep_zip = outputs / f"AetherTransfer-{version}-arm64.zip"
    for artifact in (keep_dmg, keep_zip):
        if artifact.is_symlink() or not artifact.is_file() or artifact.stat().st_size <= 0:
            raise SystemExit(
                f"Refusing post-release cleanup: required release artifact missing or empty: {artifact}"
            )

    deleted_records: list[tuple[str, int]] = []
    swift_freed = clean_swift(root, remove_empty_build=True, include_fixtures=True)
    if swift_freed > 0:
        deleted_records.append((".build/", swift_freed))

    for name in DISPOSABLE_OUTPUT_DIRS:
        candidate = outputs / name
        if candidate.is_symlink() or candidate.exists():
            size = _remove_path(candidate)
            deleted_records.append((f"outputs/{name}", size))

    for child in sorted(outputs.iterdir()):
        match = INSTALLER_PATTERN.match(child.name)
        if not match:
            continue
        item_version = match.group(1)
        if item_version == version:
            continue
        if child.is_symlink() or child.is_file():
            size = _remove_path(child)
            deleted_records.append((f"outputs/{child.name}", size))

    checksum_lines: list[str] = []
    for artifact in (keep_dmg, keep_zip):
        digest = _sha256_file(artifact)
        checksum_lines.append(f"{digest}  {artifact.name}\n")
    checksum_file = outputs / "SHA256SUMS.txt"
    checksum_file.write_text("".join(checksum_lines), encoding="utf-8")

    # Verify rewritten checksums read back identically
    for line in checksum_file.read_text(encoding="utf-8").splitlines():
        expected_digest, filename = line.split("  ", 1)
        actual_digest = _sha256_file(outputs / filename)
        if actual_digest != expected_digest:
            raise SystemExit(f"Checksum verification failed for outputs/{filename}")

    total_freed = sum(size for _, size in deleted_records)
    print(f"Post-release cleanup complete for AetherTransfer v{version}:")
    if deleted_records:
        for rel, size in deleted_records:
            print(f"  - removed {rel} ({size:,} bytes)")
    else:
        print("  - nothing extra to remove")
    print(f"Total freed: {total_freed:,} bytes ({total_freed / (1024 * 1024):.2f} MiB)")
    print(f"Retained: outputs/{keep_dmg.name}, outputs/{keep_zip.name}, outputs/SHA256SUMS.txt")


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    args = sys.argv[1:]
    if args == ["swift"]:
        clean_swift(root, remove_empty_build=False)
    elif len(args) == 2 and args[0] == "post-release":
        clean_post_release(root, args[1])
    else:
        raise SystemExit(
            "Usage: python3 scripts/clean_generated.py swift | post-release <VERSION>"
        )


if __name__ == "__main__":
    main()
