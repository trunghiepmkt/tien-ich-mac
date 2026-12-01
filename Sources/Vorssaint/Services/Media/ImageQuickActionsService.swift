// SPDX-License-Identifier: GPL-3.0-or-later
// Bản tiếng Việt "Tiện Ích Mac": chuột phải ảnh trong Finder -> Dịch vụ:
// "Ảnh SP Shopify" (tách nền, nền trắng, vuông 2048), "Tách nền PNG", "Đổi sang WebP".
// Khai NSServices trong Info.plist; tên hàm @objc phải trùng NSMessage.

import AppKit
import Combine
import UniformTypeIdentifiers

final class ImageQuickActionsService: NSObject {
    static let shared = ImageQuickActionsService()

    /// Mỗi lượt chuột phải chạy một MediaService riêng (không đụng khung Media đang mở);
    /// giữ tham chiếu tới khi xong.
    private var running: [UUID: (MediaService, AnyCancellable)] = [:]

    func register() {
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
    }

    // MARK: - Dịch vụ (tên trùng NSMessage trong Info.plist)

    @objc func shopifyProductImage(_ pboard: NSPasteboard, userData: String?,
                                   error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        start(pboard, label: vi ? "Ảnh SP Shopify" : "Shopify product image",
              options: MediaImageOptions(quality: 0.85,
                                         maxDimension: 2048,
                                         format: .jpeg,
                                         stripMetadata: true,
                                         resizeMode: .exact(width: 2048, height: 2048, mode: .fit),
                                         renamePattern: MediaImageRenamePattern("{name}-shopify"),
                                         background: .white,
                                         removeBackground: true))
    }

    @objc func removeBackgroundPNG(_ pboard: NSPasteboard, userData: String?,
                                   error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        start(pboard, label: vi ? "Tách nền" : "Remove background",
              options: MediaImageOptions(quality: 1,
                                         maxDimension: 4096,
                                         format: .png,
                                         stripMetadata: true,
                                         resizeMode: .maxDimension(4096),
                                         renamePattern: MediaImageRenamePattern("{name}-tach-nen"),
                                         background: .transparent,
                                         removeBackground: true))
    }

    @objc func convertToWebP(_ pboard: NSPasteboard, userData: String?,
                             error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        start(pboard, label: vi ? "Đổi sang WebP" : "Convert to WebP",
              options: MediaImageOptions(quality: 0.8,
                                         maxDimension: 2048,
                                         format: .webp,
                                         stripMetadata: true,
                                         resizeMode: .maxDimension(2048),
                                         renamePattern: MediaImageRenamePattern("{name}"),
                                         background: .transparent))
    }

    @objc func copyAsMarkdown(_ pboard: NSPasteboard, userData: String?,
                              error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pboard.readObjects(forClasses: [NSURL.self],
                                      options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        DocumentMarkdownService.copyAsMarkdown(urls: urls)
    }

    @objc func trimSilenceAndNormalizeVideo(_ pboard: NSPasteboard, userData: String?,
                                            error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pboard.readObjects(forClasses: [NSURL.self],
                                      options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        MediaVideoQuickProcessor.process(urls: urls, mode: .trimSilenceAndNormalize)
    }

    @objc func normalizeVideoAudio(_ pboard: NSPasteboard, userData: String?,
                                   error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pboard.readObjects(forClasses: [NSURL.self],
                                      options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        MediaVideoQuickProcessor.process(urls: urls, mode: .normalizeAudio)
    }

    // MARK: - Chạy

    private var vi: Bool { L10n.shared.language == .vi }

    private func imageURLs(from pboard: NSPasteboard) -> [URL] {
        let urls = pboard.readObjects(forClasses: [NSURL.self],
                                      options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        var result: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                // Chọn cả thư mục -> lấy ảnh ngay trong thư mục đó (không đi sâu).
                let items = (try? FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                result += items.filter(Self.isImage).sorted { $0.path < $1.path }
            } else if Self.isImage(url) {
                result.append(url)
            }
        }
        return result
    }

    private static func isImage(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }

    private func start(_ pboard: NSPasteboard, label: String, options: MediaImageOptions) {
        let inputs = imageURLs(from: pboard)
        guard !inputs.isEmpty else {
            Notifier.post(title: label, body: vi ? "Không có ảnh nào trong mục đã chọn." : "No images selected.")
            return
        }
        Notifier.requestPermission()
        // Ghi cạnh ảnh gốc, không đè file cũ (tên trùng thì tự thêm số).
        let outputDirectory = inputs[0].deletingLastPathComponent()
        let service = MediaService(replacesExistingOutputs: false)
        let id = UUID()
        let cancellable = service.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.handle(state, id: id, label: label, count: inputs.count)
            }
        running[id] = (service, cancellable)
        service.processImages(inputURLs: inputs, outputDirectory: outputDirectory, options: options)
    }

    private func handle(_ state: MediaServiceState, id: UUID, label: String, count: Int) {
        switch state {
        case .completed(let result):
            let failed = result.imageBatchItems.filter { $0.failure != nil }.count
            let done = result.outputURLs.count
            var body = vi ? "Xong \(done)/\(count) ảnh." : "Done \(done)/\(count) images."
            if failed > 0 { body += vi ? " \(failed) ảnh lỗi (không thấy vật chính?)." : " \(failed) failed." }
            Notifier.post(title: label, body: body)
            if !result.outputURLs.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting(Array(result.outputURLs.prefix(50)))
            }
            running[id] = nil
        case .failed(let failure):
            let reason: String
            if case .failed(let text) = failure { reason = text } else { reason = "\(failure)" }
            Notifier.post(title: label, body: (vi ? "Lỗi: " : "Failed: ") + reason)
            running[id] = nil
        case .cancelled:
            running[id] = nil
        case .idle, .ready, .running:
            break
        }
    }
}
