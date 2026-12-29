import SwiftUI
import UIKit

@main
struct JieTuApp: App {
    var body: some Scene {
        WindowGroup { MainTabs() }
    }
}

private enum RootTab { case map, settings }

private struct MainTabs: View {
    @State private var selection: RootTab = .map

    var body: some View {
        TabView(selection: $selection) {
            Tab("地图", systemImage: "map.fill", value: .map) {
                MapScreen(isActive: selection == .map)
            }
            Tab("设置", systemImage: "gearshape.fill", value: .settings) {
                MapSettings()
            }
        }
        .tabBarMinimizeBehavior(.never)
    }
}

struct MapPreferences: DynamicProperty {
    @AppStorage("boundary-layer") var layer: LayerMode = .automatic
    @AppStorage("always-show-region-names") var alwaysShowNames = false
    @AppStorage("show-parent-boundary") var showsParent = true
    @AppStorage("limit-boundaries-to-center-parent") var limitsToCenterParent = false
    @AppStorage("bold-boundaries") var bold = false
    @AppStorage("high-contrast-boundaries") var highContrast = false
    @AppStorage("show-township-pilot") var showsTownships = true
    @AppStorage("basemap-style") var basemap: BasemapStyle = .standard
    @AppStorage("region-fill") var showsFill = false
    @AppStorage("region-fill-transparency") var fillTransparency = 1 - BoundaryMapOptions.defaultFillOpacity
    @AppStorage("region-name-density") var nameDensity: NameDensity = .dense
    @AppStorage("lower-boundary-style") var lowerStyle: LowerBoundaryStyle = .shortDash
    @AppStorage("encyclopedia-source") var encyclopediaSource: EncyclopediaSource = .baidu
    @AppStorage("align-amap-boundaries") var alignsForAmap = true

    var activeLayer: LayerMode { layer == .township && !showsTownships ? .automatic : layer }
}

private struct RegionFavorite: Codable, Identifiable {
    let id: String
    let name: String
    let subtitle: String
    var group: String
}

private struct MapScreen: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("map-bookmarks") private var storedBookmarks = Data()
    @AppStorage("region-favorites") private var storedFavorites = Data()
    let isActive: Bool
    private var preferences = MapPreferences()
    @GestureState private var holdingNames = false
    @State private var accessibilityPreview = false
    @StateObject private var model = MapModel()
    @State private var request: MapRequest?
    @State private var mapFrame: CGRect = .zero
    @State private var headerFrame: CGRect = .zero
    @State private var footerFrame: CGRect = .zero
    @State private var accessoryFrame: CGRect = .zero

    // Read the actual glass controls: their sizes change with Dynamic Type,
    // measurement, the selection card and the Catalyst window size.
    private var controlFrames: [CGRect] {
        var frames = [footerFrame, accessoryFrame].filter { !$0.isEmpty }.map {
            $0.offsetBy(dx: -mapFrame.minX, dy: -mapFrame.minY).insetBy(dx: -6, dy: -6)
        }
        let top = headerFrame.maxY - mapFrame.minY + 5
        if top > 0 { frames.append(CGRect(x: 0, y: 0, width: mapFrame.width, height: top)) }
        return frames
    }
    private var selection: AdministrativeRegion? { model.regionDetails?.region }
    @State private var sheet: Sheet?
    @State private var encyclopediaRegion: AdministrativeRegion?
    @State private var focusedRegion: AdministrativeRegion?
    @State private var hierarchy: (regionID: String, ancestors: [AdministrativeRegion], children: [AdministrativeRegion])?
    @State private var panelRegion: AdministrativeRegion?
    @State private var bookmarkDraft: MapBookmark?
    @State private var bookmarkName = ""
    @State private var addingBookmark = false
    @State private var favoriteDraft: AdministrativeRegion?
    @State private var favoriteGroup = ""
    @State private var addingFavorite = false

    private var bookmarks: [MapBookmark] {
        (try? JSONDecoder().decode([MapBookmark].self, from: storedBookmarks)) ?? []
    }

    private var favorites: [RegionFavorite] {
        (try? JSONDecoder().decode([RegionFavorite].self, from: storedFavorites)) ?? []
    }

    init(isActive: Bool) { self.isActive = isActive }

    private enum Sheet: String, Identifiable {
        case search, sources, regions, bookmarks, favorites, location, export, encyclopedia, ruler
        var id: Self { self }
    }

    private var displayedLevels: [BoundaryLevel] {
        model.zoom.displayedLevels(for: preferences.activeLayer)
    }

    private var filtersByCenter: Bool {
        preferences.showsParent && preferences.limitsToCenterParent && displayedLevels.contains { $0.parent != nil }
    }

    private var showsNames: Bool {
        isActive && (preferences.alwaysShowNames || holdingNames || accessibilityPreview)
    }

    var body: some View {
        HStack(spacing: 0) {
            if let panelRegion, horizontalSizeClass == .regular {
                regionBrowser(for: panelRegion)
                    .frame(width: 300)
                Divider()
            }
            mapContent
        }
        .onChange(of: horizontalSizeClass) { _, size in
            guard panelRegion != nil else { return }
            if size == .regular && sheet == .regions { sheet = nil }
            if size == .compact && sheet == nil { sheet = .regions }
        }
        .task(id: selection?.id) {
            hierarchy = nil
            if let selection, let result = try? await BoundaryDatabase.shared.hierarchy(for: selection), !Task.isCancelled {
                hierarchy = (selection.id, result.ancestors, result.children)
            }
        }
        .onChange(of: model.locationDetails?.id) { _, id in
            if id != nil { sheet = .location }
        }
        .onChange(of: model.capturedBookmark?.id) { _, id in
            if id != nil, let bookmark = model.capturedBookmark {
                bookmarkDraft = bookmark
                bookmarkName = bookmark.name
                addingBookmark = true
            }
        }
        .onChange(of: model.exportedMap?.id) { _, id in
            if id != nil { sheet = .export }
        }
        .alert("收藏地图视角", isPresented: $addingBookmark) {
            TextField("名称", text: $bookmarkName)
            Button("存储") { storeBookmark() }
            Button("取消", role: .cancel) { bookmarkDraft = nil }
        }
        .alert("收藏区划", isPresented: $addingFavorite) {
            TextField("分组名称（可选）", text: $favoriteGroup)
            Button("收藏") {
                if let region = favoriteDraft {
                    saveFavorite(RegionFavorite(id: region.id, name: region.name, subtitle: region.subtitle,
                                                group: favoriteGroup.trimmingCharacters(in: .whitespacesAndNewlines)))
                }
                favoriteDraft = nil
            }
            Button("取消", role: .cancel) { favoriteDraft = nil }
        }
        .alert("地图图片暂时无法生成", isPresented: $model.exportFailed) {
            Button("好", role: .cancel) {}
        }
        .onChange(of: preferences.alwaysShowNames) { _, _ in accessibilityPreview = false }
        .onChange(of: displayedLevels) { _, levels in
            if levels.isEmpty { accessibilityPreview = false }
        }
        .onChange(of: isActive) { _, active in
            if !active { accessibilityPreview = false }
        }
        .sheet(item: $sheet, onDismiss: {
            encyclopediaRegion = nil
            model.exportedMap = nil
            model.locationDetails = nil
            if horizontalSizeClass == .compact { panelRegion = nil }
        }) { sheet in
            switch sheet {
            case .search:
                RegionSearch(onSelection: showRegion)
            case .sources:
                DataSources()
            case .regions:
                if let panelRegion { regionBrowser(for: panelRegion) }
            case .bookmarks:
                BookmarkList(bookmarks: bookmarks, onOpen: openBookmark, onRemove: removeBookmark)
            case .favorites:
                RegionFavoritesList(favorites: favorites, onOpen: { region in
                    showRegion(region)
                    self.sheet = nil
                }, onSave: saveFavorite, onRemove: removeFavorite)
            case .location:
                if let details = model.locationDetails {
                    LocationRegionList(details: details) { region in
                        showRegion(region)
                        self.sheet = nil
                    }
                }
            case .encyclopedia:
                if let encyclopediaRegion {
                    RegionEncyclopedia(region: encyclopediaRegion, source: preferences.encyclopediaSource)
                }
            case .export:
                if let export = model.exportedMap { ShareMapPreview(export: export) }
            case .ruler:
                MapRulerCalibration(ruler: model.ruler)
            }
        }
    }

    private var mapContent: some View {
        ZStack {
            BoundaryMap(options: BoundaryMapOptions(mode: preferences.activeLayer, showsParent: preferences.showsParent,
                                                   showsNames: showsNames, bold: preferences.bold,
                                                   basemap: preferences.basemap,
                                                   datum: preferences.alignsForAmap ? .amap : .wgs84,
                                                   isActive: isActive, showsFill: preferences.showsFill,
                                                   fillOpacity: 1 - min(1, max(0, preferences.fillTransparency)),
                                                   nameDensity: preferences.nameDensity, lowerStyle: preferences.lowerStyle,
                                                   highContrast: preferences.highContrast, focus: focusedRegion,
                                                   showsTownships: preferences.showsTownships,
                                                   limitsToCenterParent: preferences.limitsToCenterParent,
                                                   controls: controlFrames),
                        request: request, model: model)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { mapFrame = $0 }
                .ignoresSafeArea(.container)
            VStack(spacing: 0) {
                header
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { headerFrame = $0 }
                Spacer()
                HStack(alignment: .bottom, spacing: 10) {
                    footer
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 8) {
                        mapNameControl
#if targetEnvironment(macCatalyst)
                        desktopZoomButtons
#endif
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { accessoryFrame = $0 }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .alert("暂时无法打开 Apple 地图", isPresented: $model.openMapsFailed) {
            Button("好", role: .cancel) {}
        }
    }

    @ViewBuilder private var mapNameControl: some View {
        if !displayedLevels.isEmpty && !preferences.alwaysShowNames && !model.boundaryDataUnavailable {
            nameButton
        }
    }

    private func showRegion(_ region: AdministrativeRegion) {
        if preferences.activeLayer == .off
            || (region.level.usesLocalBoundaries && preferences.activeLayer == .province) {
            preferences.layer = .automatic
        } else if region.level == .township && preferences.showsTownships
                    && preferences.activeLayer != .automatic {
            preferences.layer = .township
        }
        request = MapRequest(action: .show(region))
    }

    private func regionBrowser(for region: AdministrativeRegion) -> some View {
        RegionBrowser(region: region, onClose: {
            panelRegion = nil
            sheet = nil
        }, onShow: { child in
            showRegion(child)
            if horizontalSizeClass != .regular {
                panelRegion = nil
                sheet = nil
            }
        })
    }

    private func storeBookmark() {
        guard var bookmark = bookmarkDraft else { return }
        let name = bookmarkName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { bookmark.name = name }
        if let data = try? JSONEncoder().encode([bookmark] + bookmarks) { storedBookmarks = data }
        bookmarkDraft = nil
    }

    private func openBookmark(_ bookmark: MapBookmark) {
        preferences.layer = bookmark.mode == .township && !preferences.showsTownships ? .automatic : bookmark.mode
        focusedRegion = nil
        sheet = nil
        request = MapRequest(action: .restore(bookmark))
    }

    private func removeBookmark(_ id: UUID) {
        if let data = try? JSONEncoder().encode(bookmarks.filter { $0.id != id }) { storedBookmarks = data }
    }

    private func saveFavorite(_ favorite: RegionFavorite) {
        let updated = [favorite] + favorites.filter { $0.id != favorite.id }
        if let data = try? JSONEncoder().encode(updated) { storedFavorites = data }
    }

    private func removeFavorite(_ id: String) {
        if let data = try? JSONEncoder().encode(favorites.filter { $0.id != id }) { storedFavorites = data }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("界图")
                .font(.title3.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(minHeight: 46)
                .glassEffect(.regular, in: .capsule)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 9) {
                    Button {
                        sheet = .search
                    } label: {
                        actionIcon("magnifyingglass")
                    }
                    .accessibilityLabel("查找区划")
                    .accessibilityIdentifier("search-regions")
#if targetEnvironment(macCatalyst)
                    .keyboardShortcut("f", modifiers: .command)
#endif
                    layerMenu
                    Button {
                        if model.locationStatus == .denied,
                           let settings = URL(string: UIApplication.openSettingsURLString) {
                            openURL(settings)
                        } else {
                            request = MapRequest(action: .locate)
                        }
                    } label: {
                        actionIcon(model.locationStatus == .located ? "location.fill" : "location")
                            .foregroundStyle(model.locationStatus == .located ? Color.accentColor : Color.primary)
                    }
                    .accessibilityLabel(model.locationStatus == .denied ? "打开定位设置" : "回到当前位置")
                    .accessibilityIdentifier("locate")
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .foregroundStyle(.primary)
            }
        }
    }

#if targetEnvironment(macCatalyst)
    private var desktopZoomButtons: some View {
        HStack(spacing: 6) {
            Button {
                request = MapRequest(action: .zoom(1.6))
            } label: {
                actionIcon("minus")
            }
            .accessibilityLabel("缩小地图")
            .accessibilityIdentifier("zoom-map-out")
            .keyboardShortcut("-", modifiers: .command)

            Button {
                request = MapRequest(action: .zoom(0.625))
            } label: {
                actionIcon("plus")
            }
            .accessibilityLabel("放大地图")
            .accessibilityIdentifier("zoom-map-in")
            .keyboardShortcut("=", modifiers: .command)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .foregroundStyle(.primary)
    }
#endif

    private var layerMenu: some View {
        Menu {
            Picker("行政区界线", selection: preferences.$layer) {
                ForEach(LayerMode.choices(allowsTownships: preferences.showsTownships)) { option in
                    Label(option.title, systemImage: option.icon).tag(option)
                }
            }
            Divider()
            Button("两点测距", systemImage: "ruler") { startMeasurement() }
                .accessibilityIdentifier("start-distance-measurement")
            Button("查看全国", systemImage: "globe.asia.australia") {
                focusedRegion = nil
                if preferences.layer != .province { preferences.layer = .automatic }
                request = MapRequest(action: .nationwide)
            }
            Button("收藏当前视角", systemImage: "bookmark") { request = MapRequest(action: .captureBookmark) }
            Button("收藏的地图视角", systemImage: "book.closed") { sheet = .bookmarks }
            Button("收藏的区划", systemImage: "star") { sheet = .favorites }
                .accessibilityIdentifier("open-region-favorites")
            Button("预览地图图片", systemImage: "photo") { request = MapRequest(action: .exportMap) }
                .disabled(model.isExporting)
            Button("数据来源", systemImage: "info.circle") { sheet = .sources }
        } label: {
            actionIcon(preferences.layer == .off ? "eye.slash" : "square.3.layers.3d")
        }
        .accessibilityLabel("行政区界线")
        .accessibilityIdentifier("boundary-layers")
        .onChange(of: preferences.layer) { _, current in
            if current == .off {
                focusedRegion = nil
                if model.regionDetails != nil || model.activeJunction != nil {
                    request = MapRequest(action: .clearSelection)
                }
            }
        }
    }

    private func actionIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .frame(width: 25, height: 25)
    }

    private var nameButton: some View {
        Image(systemName: "text.bubble")
            .font(.title3.weight(.semibold))
            .foregroundStyle(showsNames ? Color.accentColor : Color.primary)
            .frame(width: 54, height: 54)
            .glassEffect(.regular.interactive(), in: .circle)
            .contentShape(.interaction, Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($holdingNames) { gesture, held, _ in
                    held = CGRect(x: -22, y: -22, width: 98, height: 98).contains(gesture.location)
                })
            .accessibilityLabel("按住显示区划名")
            .accessibilityHint("双击切换地名预览")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { accessibilityPreview.toggle() }
            .accessibilityIdentifier("hold-region-names")
    }

    private func legendRow(_ level: BoundaryLevel, style: LowerBoundaryStyle? = nil, automatic: Bool = false) -> some View {
        let color = Color(cgColor: level.strokeColor(highContrast: preferences.highContrast))
        let weight = level.strokeWidth(dotted: style != nil, bold: preferences.bold || preferences.highContrast)
        return HStack(spacing: 8) {
            Group {
                if let style {
                    let count = style == .dots ? 4 : 3
                    let length = min(weight + style.dashLength, (22 - Double(count - 1)) / Double(count))
                    HStack(spacing: max(1, (22 - Double(count) * length) / Double(count - 1))) {
                        ForEach(0..<count, id: \.self) { _ in
                            Capsule().fill(color).frame(width: length, height: weight)
                        }
                    }
                } else {
                    Capsule().fill(color).frame(width: 22, height: weight)
                }
            }
            .frame(width: 22, height: 9)
            .accessibilityHidden(true)
            Text(level.legend).fixedSize(horizontal: false, vertical: true)
            if automatic {
                Image(systemName: "arrow.up.left.and.down.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(level.legend + "，" + (style?.title ?? "实线"))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let measurement = model.measurement {
                measurementCard(measurement)
            } else if model.hasSelectedMapPoint {
                selectedMapPointActions
            }
            if let junction = model.activeJunction {
                HStack(spacing: 9) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("交界查看").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        junctionRegion(junction.first, color: Color(red: 0.216, green: 0.561, blue: 0.82))
                        junctionRegion(junction.second, color: Color(red: 0.847, green: 0.612, blue: 0.094))
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 9)
                    .glassEffect(.regular, in: .rect(cornerRadius: 24))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("active-boundary-junction")
                    Button {
                        request = MapRequest(action: .clearSelection)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .fixedSize()
                    .accessibilityLabel("退出交界查看")
                    .accessibilityIdentifier("close-boundary-junction")
                }
            }
            if let selection {
                HStack(spacing: 9) {
                    Menu {
                        Button("详细信息", systemImage: "book") {
                            encyclopediaRegion = selection
                            sheet = .encyclopedia
                        }
                        .accessibilityIdentifier("open-region-encyclopedia")
                        if let junction = model.availableJunction, junction.first.id == selection.id {
                            Button("查看交界", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                                focusedRegion = nil
                                request = MapRequest(action: .showJunction(junction))
                            }
                            .accessibilityIdentifier("view-boundary-junction")
                        }
                        if favorites.contains(where: { $0.id == selection.id }) {
                            Button("取消收藏区划", systemImage: "star.slash") { removeFavorite(selection.id) }
                        } else {
                            Button("收藏此区划", systemImage: "star") {
                                favoriteDraft = selection
                                favoriteGroup = ""
                                addingFavorite = true
                            }
                        }
                        if let hierarchy, hierarchy.regionID == selection.id {
                            ForEach(hierarchy.ancestors) { region in
                                Button(region.name, systemImage: "arrow.up") { showRegion(region) }
                            }
                            if selection.hasTownshipCoverageSummary || !hierarchy.children.isEmpty {
                                let title = selection.hasTownshipCoverageSummary
                                    ? "街镇覆盖 · 已收录 \(hierarchy.children.count) 个" : "查看下辖区划"
                                Button(title, systemImage: "list.bullet.indent") {
                                    panelRegion = selection
                                    if horizontalSizeClass != .regular { sheet = .regions }
                                }
                            }
                        }
                        Button(focusedRegion == selection ? "退出专注查看" : "专注查看此区划",
                               systemImage: focusedRegion == selection ? "scope" : "paintbrush.pointed") {
                            focusedRegion = focusedRegion == selection ? nil : selection
                        }
                    } label: {
                        HStack(spacing: 9) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(selection.name).font(.headline)
                                Text(selection.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                            Image(systemName: "ellipsis")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 15)
                        .padding(.vertical, 9)
                        .contentShape(.rect)
                        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("region-actions")

                    Button {
                        request = MapRequest(action: .clearSelection)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .fixedSize()
                    .accessibilityLabel("关闭区划详情")
                    .accessibilityIdentifier("dismiss-region-selection")
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("region-selection")
            }
            if let focusedRegion {
                Button {
                    self.focusedRegion = nil
                } label: {
                    Label("结束专注 · " + focusedRegion.name, systemImage: "xmark.circle")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("end-region-focus")
            }
            if model.isExporting {
                statusChip("正在生成地图图片…", symbol: "square.and.arrow.up")
            }
            if let result = model.regionDetails, result.region == nil {
                statusChip(result.message, symbol: "mappin.slash")
            }
            if let message = model.locationStatus.message {
                statusChip(message, symbol: "location.circle")
            }
            if preferences.showsFill && model.fillUnavailable {
                statusChip("区划着色暂不可用", symbol: "paintpalette")
            }
            if model.boundaryDataUnavailable {
                statusChip("区划界线暂不可用", symbol: "exclamationmark.triangle")
            }
            mapLegend
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { footerFrame = $0 }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var mapLegend: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !model.boundaryDataUnavailable && !displayedLevels.isEmpty && (!filtersByCenter || model.centerScope != nil) {
                let scope = filtersByCenter ? model.centerScope : nil
                let plan = scope.map {
                    BoundaryRenderPlan(scope: $0, bold: preferences.bold, lowerStyle: preferences.lowerStyle,
                                       highContrast: preferences.highContrast)
                } ?? BoundaryRenderPlan(levels: displayedLevels, span: 0, showsParent: preferences.showsParent,
                                        bold: preferences.bold)
                let levels = scope.map { [$0.key.childLevel] } ?? displayedLevels
                let sources = levels.compactMap(\.localAttribution).reduce(into: [String]()) { list, source in
                    if !list.contains(source) { list.append(source) }
                }
                VStack(alignment: .leading, spacing: 5) {
                    if let scope {
                        Text("仅显示" + scope.parent.name)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("center-boundary-scope")
                    }
                    ForEach(plan.legendLayers(visibleLineLevels: model.visibleLineLevels), id: \.key.level) { layer in
                        legendRow(layer.key.level, style: layer.omitsInheritedLines ? preferences.lowerStyle : nil,
                                  automatic: preferences.activeLayer == .automatic && displayedLevels.contains(layer.key.level))
                    }
                    ForEach(sources, id: \.self) { attribution in
                        Text(attribution).font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("visible-boundary-level")
            }
            if model.centerRanks != 0 {
                VStack(alignment: .leading, spacing: 3) {
                    if model.centerRanks & 1 != 0 { Text("◎  省级行政中心") }
                    if model.centerRanks & 2 != 0 { Text("○  地级行政中心") }
                }
                .font(.caption)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("administrative-center-ranks")
            }
            MapRulerRow(ruler: model.ruler) { sheet = .ruler }
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private func startMeasurement() {
        focusedRegion = nil
        panelRegion = nil
        request = MapRequest(action: .startMeasurement)
    }

    private var selectedMapPointActions: some View {
        HStack(spacing: 8) {
            Button {
                request = MapRequest(action: .openMapPoint)
            } label: {
                Label("在「地图」中打开", systemImage: "map")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 32)
            }
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("open-selected-map-point")

            Button {
                request = MapRequest(action: .clearMapPoint)
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonBorderShape(.circle)
            .fixedSize()
            .accessibilityLabel("清除所选位置")
            .accessibilityIdentifier("clear-selected-map-point")
        }
        .buttonStyle(.glass)
    }

    private func measurementCard(_ measurement: MapMeasurement) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let distance = measurement.distance {
                Text("直线距离").font(.caption).foregroundStyle(.secondary)
                Text(MapDistance.text(distance)).font(.headline).monospacedDigit()
                    .accessibilityIdentifier("map-distance-result")
            } else {
                Text(measurement.points.isEmpty ? "在地图上选取起点" : "在地图上选取终点")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("map-distance-step")
            }
            HStack(spacing: 16) {
                if !measurement.points.isEmpty {
                    Button("重测", action: startMeasurement)
                        .accessibilityIdentifier("reset-distance-measurement")
                }
                Button("结束") { request = MapRequest(action: .endMeasurement) }
                    .accessibilityIdentifier("end-distance-measurement")
            }
            .font(.footnote.weight(.medium))
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private func junctionRegion(_ region: AdministrativeRegion, color: Color) -> some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 9, height: 9).accessibilityHidden(true)
            Text(region.name).font(.footnote.weight(.semibold))
        }
    }

    private func statusChip(_ message: String, symbol: String) -> some View {
        Label(message, systemImage: symbol)
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .glassEffect(.regular, in: .capsule)
    }
}

private struct MapSettings: View {
    private var preferences = MapPreferences()

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let sideBySide = geometry.size.width >= 690 || (geometry.size.height < 400 && geometry.size.width >= 540)
                if sideBySide {
                    HStack(spacing: 0) {
                        settingsForm
                        Divider()
                        MapSettingsPreview(height: geometry.size.height < 400 ? 140 : 184)
                            .padding(18)
                            .frame(width: min(382, geometry.size.width * 0.43))
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                    .background(Color(uiColor: .systemGroupedBackground))
                } else {
                    settingsForm.safeAreaInset(edge: .top, spacing: 0) {
                        MapSettingsPreview(height: geometry.size.height < 400 ? 86 : 128)
                            .padding(.horizontal, 16)
                            .padding(.top, 4)
                            .padding(.bottom, 10)
                            .frame(maxWidth: 480)
                            .frame(maxWidth: .infinity)
                            .background(Color(uiColor: .systemGroupedBackground))
                    }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var settingsForm: some View {
        Form {
            Section("区划名称") {
                Toggle("始终显示区划名", isOn: preferences.$alwaysShowNames)
                    .accessibilityIdentifier("always-show-region-names")
                Picker("地名密度", selection: preferences.$nameDensity) {
                    ForEach(NameDensity.allCases, id: \.self) { density in
                        Text(density.title).tag(density)
                    }
                }
                .accessibilityIdentifier("region-name-density")
            }
            Section("行政区界线") {
                Toggle("显示上级界线", isOn: preferences.$showsParent)
                    .accessibilityIdentifier("show-parent-boundary")
                if preferences.showsParent {
                    Picker("下级线型", selection: preferences.$lowerStyle) {
                        ForEach(LowerBoundaryStyle.allCases, id: \.self) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .accessibilityIdentifier("lower-boundary-style")
                    Toggle("中心聚焦模式", isOn: preferences.$limitsToCenterParent)
                        .accessibilityIdentifier("limit-boundaries-to-center-parent")
                }
                Toggle("加粗界线", isOn: preferences.$bold)
                Toggle("高对比度", isOn: preferences.$highContrast)
                    .accessibilityIdentifier("high-contrast-boundaries")
                Toggle("区划着色", isOn: preferences.$showsFill)
                    .accessibilityIdentifier("region-fill")
                if preferences.showsFill {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("着色透明度")
                            Spacer()
                            Text(preferences.fillTransparency, format: .percent.precision(.fractionLength(0)))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .accessibilityHidden(true)
                        Slider(value: preferences.$fillTransparency, in: 0...1) {
                            Text("着色透明度")
                        }
                        .accessibilityIdentifier("region-fill-transparency")
                    }
                }
                Toggle("乡镇街道界线", isOn: preferences.$showsTownships)
                    .accessibilityIdentifier("township-boundaries")
                    .onChange(of: preferences.showsTownships) { _, enabled in
                        if !enabled && preferences.layer == .township { preferences.layer = .automatic }
                    }
                Picker("界线层级", selection: preferences.$layer) {
                    ForEach(LayerMode.choices(allowsTownships: preferences.showsTownships)) { option in
                        Text(option.title).tag(option)
                    }
                }
            }
            Section("底图") {
                Picker("底图样式", selection: preferences.$basemap) {
                    ForEach(BasemapStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                Toggle("高德坐标校正", isOn: preferences.$alignsForAmap)
                    .accessibilityIdentifier("align-amap-boundaries")
            }
            Section("区划详情") {
                Picker("百科来源", selection: preferences.$encyclopediaSource) {
                    ForEach(EncyclopediaSource.allCases, id: \.self) { source in
                        Text(source.title).tag(source)
                    }
                }
                .accessibilityIdentifier("encyclopedia-source")
            }
            Section("关于") {
                NavigationLink("设置项说明") { MapSettingsHelp() }
                NavigationLink("数据来源") { DataSourcesList() }
                projectLink("GitHub", destination: URL(string: "https://github.com/herobrinein/JieTu")!)
                projectLink("Gitee", destination: URL(string: "https://gitee.com/herobrinein/JieTu")!)
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    LabeledContent("版本", value: version)
                }
            }
        }
    }

    private func projectLink(_ title: String, destination: URL) -> some View {
        Link(destination: destination) {
            HStack {
                Text(verbatim: title)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityHint("打开界图的项目仓库")
    }
}

private struct MapSettingsHelp: View {
    var body: some View {
        List {
            Section("地图预览") {
                Text("示意图会随地图设置即时更新。界线层级选择「随缩放切换」时，可以用预览右上角的加号和减号查看不同层级。")
            }
            Section("区划名称") {
                detail("始终显示区划名", "地图标注当前最细一级的区划。关闭后，仍可按住地图右下角的地名按钮临时查看。")
                detail("地名密度", "从精简到密集会逐步增加可同时显示的区划名。调整密度时，预览会短暂显示地名，方便对照。")
            }
            Section("行政区界线") {
                detail("显示上级界线", "当前层级和上一级一同显示。上级用实线，下级可选点线或短虚线。隐藏上级后，当前层级使用实线。")
                detail("中心聚焦模式", "开启上级界线后可用。例如在区县级视图把地图中心移到晋安区，就会显示福州市轮廓及市内区县。平移到别处后会自动切换。")
                detail("加粗界线与高对比度", "加粗增加线宽。高对比度还会加深界线颜色，并给区划名加上更醒目的黑底白边。")
                detail("区划着色", "给当前最细一级的区划填上不同颜色。透明度越高，底图越清楚。长按也查询当前显示的最细一级。")
                detail("乡镇街道界线", "开启后可以固定显示乡镇街道，也可随缩放查看。视野较远或当地资料缺失时，地图继续显示区县界线。")
                detail("界线层级", "可随缩放自动切换、固定展示某一级，或隐藏行政区界线。")
            }
            Section("底图") {
                detail("底图样式", "在标准、简洁和卫星混合之间切换。预览用示意色彩呈现三种样式。")
                detail("高德坐标校正", "让区划界线与右下角署名为「高德地图」的底图对齐。使用其他底图来源时，可关闭校正。")
            }
            Section("区划详情") {
                detail("百科来源", "决定从区划详情打开的百科来源。可选择百度百科或中文维基百科。")
            }
        }
        .navigationTitle("设置项说明")
        .toolbarVisibility(.hidden, for: .tabBar)
    }

    private func detail(_ title: String, _ explanation: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.body.weight(.medium))
            Text(explanation).font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

private struct RegionBrowser: View {
    let region: AdministrativeRegion
    let onClose: () -> Void
    let onShow: (AdministrativeRegion) -> Void
    @State private var children: [AdministrativeRegion]?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Group {
                if failed {
                    ContentUnavailableView("区划数据暂不可用", systemImage: "exclamationmark.triangle")
                } else if let children {
                    if children.isEmpty {
                        if region.hasTownshipCoverageSummary {
                            ContentUnavailableView("已收录 0 个街镇", systemImage: "map",
                                                   description: Text("当前图资暂无此区划的街镇界线。"))
                        } else {
                            ContentUnavailableView("暂无下辖区划数据", systemImage: "map")
                        }
                    } else {
                        List {
                            Section {
                                ForEach(children) { child in
                                    Button {
                                        onShow(child)
                                    } label: {
                                        RegionListRow(region: child)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("child-region-" + child.id)
                                }
                            } header: {
                                if region.hasTownshipCoverageSummary {
                                    Text("已收录 \(children.count) 个街镇")
                                        .accessibilityIdentifier("township-coverage-count")
                                }
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(region.name + "的下辖区划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark", role: .cancel, action: onClose)
                }
            }
        }
        .task(id: region.id) {
            children = nil
            failed = false
            do {
                let result = try await BoundaryDatabase.shared.hierarchy(for: region)
                try Task.checkCancellation()
                children = result.children
            } catch is CancellationError {
                return
            } catch {
                failed = true
            }
        }
    }
}

private struct RegionListRow: View {
    let region: AdministrativeRegion

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(region.name).font(.body.weight(.medium))
                Text(region.subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                .foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .contentShape(.rect)
    }
}

private struct LocationRegionList: View {
    @Environment(\.dismiss) private var dismiss
    let details: LocationDetails
    let onShow: (AdministrativeRegion) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if details.regions.isEmpty {
                        Text(details.unavailable ? "暂时无法查询区划" : "当前位置暂无区划数据")
                    }
                    ForEach(details.regions) { region in
                        Button { onShow(region) } label: { RegionListRow(region: region) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("location-region-" + region.id)
                    }
                } header: {
                    Text("所属行政区")
                } footer: {
                    let accuracy = Measurement(value: details.accuracy, unit: UnitLength.meters)
                        .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                                numberFormatStyle: .number.precision(.fractionLength(0))))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(details.approximate ? "系统提供大致位置，定位精度约 \(accuracy)。" : "水平定位精度约 \(accuracy)。")
                        if abs(details.timestamp.timeIntervalSinceNow) > 60 {
                            Text("更新于 \(details.timestamp.formatted(date: .omitted, time: .shortened))")
                        }
                    }
                }
            }
            .navigationTitle("当前位置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
        }
    }
}

private struct BookmarkList: View {
    @Environment(\.dismiss) private var dismiss
    let bookmarks: [MapBookmark]
    let onOpen: (MapBookmark) -> Void
    let onRemove: (UUID) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if bookmarks.isEmpty {
                    ContentUnavailableView("还没有收藏", systemImage: "bookmark",
                                           description: Text("可从地图的图层菜单收藏当前视角。"))
                } else {
                    List(bookmarks) { bookmark in
                        Button { onOpen(bookmark) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(bookmark.name).font(.body.weight(.medium))
                                Text(bookmark.mode.title).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button("删除", systemImage: "trash", role: .destructive) { onRemove(bookmark.id) }
                        }
                    }
                }
            }
            .navigationTitle("我的收藏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
        }
    }
}

private struct RegionFavoritesList: View {
    @Environment(\.dismiss) private var dismiss
    let favorites: [RegionFavorite]
    let onOpen: (AdministrativeRegion) -> Void
    let onSave: (RegionFavorite) -> Void
    let onRemove: (String) -> Void
    @State private var openingID: String?
    @State private var failed = false
    @State private var editing: RegionFavorite?
    @State private var groupName = ""
    @State private var showsMove = false

    private var groups: [String: [RegionFavorite]] { Dictionary(grouping: favorites, by: \.group) }

    var body: some View {
        NavigationStack {
            Group {
                if favorites.isEmpty {
                    ContentUnavailableView("暂无收藏区划", systemImage: "star",
                                           description: Text("在区划详情里收藏常看的地方。"))
                } else {
                    List {
                        ForEach(groups.keys.sorted(), id: \.self) { group in
                            Section(group.isEmpty ? "未分组" : group) {
                                ForEach(groups[group] ?? []) { favorite in
                                    Button {
                                        openingID = favorite.id
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(favorite.name).font(.body.weight(.medium))
                                            Text(AdministrativeRegion.reviewSubtitle(id: favorite.id, original: favorite.subtitle)).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    .accessibilityIdentifier("favorite-region-" + favorite.id)
                                    .swipeActions {
                                        Button("取消收藏", systemImage: "star.slash", role: .destructive) {
                                            onRemove(favorite.id)
                                        }
                                    }
                                    .contextMenu {
                                        Button("移动分组", systemImage: "folder") {
                                            editing = favorite
                                            groupName = favorite.group
                                            showsMove = true
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("收藏的区划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
        }
        .task(id: openingID) {
            guard let openingID else { return }
            let region = try? await BoundaryDatabase.shared.region(id: openingID)
            guard !Task.isCancelled else { return }
            self.openingID = nil
            if let region { onOpen(region) } else { failed = true }
        }
        .alert("该区划暂不可用", isPresented: $failed) {
            Button("好", role: .cancel) {}
        }
        .alert("移动分组", isPresented: $showsMove) {
            TextField("分组名称（可选）", text: $groupName)
            Button("保存") {
                guard var editing else { return }
                editing.group = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
                onSave(editing)
                self.editing = nil
            }
            Button("取消", role: .cancel) { editing = nil }
        }
    }
}

private struct ShareMapPreview: View {
    @Environment(\.dismiss) private var dismiss
    let export: MapExport

    var body: some View {
        NavigationStack {
            Group {
                if let image = UIImage(data: export.data) {
                    Image(uiImage: image).resizable().scaledToFit()
                        .padding()
                        .accessibilityLabel("带行政区界线和图例的地图图片")
                }
            }
            .navigationTitle("地图预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
        }
    }
}

private struct RegionSearch: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [AdministrativeRegion] = []
    @State private var phase: Phase = .idle
    private let database = BoundaryDatabase.shared
    let onSelection: (AdministrativeRegion) -> Void

    private enum Phase {
        case idle, loading, results, failure
    }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .idle:
                    ContentUnavailableView("搜索行政区划", systemImage: "magnifyingglass",
                                           description: Text("可输入地名、拼音或区划代码，支持乡镇街道和港澳台地方区划。"))
                case .loading:
                    ProgressView()
                case .results where results.isEmpty:
                    ContentUnavailableView.search(text: query)
                case .results:
                    List(results) { region in
                        Button {
                            onSelection(region)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "map")
                                    .foregroundStyle(Color(cgColor: region.level.strokeColor))
                                    .frame(width: 24)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(region.name).font(.body.weight(.medium))
                                    Text(region.subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("region-" + region.id)
                    }
                case .failure:
                    ContentUnavailableView("区划数据暂不可用", systemImage: "exclamationmark.triangle")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "名称、拼音或区划代码")
            .autocorrectionDisabled()
            .navigationTitle("查找区划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
            .task(id: query) {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    phase = .idle
                    results = []
                    return
                }
                phase = .loading
                do {
                    try await Task.sleep(for: .milliseconds(140))
                    let matches = try await database.search(query)
                    try Task.checkCancellation()
                    results = matches
                    phase = .results
                } catch is CancellationError {
                    return
                } catch {
                    phase = .failure
                }
            }
        }
    }
}

private struct DataSources: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DataSourcesList()
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭", systemImage: "xmark", role: .cancel) { dismiss() }
                    }
                }
        }
    }
}

private struct DataSourcesList: View {
    var body: some View {
        List {
            Section("区划资料与对照") {
                Text("区划界线和地名供浏览参考，不能用于定界。港澳行政区域包含海域，澳门堂区和填海区另作地方分区。核对行政区域请查阅相应的批准图。")
                Link("中国地图（外交部）", destination: URL(string: "https://www.mfa.gov.cn/web/ziliao_674904/zgdt/")!)
                Link("钓鱼岛及部分附属岛屿公布坐标", destination: URL(string: "https://www.fmprc.gov.cn/diaoyudao/chn/zrhj/201510/t20151009_8520998.htm")!)
                Link("香港特别行政区行政区域图", destination: URL(string: "https://www.hmo.gov.cn/2026/08/21/ARTIQs4UPhwNh2jSc65woA4v260821.shtml")!)
                Link("澳门特别行政区行政区域图", destination: URL(string: "https://www.hmo.gov.cn/2026/08/21/ARTILryBdEqoiIjAxVYDoRr1260821.shtml")!)
            }
            Section("底图") {
                Label("Apple 地图", systemImage: "map")
            }
            Section("行政区界线") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("CTAmap v2.0 · 2026 年快照").font(.headline)
                    Text("由 Cheng, R., Xiao, C., Wang, Y. 和 Hu, Y. 发布。数据反映 2025 年末的省级、地级和县级区划。界图提取、简化并合并了重合线段。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Link("原始数据与引用", destination: URL(string: "https://doi.org/10.5281/zenodo.22179207")!)
                Link("CC BY 4.0 许可", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
            }
            Section("乡镇街道界线") {
                Text("来自 OpenStreetMap 中国区域快照，随 App 下载。各地覆盖程度不同，缺少街镇界线时保留区县界线。同时显示上一级时，街镇界线按所属区县裁切。")
                    .foregroundStyle(.secondary)
                Link("Geofabrik 数据快照", destination: URL(string: "https://download.geofabrik.de/asia/china/")!)
                Link("© OpenStreetMap 贡献者 · ODbL", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
            }
            Section("香港与澳门") {
                Text("香港十八区、澳门七个堂区和路氹填海区。界线采用 OpenStreetMap 2026 年 11 月 30 日快照，名称与香港民政事务总署和澳门地图绘制暨地籍局核对。")
                Link("香港分区界线", destination: URL(string: "https://data.gov.hk/sc-data/dataset/hk-had-json1-hong-kong-administrative-boundaries")!)
                Link("澳门地籍资讯网", destination: URL(string: "https://cadastre.gis.gov.mo/MGSP_Cad/chn/bak/main_20160628.html")!)
                Link("© OpenStreetMap 贡献者 · ODbL", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
            }
            Section("台湾地区现行地方区划") {
                Text("采用国土测绘中心 2025 年 3 月 18 日版县市及乡镇市区图资，经 GeoJSON 转换后整理。覆盖台湾本岛及周边岛屿，金门、马祖沿用现有界线。")
                Link("县市界线", destination: URL(string: "https://data.gov.tw/dataset/7442")!)
                Link("乡镇市区界线", destination: URL(string: "https://data.gov.tw/dataset/7441")!)
                Link("政府资料开放授权条款第 1 版", destination: URL(string: "https://data.gov.tw/license")!)
            }
        }
        .navigationTitle("数据来源")
        .toolbarVisibility(.hidden, for: .tabBar)
    }
}
