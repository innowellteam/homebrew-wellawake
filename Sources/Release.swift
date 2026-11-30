import Foundation

// The download version of WellAwake: what a GitHub release offers, and where a copy counts as installed.
// No AppKit here, so Tests/ReleaseTests.swift can build it on its own.

// The repo's newest release, as GitHub's API describes it. Each release carries WellAwake-<version>.zip
// for the updater, next to the .dmg people download (`make release`).
let latestReleaseURL = "https://api.github.com/repos/innowellteam/homebrew-wellawake/releases/latest"

struct LatestRelease: Equatable {
    let version: String
    let zipURL: URL
}

// Nil when the reply isn't a release with a vX.Y.Z tag and its zip, which `make publish` always attaches.
func latestRelease(fromGitHubJSON data: Data) -> LatestRelease? {
    struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        let tag_name: String
        let assets: [Asset]
    }
    guard let release = try? JSONDecoder().decode(Release.self, from: data), release.tag_name.hasPrefix("v") else { return nil }
    let version = String(release.tag_name.dropFirst())
    guard let zip = release.assets.first(where: { $0.name == "WellAwake-\(version).zip" }) else { return nil }
    return LatestRelease(version: version, zipURL: zip.browser_download_url)
}

// Compares versions such as 2.4.0 and 2.10.1 number by number. A missing number counts as 0.
func isNewer(_ candidate: String, than current: String) -> Bool {
    let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
    let b = current.split(separator: ".").map { Int($0) ?? 0 }
    for i in 0..<max(a.count, b.count) {
        let (x, y) = (i < a.count ? a[i] : 0, i < b.count ? b[i] : 0)
        if x != y { return x > y }
    }
    return false
}

// A downloaded copy keeps itself up to date only from an Applications folder. Anywhere else it's a
// local build, or still in Downloads or on the disk image, where macOS runs it from a hidden read-only
// copy (App Translocation) that can't be replaced.
func isApplicationsInstall(_ bundlePath: String, home: String) -> Bool {
    ["/Applications/WellAwake.app", "\(home)/Applications/WellAwake.app"].contains(bundlePath)
}
