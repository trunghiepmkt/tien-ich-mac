// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Foundation
import os.log
import UniformTypeIdentifiers

/// Xử lý nhanh video bằng ffmpeg trên máy:
/// - Cân âm lượng chuẩn -14 LUFS (`loudnorm`), giữ nguyên hình ảnh khi có thể.
/// - Tự phát hiện và cắt bỏ các đoạn im lặng (`silencedetect`), kèm cân âm lượng -14 LUFS.
enum MediaVideoQuickProcessor {
    enum Mode {
        case normalizeAudio
        case trimSilenceAndNormalize
    }

    private struct ProbeInfo {
        let duration: Double
        let hasVideo: Bool
        let hasAudio: Bool
    }

    private struct Segment {
        var start: Double
        var end: Double
    }

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "tienichmac",
                                    category: "video-quick")

    static func isVideo(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .video)
    }

    static func videoURLs(from urls: [URL]) -> [URL] {
        var result: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let items = (try? FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                result += items.filter(isVideo).sorted { $0.path < $1.path }
            } else if isVideo(url) {
                result.append(url)
            }
        }
        return result
    }

    static func findBinary(_ name: String) -> String? {
        let candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func process(urls: [URL], mode: Mode, completion: ((_ message: String, _ outputs: [URL]) -> Void)? = nil) {
        let vi = L10n.shared.language == .vi
        let title: String
        switch mode {
        case .normalizeAudio:
            title = vi ? "Cân âm lượng (-14 LUFS)" : "Normalize audio (-14 LUFS)"
        case .trimSilenceAndNormalize:
            title = vi ? "Cắt im lặng & -14 LUFS" : "Trim silence & -14 LUFS"
        }

        let inputs = videoURLs(from: urls)
        guard !inputs.isEmpty else {
            let msg = vi ? "Không có file video nào trong mục đã chọn." : "No videos selected."
            Notifier.post(title: title, body: msg)
            completion?(msg, [])
            return
        }
        guard let ffmpeg = findBinary("ffmpeg"), let ffprobe = findBinary("ffprobe") else {
            let msg = vi ? "Chưa tìm thấy ffmpeg/ffprobe (/opt/homebrew/bin/ffmpeg)."
                         : "ffmpeg/ffprobe not found."
            Notifier.post(title: title, body: msg)
            completion?(msg, [])
            return
        }
        Notifier.requestPermission()

        DispatchQueue.global(qos: .userInitiated).async {
            var outputs: [URL] = []
            var failures: [String] = []
            var notes: [String] = []

            for input in inputs {
                let outcome = processSingle(input: input, mode: mode, ffmpeg: ffmpeg, ffprobe: ffprobe, vi: vi)
                switch outcome {
                case let .success(output, note):
                    outputs.append(output)
                    if let note { notes.append(note) }
                case let .failure(reason):
                    log.error("video quick process failed for \(input.lastPathComponent, privacy: .public): \(reason, privacy: .public)")
                    failures.append("\(input.lastPathComponent) (\(reason))")
                }
            }

            DispatchQueue.main.async {
                var body: String
                if !outputs.isEmpty {
                    body = vi ? "Xong \(outputs.count)/\(inputs.count) video."
                              : "Done \(outputs.count)/\(inputs.count) videos."
                    if let firstNote = notes.first { body += " " + firstNote }
                } else {
                    body = vi ? "Không xử lý được video nào." : "Failed to process videos."
                }
                if !failures.isEmpty {
                    body += (vi ? " Lỗi: " : " Errors: ") + failures.joined(separator: "; ")
                }
                Notifier.post(title: title, body: body)
                if !outputs.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(Array(outputs.prefix(50)))
                }
                completion?(body, outputs)
            }
        }
    }

    private enum SingleOutcome {
        case success(URL, String?)
        case failure(String)
    }

    private static func processSingle(input: URL,
                                      mode: Mode,
                                      ffmpeg: String,
                                      ffprobe: String,
                                      vi: Bool) -> SingleOutcome {
        guard let probe = probeMedia(input: input, ffprobe: ffprobe) else {
            return .failure(vi ? "không đọc được thông tin video" : "probe failed")
        }
        guard probe.hasAudio else {
            return .failure(vi ? "video không có âm thanh" : "no audio track")
        }

        let suffix = mode == .trimSilenceAndNormalize ? "-gon" : "-14lufs"
        let output = uniqueOutputURL(near: input, suffix: suffix, ext: "mp4")

        switch mode {
        case .normalizeAudio:
            let ok = runNormalizeOnly(input: input, output: output, probe: probe, ffmpeg: ffmpeg)
            return ok
                ? .success(output, nil)
                : .failure(vi ? "ffmpeg lỗi" : "ffmpeg failed")

        case .trimSilenceAndNormalize:
            let segments = detectNonSilentSegments(input: input, duration: probe.duration, ffmpeg: ffmpeg)
            if segments.isEmpty {
                return .failure(vi ? "toàn bộ video bị coi là im lặng" : "all silent")
            }
            let keptDuration = segments.reduce(0.0) { $0 + ($1.end - $1.start) }
            let trimmedSeconds = max(0, probe.duration - keptDuration)
            if segments.count == 1 && trimmedSeconds < 0.35 {
                let ok = runNormalizeOnly(input: input, output: output, probe: probe, ffmpeg: ffmpeg)
                let note = vi ? "Không có đoạn im lặng đáng kể, chỉ cân âm lượng."
                              : "No significant silence found; normalized audio only."
                return ok ? .success(output, note) : .failure(vi ? "ffmpeg lỗi" : "ffmpeg failed")
            }
            let ok = runTrimAndNormalize(input: input, output: output, segments: segments,
                                         hasVideo: probe.hasVideo, ffmpeg: ffmpeg)
            if ok {
                let note = vi ? String(format: "Đã cắt %.1fs im lặng.", trimmedSeconds)
                              : String(format: "Trimmed %.1fs of silence.", trimmedSeconds)
                return .success(output, note)
            }
            return .failure(vi ? "ffmpeg lỗi khi ghép đoạn" : "ffmpeg trim failed")
        }
    }

    private static func probeMedia(input: URL, ffprobe: String) -> ProbeInfo? {
        let res = Shell.run(ffprobe, [
            "-v", "error",
            "-show_entries", "format=duration:stream=codec_type",
            "-of", "json",
            input.path,
        ], timeout: 15, maxOutputBytes: 1024 * 1024)
        guard res.status == 0,
              let data = res.output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let format = json["format"] as? [String: Any]
        let duration = (format?["duration"] as? String).flatMap(Double.init) ?? 0
        let streams = json["streams"] as? [[String: Any]] ?? []
        let types = Set(streams.compactMap { $0["codec_type"] as? String })
        guard duration > 0 else { return nil }
        return ProbeInfo(duration: duration,
                         hasVideo: types.contains("video"),
                         hasAudio: types.contains("audio"))
    }

    private static func runNormalizeOnly(input: URL, output: URL, probe: ProbeInfo, ffmpeg: String) -> Bool {
        if probe.hasVideo {
            // Thử giữ nguyên video stream để xuất cực nhanh; nếu container không hợp thì encode lại.
            let copyArgs = [
                "-y", "-hide_banner", "-nostdin",
                "-i", input.path,
                "-c:v", "copy",
                "-af", "loudnorm=I=-14:TP=-1.5:LRA=11",
                "-c:a", "aac", "-b:a", "192k",
                "-movflags", "+faststart",
                output.path,
            ]
            if Shell.run(ffmpeg, copyArgs, timeout: 300, maxOutputBytes: 2 * 1024 * 1024).status == 0 {
                return true
            }
            try? FileManager.default.removeItem(at: output)
            let encodeArgs = [
                "-y", "-hide_banner", "-nostdin",
                "-i", input.path,
                "-c:v", "h264_videotoolbox", "-q:v", "65", "-pix_fmt", "yuv420p",
                "-af", "loudnorm=I=-14:TP=-1.5:LRA=11",
                "-c:a", "aac", "-b:a", "192k",
                "-movflags", "+faststart",
                output.path,
            ]
            return Shell.run(ffmpeg, encodeArgs, timeout: 600, maxOutputBytes: 2 * 1024 * 1024).status == 0
        }
        let audioArgs = [
            "-y", "-hide_banner", "-nostdin",
            "-i", input.path,
            "-vn",
            "-af", "loudnorm=I=-14:TP=-1.5:LRA=11",
            "-c:a", "aac", "-b:a", "192k",
            output.path,
        ]
        return Shell.run(ffmpeg, audioArgs, timeout: 300, maxOutputBytes: 2 * 1024 * 1024).status == 0
    }

    private static func detectNonSilentSegments(input: URL, duration: Double, ffmpeg: String) -> [Segment] {
        let res = Shell.run(ffmpeg, [
            "-hide_banner", "-nostdin",
            "-i", input.path,
            "-vn",
            "-af", "silencedetect=noise=-35dB:d=0.45",
            "-f", "null", "-",
        ], timeout: 180, maxOutputBytes: 8 * 1024 * 1024)
        let silences = parseSilenceIntervals(from: res.output, totalDuration: duration)
        return invertSilences(silences, totalDuration: duration)
    }

    private static func parseSilenceIntervals(from logText: String, totalDuration: Double) -> [Segment] {
        var result: [Segment] = []
        var openStart: Double?
        let startRegex = try? NSRegularExpression(pattern: #"silence_start:\s*([0-9]+(?:\.[0-9]+)?)"#)
        let endRegex = try? NSRegularExpression(pattern: #"silence_end:\s*([0-9]+(?:\.[0-9]+)?)"#)

        for line in logText.split(whereSeparator: \.isNewline) {
            let s = String(line)
            let range = NSRange(s.startIndex..<s.endIndex, in: s)
            if let m = startRegex?.firstMatch(in: s, range: range),
               let r = Range(m.range(at: 1), in: s),
               let val = Double(s[r]) {
                openStart = val
            } else if let m = endRegex?.firstMatch(in: s, range: range),
                      let r = Range(m.range(at: 1), in: s),
                      let val = Double(s[r]) {
                let start = openStart ?? 0
                if val > start {
                    result.append(Segment(start: start, end: min(val, totalDuration)))
                }
                openStart = nil
            }
        }
        if let trailing = openStart, trailing < totalDuration {
            result.append(Segment(start: trailing, end: totalDuration))
        }
        return result
    }

    private static func invertSilences(_ silences: [Segment], totalDuration: Double) -> [Segment] {
        let pad = 0.08
        var cursor = 0.0
        var kept: [Segment] = []
        for silence in silences.sorted(by: { $0.start < $1.start }) {
            let segStart = max(0, cursor - pad)
            let segEnd = min(totalDuration, silence.start + pad)
            if segEnd - segStart >= 0.05 {
                kept.append(Segment(start: segStart, end: segEnd))
            }
            cursor = max(cursor, silence.end)
        }
        if totalDuration - cursor >= 0.05 {
            kept.append(Segment(start: max(0, cursor - pad), end: totalDuration))
        }
        // Gộp các đoạn chồng lên nhau hoặc cách nhau < 0.15s.
        var merged: [Segment] = []
        for seg in kept {
            if let last = merged.last, seg.start - last.end < 0.15 {
                merged[merged.count - 1].end = max(last.end, seg.end)
            } else {
                merged.append(seg)
            }
        }
        return merged
    }

    private static func runTrimAndNormalize(input: URL,
                                            output: URL,
                                            segments: [Segment],
                                            hasVideo: Bool,
                                            ffmpeg: String) -> Bool {
        var filterLines: [String] = []
        var concatInputs = ""
        for (i, seg) in segments.enumerated() {
            let startStr = String(format: "%.3f", seg.start)
            let endStr = String(format: "%.3f", seg.end)
            if hasVideo {
                filterLines.append("[0:v]trim=start=\(startStr):end=\(endStr),setpts=PTS-STARTPTS[v\(i)];")
            }
            filterLines.append("[0:a]atrim=start=\(startStr):end=\(endStr),asetpts=PTS-STARTPTS[a\(i)];")
            concatInputs += hasVideo ? "[v\(i)][a\(i)]" : "[a\(i)]"
        }
        if hasVideo {
            filterLines.append("\(concatInputs)concat=n=\(segments.count):v=1:a=1[vc][ac];")
            filterLines.append("[ac]loudnorm=I=-14:TP=-1.5:LRA=11[aout]")
        } else {
            filterLines.append("\(concatInputs)concat=n=\(segments.count):v=0:a=1[ac];")
            filterLines.append("[ac]loudnorm=I=-14:TP=-1.5:LRA=11[aout]")
        }

        let filterGraph = filterLines.joined()
        var args = [
            "-y", "-hide_banner", "-nostdin",
            "-i", input.path,
            "-filter_complex", filterGraph,
        ]
        if hasVideo {
            args += ["-map", "[vc]", "-map", "[aout]",
                     "-c:v", "h264_videotoolbox", "-q:v", "65", "-pix_fmt", "yuv420p"]
        } else {
            args += ["-map", "[aout]"]
        }
        args += ["-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", output.path]
        return Shell.run(ffmpeg, args, timeout: 600, maxOutputBytes: 4 * 1024 * 1024).status == 0
    }

    private static func uniqueOutputURL(near input: URL, suffix: String, ext: String) -> URL {
        let dir = input.deletingLastPathComponent()
        let stem = input.deletingPathExtension().lastPathComponent
        var candidate = dir.appendingPathComponent("\(stem)\(suffix).\(ext)")
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(stem)\(suffix)-\(index).\(ext)")
            index += 1
        }
        return candidate
    }
}
