import AppKit
import Security
import ServiceManagement

// The download version: WellAwake from the disk image on the repo's GitHub releases, dragged into an
// Applications folder. Brew's copy updates through brew and starts through brew services. This one
// updates itself from the GitHub releases, starts at login through macOS's Login Items, and can add the
// `wellawake` command. Both are the same app; Release.swift has the parts that don't need AppKit.

let innowellTeamID = "3FPL3J4L9H"
let loginItemSetKey = "LoginItemSet"
// Points the updater somewhere else, to test it against a local server. Whatever it points at, an
// update goes in only if Innowell's Developer ID signed it.
let updateFeedKey = "UpdateFeedURL"
let commandLinePath = "/usr/local/bin/wellawake"

let downloadInstall = brewPrefix == nil && isApplicationsInstall(Bundle.main.bundlePath, home: NSHomeDirectory())

// Signed with Innowell's Developer ID Application certificate, and unchanged since.
func signedByInnowell(_ app: URL) -> Bool {
    let requirementText = "identifier \"org.innowell.wellawake\" and anchor apple generic"
        + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
        + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        + " and certificate leaf[subject.OU] = \"\(innowellTeamID)\""
    var code: SecStaticCode?
    var requirement: SecRequirement?
    guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
          SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess, let requirement
    else { return false }
    let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
    return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
}

enum UpdateResult { case updated, upToDate, failed }

// Puts the newest release in place of this copy, if it's newer and Innowell signed it. This copy keeps
// running until it's restarted. Downloads made this way aren't quarantined, so macOS opens the new
// version without asking, and permissions such as Accessibility carry over because the signer is the same.
func installLatestRelease() async -> UpdateResult {
    let feed = UserDefaults.standard.string(forKey: updateFeedKey) ?? latestReleaseURL
    do {
        var request = URLRequest(url: URL(string: feed)!, timeoutInterval: 30)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as! HTTPURLResponse).statusCode
        guard status == 200 else {
            NSLog("WellAwake: update check got HTTP \(status) from \(feed)")
            return .failed
        }
        guard let release = latestRelease(fromGitHubJSON: data) else {
            NSLog("WellAwake: the latest release has no vX.Y.Z tag with a WellAwake zip: \(String(decoding: data.prefix(300), as: UTF8.self))")
            return .failed
        }
        let running = Bundle.main.infoDictionary!["CFBundleShortVersionString"] as! String
        guard isNewer(release.version, than: running) else { return .upToDate }

        let app = Bundle.main.bundleURL
        // On the same disk as the app, so the swap is a rename.
        let work = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let (download, downloadResponse) = try await URLSession.shared.download(from: release.zipURL)
        let downloadStatus = (downloadResponse as! HTTPURLResponse).statusCode
        guard downloadStatus == 200 else {
            NSLog("WellAwake: downloading \(release.zipURL) got HTTP \(downloadStatus)")
            return .failed
        }
        let zip = work.appendingPathComponent("update.zip")
        try FileManager.default.moveItem(at: download, to: zip)
        let unzip = run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        guard unzip.status == 0 else {
            NSLog("WellAwake: couldn't unzip \(release.zipURL): \(unzip.output)")
            return .failed
        }
        let new = work.appendingPathComponent("WellAwake.app")
        guard signedByInnowell(new) else {
            NSLog("WellAwake: the \(release.version) download isn't signed by Innowell, so it wasn't installed")
            return .failed
        }
        let version = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
        guard version == release.version else {
            NSLog("WellAwake: release \(release.version)'s zip holds version \(version ?? "unknown"), so it wasn't installed")
            return .failed
        }
        _ = try FileManager.default.replaceItemAt(app, withItemAt: new)
        NSLog("WellAwake: installed \(release.version) in place of \(running)")
        return .updated
    } catch {
        NSLog("WellAwake: update failed: \(error)")
        return .failed
    }
}

// An update replaced this copy on disk, but a keep-awake session started before it could restart.
func newerCopyOnDisk() -> Bool {
    let onDisk = NSDictionary(contentsOf: Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String
    return onDisk != nil && onDisk != Bundle.main.infoDictionary!["CFBundleVersion"] as? String
}

// Opens the app at `path` once this process has gone. Opened straight away, macOS would bring this one
// forward instead, or the new one would find this one still running and quit. False if it couldn't.
func openWhenThisProcessEnds(_ path: String) -> Bool {
    let waiter = Process()
    waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
    waiter.arguments = ["-c", "while /bin/kill -0 \(getpid()) 2>/dev/null; do /bin/sleep 0.2; done; exec /usr/bin/open \"$0\"", path]
    do {
        try waiter.run()
        return true
    } catch {
        NSLog("WellAwake: couldn't arrange to open \(path): \(error)")
        return false
    }
}

// Only one WellAwake can run, or two would fight over sleep and the screens. Brew's copy and a
// downloaded one can both start at login, so the second says where the first is and quits. Command line
// runs and the recovery worker don't count: they're never accessory apps.
@MainActor func quitIfAnotherCopyIsRunning() {
    guard let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!)
        .first(where: { $0.processIdentifier != getpid() && $0.activationPolicy == .accessory }) else { return }
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "WellAwake is already running"
    alert.informativeText = "Another copy is running from \(other.bundleURL?.deletingLastPathComponent().path ?? "somewhere else"). Only one can run at a time, so this one will quit."
    alert.runModal()
    exit(0)
}

// Opened from the disk image or Downloads: offers to copy itself into Applications, the only place it
// can start at login and update itself. Local builds aren't signed by Innowell, so they never ask. Quits
// to open the copy in Applications, or returns to carry on from here.
@MainActor func moveToApplicationsIfWanted() {
    guard brewPrefix == nil, !downloadInstall, signedByInnowell(Bundle.main.bundleURL) else { return }
    let systemFolder = URL(fileURLWithPath: "/Applications")
    let folder = FileManager.default.isWritableFile(atPath: systemFolder.path)
        ? systemFolder : URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications")
    let destination = folder.appendingPathComponent("WellAwake.app")
    // Already there, as this version or a newer one: open that instead of replacing it.
    let installed = NSDictionary(contentsOf: destination.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String
    let running = Bundle.main.infoDictionary!["CFBundleVersion"] as! String
    if let installed, Int(installed)! >= Int(running)! {
        guard openWhenThisProcessEnds(destination.path) else { return }
        exit(0)
    }
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "Move WellAwake to your Applications folder?"
    alert.informativeText = "From there it opens when you log in and keeps itself up to date."
    alert.addButton(withTitle: "Move to Applications")
    alert.addButton(withTitle: "Not Now")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if installed != nil { try FileManager.default.trashItem(at: destination, resultingItemURL: nil) }
        try FileManager.default.copyItem(at: Bundle.main.bundleURL, to: destination)
        // The copy keeps the download's quarantine flag, and with it macOS would run the copy from a
        // hidden read-only folder too, where it can't update itself.
        try removeQuarantine(destination)
    } catch {
        let failed = NSAlert(error: error)
        failed.messageText = "WellAwake couldn't move itself to Applications"
        failed.informativeText = "\(error.localizedDescription) Drag WellAwake from the disk image into the Applications folder instead."
        failed.runModal()
        return
    }
    guard openWhenThisProcessEnds(destination.path) else { return }
    exit(0)
}

private func removeQuarantine(_ app: URL) throws {
    let paths = [app.path] + (FileManager.default.enumerator(atPath: app.path)?.compactMap { "\(app.path)/\($0 as! String)" } ?? [])
    for path in paths where removexattr(path, "com.apple.quarantine", XATTR_NOFOLLOW) != 0 && errno != ENOATTR {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: path])
    }
}

// Once, the first time a downloaded copy runs from Applications: open at login, as brew services does
// for brew's copy. After that, Open at Login in the menu and System Settings > General > Login Items decide.
@MainActor func addLoginItemOnce() {
    guard downloadInstall, !UserDefaults.standard.bool(forKey: loginItemSetKey) else { return }
    UserDefaults.standard.set(true, forKey: loginItemSetKey)
    do {
        try SMAppService.mainApp.register()
    } catch {
        NSLog("WellAwake: couldn't add WellAwake to Login Items: \(error)")
    }
}

private let bundledCommandLine = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/wellawake").path

func commandLineToolInstalled() -> Bool {
    (try? FileManager.default.destinationOfSymbolicLink(atPath: commandLinePath)) == bundledCommandLine
}

extension AppDelegate {
    // The menu items only a downloaded copy has. Brew's copy starts through brew services and has its
    // `wellawake` command in brew's bin folder already.
    func updateDownloadItems() {
        openAtLoginItem.isHidden = !downloadInstall
        openAtLoginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        commandLineItem.isHidden = !downloadInstall || commandLineToolInstalled()
    }

    // Updates once a day, the same as brew's copy, and never restarts during a keep-awake session.
    func checkForDownloadUpdate() {
        guard !ownsSleepOverride, !checkingForUpdate else { return }
        if newerCopyOnDisk() {
            if openWhenThisProcessEnds(Bundle.main.bundlePath) { NSApp.terminate(nil) }
            return
        }
        let lastCheck = UserDefaults.standard.object(forKey: lastUpdateCheckKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(lastCheck) > 24 * 60 * 60 else { return }
        checkingForUpdate = true
        Task.detached {
            let result = await installLatestRelease()
            await MainActor.run {
                self.checkingForUpdate = false
                guard result != .failed else { return }
                UserDefaults.standard.set(Date(), forKey: lastUpdateCheckKey)
                if result == .updated, !self.ownsSleepOverride, openWhenThisProcessEnds(Bundle.main.bundlePath) { NSApp.terminate(nil) }
            }
        }
    }

    @objc func toggleOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            // Switched off in System Settings, which is the only place it can be switched back on.
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert(error: error)
            alert.messageText = "WellAwake couldn't change Open at Login"
            alert.informativeText = "\(error.localizedDescription) You can also change it in System Settings > General > Login Items."
            alert.runModal()
        }
        updateDownloadItems()
    }

    @objc func installCommandLineTool() {
        let quoted = "'" + bundledCommandLine.replacingOccurrences(of: "'", with: "'\\''") + "'"
        guard runAsAdmin("/bin/mkdir -p /usr/local/bin && /bin/ln -sf \(quoted) \(commandLinePath)",
                         prompt: "WellAwake wants to add the wellawake command to /usr/local/bin.",
                         failure: "WellAwake couldn't add the wellawake command") else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Added the wellawake command"
        alert.informativeText = "Open a new terminal window and run: wellawake help"
        alert.runModal()
        updateDownloadItems()
    }
}
