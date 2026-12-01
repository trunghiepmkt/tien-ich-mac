// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation
import SQLite3

/// Theo dõi trạng thái từng hội thoại đã đọc từ một cơ sở dữ liệu Antigravity
/// (`conversation_summaries.db`), giữ trong RAM và đọc lại khi app khởi động.
struct AgentAntigravityProgress {
    struct Entry: Equatable {
        var status: String
        var notFullyIdle: Bool
        var stepCount: Int
        var modifiedTime: String
    }

    var entries: [String: Entry] = [:]
    var initialLoaded = false
}

/// Đọc trạng thái các phiên Antigravity từ SQLite (`conversation_summaries.db`)
/// tại T3 Code (`~/.t3/userdata/providers/antigravity/*/antigravity-acp`),
/// Antigravity CLI (`~/.gemini/antigravity-cli`) và Antigravity Desktop (`~/.gemini/antigravity`).
/// Chỉ đọc metadata trạng thái, số bước và tên thư mục dự án — không đọc nội dung hội thoại.
enum AgentAntigravityReader {
    static let database = "conversation_summaries.db"

    static func modified(_ path: String) -> Date? {
        var info = stat()
        guard stat(path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        var wal = stat()
        let walModified = stat(path + "-wal", &wal) == 0 ? date(wal.st_mtimespec) : .distantPast
        return max(date(info.st_mtimespec), walModified)
    }

    private static func date(_ time: timespec) -> Date {
        Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1_000_000_000)
    }

    static func readAppended(_ cursor: AgentLogCursor,
                             since horizon: Date = .distantPast,
                             shouldContinue: () -> Bool = { true },
                             line: (Data) -> Void) {
        guard shouldContinue() else { return }
        var info = stat()
        guard stat(cursor.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { return }
        let identity = UInt64(info.st_ino)
        if identity != cursor.identity {
            let replaced = cursor.identity != 0
            cursor.identity = identity
            cursor.antigravity = AgentAntigravityProgress()
            if replaced, let data = try? JSONSerialization.data(withJSONObject: ["type": "reset"]) {
                line(data)
            }
        }
        cursor.modified = modified(cursor.path) ?? date(info.st_mtimespec)

        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(cursor.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            return
        }
        sqlite3_busy_timeout(db, 2000)

        let query = """
        SELECT conversation_id, workspace_uris, status, not_fully_idle, step_count,
               last_modified_time, last_user_input_time, killed, parent_conversation_id
        FROM conversation_summaries
        ORDER BY last_modified_time ASC
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }

        let isInitial = !cursor.antigravity.initialLoaded
        let now = Date()

        while shouldContinue() && sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = text(stmt, 0), !id.isEmpty else { continue }
            let workspaceURIs = text(stmt, 1) ?? ""
            let status = text(stmt, 2) ?? ""
            let notFullyIdle = sqlite3_column_int64(stmt, 3) != 0
            let stepCount = Int(max(0, sqlite3_column_int64(stmt, 4)))
            let modifiedStr = text(stmt, 5) ?? ""
            let userInputStr = text(stmt, 6) ?? ""
            let killed = sqlite3_column_int64(stmt, 7) != 0
            let parentID = text(stmt, 8) ?? ""

            guard let modifiedAt = parseTimestamp(modifiedStr) ?? parseTimestamp(userInputStr),
                  modifiedAt >= horizon else { continue }
            let startedAt = parseTimestamp(userInputStr) ?? modifiedAt

            let current = AgentAntigravityProgress.Entry(
                status: status,
                notFullyIdle: notFullyIdle,
                stepCount: stepCount,
                modifiedTime: modifiedStr)
            let previous = cursor.antigravity.entries[id]
            guard previous != current else { continue }
            cursor.antigravity.entries[id] = current

            let running = !killed && (status == "CASCADE_RUN_STATUS_RUNNING" || notFullyIdle)
            // Lần quét khởi động chỉ lấy phiên gần nhất để tránh kích nhầm thông báo cũ.
            let isStaleLaunchRunning = isInitial && now.timeIntervalSince(modifiedAt) >= NotchAgentSupport.idleTurn
            let effectiveRunning = running && !isStaleLaunchRunning

            let stepDelta = max(0, stepCount - (previous?.stepCount ?? 0))
            let project = projectName(from: workspaceURIs)
            var payload: [String: Any] = [
                "type": "antigravity",
                "id": id,
                "parent_id": parentID,
                "project": project,
                "running": effectiveRunning,
                "killed": killed,
                "steps": stepCount,
                "step_delta": stepDelta,
                "started_at": startedAt.timeIntervalSince1970,
                "modified_at": modifiedAt.timeIntervalSince1970,
                "is_initial": isInitial,
            ]
            if effectiveRunning && status == "CASCADE_RUN_STATUS_RUNNING" {
                payload["status"] = status
            }
            if let data = try? JSONSerialization.data(withJSONObject: payload) {
                line(data)
            }
        }
        cursor.antigravity.initialLoaded = true
    }

    private static func text(_ stmt: OpaquePointer?, _ column: Int32) -> String? {
        guard sqlite3_column_type(stmt, column) != SQLITE_NULL,
              let pointer = sqlite3_column_text(stmt, column) else { return nil }
        return String(cString: pointer)
    }

    static func projectName(from workspaceURIs: String) -> String {
        let trimmed = workspaceURIs.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var firstURI = trimmed
        if trimmed.hasPrefix("["),
           let data = trimmed.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [String],
           let first = arr.first {
            firstURI = first
        }
        if let url = URL(string: firstURI), url.isFileURL {
            return AgentLogParser.projectName(url.path)
        }
        let decoded = firstURI.removingPercentEncoding ?? firstURI
        if decoded.hasPrefix("file://") {
            return AgentLogParser.projectName(String(decoded.dropFirst("file://".count)))
        }
        return AgentLogParser.projectName(decoded)
    }

    static func parseTimestamp(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        let normalized = s.replacingOccurrences(of: " ", with: "T")
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: normalized) { return d }
        let noFrac = ISO8601DateFormatter()
        noFrac.formatOptions = [.withInternetDateTime]
        return noFrac.date(from: normalized)
    }
}
