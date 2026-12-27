import AppKit
import Combine
import Foundation

/// One Spotlight hit, plus the labels we add when several results share a name.
struct FileHit: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let path: String
    let lastUsed: Date?
    let modified: Date?
    var isMostRecentlyOpened: Bool = false
    var isMostRecentlyModified: Bool = false
    /// How loosely the path matched. Lower comes first; zero is an exact match.
    var matchScore: Int = 0
    var dragIdentity: FileIdentity?
    var application: ApplicationInfo?
    var copies: [FileHit] = []

    /// The newer of the two dates. Files with no open record still sort by when they changed.
    var lastActivity: Date { max(lastUsed ?? .distantPast, modified ?? .distantPast) }

    var url: URL { URL(fileURLWithPath: path) }
}

enum SearchPhase: Equatable {
    case idle
    case searching
    case done
    case failed(String)
}

