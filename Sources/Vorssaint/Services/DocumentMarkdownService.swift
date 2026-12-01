// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Foundation
import os.log
import UniformTypeIdentifiers

/// Chuyển tài liệu (PDF, Word, Excel, PowerPoint, HTML, CSV...) sang Markdown
/// bằng `markitdown` trên máy rồi chép thẳng vào Clipboard.
enum DocumentMarkdownService {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "tienichmac",
                                    category: "markdown-copy")

    static let supportedExtensions: Set<String> = [
        "pdf", "docx", "doc", "xlsx", "xls", "pptx", "ppt",
        "csv", "tsv", "html", "htm", "rtf", "epub", "xml", "json", "md", "txt",
    ]

    private static let plainTextExtensions: Set<String> = ["md", "txt", "csv", "tsv", "json", "xml"]

    static func isSupported(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
              !isDir.boolValue else { return false }
        let ext = url.pathExtension.lowercased()
        if supportedExtensions.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .pdf) || type.conforms(to: .html) || type.conforms(to: .rtf)
    }

    static func findMarkitdownPath() -> String? {
        let homeBin = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin/markitdown").path
        let candidates = [
            homeBin,
            "/opt/homebrew/bin/markitdown",
            "/usr/local/bin/markitdown",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func copyAsMarkdown(urls: [URL]) {
        let vi = L10n.shared.language == .vi
        let title = vi ? "Chép dạng Markdown" : "Copy as Markdown"
        let inputs = urls.filter(isSupported)
        guard !inputs.isEmpty else {
            Notifier.post(title: title,
                          body: vi ? "Không có file tài liệu hợp lệ (PDF, Word, Excel…)."
                                   : "No supported documents selected.")
            return
        }
        Notifier.requestPermission()

        let needsMarkitdown = inputs.contains { !plainTextExtensions.contains($0.pathExtension.lowercased()) }
        let markitdownPath = findMarkitdownPath()
        if needsMarkitdown && markitdownPath == nil {
            Notifier.post(title: title,
                          body: vi ? "Chưa tìm thấy markitdown (~/.local/bin/markitdown). Cài bằng: uv tool install markitdown"
                                   : "markitdown not found (~/.local/bin/markitdown). Install via: uv tool install markitdown")
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            var chunks: [(name: String, markdown: String)] = []
            var failures: [String] = []

            for url in inputs {
                let ext = url.pathExtension.lowercased()
                if plainTextExtensions.contains(ext),
                   let raw = try? String(contentsOf: url, encoding: .utf8) {
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        chunks.append((url.lastPathComponent, trimmed))
                        continue
                    }
                }
                guard let bin = markitdownPath else {
                    failures.append(url.lastPathComponent)
                    continue
                }
                let result = Shell.run(bin, [url.path], timeout: 60, maxOutputBytes: 16 * 1024 * 1024)
                let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                if result.status == 0 && !output.isEmpty {
                    chunks.append((url.lastPathComponent, output))
                } else {
                    log.error("markitdown failed for \(url.lastPathComponent, privacy: .public) status=\(result.status)")
                    failures.append(url.lastPathComponent)
                }
            }

            let combined: String
            if chunks.count == 1 {
                combined = chunks[0].markdown
            } else {
                combined = chunks
                    .map { "<!-- \($0.name) -->\n\n\($0.markdown)" }
                    .joined(separator: "\n\n---\n\n")
            }

            DispatchQueue.main.async {
                guard !combined.isEmpty else {
                    Notifier.post(title: title,
                                  body: vi ? "Không trích được nội dung Markdown từ các file đã chọn."
                                           : "Could not extract Markdown from the selected files.")
                    return
                }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(combined, forType: .string)
                var summary = vi
                    ? "Đã chép \(chunks.count)/\(inputs.count) file (\(combined.count) ký tự)."
                    : "Copied \(chunks.count)/\(inputs.count) files (\(combined.count) chars)."
                if !failures.isEmpty {
                    summary += vi ? " Lỗi: \(failures.joined(separator: ", "))."
                                  : " Failed: \(failures.joined(separator: ", "))."
                }
                Notifier.post(title: title, body: summary)
            }
        }
    }
}
