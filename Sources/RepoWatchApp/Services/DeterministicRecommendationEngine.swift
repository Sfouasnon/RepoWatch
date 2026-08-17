import Foundation

enum DeterministicRecommendationEngine {
    static func analyzeGitRepository(root: String, porcelainStatus: String) -> [RepositoryRecommendation] {
        let changes = parsePorcelain(porcelainStatus)
        var recommendations = ignorePatternRecommendations(
            root: root,
            untrackedPaths: changes.untracked
        )

        let lockfiles = Set(["package-lock.json", "pnpm-lock.yaml", "yarn.lock", "Package.resolved", "Podfile.lock"])
        let manifests = Set(["package.json", "Package.swift", "Podfile"])
        for path in changes.tracked.filter({ lockfiles.contains(URL(fileURLWithPath: $0).lastPathComponent) }).sorted() {
            let relatedManifestChanged = changes.tracked.contains {
                manifests.contains(URL(fileURLWithPath: $0).lastPathComponent)
            }
            let filename = URL(fileURLWithPath: path).lastPathComponent
            recommendations.append(RepositoryRecommendation(
                id: "review-lockfile:\(path)",
                kind: .reviewLockfile,
                title: "Review changed lockfile",
                detail: relatedManifestChanged
                    ? "\(filename) changed with a dependency manifest. Review the generated diff before committing it; lockfiles should normally remain tracked."
                    : "\(filename) changed without its dependency manifest. This can be package-manager metadata churn or an install side effect. Review the diff rather than ignoring the file.",
                targetPath: path,
                pattern: nil
            ))
        }

        return recommendations
    }

    static func viteTimestampPatterns(in paths: [String]) -> [(pattern: String, count: Int)] {
        let groups = Dictionary(grouping: paths.filter { path in
            let name = URL(fileURLWithPath: path).lastPathComponent
            return name.hasPrefix("vite.config.js.timestamp-") && name.hasSuffix(".mjs")
        }) { path in
            let directory = (path as NSString).deletingLastPathComponent
            return directory == "." ? "" : directory
        }

        return groups.compactMap { directory, matches in
            guard matches.count >= 2 else { return nil }
            let prefix = directory.isEmpty ? "" : directory + "/"
            return (prefix + "vite.config.js.timestamp-*.mjs", matches.count)
        }
        .sorted { $0.pattern < $1.pattern }
    }

    static func parsePorcelain(_ output: String) -> (tracked: [String], untracked: [String]) {
        var tracked: [String] = []
        var untracked: [String] = []
        for line in output.split(separator: "\n") {
            let value = String(line)
            guard value.count >= 4 else { continue }
            let rawPath = String(value.dropFirst(3)).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let path = rawPath.components(separatedBy: " -> ").last ?? rawPath
            if value.hasPrefix("?? ") {
                untracked.append(path)
            } else {
                tracked.append(path)
            }
        }
        return (tracked, untracked)
    }

    private static func ignorePatternRecommendations(root: String, untrackedPaths: [String]) -> [RepositoryRecommendation] {
        let ignoreURL = URL(fileURLWithPath: root).appendingPathComponent(".gitignore")
        let existing = (try? String(contentsOf: ignoreURL, encoding: .utf8)) ?? ""
        let rules = Set(existing.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })

        return viteTimestampPatterns(in: untrackedPaths).compactMap { match in
            guard !rules.contains(match.pattern) else { return nil }
            return RepositoryRecommendation(
                id: "ignore-pattern:\(match.pattern)",
                kind: .ignorePattern,
                title: "Ignore \(match.count) generated Vite files",
                detail: "These untracked timestamp files share a known Vite-generated pattern. Preview adding \(match.pattern) to .gitignore.",
                targetPath: nil,
                pattern: match.pattern
            )
        }
    }
}
