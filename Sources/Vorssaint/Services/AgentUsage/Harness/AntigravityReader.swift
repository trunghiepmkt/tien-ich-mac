// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Chuyển các dòng sự kiện JSON từ `AgentAntigravityReader` thành `AgentLogEntry`
/// để hiện trên Dynamic Island (trạng thái chạy, thông báo hoàn tất, bản đồ hoạt động & dự án).
struct AntigravityReader: AgentHarnessReader {
    var provider: AgentProvider { .antigravity }

    func parse(_ line: Data, state: inout AgentLogState, now: Date) -> [AgentLogEntry] {
        guard let json = AgentLogParser.object(line),
              let type = json["type"] as? String else { return [] }
        if type == "reset" {
            state.antigravityRunningStarted.removeAll()
            state.turnOpen = false
            return [.reset(now)]
        }
        guard type == "antigravity",
              let id = json["id"] as? String, !id.isEmpty else { return [] }

        let parentID = json["parent_id"] as? String ?? ""
        let project = json["project"] as? String ?? ""
        let running = json["running"] as? Bool ?? false
        let killed = json["killed"] as? Bool ?? false
        let steps = (json["steps"] as? NSNumber)?.intValue ?? 0
        let stepDelta = (json["step_delta"] as? NSNumber)?.intValue ?? 0
        let modifiedAt = (json["modified_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? now
        let startedAt = (json["started_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? modifiedAt

        state.session = id
        state.parentSession = parentID
        state.project = project
        state.model = "Antigravity"

        var entries: [AgentLogEntry] = []

        if running {
            if state.antigravityRunningStarted[id] == nil {
                state.antigravityRunningStarted[id] = startedAt
                entries.append(.turnBegan(startedAt))
                entries.append(.turnContext(model: "Antigravity", project: project))
            } else {
                entries.append(.turnActive(modifiedAt))
                if !project.isEmpty {
                    entries.append(.turnContext(model: "Antigravity", project: project))
                }
            }
        } else if let started = state.antigravityRunningStarted.removeValue(forKey: id) {
            let duration = modifiedAt >= started ? modifiedAt.timeIntervalSince(started) : nil
            entries.append(.turnEnded(modifiedAt, completed: !killed, duration: duration))
        }

        if stepDelta > 0 {
            let key = "antigravity:\(id):\(steps)"
            let record = AgentUsageRecord(
                provider: .antigravity,
                date: modifiedAt,
                model: "Antigravity",
                project: project,
                session: id,
                requests: stepDelta,
                tokens: AgentTokens(),
                cost: nil,
                savings: 0,
                reportedCost: false)
            entries.append(.usage(key: key, record: record, billable: AgentBillable(tokens: AgentTokens())))
        }

        state.turnOpen = !state.antigravityRunningStarted.isEmpty
        return entries
    }
}
