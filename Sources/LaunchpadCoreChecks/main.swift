import Foundation
import LaunchpadCore

@main
enum LaunchpadLogicChecks {
    static let apps = [
        InstalledApp(name: "Chrome", path: "/Applications/Chrome.app"),
        InstalledApp(name: "Notes", path: "/Applications/Notes.app"),
        InstalledApp(name: "One", path: "/Applications/Tools/One.app"),
        InstalledApp(name: "Two", path: "/Applications/Tools/Two.app"),
        InstalledApp(name: "Terminal", path: "/System/Applications/Utilities/Terminal.app"),
        InstalledApp(name: "Activity Monitor", path: "/System/Applications/Utilities/Activity Monitor.app")
    ]

    static func main() async {
        checkAutomaticFolders()
        checkManualGroups()
        checkGroupingAutomaticFolder()
        checkGroupingPartOfAutomaticFolder()
        checkGroupingApps()
        checkGroupingUpdateAndPersistence()
        checkExtendingManualGroup()
        checkNestedGroupingUpdate()
        checkGroupOrderPreservation()
        checkReordering()
        checkLegacyGroupPersistence()
        checkNestedManualGroups()
        checkSearchAndOrder()
        checkHiddenApps()
        checkSettingsPersistence()
        await checkApplicationCacheLoading()
        checkRemovingAppsFromGroups()
        await checkSafariDiscovery()
        print("All native logic checks passed.")
    }

    @MainActor
    private static func checkRemovingAppsFromGroups() {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("LaunchpadGroupRemovalCheck-\(UUID().uuidString)", isDirectory: true)
        let group = ManualGroup(
            id: "remove-check",
            name: "Removal Check",
            context: nil,
            appPaths: [
                "/Applications/First.app",
                "/Applications/Second.app",
                "/Applications/Third.app"
            ]
        )
        let groupPath = "manual-folder:\(group.id)"
        let order = ["root": ["/Applications/Before.app", groupPath, "/Applications/After.app"]]
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode([group])
                .write(to: directory.appendingPathComponent("app-groups.json"))
            try JSONEncoder().encode(order)
                .write(to: directory.appendingPathComponent("app-order.json"))
        } catch {
            preconditionFailure("Could not create group-removal fixture: \(error)")
        }
        defer { try? fileManager.removeItem(at: directory) }

        let store = LaunchpadStore(applicationSupportDirectory: directory, automaticallyRefresh: false)
        precondition(store.removeFromGroup("/Applications/Second.app", groupID: group.id))
        precondition(store.groups.first?.appPaths == [
            "/Applications/First.app",
            "/Applications/Third.app"
        ])
        precondition(store.appOrders["root"] == order["root"])

        precondition(store.removeFromGroup("/Applications/First.app", groupID: group.id))
        precondition(store.groups.isEmpty)
        precondition(store.appOrders["root"] == [
            "/Applications/Before.app",
            "/Applications/Third.app",
            "/Applications/After.app"
        ])
        precondition(!store.removeFromGroup("/Applications/Missing.app", groupID: group.id))
    }

    @MainActor
    private static func checkApplicationCacheLoading() async {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("LaunchpadAppCacheCheck-\(UUID().uuidString)", isDirectory: true)
        let cachedApps = [
            InstalledApp(name: "Cached App", path: "/Applications/Cached App.app")
        ]
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(cachedApps)
                .write(to: directory.appendingPathComponent("apps-cache.json"))
        } catch {
            preconditionFailure("Could not create app-cache fixture: \(error)")
        }
        defer { try? fileManager.removeItem(at: directory) }

        let store = LaunchpadStore(applicationSupportDirectory: directory, automaticallyRefresh: false)
        for _ in 0..<100 where store.apps.isEmpty {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        precondition(store.apps == cachedApps, "The app cache must load without blocking initialization.")
        precondition(!store.isScanning, "Scanning must remain disabled when automatic refresh is off.")
    }

    @MainActor
    private static func checkSafariDiscovery() async {
        let safariPath = "/Applications/Safari.app"
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: safariPath) else { return }

        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("LaunchpadSafariCheck-\(UUID().uuidString)", isDirectory: true)
        let store = LaunchpadStore(applicationSupportDirectory: directory, automaticallyRefresh: true)
        for _ in 0..<500 where store.isScanning {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        precondition(store.errorMessage == nil, store.errorMessage ?? "Application scanning failed.")
        precondition(!store.isScanning, "Application scanning timed out.")
        precondition(
            store.apps.contains { $0.path == safariPath },
            "Safari's /Applications symlink must be included in the app scan."
        )
        try? fileManager.removeItem(at: directory)
    }

    private static func checkAutomaticFolders() {
        let entries = LaunchpadLogic.folderEntries(from: apps)
        precondition(entries.contains { $0.name == "Chrome" && $0.kind == .application })
        precondition(entries.contains { $0.name == "Tools" && $0.children.map(\.name) == ["One", "Two"] })
        precondition(entries.contains { $0.name == "Utilities" })
    }

    private static func checkManualGroups() {
        let group = ManualGroup(
            id: "group-1",
            name: "常用",
            context: nil,
            appPaths: [apps[0].path, apps[1].path]
        )
        let entries = LaunchpadLogic.applyingManualGroups(
            to: LaunchpadLogic.folderEntries(from: apps),
            groups: [group],
            apps: apps,
            context: nil
        )
        precondition(!entries.contains { $0.path == apps[0].path })
        precondition(entries.contains { $0.path == "manual-folder:group-1" && $0.name == "常用" })
        precondition(entries.first { $0.path == "manual-folder:group-1" }?.children.map(\.path) == group.appPaths)
    }

    private static func checkGroupingAutomaticFolder() {
        let group = ManualGroup(
            id: "mixed-group",
            name: "混合分组",
            context: nil,
            appPaths: [apps[0].path, apps[2].path, apps[3].path]
        )
        let entries = LaunchpadLogic.applyingManualGroups(
            to: LaunchpadLogic.folderEntries(from: apps),
            groups: [group],
            apps: apps,
            context: nil
        )
        precondition(entries.contains { $0.path == "manual-folder:mixed-group" })
        precondition(!entries.contains { $0.path == apps[0].path || $0.path == "/Applications/Tools" })
    }

    private static func checkGroupingPartOfAutomaticFolder() {
        let group = ManualGroup(
            id: "partial-group",
            name: "部分分组",
            context: nil,
            appPaths: [apps[0].path, apps[2].path]
        )
        let entries = LaunchpadLogic.applyingManualGroups(
            to: LaunchpadLogic.folderEntries(from: apps),
            groups: [group],
            apps: apps,
            context: nil
        )
        let groupedEntry = entries.first { $0.path == "manual-folder:partial-group" }
        precondition(groupedEntry?.children.map(\.path) == group.appPaths)
        precondition(entries.contains { $0.path == apps[3].path && $0.kind == .application })
        precondition(!entries.contains { $0.path == "/Applications/Tools" })
    }

    private static func checkGroupingApps() {
        let grouped = LaunchpadLogic.groupedApps(
            [apps[1], apps[0]],
            [apps[0], apps[2]],
            orderedBy: apps
        )
        precondition(grouped == [apps[0], apps[1], apps[2]])
    }

    private static func checkGroupingUpdateAndPersistence() {
        let entries = LaunchpadLogic.folderEntries(from: apps)
        let update = LaunchpadLogic.groupingUpdate(
            from: apps[0].path,
            onto: "/Applications/Tools",
            entries: entries,
            groups: [],
            apps: apps,
            context: nil
        )
        guard let update else { preconditionFailure("Dropping an app onto an automatic folder must create a group.") }

        let groupPath = "manual-folder:\(update.group.id)"
        precondition(update.group.appPaths == [apps[0].path, apps[2].path, apps[3].path])
        precondition(update.order.first == groupPath)
        precondition(update.order.contains(apps[1].path))

        let displayedEntries = LaunchpadLogic.applyingManualGroups(
            to: entries,
            groups: update.groups,
            apps: apps,
            context: nil
        )
        let displayedGroup = displayedEntries.first { $0.path == groupPath }
        precondition(displayedGroup?.children.map(\.path) == update.group.appPaths)
        precondition(!displayedEntries.contains { $0.path == apps[0].path || $0.path == "/Applications/Tools" })

        let encoded = try! JSONEncoder().encode(update.groups)
        let restored = try! JSONDecoder().decode([ManualGroup].self, from: encoded)
        precondition(restored == update.groups)
        precondition(LaunchpadLogic.groupingUpdate(
            from: "/Applications/missing.app",
            onto: "/Applications/Tools",
            entries: entries,
            groups: [],
            apps: apps,
            context: nil
        ) == nil)
    }

    private static func checkExtendingManualGroup() {
        let extraApp = InstalledApp(name: "Calendar", path: "/Applications/Calendar.app")
        let testApps = apps + [extraApp]
        let existing = ManualGroup(
            id: "existing-group",
            name: "常用",
            context: nil,
            appPaths: [apps[0].path, apps[1].path]
        )
        let entries = LaunchpadLogic.applyingManualGroups(
            to: LaunchpadLogic.folderEntries(from: testApps),
            groups: [existing],
            apps: testApps,
            context: nil
        )
        let update = LaunchpadLogic.groupingUpdate(
            from: extraApp.path,
            onto: "manual-folder:\(existing.id)",
            entries: entries,
            groups: [existing],
            apps: testApps,
            context: nil
        )
        guard let update else { preconditionFailure("Dropping an app onto a manual group must extend it.") }
        precondition(update.group.id == existing.id)
        precondition(update.group.name == existing.name)
        precondition(update.group.appPaths == [apps[0].path, apps[1].path, extraApp.path])
        precondition(update.groups == [update.group])
        precondition(update.order.first == "manual-folder:\(existing.id)")
    }

    private static func checkNestedGroupingUpdate() {
        let context = "/Applications/Tools"
        let scopedApps = apps.filter { LaunchpadLogic.parentDirectory(for: $0.path) == context }
        let entries = scopedApps.map(AppEntry.application)
        let update = LaunchpadLogic.groupingUpdate(
            from: scopedApps[0].path,
            onto: scopedApps[1].path,
            entries: entries,
            groups: [],
            apps: apps,
            context: context
        )
        guard let update else { preconditionFailure("Grouping inside an automatic folder must succeed.") }
        precondition(update.group.context == context)
        precondition(update.group.appPaths == scopedApps.map(\.path))
        precondition(update.order == ["manual-folder:\(update.group.id)"])

        let displayedEntries = LaunchpadLogic.applyingManualGroups(
            to: entries,
            groups: update.groups,
            apps: apps,
            context: context
        )
        precondition(displayedEntries.count == 1)
        precondition(displayedEntries.first?.path == "manual-folder:\(update.group.id)")
    }

    private static func checkGroupOrderPreservation() {
        let entries = [
            AppEntry.application(apps[0]),
            AppEntry.application(apps[1]),
            AppEntry.application(apps[2])
        ]
        let order = LaunchpadLogic.orderAfterGrouping(
            entries,
            memberPaths: [apps[1].path, apps[2].path],
            groupPath: "manual-folder:ordered"
        )
        precondition(order == [apps[0].path, "manual-folder:ordered"])

        let automaticFolder = AppEntry.folder(
            name: "Utilities",
            path: "/System/Applications/Utilities",
            children: [apps[4], apps[5]]
        )
        let folderOrder = LaunchpadLogic.orderAfterGrouping(
            [entries[0], automaticFolder, entries[1]],
            memberPaths: [apps[4].path, apps[5].path],
            groupPath: "manual-folder:utilities"
        )
        precondition(folderOrder == [apps[0].path, "manual-folder:utilities", apps[1].path])

        let partialFolderOrder = LaunchpadLogic.orderAfterGrouping(
            [entries[0], automaticFolder, entries[1]],
            memberPaths: [apps[0].path, apps[4].path],
            groupPath: "manual-folder:partial"
        )
        precondition(partialFolderOrder == ["manual-folder:partial", apps[5].path, apps[1].path])
    }

    private static func checkReordering() {
        let paths = ["a", "b", "c", "d"]
        precondition(LaunchpadLogic.reordered(paths, moving: "a", to: 2) == ["b", "a", "c", "d"])
        precondition(LaunchpadLogic.reordered(paths, moving: "d", to: 1) == ["a", "d", "b", "c"])
        precondition(LaunchpadLogic.reordered(paths, moving: "b", to: 2) == paths)
        precondition(LaunchpadLogic.reordered(paths, moving: "missing", to: 2) == paths)
    }

    private static func checkSearchAndOrder() {
        let entries = LaunchpadLogic.folderEntries(from: apps)
        precondition(LaunchpadLogic.filtered(entries, query: "two").map(\.name) == ["Tools"])
        let sorted = LaunchpadLogic.ordered(entries, paths: [apps[0].path])
        precondition(sorted.first?.path == apps[0].path)

        let safari = InstalledApp(name: "Safari", path: "/Applications/Safari.app")
        let browsers = AppEntry.folder(
            name: "Browsers",
            path: "manual-folder:browsers",
            children: [apps[0], safari]
        )
        let results = LaunchpadLogic.filtered([browsers], query: "safari")
        precondition(LaunchpadLogic.firstMatchingApp(in: results, query: "safari") == safari)
        precondition(LaunchpadLogic.firstMatchingApp(in: [browsers], query: "Browsers") == nil)
    }

    private static func checkHiddenApps() {
        let hiddenPaths: Set<String> = [apps[2].path, apps[4].path]
        let visibleApps = LaunchpadLogic.visibleApps(from: apps, hiddenPaths: hiddenPaths)
        let hiddenApps = LaunchpadLogic.hiddenApps(from: apps, hiddenPaths: hiddenPaths)

        precondition(hiddenApps.map(\.path) == [apps[2].path, apps[4].path])
        precondition(!visibleApps.contains { hiddenPaths.contains($0.path) })

        let entries = LaunchpadLogic.folderEntries(from: visibleApps)
        precondition(!entries.contains { $0.name == "Tools" })
        precondition(entries.contains { $0.path == apps[3].path })
        precondition(!entries.contains { $0.children.contains { hiddenPaths.contains($0.path) } })
    }

    @MainActor
    private static func checkSettingsPersistence() {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appendingPathComponent("LaunchpadCoreChecks-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            preconditionFailure("Could not create persistence test directory: \(error)")
        }
        defer { try? fileManager.removeItem(at: directory) }

        let legacyGroup = ManualGroup(
            id: "legacy-group",
            name: "常用",
            context: nil,
            appPaths: ["/Applications/One.app", "/Applications/Two.app"]
        )
        let legacyOrders = ["root": ["/Applications/One.app"]]
        let legacyHiddenPaths: Set<String> = ["/Applications/Hidden.app"]
        do {
            try JSONEncoder().encode([legacyGroup])
                .write(to: directory.appendingPathComponent("app-groups.json"))
            try JSONEncoder().encode(legacyOrders)
                .write(to: directory.appendingPathComponent("app-order.json"))
            try JSONEncoder().encode(legacyHiddenPaths)
                .write(to: directory.appendingPathComponent("hidden-apps.json"))
        } catch {
            preconditionFailure("Could not create legacy settings fixtures: \(error)")
        }

        let store = LaunchpadStore(applicationSupportDirectory: directory, automaticallyRefresh: false)
        precondition(store.groups == [legacyGroup])
        precondition(store.appOrders == legacyOrders)
        precondition(store.hiddenAppPaths == legacyHiddenPaths)
        precondition(fileManager.fileExists(atPath: directory.appendingPathComponent("settings.json").path))

        store.setAppHidden(InstalledApp(name: "New", path: "/Applications/New.app"), hidden: true)
        let reloadedStore = LaunchpadStore(applicationSupportDirectory: directory, automaticallyRefresh: false)
        precondition(reloadedStore.hiddenAppPaths.contains("/Applications/New.app"))

        let blockedSupportPath = directory.appendingPathComponent("not-a-directory")
        do {
            try Data("file".utf8).write(to: blockedSupportPath)
        } catch {
            preconditionFailure("Could not create failed-save fixture: \(error)")
        }
        let failedSaveStore = LaunchpadStore(
            applicationSupportDirectory: blockedSupportPath,
            automaticallyRefresh: false
        )
        failedSaveStore.saveOrder(["/Applications/One.app"], context: nil)
        precondition(failedSaveStore.appOrders.isEmpty)
        precondition(failedSaveStore.errorMessage != nil)

        let corruptDirectory = directory.appendingPathComponent("corrupt", isDirectory: true)
        do {
            try fileManager.createDirectory(at: corruptDirectory, withIntermediateDirectories: true)
        } catch {
            preconditionFailure("Could not create corrupt-settings fixture directory: \(error)")
        }
        let corruptOrderURL = corruptDirectory.appendingPathComponent("app-order.json")
        let corruptData = Data("{invalid".utf8)
        do {
            try corruptData.write(to: corruptOrderURL)
        } catch {
            preconditionFailure("Could not create corrupt-settings fixture: \(error)")
        }
        let corruptStore = LaunchpadStore(
            applicationSupportDirectory: corruptDirectory,
            automaticallyRefresh: false
        )
        precondition(corruptStore.errorMessage != nil)
        corruptStore.saveOrder(["/Applications/One.app"], context: nil)
        precondition(corruptStore.appOrders.isEmpty)
        do {
            let preservedData = try Data(contentsOf: corruptOrderURL)
            precondition(preservedData == corruptData)
        } catch {
            preconditionFailure("Could not verify preserved legacy settings: \(error)")
        }
    }

    private static func checkNestedManualGroups() {
        let context = "/System/Applications/Utilities"
        let children = apps.filter { LaunchpadLogic.parentDirectory(for: $0.path) == context }
        let group = ManualGroup(
            id: "nested-group",
            name: "常用工具",
            context: context,
            appPaths: children.map(\.path)
        )
        let entries = LaunchpadLogic.applyingManualGroups(
            to: children.map(AppEntry.application),
            groups: [group],
            apps: apps,
            context: context
        )
        precondition(entries.count == 1)
        precondition(entries.first?.path == "manual-folder:nested-group")
    }

    private static func checkLegacyGroupPersistence() {
        let legacyJSON = """
        [{"id":"legacy","name":"常用","context":null,"appPaths":["/Applications/Chrome.app","/Applications/Notes.app"]}]
        """
        let decoder = JSONDecoder()
        let groups = try! decoder.decode([ManualGroup].self, from: Data(legacyJSON.utf8))
        precondition(groups.first?.context == nil)

        let encoded = try! JSONEncoder().encode(groups)
        let object = try! JSONSerialization.jsonObject(with: encoded) as! [[String: Any]]
        precondition(object.first?["context"] is NSNull)
    }
}
