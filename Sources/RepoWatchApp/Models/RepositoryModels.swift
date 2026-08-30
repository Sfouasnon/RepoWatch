import Foundation
import SwiftUI

enum StoplightStatus: String, Codable, CaseIterable, Identifiable {
    case green
    case yellow
    case red
    case unknown

    var id: String { rawValue }

    var label: String {
        switch self {
        case .green: "Updated"
        case .yellow: "Needs review"
        case .red: "Needs attention"
        case .unknown: "Not checked"
        }
    }

    var color: Color {
        switch self {
        case .green: Color(red: 0.20, green: 0.72, blue: 0.43)
        case .yellow: Color(red: 0.95, green: 0.67, blue: 0.16)
        case .red: Color(red: 0.90, green: 0.27, blue: 0.31)
        case .unknown: Color.secondary
        }
    }

    var severity: Int {
        switch self {
        case .unknown: 0
        case .green: 1
        case .yellow: 2
        case .red: 3
        }
    }

    static func worst(_ statuses: [StoplightStatus]) -> StoplightStatus {
        statuses.max(by: { $0.severity < $1.severity }) ?? .unknown
    }
}

enum CheckKind: String, Codable, CaseIterable, Identifiable {
    case git = "Git"
    case github = "GitHub"
    case vercel = "Vercel"
    case supabase = "Supabase"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .git: "arrow.triangle.branch"
        case .github: "cloud"
        case .vercel: "triangle.fill"
        case .supabase: "cylinder.split.1x2"
        }
    }
}

struct Finding: Identifiable, Codable, Hashable {
    let id: UUID
    let kind: CheckKind
    let status: StoplightStatus
    let title: String
    let detail: String

    init(
        id: UUID = UUID(),
        kind: CheckKind,
        status: StoplightStatus,
        title: String,
        detail: String
    ) {
        self.id = id
        self.kind = kind
        self.status = status
        self.title = title
        self.detail = detail
    }
}

struct IntegrationResult: Identifiable, Codable, Hashable {
    var id: String { kind.rawValue }
    let kind: CheckKind
    let status: StoplightStatus
    let title: String
    let detail: String
    let isActive: Bool
}

enum RepositoryRecommendationKind: String, Codable, Hashable {
    case nestedRepository
    case ignorePattern
    case reviewLockfile

    var symbol: String {
        switch self {
        case .nestedRepository: "folder.badge.gearshape"
        case .ignorePattern: "eye.slash"
        case .reviewLockfile: "doc.text.magnifyingglass"
        }
    }

    var actionLabel: String {
        switch self {
        case .nestedRepository: "Use This Folder"
        case .ignorePattern: "Preview Ignore Rule"
        case .reviewLockfile: "View Git Status"
        }
    }
}

struct RepositoryRecommendation: Identifiable, Codable, Hashable {
    let id: String
    let kind: RepositoryRecommendationKind
    let title: String
    let detail: String
    let targetPath: String?
    let pattern: String?
}

struct RepositoryRecord: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var path: String
    let addedAt: Date
    var checkVercel: Bool
    var checkSupabase: Bool
    /// Optional so previously persisted records keep decoding; nil means enabled.
    var autoUpdate: Bool?

    /// Whether this repository participates in safe auto-updates (default on;
    /// the global auto-update setting still gates automatic runs).
    var autoUpdateEnabled: Bool {
        get { autoUpdate ?? true }
        set { autoUpdate = newValue }
    }

    init(
        id: UUID = UUID(),
        name: String,
        path: String,
        addedAt: Date = Date(),
        checkVercel: Bool = true,
        checkSupabase: Bool = true,
        autoUpdate: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.addedAt = addedAt
        self.checkVercel = checkVercel
        self.checkSupabase = checkSupabase
        self.autoUpdate = autoUpdate
    }
}

struct RepositorySnapshot: Identifiable, Codable, Hashable {
    var id: UUID { repositoryID }
    let repositoryID: UUID
    let scannedAt: Date
    let status: StoplightStatus
    let summary: String
    let branch: String?
    let remoteURL: String?
    let headSHA: String?
    let upstreamSHA: String?
    let aheadCount: Int
    let behindCount: Int
    let modifiedCount: Int
    let untrackedCount: Int
    let findings: [Finding]
    let integrations: [IntegrationResult]
    var recommendations: [RepositoryRecommendation]? = nil

    var suggestedActions: [RepositoryRecommendation] { recommendations ?? [] }

    static func unknown(for repositoryID: UUID) -> RepositorySnapshot {
        RepositorySnapshot(
            repositoryID: repositoryID,
            scannedAt: .distantPast,
            status: .unknown,
            summary: "Waiting for first scan",
            branch: nil,
            remoteURL: nil,
            headSHA: nil,
            upstreamSHA: nil,
            aheadCount: 0,
            behindCount: 0,
            modifiedCount: 0,
            untrackedCount: 0,
            findings: [],
            integrations: [],
            recommendations: []
        )
    }
}

enum ScanInterval: String, Codable, CaseIterable, Identifiable {
    case manual
    case fifteenMinutes
    case hourly
    case daily
    case weekly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .manual: "Manual"
        case .fifteenMinutes: "Every 15 minutes"
        case .hourly: "Hourly"
        case .daily: "Daily"
        case .weekly: "Weekly"
        }
    }

    var seconds: TimeInterval? {
        switch self {
        case .manual: nil
        case .fifteenMinutes: 15 * 60
        case .hourly: 60 * 60
        case .daily: 24 * 60 * 60
        case .weekly: 7 * 24 * 60 * 60
        }
    }
}

struct PersistedState: Codable {
    var repositories: [RepositoryRecord]
    var snapshots: [RepositorySnapshot]
    var scanInterval: ScanInterval
    var snapshotHistory: [RepositorySnapshot]? = nil
    var notificationsEnabled: Bool? = nil
    var autoUpdateEnabled: Bool? = nil

    static let empty = PersistedState(
        repositories: [],
        snapshots: [],
        scanInterval: .manual,
        snapshotHistory: [],
        notificationsEnabled: false
    )
}
