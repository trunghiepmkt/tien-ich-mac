// SPDX-License-Identifier: GPL-3.0-or-later
// Bản tiếng Việt "Tiện Ích Mac": tách nền ảnh (Vision, chạy trên máy) và ghi WebP (libwebp).

import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import Vision
import WebPCodec

enum MediaImageExtras {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Lề trong suốt chừa quanh vật sau khi cắt sát (tỉ lệ cạnh dài), để vật không dính mép ảnh.
    static let subjectPadding: CGFloat = 0.06

    /// Tách vật chính khỏi nền: trả ảnh nền trong suốt, cắt sát vật + chừa lề.
    /// Không thấy vật nào thì trả nil (người gọi báo lỗi, không ghi ảnh hỏng).
    static func removeBackground(_ image: CGImage) -> CGImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first,
              !observation.allInstances.isEmpty,
              let buffer = try? observation.generateMaskedImage(ofInstances: observation.allInstances,
                                                                from: handler,
                                                                croppedToInstancesExtent: true)
        else { return nil }
        let masked = CIImage(cvPixelBuffer: buffer)
        guard let cropped = context.createCGImage(masked, from: masked.extent) else { return nil }
        return padded(cropped)
    }

    private static func padded(_ image: CGImage) -> CGImage? {
        let pad = Int((CGFloat(max(image.width, image.height)) * subjectPadding).rounded())
        let width = image.width + pad * 2
        let height = image.height + pad * 2
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(image, in: CGRect(x: pad, y: pad, width: image.width, height: image.height))
        return ctx.makeImage() ?? image
    }

    /// Mã hoá WebP. quality 0…1 như các định dạng khác; 1 = không mất dữ liệu.
    static func webpData(_ image: CGImage, quality: Double) -> Data? {
        let width = image.width
        let height = image.height
        let stride = width * 4
        var pixels = [UInt8](repeating: 0, count: stride * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: stride,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        // CGContext chỉ cho alpha nhân trước; WebP cần màu thẳng -> chia lại.
        pixels.withUnsafeMutableBufferPointer { p in
            var i = 0
            while i < p.count {
                let a = Int(p[i + 3])
                if a < 255 {
                    if a > 0 {
                        p[i] = UInt8(min(255, (Int(p[i]) * 255 + a / 2) / a))
                        p[i + 1] = UInt8(min(255, (Int(p[i + 1]) * 255 + a / 2) / a))
                        p[i + 2] = UInt8(min(255, (Int(p[i + 2]) * 255 + a / 2) / a))
                    }
                }
                i += 4
            }
        }
        let q = min(max(quality, 0), 1)
        var output: UnsafeMutablePointer<UInt8>?
        let size = pixels.withUnsafeBufferPointer { p in
            tienich_webp_encode_rgba(p.baseAddress, Int32(width), Int32(height), Int32(stride),
                                     Float(q * 100), q >= 0.999 ? 1 : 0, &output)
        }
        guard size > 0, let output else { return nil }
        defer { tienich_webp_free(output) }
        return Data(bytes: output, count: size)
    }
}
