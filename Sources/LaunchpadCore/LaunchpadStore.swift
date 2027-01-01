import AppKit
import Combine
import Foundation

private let launchpadBundleIdentifier = Bundle.main.bundleIdentifier ?? "com.wodehaiyu.launchpadapp"

private func isLaunchpadBundle(_ bundle: Bundle?) -> Bool {
    bundle?.bundleIdentifier == launchpadBundleIdentifier
}

private func indexAppsByPath(_ apps: [InstalledApp]) -> [String: InstalledApp] {
    var indexed: [String: InstalledApp] = [:]
    indexed.reserveCapacity(apps.count)
    for app in apps where indexed[app.path] == nil {
        indexed[app.path] = app
    }
    return indexed
}

public struct InstalledApp: Identifiable, Codable, Hashable, Sendable {
    public let name: String
    public let path: String

    public var id: String { path }

    public init(name: String, path: String) {
        self.name = name
        self.path = path
    }
}

public struct ManualGroup: Codable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var context: String?
    public var appPaths: [String]

    public init(id: String, name: String, context: String?, appPaths: [String]) {
        self.id = id
        self.name = name
        self.context = context
        self.appPaths = appPaths
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case context
        case appPaths
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        context = try container.decodeIfPresent(String.self, forKey: .context)
        appPaths = try container.decode([String].self, forKey: .appPaths)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        if let context {
            try container.encode(context, forKey: .context)
        } else {
            try container.encodeNil(forKey: .context)
        }
        try container.encode(appPaths, forKey: .appPaths)
    }
}

public struct AppEntry: Identifiable {
    public enum Kind: Equatable {
        case application
        case folder
    }

    public let kind: Kind
    public let name: String
    public let path: String
    public let app: InstalledApp?
    public let children: [InstalledApp]
    public let manualGroupID: String?

    public var id: String { path }

    public static func application(_ app: InstalledApp) -> AppEntry {
        AppEntry(
            kind: .application,
            name: app.name,
            path: app.path,
            app: app,
            children: [],
            manualGroupID: nil
        )
    }

    public static func folder(
        name: String,
        path: String,
        children: [InstalledApp],
        manualGroupID: String? = nil
    ) -> AppEntry {
        AppEntry(
            kind: .folder,
            name: name,
            path: path,
            app: nil,
            children: children,
            manualGroupID: manualGroupID
        )
    }
}

public struct GroupingUpdate: Equatable {
    public let groups: [ManualGroup]
    public let group: ManualGroup
    public let order: [String]

    public init(groups: [ManualGroup], group: ManualGroup, order: [String]) {
        self.groups = groups
        self.group = group
        self.order = order
    }
}

public enum LaunchpadLogic {
    public static func parentDirectory(for appPath: String) -> String? {
        let parent = URL(fileURLWithPath: appPath).deletingLastPathComponent().path
        guard parent != "/Applications",
              parent != "/System/Applications",
              !parent.hasSuffix("/Applications"),
              !parent.hasSuffix("/System/Applications") else {
            return nil
        }
        return parent
    }

    public static func folderEntries(from apps: [InstalledApp]) -> [AppEntry] {
        var regularApps: [InstalledApp] = []
        var folders: [String: [InstalledApp]] = [:]
        var folderOrder: [String] = []

        for app in apps {
            guard let parent = parentDirectory(for: app.path) else {
                regularApps.append(app)
                continue
            }
            if folders[parent] == nil {
                folders[parent] = []
                folderOrder.append(parent)
            }
            folders[parent, default: []].append(app)
        }

        var entries = regularApps.map(AppEntry.application)
        for path in folderOrder {
            let children = folders[path, default: []]
            guard children.count > 1 else {
                entries.append(contentsOf: children.map(AppEntry.application))
                continue
            }
            entries.append(.folder(
                name: URL(fileURLWithPath: path).lastPathComponent,
                path: path,
                children: children
            ))
        }
        return entries
    }

    public static func applyingManualGroups(
        to entries: [AppEntry],
        groups: [ManualGroup],
        apps: [InstalledApp],
        context: String?
    ) -> [AppEntry] {
        var result = entries
        let appsByPath = indexAppsByPath(apps)

        for group in groups where group.context == context {
            let children = group.appPaths.compactMap { appsByPath[$0] }
            guard children.count > 1 else { continue }

            let memberPaths = Set(children.map(\.path))
            var representedPaths = Set<String>()
            var updatedResult: [AppEntry] = []

            for entry in result {
                if memberPaths.contains(entry.path) {
                    representedPaths.insert(entry.path)
                    continue
                }

                guard entry.kind == .folder, !entry.children.isEmpty else {
                    updatedResult.append(entry)
                    continue
                }

                let groupedChildren = entry.children.filter { memberPaths.contains($0.path) }
                guard !groupedChildren.isEmpty else {
                    updatedResult.append(entry)
                    continue
                }

                representedPaths.formUnion(groupedChildren.map(\.path))
                if groupedChildren.count < entry.children.count {
                    updatedResult.append(contentsOf:
                        entry.children
                            .filter { !memberPaths.contains($0.path) }
                            .map(AppEntry.application)
                    )
                }
            }

            guard representedPaths == memberPaths else { continue }
            result = updatedResult
            result.append(.folder(
                name: group.name,
                path: "manual-folder:\(group.id)",
                children: children,
                manualGroupID: group.id
            ))
        }
        return result
    }

    public static func filtered(_ entries: [AppEntry], query: String) -> [AppEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return entries }
        return entries.filter { matches(query: needle, entry: $0) }
    }

    public static func firstMatchingApp(in entries: [AppEntry], query: String) -> InstalledApp? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        for entry in entries {
            if let app = entry.app, matches(query: needle, app: app) {
                return app
            }
            if let app = entry.children.first(where: { matches(query: needle, app: $0) }) {
                return app
            }
        }
        return nil
    }

    private static func matches(query: String, entry: AppEntry) -> Bool {
        entry.name.localizedCaseInsensitiveContains(query)
            || entry.path.localizedCaseInsensitiveContains(query)
            || entry.children.contains { matches(query: query, app: $0) }
    }

    private static func matches(query: String, app: InstalledApp) -> Bool {
        query.isEmpty
            || app.name.localizedCaseInsensitiveContains(query)
            || app.path.localizedCaseInsensitiveContains(query)
    }

    public static func visibleApps(from apps: [InstalledApp], hiddenPaths: Set<String>) -> [InstalledApp] {
        apps.filter { !hiddenPaths.contains($0.path) }
    }

    public static func hiddenApps(from apps: [InstalledApp], hiddenPaths: Set<String>) -> [InstalledApp] {
        apps.filter { hiddenPaths.contains($0.path) }
    }

    public static func ordered(_ entries: [AppEntry], paths: [String]) -> [AppEntry] {
        var positions: [String: Int] = [:]
        for (index, path) in paths.enumerated() where positions[path] == nil {
            positions[path] = index
        }
        return entries.enumerated().sorted { left, right in
            let leftPosition = positions[left.element.path]
            let rightPosition = positions[right.element.path]
            switch (leftPosition, rightPosition) {
            case let (leftPosition?, rightPosition?):
                return leftPosition == rightPosition ? left.offset < right.offset : leftPosition < rightPosition
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return left.offset < right.offset
            }
        }.map(\.element)
    }

    public static func groupedApps(
        _ first: [InstalledApp],
        _ second: [InstalledApp],
        orderedBy apps: [InstalledApp]
    ) -> [InstalledApp] {
        let memberPaths = Set((first + second).map(\.path))
        return apps.filter { memberPaths.contains($0.path) }
    }

    public static func groupingUpdate(
        from firstPath: String,
        onto secondPath: String,
        entries: [AppEntry],
        groups: [ManualGroup],
        apps: [InstalledApp],
        context: String?
    ) -> GroupingUpdate? {
        guard firstPath != secondPath,
              let first = entries.first(where: { $0.path == firstPath }),
              let second = entries.first(where: { $0.path == secondPath }) else {
            return nil
        }

        let firstChildren = first.app.map { [$0] } ?? first.children
        let secondChildren = second.app.map { [$0] } ?? second.children
        let incomingPaths = groupedApps(firstChildren, secondChildren, orderedBy: apps).map(\.path)
        guard incomingPaths.count >= 2 else { return nil }

        let incomingMembers = Set(incomingPaths)
        let appsByPath = indexAppsByPath(apps)
        let overlappingGroups = groups.filter { group in
            group.context == context && !Set(group.appPaths).isDisjoint(with: incomingMembers)
        }
        let targetGroupID = secondPath.hasPrefix("manual-folder:")
            ? String(secondPath.dropFirst("manual-folder:".count))
            : nil
        let retainedGroup = overlappingGroups.first { $0.id == targetGroupID }
            ?? overlappingGroups.first
        let groupedPaths = groupedApps(
            overlappingGroups.flatMap { group in
                group.appPaths.compactMap { appsByPath[$0] }
            },
            incomingPaths.compactMap { appsByPath[$0] },
            orderedBy: apps
        ).map(\.path)

        let group = ManualGroup(
            id: retainedGroup?.id ?? UUID().uuidString,
            name: retainedGroup?.name ?? "文件夹",
            context: context,
            appPaths: groupedPaths
        )
        var updatedGroups = groups.filter { !overlappingGroups.contains($0) }
        updatedGroups.append(group)

        let order = orderAfterGrouping(
            entries,
            memberPaths: Set(groupedPaths),
            groupPath: "manual-folder:\(group.id)"
        )
        return GroupingUpdate(groups: updatedGroups, group: group, order: order)
    }

    public static func orderAfterGrouping(
        _ entries: [AppEntry],
        memberPaths: Set<String>,
        groupPath: String
    ) -> [String] {
        var result: [String] = []
        var insertedGroup = false

        for entry in entries {
            if memberPaths.contains(entry.path) {
                if !insertedGroup {
                    result.append(groupPath)
                    insertedGroup = true
                }
            } else if entry.kind == .folder, !entry.children.isEmpty {
                let groupedChildren = entry.children.filter { memberPaths.contains($0.path) }
                if !groupedChildren.isEmpty {
                    if !insertedGroup {
                        result.append(groupPath)
                        insertedGroup = true
                    }
                    result.append(contentsOf: entry.children
                        .filter { !memberPaths.contains($0.path) }
                        .map(\.path))
                } else {
                    result.append(entry.path)
                }
            } else {
                result.append(entry.path)
            }
        }

        if !insertedGroup {
            result.append(groupPath)
        }
        return result
    }

    public static func reordered(_ paths: [String], moving path: String, to insertionIndex: Int) -> [String] {
        guard let sourceIndex = paths.firstIndex(of: path) else { return paths }
        var result = paths
        result.remove(at: sourceIndex)
        let adjustedIndex = insertionIndex > sourceIndex ? insertionIndex - 1 : insertionIndex
        result.insert(path, at: min(max(adjustedIndex, 0), result.count))
        return result
    }
}

private struct PersistedSettings: Codable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var groups: [ManualGroup]
    var appOrders: [String: [String]]
    var hiddenAppPaths: Set<String>

    init(
        schemaVersion: Int = currentSchemaVersion,
        groups: [ManualGroup] = [],
        appOrders: [String: [String]] = [:],
        hiddenAppPaths: Set<String> = []
    ) {
        self.schemaVersion = schemaVersion
        self.groups = groups
        self.appOrders = appOrders
        self.hiddenAppPaths = hiddenAppPaths
    }
}

private enum SettingsPersistenceError: LocalizedError {
    case unsupportedSchemaVersion(Int)

    var errorDescription: String? {
        switch self {
        case .unsupportedSchemaVersion(let version):
            return "不支持的应用设置版本：\(version)"
        }
    }
}

@MainActor
public final class LaunchpadStore: ObservableObject {
    @Published public private(set) var apps: [InstalledApp] = []
    @Published public private(set) var isScanning = true
    @Published public private(set) var isManualRefreshInProgress = false
    @Published public private(set) var groups: [ManualGroup] = []
    @Published public private(set) var appOrders: [String: [String]] = [:]
    @Published public private(set) var hiddenAppPaths: Set<String> = []
    @Published public var errorMessage: String?
    @Published public var draggedPath: String?
    public var dismissAction: (() -> Void)?

    private let fileManager = FileManager.default
    private let supportDirectory: URL
    private let settingsURL: URL
    private let groupsURL: URL
    private let ordersURL: URL
    private let appsCacheURL: URL
    private let hiddenAppsURL: URL
    private let iconCache: NSCache<NSString, NSImage>
    private var iconTasks: [String: Task<NSImage, Never>] = [:]
    private var appsByPath: [String: InstalledApp] = [:]
    private var scanTask: Task<Void, Never>?
    private var settingsLoadFailed = false

    public convenience init() {
        self.init(applicationSupportDirectory: nil, automaticallyRefresh: true)
    }

    public init(applicationSupportDirectory: URL? = nil, automaticallyRefresh: Bool = true) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        supportDirectory = applicationSupportDirectory ?? home
            .appendingPathComponent("Library/Application Support/launchpadapp", isDirectory: true)
        settingsURL = supportDirectory.appendingPathComponent("settings.json")
        groupsURL = supportDirectory.appendingPathComponent("app-groups.json")
        ordersURL = supportDirectory.appendingPathComponent("app-order.json")
        appsCacheURL = supportDirectory.appendingPathComponent("apps-cache.json")
        hiddenAppsURL = supportDirectory.appendingPathComponent("hidden-apps.json")
        iconCache = NSCache<NSString, NSImage>()
        iconCache.countLimit = 256
        loadSettings()
        loadAppCache(thenRefresh: automaticallyRefresh)
    }

    deinit {
        scanTask?.cancel()
    }

    public func refreshApplications() {
        refreshApplications(showProgress: true)
    }

    private func refreshApplications(showProgress: Bool) {
        scanTask?.cancel()
        isScanning = true
        isManualRefreshInProgress = showProgress
        scanTask = Task { [weak self] in
            guard let self else { return }
            do {
                let scanned = try await Task.detached(priority: .userInitiated) {
                    try Self.scanApplications()
                }.value
                guard !Task.isCancelled else { return }
                self.isScanning = false
                self.isManualRefreshInProgress = false
                guard scanned != self.apps else { return }
                self.iconCache.removeAllObjects()
                self.setApps(scanned)
                self.persistAppCache(scanned)
            } catch {
                self.isScanning = false
                self.isManualRefreshInProgress = false
                self.errorMessage = "无法扫描应用程序：\(error.localizedDescription)"
            }
        }
    }

    public func entries(in context: String?, manualGroupID: String? = nil, query: String = "") -> [AppEntry] {
        let visibleApps = LaunchpadLogic.visibleApps(from: apps, hiddenPaths: hiddenAppPaths)
        let scopedApps: [InstalledApp]
        if let manualGroupID,
           let group = groups.first(where: { $0.id == manualGroupID }) {
            scopedApps = group.appPaths.compactMap { path in
                guard !hiddenAppPaths.contains(path) else { return nil }
                return appsByPath[path]
            }
        } else if let context {
            scopedApps = visibleApps.filter { LaunchpadLogic.parentDirectory(for: $0.path) == context }
        } else {
            scopedApps = visibleApps
        }

        let baseEntries = context == nil && manualGroupID == nil
            ? LaunchpadLogic.folderEntries(from: scopedApps)
            : scopedApps.map(AppEntry.application)

        let entries = manualGroupID == nil
            ? LaunchpadLogic.applyingManualGroups(
                to: baseEntries,
                groups: groups,
                apps: visibleApps,
                context: context
            )
            : baseEntries

        let key = Self.orderKey(for: context)
        let order = manualGroupID == nil ? appOrders[key] ?? [] : []
        return LaunchpadLogic.ordered(LaunchpadLogic.filtered(entries, query: query), paths: order)
    }

    public var hiddenAppCount: Int {
        LaunchpadLogic.hiddenApps(from: apps, hiddenPaths: hiddenAppPaths).count
    }

    public func hiddenEntries(query: String = "") -> [AppEntry] {
        let entries = LaunchpadLogic.hiddenApps(from: apps, hiddenPaths: hiddenAppPaths)
            .map(AppEntry.application)
        return LaunchpadLogic.filtered(entries, query: query)
    }

    public func isAppHidden(_ app: InstalledApp) -> Bool {
        hiddenAppPaths.contains(app.path)
    }

    public func setAppHidden(_ app: InstalledApp, hidden: Bool) {
        var updatedPaths = hiddenAppPaths
        if hidden {
            updatedPaths.insert(app.path)
        } else {
            updatedPaths.remove(app.path)
        }
        guard updatedPaths != hiddenAppPaths else { return }
        guard persistSettings(groups: groups, appOrders: appOrders, hiddenAppPaths: updatedPaths) else { return }
        hiddenAppPaths = updatedPaths
    }

    public func children(of entry: AppEntry) -> [InstalledApp] {
        if let groupID = entry.manualGroupID,
           let group = groups.first(where: { $0.id == groupID }) {
            return group.appPaths.compactMap { path in
                guard !hiddenAppPaths.contains(path) else { return nil }
                return appsByPath[path]
            }
        }
        return LaunchpadLogic.visibleApps(from: entry.children, hiddenPaths: hiddenAppPaths)
    }

    public func open(_ app: InstalledApp) {
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: app.path),
            configuration: configuration
        ) { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor in
                self?.errorMessage = "无法打开“\(app.name)”：\(error.localizedDescription)"
            }
        }
    }

    public func icon(for path: String) async -> NSImage {
        let key = path as NSString
        if let cachedIcon = iconCache.object(forKey: key) {
            return cachedIcon
        }

        let task: Task<NSImage, Never>
        if let existingTask = iconTasks[path] {
            task = existingTask
        } else {
            task = Task.detached(priority: .utility) {
                NSWorkspace.shared.icon(forFile: path)
            }
            iconTasks[path] = task
        }

        let icon = await task.value
        iconCache.setObject(icon, forKey: key)
        iconTasks[path] = nil
        return icon
    }

    private func loadAppCache(thenRefresh shouldRefresh: Bool) {
        let cacheURL = appsCacheURL
        Task { [weak self] in
            let cachedApps = await Task.detached(priority: .utility) {
                Self.loadAppCache(from: cacheURL)
            }.value
            guard let self else { return }
            if let cachedApps {
                self.setApps(cachedApps)
            }
            if shouldRefresh {
                self.refreshApplications(showProgress: false)
            } else {
                self.isScanning = false
            }
        }
    }

    private func persistAppCache(_ apps: [InstalledApp]) {
        let cacheURL = appsCacheURL
        Task { [weak self] in
            do {
                try await Task.detached(priority: .utility) {
                    try Self.persistAppCache(apps, to: cacheURL)
                }.value
            } catch {
                self?.errorMessage = "保存应用缓存失败：\(error.localizedDescription)"
            }
        }
    }

    private func setApps(_ updatedApps: [InstalledApp]) {
        appsByPath = indexAppsByPath(updatedApps)
        apps = updatedApps
    }

    nonisolated private static func loadAppCache(from url: URL) -> [InstalledApp]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let apps = try? JSONDecoder().decode([InstalledApp].self, from: data) else { return nil }
        return apps.filter {
            !isLaunchpadBundle(Bundle(url: URL(fileURLWithPath: $0.path)))
        }
    }

    nonisolated private static func persistAppCache(_ apps: [InstalledApp], to url: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONEncoder().encode(apps)
        try data.write(to: url, options: .atomic)
    }

    public func saveOrder(_ paths: [String], context: String?) {
        var seen = Set<String>()
        let uniquePaths = paths.filter { seen.insert($0).inserted }
        var updatedOrders = appOrders
        updatedOrders[Self.orderKey(for: context)] = uniquePaths
        guard updatedOrders != appOrders else { return }
        guard persistSettings(groups: groups, appOrders: updatedOrders, hiddenAppPaths: hiddenAppPaths) else { return }
        appOrders = updatedOrders
    }

    public func createGroup(with firstPath: String, and secondPath: String, context: String?) {
        guard let update = LaunchpadLogic.groupingUpdate(
            from: firstPath,
            onto: secondPath,
            entries: entries(in: context),
            groups: groups,
            apps: apps,
            context: context
        ) else { return }
        var updatedOrders = appOrders
        updatedOrders[Self.orderKey(for: context)] = update.order
        guard persistSettings(
            groups: update.groups,
            appOrders: updatedOrders,
            hiddenAppPaths: hiddenAppPaths
        ) else { return }
        groups = update.groups
        appOrders = updatedOrders
    }

    public func renameGroup(_ id: String, to name: String) {
        updateGroup(id) { $0.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)).nilIfEmpty ?? "文件夹" }
    }

    @discardableResult
    public func removeFromGroup(_ appPath: String, groupID: String) -> Bool {
        var updatedGroups = groups
        var updatedOrders = appOrders
        guard let groupIndex = updatedGroups.firstIndex(where: { $0.id == groupID }),
              updatedGroups[groupIndex].appPaths.contains(appPath) else { return false }
        let context = updatedGroups[groupIndex].context
        updatedGroups[groupIndex].appPaths.removeAll { $0 == appPath }
        if updatedGroups[groupIndex].appPaths.count < 2 {
            let group = updatedGroups.remove(at: groupIndex)
            var order = updatedOrders[Self.orderKey(for: context)] ?? []
            let groupPath = "manual-folder:\(group.id)"
            let orderIndex = order.firstIndex(of: groupPath) ?? order.count
            order.removeAll { $0 == groupPath }
            order.insert(contentsOf: group.appPaths, at: min(orderIndex, order.count))
            updatedOrders[Self.orderKey(for: context)] = order
        }
        guard persistSettings(
            groups: updatedGroups,
            appOrders: updatedOrders,
            hiddenAppPaths: hiddenAppPaths
        ) else { return false }
        groups = updatedGroups
        appOrders = updatedOrders
        return true
    }

    public func reorder(
        _ paths: [String],
        moving path: String,
        to insertionIndex: Int,
        context: String?,
        manualGroupID: String? = nil
    ) {
        let result = LaunchpadLogic.reordered(paths, moving: path, to: insertionIndex)
        guard result != paths else { return }
        if let manualGroupID {
            updateGroup(manualGroupID) { $0.appPaths = result }
        } else {
            saveOrder(result, context: context)
        }
    }

    public func dismissError() {
        errorMessage = nil
    }

    public func dismiss() {
        dismissAction?()
    }

    private func updateGroup(_ id: String, transform: (inout ManualGroup) -> Void) {
        var updatedGroups = groups
        guard let index = updatedGroups.firstIndex(where: { $0.id == id }) else { return }
        transform(&updatedGroups[index])
        guard persistSettings(
            groups: updatedGroups,
            appOrders: appOrders,
            hiddenAppPaths: hiddenAppPaths
        ) else { return }
        groups = updatedGroups
    }

    private func loadSettings() {
        if fileManager.fileExists(atPath: settingsURL.path) {
            do {
                let settings = try JSONDecoder().decode(
                    PersistedSettings.self,
                    from: Data(contentsOf: settingsURL)
                )
                guard settings.schemaVersion == PersistedSettings.currentSchemaVersion else {
                    throw SettingsPersistenceError.unsupportedSchemaVersion(settings.schemaVersion)
                }
                groups = settings.groups
                appOrders = settings.appOrders
                hiddenAppPaths = settings.hiddenAppPaths
            } catch {
                settingsLoadFailed = true
                errorMessage = "读取应用设置失败：\(error.localizedDescription)"
            }
            return
        }

        do {
            let settings = try loadLegacySettings()
            groups = settings.groups
            appOrders = settings.appOrders
            hiddenAppPaths = settings.hiddenAppPaths

            guard hasLegacySettings else { return }
            do {
                try persist(settings, to: settingsURL)
            } catch {
                errorMessage = "迁移应用设置失败：\(error.localizedDescription)"
            }
        } catch {
            settingsLoadFailed = true
            errorMessage = "读取旧版应用设置失败：\(error.localizedDescription)"
        }
    }

    private var hasLegacySettings: Bool {
        [groupsURL, ordersURL, hiddenAppsURL].contains {
            fileManager.fileExists(atPath: $0.path)
        }
    }

    private func loadLegacySettings() throws -> PersistedSettings {
        PersistedSettings(
            groups: try decodeIfPresent([ManualGroup].self, from: groupsURL) ?? [],
            appOrders: try decodeIfPresent([String: [String]].self, from: ordersURL) ?? [:],
            hiddenAppPaths: try decodeIfPresent(Set<String>.self, from: hiddenAppsURL) ?? []
        )
    }

    private func decodeIfPresent<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    private func persistSettings(
        groups: [ManualGroup],
        appOrders: [String: [String]],
        hiddenAppPaths: Set<String>
    ) -> Bool {
        guard !settingsLoadFailed else {
            errorMessage = "应用设置读取失败，本次更改未保存，以避免覆盖原有数据。"
            return false
        }

        do {
            let settings = PersistedSettings(
                groups: groups,
                appOrders: appOrders,
                hiddenAppPaths: hiddenAppPaths
            )
            try persist(settings, to: settingsURL)
            return true
        } catch {
            errorMessage = "保存应用设置失败：\(error.localizedDescription)"
            return false
        }
    }

    private func persist<T: Encodable>(_ value: T, to url: URL) throws {
        try fileManager.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(value)
        try data.write(to: url, options: .atomic)
    }

    private static func orderKey(for context: String?) -> String {
        context.map { "folder:\($0)" } ?? "root"
    }

    nonisolated private static func installedApp(
        at url: URL,
        fileManager: FileManager
    ) -> InstalledApp? {
        guard url.pathExtension == "app" else { return nil }
        let bundle = Bundle(url: url)
        guard !isLaunchpadBundle(bundle) else { return nil }
        let localizedInfo = bundle?.localizedInfoDictionary ?? [:]
        let info = bundle?.infoDictionary ?? [:]
        let name = localizedInfo["CFBundleDisplayName"] as? String
            ?? localizedInfo["CFBundleName"] as? String
            ?? info["CFBundleDisplayName"] as? String
            ?? info["CFBundleName"] as? String
            ?? fileManager.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        return InstalledApp(name: name, path: url.path)
    }

    nonisolated private static func scanApplications() throws -> [InstalledApp] {
        let fileManager = FileManager.default
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]
        var found: [String: InstalledApp] = [:]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]

        for root in roots where fileManager.fileExists(atPath: root.path) {
            guard let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let url as URL in enumerator {
                guard let app = installedApp(at: url, fileManager: fileManager) else { continue }
                found[app.path] = app
                enumerator.skipDescendants()
            }

            let directChildren = try fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isSymbolicLinkKey],
                options: []
            )
            for url in directChildren
                where url.pathExtension == "app" && !url.lastPathComponent.hasPrefix(".") {
                guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true,
                      let app = installedApp(at: url, fileManager: fileManager) else { continue }
                found[app.path] = app
            }
        }
        return found.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
