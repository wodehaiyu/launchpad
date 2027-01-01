import AppKit
import LaunchpadCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct LaunchpadNativeApp: App {
    @NSApplicationDelegateAdaptor(LaunchpadAppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

final class LaunchpadAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var panel: NSPanel?
    private var store: LaunchpadStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let store = LaunchpadStore()
        self.store = store

        let panel = LaunchpadPanel(
            contentRect: screenUnderPointer().frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.worksWhenModal = true
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: LaunchpadView(store: store))
        self.panel = panel

        store.dismissAction = { [weak panel] in
            panel?.orderOut(nil)
        }

        showPanel(panel)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard let panel else { return }
        showPanel(panel)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        if let panel {
            showPanel(panel)
        }
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    private func showPanel(_ panel: NSPanel) {
        let shouldAnimate = !panel.isVisible
        panel.setFrame(screenUnderPointer().frame, display: true)
        NSApp.activate(ignoringOtherApps: true)
        if shouldAnimate {
            panel.alphaValue = 0
        }
        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        if shouldAnimate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.26
                panel.animator().alphaValue = 1
            }
        }
        DispatchQueue.main.async {
            panel.orderFrontRegardless()
        }
    }

    private func screenUnderPointer() -> NSScreen {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main ?? NSScreen.screens[0]
    }
}

private final class LaunchpadPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private struct LaunchpadView: View {
    @ObservedObject var store: LaunchpadStore
    @State private var searchText = ""
    @State private var currentFolderPath: String?
    @State private var currentManualGroupID: String?
    @State private var isShowingHiddenApps = false
    @State private var tileFrames: [String: CGRect] = [:]
    @State private var isGroupExitTargeted = false
    @State private var folderTitle = ""
    @State private var groupToRename: ManualGroup?
    @State private var renameText = ""
    @FocusState private var searchFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("launchpad.appearanceMode") private var appearanceMode = "system"
    @AppStorage("launchpad.panelBackgroundOpacity") private var panelBackgroundOpacity = 1.0
    @State private var isShowingPanelOpacity = false

    private let gridColumnSpacing: CGFloat = 24
    private let gridRowSpacing: CGFloat = 20
    private let minimumGridColumnWidth: CGFloat = 112
    private let maximumGridColumnCount = 8
    private let tileHeight: CGFloat = 132

    private var sixRowPanelHeight: CGFloat {
        let gridHeight = tileHeight * 6 + gridRowSpacing * 5 + 20
        return gridHeight + 52 + 12
    }

    private var entries: [AppEntry] {
        if isShowingHiddenApps {
            return store.hiddenEntries(query: searchText)
        }
        return store.entries(in: currentFolderPath, manualGroupID: currentManualGroupID, query: searchText)
    }

    private var isAtRoot: Bool {
        currentFolderPath == nil && currentManualGroupID == nil && !isShowingHiddenApps
    }

    private var appearanceOverride: ColorScheme? {
        switch appearanceMode {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    private var displayedColorScheme: ColorScheme {
        appearanceOverride ?? colorScheme
    }

    private var surfaceColor: Color {
        displayedColorScheme == .dark ? .black : .white
    }

    private func panelBackground<S: Shape>(in shape: S) -> some View {
        shape
            .fill(.ultraThinMaterial.opacity(0.5 * panelBackgroundOpacity))
            .overlay {
                shape.fill(surfaceColor.opacity(panelBackgroundOpacity))
            }
    }

    private var searchField: some View {
        HStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                ZStack(alignment: .leading) {
                    if searchText.isEmpty && !searchFocused {
                        Text("搜索应用...")
                            .foregroundStyle(.secondary)
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15))
                        .foregroundStyle(.primary)
                        .focused($searchFocused)
                        .onExitCommand(perform: handleEscape)
                        .onSubmit(launchFirstMatch)
                }
            }
            .padding(.leading, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            Rectangle()
                .fill(Color.primary.opacity(0.2))
                .frame(width: 1, height: 28)
                .padding(.horizontal, 12)

            HStack(spacing: 2) {
                appearanceToggleButton
                panelOpacityButton
                refreshButton
                hiddenAppsButton
            }
            .padding(.trailing, 12)
        }
        .frame(width: 660, height: 54)
        .background {
            panelBackground(in: Capsule())
        }
        .overlay {
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(displayedColorScheme == .dark ? 0.28 : 0.58),
                            Color.white.opacity(0.08)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(0.08), radius: 16, y: 7)
    }

    private var appearanceToggleButton: some View {
        Button {
            appearanceMode = displayedColorScheme == .dark ? "light" : "dark"
        } label: {
            Image(systemName: displayedColorScheme == .dark ? "sun.max.fill" : "moon.fill")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(displayedColorScheme == .dark ? "切换到浅色模式" : "切换到深色模式")
        .accessibilityLabel(displayedColorScheme == .dark ? "切换到浅色模式" : "切换到深色模式")
    }

    private var refreshButton: some View {
        Button(action: store.refreshApplications) {
            Group {
                if store.isScanning {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.primary)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .medium))
                }
            }
            .frame(width: 40, height: 40)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(store.isScanning)
        .help(store.isScanning ? "正在刷新应用..." : "刷新应用")
        .accessibilityLabel(store.isScanning ? "正在刷新应用" : "刷新应用")
    }

    private var panelOpacityButton: some View {
        Button {
            isShowingPanelOpacity.toggle()
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 15, weight: .medium))
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("调整面板透明度")
        .accessibilityLabel("调整面板透明度")
        .popover(isPresented: $isShowingPanelOpacity) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("面板不透明度")
                    Spacer()
                    Text("\(Int(panelBackgroundOpacity * 100))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: $panelBackgroundOpacity, in: 0...1)
                    .accessibilityLabel("面板不透明度")
            }
            .padding(16)
            .frame(width: 230)
        }
    }

    @ViewBuilder
    private var hiddenAppsButton: some View {
        if isShowingHiddenApps || (currentFolderPath == nil && currentManualGroupID == nil) {
            Button {
                if isShowingHiddenApps {
                    showRoot()
                } else {
                    showHiddenApps()
                }
            } label: {
                Image(systemName: isShowingHiddenApps ? "chevron.left" : "eye.slash")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(isShowingHiddenApps ? "返回 Launchpad" : "已隐藏应用")
            .accessibilityLabel(isShowingHiddenApps ? "返回 Launchpad" : "已隐藏应用")
        }
    }

    private var topBar: some View {
        ZStack {
            searchField
            HStack {
                if !isAtRoot {
                    Button(action: showRoot) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 46, height: 46)
                    }
                    .buttonStyle(.plain)
                    .background {
                        panelBackground(in: Circle())
                    }
                    .help("返回 Launchpad")
                    .accessibilityLabel("返回 Launchpad")
                }

                Spacer()
            }
        }
        .frame(maxWidth: 1400)
        .frame(height: 52)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            if store.isScanning && store.apps.isEmpty {
                ProgressView()
                    .controlSize(.large)
                Text("正在扫描应用…")
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: isShowingHiddenApps ? "eye.slash" : "magnifyingglass")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(.secondary)
                Text(isShowingHiddenApps && store.hiddenAppCount == 0 ? "没有隐藏的应用" : "没有匹配的应用")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 14))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var glassPanel: some View {
        VStack(spacing: 0) {
            if !folderTitle.isEmpty {
                Text(folderTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .padding(.top, 24)
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            GeometryReader { gridArea in
                if entries.isEmpty {
                    emptyState
                } else {
                    ScrollView(.vertical) {
                        LazyVGrid(columns: gridColumns(for: gridArea.size.width), spacing: gridRowSpacing) {
                            ForEach(entries) { entry in
                                AppTile(
                                    entry: entry,
                                    store: store,
                                    isDraggable: searchText.isEmpty && !isShowingHiddenApps,
                                    onOpen: { open(entry) },
                                    onGroupDrop: { providers in
                                        handleGroupDrop(providers, onto: entry)
                                    },
                                    onRename: { group in
                                        groupToRename = group
                                        renameText = group.name
                                    }
                                )
                            }
                        }
                        .frame(maxWidth: 1332)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: gridArea.size.height, alignment: .top)
                        .coordinateSpace(name: "app-grid")
                        .onPreferenceChange(TileFramePreferenceKey.self) { tileFrames = $0 }
                        .onDrop(of: [UTType.plainText], isTargeted: nil) { providers, location in
                            handleDrop(providers, at: location)
                        }
                        .background {
                            backgroundTapTarget
                        }
                    }
                    .scrollIndicators(.hidden)
                    .background {
                        backgroundTapTarget
                    }
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, folderTitle.isEmpty ? 52 : 0)
        .padding(.bottom, 12)
        .frame(maxWidth: 1440, maxHeight: sixRowPanelHeight)
        .background {
            panelBackground(in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(displayedColorScheme == .dark ? 0.34 : 0.62),
                            Color.white.opacity(0.08),
                            Color.white.opacity(displayedColorScheme == .dark ? 0.18 : 0.32)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(displayedColorScheme == .dark ? 0.28 : 0.15), radius: 36, y: 20)
        .background {
            backgroundTapTarget
        }
    }

    var body: some View {
        GeometryReader { screen in
            ZStack {
                VStack(spacing: 18) {
                    topBar
                    glassPanel
                        .overlay(alignment: .trailing) {
                            if currentManualGroupID != nil, store.draggedPath != nil {
                                groupExitDropTarget
                                    .padding(.trailing, 36)
                                    .transition(.opacity)
                            }
                        }
                }
                .padding(.horizontal, min(max(screen.size.width * 0.055, 24), 88))
                .padding(.top, max(screen.size.height * 0.055, 32))
                .padding(.bottom, max(screen.size.height * 0.055, 32))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    backgroundTapTarget
                }
            }
            .frame(width: screen.size.width, height: screen.size.height)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.clear)
        .preferredColorScheme(appearanceOverride)
        .onAppear {
            searchFocused = true
        }
        .onExitCommand(perform: handleEscape)
        .alert("重命名分组", isPresented: Binding(
            get: { groupToRename != nil },
            set: { if !$0 { groupToRename = nil } }
        )) {
            TextField("分组名称", text: $renameText)
            Button("取消", role: .cancel) { groupToRename = nil }
            Button("保存") {
                if let groupToRename {
                    store.renameGroup(groupToRename.id, to: renameText)
                }
                groupToRename = nil
            }
        }
        .alert("操作失败", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.dismissError() } }
        )) {
            Button("好", role: .cancel) { store.dismissError() }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    private func gridColumns(for availableWidth: CGFloat) -> [GridItem] {
        let gridWidth = min(max(availableWidth - 48, 0), 1332)
        let columnCount = min(
            maximumGridColumnCount,
            max(1, Int((gridWidth + gridColumnSpacing) / (minimumGridColumnWidth + gridColumnSpacing)))
        )
        return Array(
            repeating: GridItem(.flexible(minimum: minimumGridColumnWidth, maximum: 142), spacing: gridColumnSpacing, alignment: .top),
            count: columnCount
        )
    }

    private func open(_ entry: AppEntry) {
        switch entry.kind {
        case .application:
            guard let app = entry.app else { return }
            store.dismiss()
            store.open(app)
        case .folder:
            withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                currentFolderPath = entry.path
                currentManualGroupID = entry.manualGroupID
                folderTitle = entry.name
                searchText = ""
            }
        }
    }

    private func showRoot() {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
            currentFolderPath = nil
            currentManualGroupID = nil
            isShowingHiddenApps = false
            folderTitle = ""
            searchText = ""
        }
    }

    private func showHiddenApps() {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
            currentFolderPath = nil
            currentManualGroupID = nil
            isShowingHiddenApps = true
            folderTitle = "已隐藏应用"
            searchText = ""
        }
    }

    private func removeDraggedAppFromCurrentGroup(_ providers: [NSItemProvider]) -> Bool {
        guard let groupID = currentManualGroupID,
              !providers.isEmpty,
              let draggedPath = store.draggedPath else { return false }
        store.removeFromGroup(draggedPath, groupID: groupID)
        store.draggedPath = nil
        showRoot()
        return true
    }

    private var groupExitDropTarget: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.right.to.line")
                .font(.system(size: 25, weight: .medium))
            Text("移出分组")
                .font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(.primary.opacity(isGroupExitTargeted ? 1 : 0.82))
        .frame(width: 132, height: 150)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(Color.primary.opacity(isGroupExitTargeted ? 0.12 : 0.055))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(
                    Color.primary.opacity(isGroupExitTargeted ? 0.72 : 0.32),
                    style: StrokeStyle(lineWidth: isGroupExitTargeted ? 2 : 1.5, dash: [7, 5])
                )
        }
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .onDrop(of: [UTType.plainText], isTargeted: $isGroupExitTargeted) { providers in
            removeDraggedAppFromCurrentGroup(providers)
        }
    }

    private func handleBackgroundTap() {
        if currentFolderPath != nil || currentManualGroupID != nil || isShowingHiddenApps {
            showRoot()
        } else {
            store.dismiss()
        }
    }

    private var backgroundTapTarget: some View {
        Button(action: handleBackgroundTap) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func handleEscape() {
        if currentFolderPath != nil || currentManualGroupID != nil || isShowingHiddenApps {
            showRoot()
        } else {
            store.dismiss()
        }
    }

    private func launchFirstMatch() {
        guard currentFolderPath == nil,
              currentManualGroupID == nil,
              let app = LaunchpadLogic.firstMatchingApp(in: entries, query: searchText) else { return }
        store.dismiss()
        store.open(app)
    }

    private func handleDrop(_ providers: [NSItemProvider], at location: CGPoint) -> Bool {
        guard !isShowingHiddenApps, searchText.isEmpty, let provider = providers.first else { return false }
        provider.loadObject(ofClass: NSString.self) { object, error in
            DispatchQueue.main.async {
                defer { store.draggedPath = nil }
                if let error {
                    store.errorMessage = "无法读取拖动的应用：\(error.localizedDescription)"
                    return
                }
                guard let sourcePath = object as? String else {
                    store.errorMessage = "无法识别拖动的应用。"
                    return
                }
                applyDrop(sourcePath, at: location)
            }
        }
        return true
    }

    private func applyDrop(_ sourcePath: String, at location: CGPoint) {
        let paths = entries.map(\.path)
        guard !paths.isEmpty else { return }

        guard let insertionIndex = insertionIndex(at: location, paths: paths) else { return }
        reorder(sourcePath, at: insertionIndex, paths: paths)
    }

    private func handleGroupDrop(_ providers: [NSItemProvider], onto target: AppEntry) -> Bool {
        guard !isShowingHiddenApps,
              searchText.isEmpty,
              currentManualGroupID == nil,
              !providers.isEmpty,
              let sourcePath = store.draggedPath,
              sourcePath != target.path else { return false }
        store.createGroup(with: sourcePath, and: target.path, context: currentFolderPath)
        store.draggedPath = nil
        return true
    }

    private func insertionIndex(at point: CGPoint, paths: [String]) -> Int? {
        let visibleFrames = paths.enumerated().compactMap { index, path -> (Int, CGRect)? in
            guard let frame = tileFrames[path] else { return nil }
            return (index, frame)
        }
        guard !visibleFrames.isEmpty else { return nil }

        let adjacentGaps = zip(visibleFrames, visibleFrames.dropFirst()).compactMap { pair -> (Int, CGFloat)? in
            let (left, right) = pair
            guard right.0 == left.0 + 1 else { return nil }
            let midpoint = CGPoint(
                x: (left.1.midX + right.1.midX) / 2,
                y: (left.1.midY + right.1.midY) / 2
            )
            let dx = point.x - midpoint.x
            let dy = point.y - midpoint.y
            return (right.0, dx * dx + dy * dy)
        }
        if let closestGap = adjacentGaps.min(by: { $0.1 < $1.1 }) {
            return closestGap.0
        }

        guard let nearest = visibleFrames.min(by: {
            distanceSquared(from: point, to: $0.1) < distanceSquared(from: point, to: $1.1)
        }) else {
            return nil
        }
        let frame = nearest.1
        let after = abs(point.x - frame.midX) > abs(point.y - frame.midY)
            ? point.x > frame.midX
            : point.y > frame.midY
        return nearest.0 + (after ? 1 : 0)
    }

    private func distanceSquared(from point: CGPoint, to frame: CGRect) -> CGFloat {
        let dx = max(max(frame.minX - point.x, 0), point.x - frame.maxX)
        let dy = max(max(frame.minY - point.y, 0), point.y - frame.maxY)
        return dx * dx + dy * dy
    }

    private func reorder(_ sourcePath: String, at index: Int, paths: [String]) {
        store.reorder(
            paths,
            moving: sourcePath,
            to: index,
            context: currentFolderPath,
            manualGroupID: currentManualGroupID
        )
    }
}

private struct TileFramePreferenceKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct AppIconView: View {
    @ObservedObject var store: LaunchpadStore
    let path: String
    let size: CGFloat
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "app.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(.secondary.opacity(0.35))
            }
        }
        .frame(width: size, height: size)
        .task(id: path) {
            let loadedIcon = await store.icon(for: path)
            guard !Task.isCancelled else { return }
            icon = loadedIcon
        }
    }
}

private struct AppTile: View {
    let entry: AppEntry
    @ObservedObject var store: LaunchpadStore
    let isDraggable: Bool
    let onOpen: () -> Void
    let onGroupDrop: ([NSItemProvider]) -> Bool
    let onRename: (ManualGroup) -> Void
    @State private var isEditingGroupName = false
    @State private var groupName = ""
    @FocusState private var groupNameFocused: Bool
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 9) {
            Button(action: onOpen) {
                ZStack {
                    if entry.kind == .folder {
                        RoundedRectangle(cornerRadius: 17)
                            .fill(Color.primary.opacity(0.07))
                            .overlay {
                                if entry.manualGroupID != nil {
                                    RoundedRectangle(cornerRadius: 17)
                                        .stroke(
                                            Color.primary.opacity(0.52),
                                            style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                                        )
                                } else {
                                    RoundedRectangle(cornerRadius: 17)
                                        .stroke(Color.primary.opacity(0.18), lineWidth: 1)
                                }
                            }
                            .frame(width: 75, height: 75)
                        LazyVGrid(columns: [GridItem(.fixed(23)), GridItem(.fixed(23))], spacing: 5) {
                            ForEach(Array(store.children(of: entry).prefix(4))) { app in
                                AppIconView(store: store, path: app.path, size: 23)
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                            }
                        }
                        .frame(width: 52, height: 52)
                    } else if let app = entry.app {
                        AppIconView(store: store, path: app.path, size: 86)
                    }
                }
                .frame(width: 96, height: 96)
                .scaleEffect(isHovered ? 1.075 : 1)
                .animation(.spring(response: 0.24, dampingFraction: 0.68), value: isHovered)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Group {
                if isEditingGroupName {
                    TextField("分组名称", text: $groupName)
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.center)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.92))
                        .frame(width: 108)
                        .focused($groupNameFocused)
                        .onSubmit(saveGroupName)
                        .onExitCommand(perform: cancelGroupNameEdit)
                        .onChange(of: groupNameFocused) { _, focused in
                            if !focused && isEditingGroupName {
                                saveGroupName()
                            }
                        }
                        .onAppear {
                            groupNameFocused = true
                        }
                } else if entry.manualGroupID != nil {
                    Text(entry.name)
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.92))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 108)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2, perform: beginGroupNameEdit)
                } else {
                    Button(action: onOpen) {
                        Text(entry.name)
                            .font(.system(size: 12))
                            .foregroundStyle(.primary.opacity(0.92))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: 108)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: 122)
        }
        .frame(width: 122, height: 132)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(isHovered ? 0.055 : 0))
        }
        .animation(.easeOut(duration: 0.16), value: isHovered)
        .onHover { isHovered = $0 }
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .contextMenu {
            if let app = entry.app {
                Button(store.isAppHidden(app) ? "取消隐藏应用" : "隐藏应用") {
                    store.setAppHidden(app, hidden: !store.isAppHidden(app))
                }
            }
            if let groupID = entry.manualGroupID,
               let group = store.groups.first(where: { $0.id == groupID }) {
                Button("重命名分组") { onRename(group) }
            }
        }
        .onDrag {
            guard isDraggable else { return NSItemProvider() }
            store.draggedPath = entry.path
            return NSItemProvider(object: entry.path as NSString)
        }
        .onDrop(of: [UTType.plainText], isTargeted: nil, perform: onGroupDrop)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: TileFramePreferenceKey.self,
                    value: [entry.path: proxy.frame(in: .named("app-grid"))]
                )
            }
        }
    }

    private func beginGroupNameEdit() {
        groupName = entry.name
        isEditingGroupName = true
    }

    private func saveGroupName() {
        guard let groupID = entry.manualGroupID else { return }
        store.renameGroup(groupID, to: groupName)
        isEditingGroupName = false
    }

    private func cancelGroupNameEdit() {
        isEditingGroupName = false
        groupNameFocused = false
    }
}
