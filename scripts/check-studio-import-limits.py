#!/usr/bin/env python3
"""Read-only App wiring check. Run TideInterfaceImportLimitTests for the real codecs."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def require(condition, message):
    if not condition:
        raise SystemExit(f"check-studio-import-limits: {message}")


def check(source):
    source = "\n".join(line.strip() for line in source.splitlines() if line.strip())

    def section(start, end):
        _, found, rest = source.partition(start)
        body, closed, _ = rest.partition(end)
        require(found and closed, f"missing boundary for {start}")
        return body

    importer = section("private func importManifest(", "private func previewManifestData(")
    preview = section("private func previewManifestData(", "private func row(")
    picker = section(".fileImporter(isPresented: $manifestImporting", ".sheet(item: $manifestPreview")
    require("allowedContentTypes: [.json]) { result in\nimportManifest(result)" in picker,
            "the JSON picker must use the manifest importer")
    require("case .data(let data):\npreviewManifestData(data)" in source,
            "in-memory manifest data must also pass the byte guard")
    # Match consecutive statements so a nil fileSize falls through to the read,
    # and neither the read nor the preview can precede its respective guard.
    expected = r'''case .success(let url):
let scoped = url.startAccessingSecurityScopedResource()
defer { if scoped { url.stopAccessingSecurityScopedResource() } }
do {
let values = try url.resourceValues(forKeys: [.fileSizeKey])
if let size = values.fileSize, size > TideManifestPackage.maximumBytes {
throw TidePageFailure("清单文件超过 \(TideManifestPackage.maximumBytes / 1024) KiB 上限，未读取")
}
let data = try Data(contentsOf: url)
previewManifestData(data)
} catch {
status = "清单导入失败：\(TideInterfaceCodec.readable(error))"'''
    require(expected in importer and importer.count("Data(contentsOf:") == 1,
            "check scoped access, metadata rejection and the missing-size read path")
    require(r'''do {
guard data.count <= TideManifestPackage.maximumBytes else {
throw TidePageFailure("清单文件超过 \(TideManifestPackage.maximumBytes / 1024) KiB 上限，已读取但未导入")
}
let package = try store.readManifestPackage(data)
manifestPreview = ManifestPreview(package: package, data: data)
} catch {
status = "清单导入失败：\(TideInterfaceCodec.readable(error))"''' in preview,
            "check post-read rejection and inclusive preview boundary")
    require("store.importManifestPackage(" not in importer + preview,
            "preview must not commit a manifest")
    modern = section("private func importFile(", "private func importManifest(")
    require("size > TideInterfaceText.maximumBytes" in modern and
            "data.count <= TideInterfaceText.maximumBytes" in modern,
            "text and package imports must retain their own byte limit")


if __name__ == "__main__":
    check((ROOT / "App/TideInterfaceStudioView.swift").read_text(encoding="utf-8"))
    print("check-studio-import-limits: App source wiring OK (no Files or Swift execution)")
