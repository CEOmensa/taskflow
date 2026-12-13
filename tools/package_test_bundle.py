"""Build the small group-test bundle: APK + Qwen model + user manual PDF."""

from __future__ import annotations

import hashlib
import shutil
import zipfile
from pathlib import Path

ROOT = Path(r"D:\Desktop\taskflow")
PACKAGE = ROOT / "dist" / "TaskFlow-v4.0.6-package"
STAGE = ROOT / "dist" / "TaskFlow-4.0.6-小组测试包"
ZIP_PATH = ROOT / "dist" / "TaskFlow-4.0.6-小组测试包.zip"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def main() -> None:
    if STAGE.exists():
        shutil.rmtree(STAGE)
    STAGE.mkdir(parents=True)

    # The three files the group needs.
    shutil.copy2(PACKAGE / "TaskFlow-v4.0.6-release.apk", STAGE / "TaskFlow-v4.0.6-release.apk")
    shutil.copy2(PACKAGE / "Qwen3.5-0.8B-Q4_K_M.gguf", STAGE / "Qwen3.5-0.8B-Q4_K_M.gguf")
    shutil.copy2(
        ROOT / "docs" / "TaskFlow-用户使用说明书.pdf",
        STAGE / "TaskFlow-用户使用说明书.pdf",
    )

    # Apache-2.0 requires the license to travel with the model.
    license_dir = STAGE / "模型许可"
    license_dir.mkdir()
    for name in ("模型来源与许可.txt", "LICENSE-Qwen3.5-0.8B-Apache-2.0.txt"):
        shutil.copy2(PACKAGE / name, license_dir / name)

    if ZIP_PATH.exists():
        ZIP_PATH.unlink()
    with zipfile.ZipFile(ZIP_PATH, "w", allowZip64=True) as archive:
        for path in sorted(STAGE.rglob("*")):
            if not path.is_file():
                continue
            rel = path.relative_to(STAGE.parent).as_posix()
            if path.suffix.lower() in {".apk", ".gguf", ".pdf"}:
                archive.write(path, rel, compress_type=zipfile.ZIP_STORED)
            else:
                archive.write(path, rel, compress_type=zipfile.ZIP_DEFLATED, compresslevel=6)

    size_mb = ZIP_PATH.stat().st_size / 1024 / 1024
    digest = sha256(ZIP_PATH)
    sidecar = ZIP_PATH.with_suffix(ZIP_PATH.suffix + ".sha256")
    sidecar.write_text(f"{digest}  {ZIP_PATH.name}\n", encoding="utf-8")
    print(f"zip: {ZIP_PATH} ({size_mb:.1f} MB)")
    print(f"sha256: {digest}")
    shutil.rmtree(STAGE, ignore_errors=True)


if __name__ == "__main__":
    main()
