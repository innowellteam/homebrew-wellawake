import Foundation

@main
struct ReleaseTests {
    static func main() {
        precondition(isNewer("2.4.0", than: "2.3.2"))
        precondition(isNewer("2.10.0", than: "2.9.9"))
        precondition(isNewer("2.4.1", than: "2.4"))
        precondition(!isNewer("2.4", than: "2.4.0"))
        precondition(!isNewer("2.4.0", than: "2.4.0"))
        precondition(!isNewer("2.3.9", than: "2.4.0"))

        let json = """
            {"tag_name": "v2.4.0", "assets": [
              {"name": "WellAwake-2.4.0.dmg", "browser_download_url": "https://example.com/WellAwake-2.4.0.dmg"},
              {"name": "WellAwake-2.4.0.zip", "browser_download_url": "https://example.com/WellAwake-2.4.0.zip"}]}
            """
        precondition(latestRelease(fromGitHubJSON: Data(json.utf8)) == LatestRelease(version: "2.4.0", zipURL: URL(string: "https://example.com/WellAwake-2.4.0.zip")!))
        // A release without the updater's zip, or with an unexpected tag, offers nothing.
        precondition(latestRelease(fromGitHubJSON: Data(#"{"tag_name": "v2.4.0", "assets": [{"name": "WellAwake-2.4.0.dmg", "browser_download_url": "https://example.com/a.dmg"}]}"#.utf8)) == nil)
        precondition(latestRelease(fromGitHubJSON: Data(#"{"tag_name": "2.4.0", "assets": []}"#.utf8)) == nil)
        precondition(latestRelease(fromGitHubJSON: Data(#"{"message": "Not Found"}"#.utf8)) == nil)

        precondition(isApplicationsInstall("/Applications/WellAwake.app", home: "/Users/a"))
        precondition(isApplicationsInstall("/Users/a/Applications/WellAwake.app", home: "/Users/a"))
        precondition(!isApplicationsInstall("/Volumes/WellAwake/WellAwake.app", home: "/Users/a"))
        precondition(!isApplicationsInstall("/Users/a/Downloads/WellAwake.app", home: "/Users/a"))
        precondition(!isApplicationsInstall("/opt/homebrew/Cellar/wellawake/2.4.0/WellAwake.app", home: "/Users/a"))
        print("release checks passed")
    }
}
