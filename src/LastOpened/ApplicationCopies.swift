import CryptoKit
import Darwin
import Foundation
import Security

/// Only the search application's own signed build manifest may relate different IDs.
/// It pins an exact bundle ID and either a CodeDirectory or signed executable hash.
struct ApplicationInfo: Equatable, Sendable {
    enum Family: Hashable, Sendable {
        case localBuild
        case signed(String, String, String)
        case identical(String, Data)
    }

    let family: Family?
    let version: String
    let build: String
    let priority: Int
    let executable: String
    let bundleFile: FileIdentity
    let plistFile: FileIdentity
    let binaryFile: FileIdentity

    private static let related = Bundle.main.object(forInfoDictionaryKey: "LastOpenedRelatedBuilds")
        as? [String: [String: Int]] ?? [:]

    private static func identity(_ path: String, directory: Bool = false) -> FileIdentity? {
        var info = stat()
        guard lstat(path, &info) == 0,
              (info.st_mode & S_IFMT) == (directory ? S_IFDIR : S_IFREG) else { return nil }
        return FileIdentity(info)
    }

    init?(_ path: String) {
        let contents = path + "/Contents"
        let plist = contents + "/Info.plist"
        guard SearchRoot.localPath(path), let dir = Self.identity(path, directory: true),
              let meta = Self.identity(plist), meta.size <= 2_000_000,
              let data = try? Data(contentsOf: URL(fileURLWithPath: plist)),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundlePackageType"] as? String == "APPL",
              let name = info["CFBundleExecutable"] as? String, !name.isEmpty, !name.contains("/"),
              let binary = Self.identity(contents + "/MacOS/" + name),
              FileManager.default.isExecutableFile(atPath: contents + "/MacOS/" + name) else { return nil }
        bundleFile = dir
        plistFile = meta
        binaryFile = binary
        executable = name
        version = info["CFBundleShortVersionString"] as? String ?? ""
        build = info["CFBundleVersion"] as? String ?? ""
        (family, priority) = Self.classify(path, id: info["CFBundleIdentifier"] as? String, name: name)
    }

    /// A stale row must not target a replacement at the same path.
    func stillMatches(_ path: String) -> Bool {
        Self.identity(path, directory: true) == bundleFile &&
        Self.identity(path + "/Contents/Info.plist") == plistFile &&
        Self.identity(path + "/Contents/MacOS/" + executable) == binaryFile &&
        FileManager.default.isExecutableFile(atPath: path + "/Contents/MacOS/" + executable)
    }

    private static func classify(_ path: String, id: String?, name: String) -> (Family?, Int) {
        var code: SecStaticCode?
        var details: CFDictionary?
        guard let id, id.contains("."), !id.split(separator: ".", omittingEmptySubsequences: false).contains(""),
              id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                  (97...122).contains($0) || $0 == 45 || $0 == 46 }),
              SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
              let code, SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation),
                                                      &details) == errSecSuccess,
              let details = details as? [String: Any],
              details[kSecCodeInfoIdentifier as String] as? String == id,
              let hash = details[kSecCodeInfoUnique as String] as? Data, !hash.isEmpty else { return (nil, 0) }

        let pin = related[id].flatMap { builds -> Int? in
            let cdHash = hash.map { String(format: "%02x", $0) }.joined()
            if let rank = builds[cdHash] { return rank }
            // Early builds recorded only a SHA-256 of the signed executable.
            let file = path + "/Contents/MacOS/" + name
            guard builds.keys.contains(where: { $0.count == 64 }),
                  let size = identity(file)?.size, size < 16_000_000,
                  let bytes = try? Data(contentsOf: URL(fileURLWithPath: file)) else { return nil }
            return builds[SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()]
        }
        let own = !related.isEmpty && id == Bundle.main.bundleIdentifier && hash == ownHash
        // Check the full executable before relying on ad-hoc code identity. For
        // publisher-signed apps verify the signed metadata without a resource walk.
        let hasCertificates = details[kSecCodeInfoCertificates as String] != nil
        let flags = !hasCertificates || pin != nil || own ? kSecCSDoNotValidateResources : kSecCSBasicValidateOnly
        guard SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: flags), nil) == errSecSuccess
        else { return (nil, 0) }
        if let pin { return (.localBuild, pin) }
        if own { return (.localBuild, 1) }
        // An ad-hoc signature doesn't prove a shared publisher across releases.
        if hasCertificates, let team = details[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty {
            return (.signed(id, name, team), 0)
        }
        var apple: SecRequirement?
        if hasCertificates,
           SecRequirementCreateWithString("anchor apple" as CFString, [], &apple) == errSecSuccess,
           let apple, SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: flags), apple) == errSecSuccess {
            return (.signed(id, name, "Apple"), 0)
        }
        return (.identical(id, hash), 0)
    }

    private static let ownHash: Data? = {
        var current: SecCode?
        var code: SecStaticCode?
        var details: CFDictionary?
        guard SecCodeCopySelf([], &current) == errSecSuccess, let current,
              SecCodeCopyStaticCode(current, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &details) == errSecSuccess else { return nil }
        return (details as? [String: Any])?[kSecCodeInfoUnique as String] as? Data
    }()
}

/// Per-query cache. All disk and signing work stays on the detached search task.
struct ApplicationCopies {
    let running: Set<String>
    let installations: [String]
    private var inspected: [String: ApplicationInfo?] = [:]

    init(_ catalog: AppSearch.Matches) {
        running = catalog.running
        installations = catalog.installations
    }

    mutating func rows(_ apps: [FileHit], version: String?) -> [FileHit] {
        var singles: [FileHit] = []
        var groups: [ApplicationInfo.Family: [FileHit]] = [:]
        for var hit in apps {
            if Task.isCancelled { return [] }
            if let cached = inspected[hit.path] { hit.application = cached }
            else {
                hit.application = ApplicationInfo(hit.path)
                inspected[hit.path] = .some(hit.application)
            }
            if let version, hit.application?.version != version && hit.application?.build != version { continue }
            guard let key = hit.application?.family else { singles.append(hit); continue }
            groups[key, default: []].append(hit)
        }
        for members in groups.values {
            let ordered = members.map { (hit: $0, rank: rank($0)) }.sorted {
                if $0.rank != $1.rank { return $0.rank < $1.rank }
                if $0.hit.lastUsed != $1.hit.lastUsed {
                    return ($0.hit.lastUsed ?? .distantPast) > ($1.hit.lastUsed ?? .distantPast)
                }
                return $0.hit.path < $1.hit.path
            }.map(\.hit)
            var first = ordered[0]
            first.copies = Array(ordered.dropFirst())
            first.matchScore = members.map(\.matchScore).min() ?? first.matchScore
            singles.append(first)
        }
        return singles
    }

    private static let developmentFolders: Set<String> = [
        "build", ".build", "dist", "deriveddata", "workspaces", "worktree", "worktrees",
        "stage", "staging", "qa", "packaging", "rebuilt", "rebuild", "temp", "tmp"
    ]

    private func rank(_ hit: FileHit) -> (Int, Int, Int) {
        let priority = hit.application?.priority ?? 0
        let installation = installations.first { hit.path.hasPrefix($0 + "/") }
        let relative = hit.path.dropFirst(installation?.count ?? 0)
        let dev = relative.split(separator: "/").dropLast().contains { part in
            let folder = part.lowercased()
            return Self.developmentFolders.contains(folder)
                || folder.hasPrefix("worktree-") || folder.hasPrefix("recheck.")
        }
        return (running.contains(hit.path) ? 0 : 1, dev ? 2 : (installation == nil ? 1 : 0), priority)
    }
}
