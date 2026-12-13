"""Build the complete TaskFlow 4.0.6 delivery archive.

Layout inside the zip:
  TaskFlow-v4.0.6-complete/
    00-先看这里.txt
    01-说明书/ (docx, pdf, md)
    02-APK/ (release APK)
    03-本地模型/ (Qwen GGUF + license/source notes)
    04-软件本体/ (Flutter source, no secrets or build output)
    安装说明.txt
    SHA256SUMS.txt
"""

from __future__ import annotations

import hashlib
import os
import shutil
import zipfile
from pathlib import Path

ROOT = Path(r"D:\Desktop\taskflow")
DIST = ROOT / "dist"
PACKAGE = DIST / "TaskFlow-v4.0.6-package"
STAGE = DIST / "TaskFlow-v4.0.6-complete"
ZIP_PATH = DIST / "TaskFlow-v4.0.6-complete.zip"

SOURCE_EXCLUDE_DIRS = {
    "build",
    ".dart_tool",
    ".git",
    ".gradle",
    ".cxx",
    ".idea",
    ".vscode",
    "dist",
    "历史版本",
    ".workbuddy",
    "docs",
}
SOURCE_EXCLUDE_FILES = {
    "key.properties",
    "local.properties",
    ".flutter-plugins-dependencies",
    "TaskFlow-Coze-import.zip",
}
SECRET_SUFFIXES = {".jks", ".keystore", ".p12"}
STORED_SUFFIXES = {
    ".gguf",
    ".apk",
    ".zip",
    ".png",
    ".jpg",
    ".jpeg",
    ".webp",
    ".pdf",
    ".docx",
    ".xlsx",
    ".pptx",
    ".so",
    ".jar",
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def copy_file(src: Path, dst: Path) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)


def exclude_source_dir(rel_parts: tuple[str, ...]) -> bool:
    if any(part in SOURCE_EXCLUDE_DIRS for part in rel_parts):
        return True
    # llama.cpp test/reference material, not needed for a build
    if len(rel_parts) >= 3 and rel_parts[0] == "third_party" and rel_parts[1] == "llama.cpp":
        if rel_parts[2] in {"models", "docs", "examples", "tests"}:
            return True
    return False


def exclude_source_file(rel_parts: tuple[str, ...], name: str) -> bool:
    if name in SOURCE_EXCLUDE_FILES:
        return True
    if Path(name).suffix.lower() in SECRET_SUFFIXES:
        return True
    if name.endswith(".iml"):
        return True
    # never ship signing configuration or keystores
    if any(part in {"key.properties", "local.properties"} for part in rel_parts):
        return True
    return False


def copy_source(src_root: Path, dst_root: Path) -> tuple[int, int]:
    count = 0
    total = 0
    for current, dirs, files in os.walk(src_root):
        current_path = Path(current)
        rel_dir = current_path.relative_to(src_root)
        rel_parts = rel_dir.parts

        dirs[:] = [
            d
            for d in dirs
            if not exclude_source_dir(rel_parts + (d,))
        ]

        for name in files:
            rel_parts_file = rel_parts + (name,)
            if exclude_source_file(rel_parts_file, name):
                continue
            source_file = current_path / name
            if not source_file.is_file():
                continue
            target_file = dst_root / Path(*rel_parts_file)
            try:
                copy_file(source_file, target_file)
            except OSError as error:
                print(f"  skip {source_file}: {error}")
                continue
            count += 1
            total += source_file.stat().st_size
    return count, total


def build_stage() -> None:
    if STAGE.exists():
        shutil.rmtree(STAGE)
    STAGE.mkdir(parents=True)

    # 00 - read me
    (STAGE / "00-先看这里.txt").write_text(
        "TaskFlow 4.0.6 完整交付包\n"
        "========================================\n\n"
        "01-说明书：Word、PDF 和 Markdown 源稿。\n"
        "02-APK：TaskFlow 4.0.6 release 安装包。\n"
        "03-本地模型：Qwen3.5-0.8B Q4_K_M，含模型来源、Apache-2.0 许可证和 SHA-256。\n"
        "04-软件本体：Flutter 源码（不含构建产物、.git、文档截图和签名文件）。\n"
        "安装说明.txt：安装、导入模型和签名注意事项。\n"
        "SHA256SUMS.txt：包内所有文件的 SHA-256。\n\n"
        "说明：源码中不包含 android/key.properties、android/local.properties 和 *.jks，"
        "重新构建时请按 android/key.properties.example 自行配置签名。\n",
        encoding="utf-8",
    )

    # 01 - manual
    manual_dir = STAGE / "01-说明书"
    for name in (
        "TaskFlow-用户使用说明书.docx",
        "TaskFlow-用户使用说明书.pdf",
        "用户使用说明书.md",
    ):
        copy_file(ROOT / "docs" / name, manual_dir / name)

    # 02 - APK
    copy_file(
        PACKAGE / "TaskFlow-v4.0.6-release.apk",
        STAGE / "02-APK" / "TaskFlow-v4.0.6-release.apk",
    )

    # 03 - model + license
    model_dir = STAGE / "03-本地模型"
    for name in (
        "Qwen3.5-0.8B-Q4_K_M.gguf",
        "模型来源与许可.txt",
        "LICENSE-Qwen3.5-0.8B-Apache-2.0.txt",
    ):
        copy_file(PACKAGE / name, model_dir / name)

    # 04 - source
    source_count, source_bytes = copy_source(ROOT, STAGE / "04-软件本体")
    print(f"source: {source_count} files, {source_bytes / 1024 / 1024:.1f} MB")

    # root install guide
    copy_file(PACKAGE / "安装说明.txt", STAGE / "安装说明.txt")

    # checksums
    lines = []
    for path in sorted(STAGE.rglob("*")):
        if not path.is_file() or path.name == "SHA256SUMS.txt":
            continue
        rel = path.relative_to(STAGE).as_posix()
        lines.append(f"{sha256(path)}  {rel}")
    (STAGE / "SHA256SUMS.txt").write_text(
        "\n".join(lines) + "\n", encoding="utf-8"
    )
    print(f"manifest: {len(lines)} files")


def build_zip() -> None:
    if ZIP_PATH.exists():
        ZIP_PATH.unlink()

    with zipfile.ZipFile(ZIP_PATH, "w", allowZip64=True) as archive:
        for path in sorted(STAGE.rglob("*")):
            if not path.is_file():
                continue
            rel = path.relative_to(STAGE.parent).as_posix()
            suffix = path.suffix.lower()
            if suffix in STORED_SUFFIXES:
                archive.write(path, rel, compress_type=zipfile.ZIP_STORED)
            else:
                archive.write(
                    path,
                    rel,
                    compress_type=zipfile.ZIP_DEFLATED,
                    compresslevel=6,
                )
    print(f"zip: {ZIP_PATH} ({ZIP_PATH.stat().st_size / 1024 / 1024:.1f} MB)")
    digest = sha256(ZIP_PATH)
    sidecar = ZIP_PATH.with_suffix(ZIP_PATH.suffix + ".sha256")
    sidecar.write_text(f"{digest}  {ZIP_PATH.name}\n", encoding="utf-8")
    print(f"zip sha256: {digest}")
    print(f"sidecar: {sidecar}")


def main() -> None:
    build_stage()
    build_zip()
    shutil.rmtree(STAGE, ignore_errors=True)
    print("staging removed")


if __name__ == "__main__":
    main()
