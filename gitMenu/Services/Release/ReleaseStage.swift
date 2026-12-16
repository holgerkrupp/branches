import Foundation

/// Where a version that is not live yet stands, as the overviews group them.
nonisolated public enum ReleaseStage: String, CaseIterable, Identifiable, Sendable {
    case preparing, waiting, rejected
    /// Everything else, such as pending developer release. Shown with its own state label.
    case other

    public var id: String { rawValue }

    public init(state: String) {
        switch state {
        case "PREPARE_FOR_SUBMISSION": self = .preparing
        case "READY_FOR_REVIEW", "WAITING_FOR_REVIEW", "IN_REVIEW", "WAITING_FOR_EXPORT_COMPLIANCE": self = .waiting
        case "REJECTED", "METADATA_REJECTED", "INVALID_BINARY": self = .rejected
        default: self = .other
        }
    }

    /// Whether nothing moves until the developer does something about it.
    public static func needsAttention(_ state: String) -> Bool {
        ReleaseStage(state: state) == .rejected || state == "PENDING_DEVELOPER_RELEASE"
    }
}
