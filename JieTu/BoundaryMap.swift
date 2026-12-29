import Combine
import CoreLocation
import MapKit
import SwiftUI

enum LocationStatus: Equatable {
    case waiting, located, denied, restricted, unavailable

    var message: String? {
        switch self {
        case .waiting: "正在获取当前位置…"
        case .located: nil
        case .denied: "定位未授权"
        case .restricted: "系统限制了定位"
        case .unavailable: "暂时无法获取位置"
        }
    }
}

struct MapRequest {
    let id = UUID()
    let action: Action

    enum Action {
        case locate
        case nationwide
        case show(AdministrativeRegion)
        case showJunction(BoundaryJunction)
        case clearSelection
        case restore(MapBookmark)
        case captureBookmark
        case exportMap
        case clearMapPoint
        case openMapPoint
        case startMeasurement
        case endMeasurement
#if targetEnvironment(macCatalyst)
        case zoom(Double)
#endif
    }
}

enum RegionLookup {
    case found(AdministrativeRegion), outside, unavailable

    var region: AdministrativeRegion? {
        if case .found(let region) = self { return region }
        return nil
    }

    var message: String {
        switch self {
        case .found: ""
        case .outside: "该位置暂无区划数据"
        case .unavailable: "暂时无法查询区划"
        }
    }
}

struct LocationDetails: Identifiable {
    let id = UUID()
    let regions: [AdministrativeRegion]
    let accuracy: Double
    let timestamp: Date
    let approximate: Bool
    var unavailable = false
}

@MainActor
final class MapModel: ObservableObject {
    let ruler = MapRulerModel()
    @Published fileprivate var selectedMapPin: SelectedMapPin?
    @Published var openMapsFailed = false
    @Published var measurement: MapMeasurement?
    @Published var zoom = BoundaryZoom()
    @Published var centerRanks = 0
    @Published var centerScope: CenterBoundaryScope?
    @Published var visibleLineLevels: Set<BoundaryLevel> = []
    @Published var locationStatus: LocationStatus = .waiting
    @Published var boundaryDataUnavailable = false
    @Published var fillUnavailable = false
    @Published var regionDetails: RegionLookup?
    @Published var availableJunction: BoundaryJunction?
    @Published var activeJunction: BoundaryJunction?
    @Published var locationDetails: LocationDetails?
    @Published var capturedBookmark: MapBookmark?
    @Published var exportedMap: MapExport?
    @Published var isExporting = false
    @Published var exportFailed = false

    var hasSelectedMapPoint: Bool { selectedMapPin != nil }
}

private final class MeasurementPin: NSObject, MKAnnotation {
    let index: Int
    let coordinate: CLLocationCoordinate2D
    let title: String?

    init(index: Int, coordinate: CLLocationCoordinate2D) {
        self.index = index
        self.coordinate = coordinate
        title = index == 0 ? "测距起点" : "测距终点"
    }
}

private final class SelectedMapPin: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D

    init(coordinate: CLLocationCoordinate2D) {
        self.coordinate = coordinate
    }
}

enum NameDensity: String, CaseIterable {
    case sparse, standard, dense

    var title: String {
        switch self {
        case .sparse: "精简"
        case .standard: "标准"
        case .dense: "密集"
        }
    }

    func limit(wide: Bool) -> Int {
        switch self {
        case .sparse: wide ? 14 : 8
        case .standard: wide ? 50 : 31
        case .dense: wide ? 80 : 60
        }
    }

    var gap: CGFloat {
        switch self {
        case .sparse: 9
        case .standard: 3
        case .dense: 1
        }
    }
}

enum BasemapStyle: String, CaseIterable, Identifiable {
    case standard, muted, satellite

    var id: Self { self }

    var title: String {
        switch self {
        case .standard: "标准"
        case .muted: "简洁"
        case .satellite: "卫星混合"
        }
    }

    var configuration: MKMapConfiguration {
        switch self {
        case .standard: MKStandardMapConfiguration(elevationStyle: .flat)
        case .muted: MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        case .satellite: MKHybridMapConfiguration(elevationStyle: .flat)
        }
    }
}

struct BoundaryMapOptions: Equatable {
    let mode: LayerMode
    let showsParent: Bool
    let showsNames: Bool
    let bold: Bool
    let basemap: BasemapStyle
    let datum: BoundaryDatum
    let isActive: Bool
    let showsFill: Bool
    let fillOpacity: Double
    let nameDensity: NameDensity
    let lowerStyle: LowerBoundaryStyle
    let highContrast: Bool
    let focus: AdministrativeRegion?
    let showsTownships: Bool
    let limitsToCenterParent: Bool
    var controls: [CGRect] = []

    static let defaultFillOpacity = 0.24
    static let standard = Self(mode: .automatic, showsParent: true, showsNames: false,
                               bold: false, basemap: .standard, datum: .amap,
                               isActive: true, showsFill: false, fillOpacity: defaultFillOpacity, nameDensity: .dense, lowerStyle: .shortDash,
                               highContrast: false, focus: nil, showsTownships: true, limitsToCenterParent: false)
}

private final class RegionFillOverlay: NSObject, MKOverlay {
    let shapes: [RegionFillShape]
    let isFocus: Bool
    let boundingMapRect: MKMapRect
    var coordinate: CLLocationCoordinate2D {
        MKMapPoint(x: boundingMapRect.midX, y: boundingMapRect.midY).coordinate
    }

    init(shapes: [RegionFillShape], isFocus: Bool = false) {
        self.shapes = shapes
        self.isFocus = isFocus
        boundingMapRect = shapes.reduce(.null) { $0.union($1.bounds) }
    }
}

private final class RegionFillRenderer: MKOverlayRenderer {
    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard let fill = overlay as? RegionFillOverlay else { return }
        for shape in fill.shapes where shape.bounds.intersects(mapRect) {
            let origin = point(for: shape.origin)
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y)
            context.setFillColor(shape.color)
            context.addPath(shape.path)
            context.fillPath(using: .evenOdd)
            context.restoreGState()
        }
    }
}

struct BoundaryCameraProjection {
    let origin: MKMapPoint
    let screenOrigin: CGPoint
    let transform: CGAffineTransform
    let pointsPerMapPoint: Double

    @MainActor
    init?(map: MKMapView, viewport: MKMapRect, datum: BoundaryDatum) {
        let displayOrigin = MKMapPoint(map.centerCoordinate)
        origin = datum.sourcePoint(for: displayOrigin)
        let stepX = max(1, viewport.width * 0.08)
        let stepY = max(1, viewport.height * 0.08)
        // Keep the indexed source geometry on disk and align it through the current flat camera.
        let east = datum.displayPoint(for: MKMapPoint(x: origin.x + stepX, y: origin.y))
        let south = datum.displayPoint(for: MKMapPoint(x: origin.x, y: origin.y + stepY))
        let center = map.convert(displayOrigin.coordinate, toPointTo: map)
        let horizontal = map.convert(east.coordinate, toPointTo: map)
        let vertical = map.convert(south.coordinate, toPointTo: map)
        let a = (horizontal.x - center.x) / stepX
        let b = (horizontal.y - center.y) / stepX
        let c = (vertical.x - center.x) / stepY
        let d = (vertical.y - center.y) / stepY
        let determinant = a * d - b * c
        let scale = hypot(a, b)
        guard scale > 0, scale.isFinite, determinant.isFinite, determinant != 0 else { return nil }
        screenOrigin = center
        pointsPerMapPoint = scale
        transform = CGAffineTransform(a: a, b: b, c: c, d: d,
                                      tx: center.x - a * origin.x - c * origin.y,
                                      ty: center.y - b * origin.x - d * origin.y)
    }

    func sourceRect(for screen: CGRect) -> MKMapRect {
        let rect = screen.applying(transform.inverted())
        return MKMapRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }
}

struct BoundaryMap: UIViewRepresentable {
    let options: BoundaryMapOptions
    let request: MapRequest?
    let model: MapModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> MapSurface {
        let surface = MapSurface()
        let map = surface.map
        map.preferredConfiguration = options.basemap.configuration
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.showsCompass = false
        map.accessibilityIdentifier = "boundary-map"
        context.coordinator.attach(to: surface)
        return surface
    }

    func updateUIView(_ surface: MapSurface, context: Context) {
        context.coordinator.update(options: options, request: request)
    }

    static func dismantleUIView(_ surface: MapSurface, coordinator: Coordinator) {
        coordinator.detach(from: surface)
    }

    final class MapSurface: UIView {
        let map = MKMapView()
        let canvas = BoundaryCanvas()
        let offshore = OffshoreLabels(frame: .zero)
        let names = UIView()
        var onSizeChange: (() -> Void)?
        private var previousSize: CGSize = .zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            addSubview(map)
            addSubview(canvas)
            addSubview(offshore)
            names.isUserInteractionEnabled = false
            addSubview(names)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            map.frame = bounds
            canvas.frame = bounds
            offshore.frame = bounds
            names.frame = bounds
            guard bounds.width > 0, bounds.height > 0, previousSize != bounds.size else { return }
            previousSize = bounds.size
            onSizeChange?()
        }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate, @preconcurrency CLLocationManagerDelegate {
        private struct NameViewport {
            let levels: [BoundaryLevel]
            let area: MKMapRect
            let scale: Double
            let screen: CGRect
            let transform: CGAffineTransform

            func isClose(to other: Self, pixels: Double, scaleTolerance: Double) -> Bool {
                levels == other.levels && abs(other.scale / scale - 1) <= scaleTolerance
                    && hypot(other.area.midX - area.midX, other.area.midY - area.midY) <= scale * pixels
                    && hypot(other.area.width - area.width, other.area.height - area.height) <= scale * pixels * 2
            }

            func screenPoint(for point: MKMapPoint) -> CGPoint {
                CGPoint(x: point.x, y: point.y).applying(transform)
            }

            func contains(_ anchor: RegionLabelAnchor, radius: Double) -> Bool {
                let inset = area.insetBy(dx: radius, dy: radius)
                return !inset.isEmpty && inset.contains(anchor.point) && anchor.fits(radius: radius)
            }
        }

        private struct NameEntry {
            let region: AdministrativeRegion
            let bounds: MKMapRect
        }

        @MainActor
        private final class PresentedName {
            let id: String
            let view: RegionNameView
            var anchor: RegionLabelAnchor
            var target: RegionLabelAnchor
            var usesFixedAnchor: Bool
            var waypoints: [RegionLabelAnchor] = []
            var missingSince: CFTimeInterval?

            init(_ label: VisibleRegionName, traits: UITraitCollection, highContrast: Bool) {
                id = label.region.id
                view = RegionNameView(name: label.region.name, traits: traits, highContrast: highContrast)
                anchor = label.anchor
                target = label.anchor
                usesFixedAnchor = label.usesFixedAnchor
                view.alpha = 0
            }

            func advance(in window: NameViewport, elapsed: Double, reduceMotion: Bool) -> Bool {
                if view.alpha == 0 {
                    anchor = target
                    waypoints.removeAll()
                    return false
                }
                if reduceMotion { return false }
                let radius = view.radiusInPoints * window.scale
                while let next = waypoints.first, next.point.x == anchor.point.x, next.point.y == anchor.point.y {
                    waypoints.removeFirst()
                }
                let next = waypoints.first ?? target
                let distance = hypot(next.point.x - anchor.point.x, next.point.y - anchor.point.y)
                // Keep a visible anchor when no contained path connects it to this target.
                let minimum = waypoints.isEmpty ? window.scale * 0.5 : 0
                guard distance > minimum, anchor.canGlide(to: next, radius: radius) else { return false }
                let targetDistance = hypot(target.point.x - anchor.point.x, target.point.y - anchor.point.y)
                let eased = (1 - exp(-elapsed / 0.13)) * max(distance, targetDistance)
                let travel = min(eased, elapsed * 300 * window.scale)
                let fraction = min(1, travel / distance)
                if fraction == 1 {
                    anchor = next
                    return !waypoints.isEmpty
                }
                let point = MKMapPoint(x: anchor.point.x + (next.point.x - anchor.point.x) * fraction,
                                       y: anchor.point.y + (next.point.y - anchor.point.y) * fraction)
                let clearance = max(anchor.clearance - distance * fraction, next.clearance - distance * (1 - fraction))
                anchor = RegionLabelAnchor(point: point, clearance: clearance)
                return true
            }
        }

        private weak var map: MKMapView?
        private weak var canvas: BoundaryCanvas?
        private weak var nameSurface: UIView?
        private weak var offshore: OffshoreLabels?
        private var fillLimit: CGFloat = 1
        private let model: MapModel
        private let database = BoundaryDatabase.shared
        private let location = CLLocationManager()
        private var options = BoundaryMapOptions.standard
        private var zoom = BoundaryZoom()
        private var selectedUIRegion: String?
        private var displayedLevels: [BoundaryLevel] = []
        private var styleRefresh: Task<Void, Never>?
        private var preload: Task<Void, Never>?
        private var requestedTaiwanDrawings = Set<BoundaryDrawingKey>()
        private var townshipCoverageTask: Task<Void, Never>?
        private var townshipCoverage: Set<Int> = []
        private var townshipTileTask: Task<Void, Never>?
        private var requestedTownshipTile: TownshipTile?
        private var activeTownshipTile: TownshipTile?
        private var loadedTownshipTiles: [TownshipTile] = []
        private var townshipNames: [TownshipTile: [NameEntry]] = [:]
        private var nameCatalogTask: Task<Void, Never>?
        private var nameCatalog: [BoundaryLevel: [NameEntry]] = [:]
        private var nameTask: Task<Void, Never>?
        private var currentNameViewport: NameViewport?
        private var requestedNameViewport: NameViewport?
        private var presentedNames: [PresentedName] = []
        private var lastNameFrame: CFTimeInterval?
        private var nameDisplayLink: CADisplayLink?
        private var cameraIsMoving = false
        private struct CenterQuery: Equatable {
            let x: Double
            let y: Double
            let levels: [BoundaryLevel]

            var point: MKMapPoint { MKMapPoint(x: x, y: y) }
        }

        private var centerQuery: CenterQuery?
        private var resolvedCenterQuery: CenterQuery?
        private var centerTask: Task<Void, Never>?
        private var cachedCenterDrawings: [[BoundaryDrawingKey]] = []

        private var filtersByCenter: Bool {
            options.showsParent && options.limitsToCenterParent && displayedLevels.contains { $0.parent != nil }
        }

        private var visibleFocus: AdministrativeRegion? {
            guard let focus = options.focus, !filtersByCenter || model.centerScope?.includes(focus.id) == true else { return nil }
            return focus
        }

        private struct LookupScope: Equatable {
            let levels: [BoundaryLevel]
            let datum: BoundaryDatum
            let showsParent: Bool
            let centerKey: CenterBoundaryScope.Key?
        }

        private struct FillKey: Hashable {
            let levels: [BoundaryLevel]
            let tile: TownshipTile?
            let clipsToCounty: Bool
            let centerKey: CenterBoundaryScope.Key?
        }

        private var lookupTask: Task<Void, Never>?
        private var lookupScope: LookupScope?
        private var fillTask: Task<Void, Never>?
        private var fillKey: FillKey?
        private var fillDatum = BoundaryDatum.amap
        private var visibleFill: RegionFillOverlay?
        private var fillCache: [FillKey: RegionFillOverlay] = [:]
        private var isReady = false
        private var requestedAuthorization = false
        private var shouldCenterOnFix = true
        private var lastFix: CLLocation?
        private var locationDetailsTask: Task<Void, Never>?
        private var exportTask: Task<Void, Never>?
        private var focusTask: Task<Void, Never>?
        private var focusOverlay: RegionFillOverlay?
        private var junctionTask: Task<Void, Never>?
        private var junctionOverlay: RegionFillOverlay?
        private var appliedFocus: AdministrativeRegion?
        private var appliedFocusDatum: BoundaryDatum?
        private var pendingRequest: MapRequest?
        private var lastRequestID: UUID?
        private var locationTimeout: Task<Void, Never>?

        private var selectionTask: Task<Void, Never>?
        private weak var mapTap: UITapGestureRecognizer?
        private var measurementPins: [MeasurementPin] = []
        private var measurementLine: MKGeodesicPolyline?
#if !targetEnvironment(macCatalyst)
        private var previousSelectableFeatures: MKMapFeatureOptions?
#endif

        init(model: MapModel) {
            self.model = model
            super.init()
        }

        func attach(to surface: MapSurface) {
            let map = surface.map
            self.map = map
            self.canvas = surface.canvas
            surface.canvas.onVisibleLineLevelsChange = { [weak self] in self?.model.visibleLineLevels = $0 }
            nameSurface = surface.names
            offshore = surface.offshore
            map.delegate = self
            let press = UILongPressGestureRecognizer(target: self, action: #selector(lookupAtPress))
            press.minimumPressDuration = 0.48
            press.cancelsTouchesInView = false
            map.addGestureRecognizer(press)
#if targetEnvironment(macCatalyst)
            let secondaryClick = UITapGestureRecognizer(target: self, action: #selector(lookupAtSecondaryClick))
            secondaryClick.buttonMaskRequired = .secondary
            secondaryClick.cancelsTouchesInView = false
            map.addGestureRecognizer(secondaryClick)
#endif
            let tap = UITapGestureRecognizer(target: self, action: #selector(didTapMap))
            tap.require(toFail: press)
            tap.cancelsTouchesInView = false
            tap.delegate = self
#if targetEnvironment(macCatalyst)
            tap.buttonMaskRequired = .primary
#endif
            map.addGestureRecognizer(tap)
            mapTap = tap
            map.register(MKUserLocationView.self, forAnnotationViewWithReuseIdentifier: "current-location")
            map.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: "distance-marker")
            map.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: "selected-map-pin")
            if let pin = model.selectedMapPin { map.addAnnotation(pin) }
            updateMeasurementControls(on: map)
            redrawMeasurement(on: map)
            surface.onSizeChange = { [weak self] in
                Task { @MainActor [weak self] in self?.sizeChanged() }
            }
        }

        func detach(from surface: MapSurface) {
            location.delegate = nil
            map?.showsUserLocation = false
            locationDetailsTask?.cancel()
            focusTask?.cancel()
            junctionTask?.cancel()
            exportTask?.cancel()
            locationTimeout?.cancel()
            styleRefresh?.cancel()
            centerQuery = nil
            centerTask?.cancel()
            preload?.cancel()
            townshipCoverageTask?.cancel()
            townshipTileTask?.cancel()
            nameCatalogTask?.cancel()
            lookupTask?.cancel()
            fillTask?.cancel()
            clearNames()
            selectionTask?.cancel()
            map?.delegate = nil
            surface.onSizeChange = nil
        }

        func update(options: BoundaryMapOptions, request: MapRequest?) {
            if self.options != options {
                let basemapChanged = self.options.basemap != options.basemap
                let datumChanged = self.options.datum != options.datum
                if self.options.nameDensity != options.nameDensity || self.options.highContrast != options.highContrast {
                    clearNames()
                }
                if displayedLevels.contains(.township) && self.options.showsParent != options.showsParent {
                    clearNames()
                    if let id = selectedUIRegion { highlight(id, clipsToCounty: options.showsParent) }
                }
                if !options.isActive || self.options.datum != options.datum || self.options.mode != options.mode {
                    lookupTask?.cancel()
                }
                if self.options.datum != options.datum || self.options.showsParent != options.showsParent {
                    endJunction()
                    model.availableJunction = nil
                }
                self.options = options
                if basemapChanged { map?.preferredConfiguration = options.basemap.configuration }
                if datumChanged, let map, model.measurement != nil { redrawMeasurement(on: map) }
                styleRefresh?.cancel()
                styleRefresh = Task { @MainActor [weak self] in
                    guard !Task.isCancelled else { return }
                    guard let self else { return }
                    self.updateFocus()
                    self.refreshCamera()
                }
            }
            if let request, lastRequestID != request.id {
                lastRequestID = request.id
                lookupTask?.cancel()
                pendingRequest = request
                Task { @MainActor [weak self] in self?.performPendingRequest() }
            }
        }

        private func sizeChanged() {
            if !isReady {
                isReady = true
                location.delegate = self
                updateAuthorization()
                loadDrawings()
                loadTownshipCoverage()
                loadNameCatalog()
                performPendingRequest()
            }
            refreshCamera()
        }

        private func loadTownshipCoverage() {
            townshipCoverageTask = Task { [weak self] in
                guard let cells = try? await BoundaryDatabase.shared.townshipCoverage(),
                      !Task.isCancelled, let self else { return }
                self.townshipCoverage = cells
                self.refreshCamera()
            }
        }

        private func townshipTile(for camera: MKMapPoint, viewport: MKMapRect, span: Double) -> TownshipTile? {
            let fixed = options.mode == .township
            guard options.showsTownships, fixed || options.mode == .automatic, span <= (fixed ? 135_000 : 38_000),
                  !townshipCoverage.isEmpty else { return nil }
            let source = options.datum.sourcePoint(for: camera)
            let visible = MKMapRect(x: source.x - viewport.width / 2, y: source.y - viewport.height / 2,
                                    width: viewport.width, height: viewport.height)
            guard townshipCoverage.contains(BoundaryDatabase.townshipCell(at: source.coordinate))
                || (fixed || span <= 15_500) && BoundaryDatabase.coverage(townshipCoverage, intersects: visible)
            else { return nil }
            let tile = TownshipTile(containing: source, wide: fixed && span > 38_000)
            if townshipNames[tile] != nil { return tile }
            if requestedTownshipTile != tile {
                townshipTileTask?.cancel()
                requestedTownshipTile = tile
                townshipTileTask = Task { [weak self] in
                    do {
                        let key = tile.drawingKey
                        async let drawing = BoundaryDatabase.drawingSource.drawing(for: key)
                        async let regions = BoundaryDatabase.nameSource.names(at: .township, townshipTile: tile)
                        let (readyDrawing, readyRegions) = try await (drawing, regions)
                        try Task.checkCancellation()
                        guard let self, self.requestedTownshipTile == tile else { return }
                        self.requestedTownshipTile = nil
                        if self.loadedTownshipTiles.count >= 4 {
                            let evicted = self.loadedTownshipTiles.removeFirst()
                            self.townshipNames.removeValue(forKey: evicted)
                            self.canvas?.discard(evicted.drawingKey)
                            self.fillCache = self.fillCache.filter { $0.key.tile != evicted }
                        }
                        self.loadedTownshipTiles.append(tile)
                        self.townshipNames[tile] = readyRegions.map { NameEntry(region: $0, bounds: $0.geometryBounds.mapRect) }
                        self.canvas?.store(readyDrawing, for: key)
                        self.refreshCamera()
                    } catch {
                        // Keep using the county layer if this tile cannot be read.
                    }
                }
            }
            return loadedTownshipTiles.reversed().first {
                $0.paddedExtent.insetBy(dx: viewport.width * 0.5, dy: viewport.height * 0.5).contains(source)
            }
        }

        private func loadDrawings() {
            preload = Task { [weak self] in
                for key in BoundaryDrawingKey.preloadOrder {
                    guard !Task.isCancelled else { return }
                    do {
                        let drawing = try await BoundaryDatabase.drawingSource.drawing(for: key)
                        guard !Task.isCancelled, let self else { return }
                        self.canvas?.store(drawing, for: key)
                    } catch is CancellationError {
                        return
                    } catch {
                        if key.level != .township {
                            self?.model.boundaryDataUnavailable = true
                            return
                        }
                    }
                }
            }
        }

        private func loadTaiwanCoastalDrawings(in plan: BoundaryRenderPlan) {
            for layer in plan.layers where layer.key.coast == .taiwan {
                let key = layer.key
                guard requestedTaiwanDrawings.insert(key).inserted else { continue }
                Task { [weak self] in
                    do {
                        let drawing = try await BoundaryDatabase.drawingSource.drawing(for: key)
                        self?.canvas?.store(drawing, for: key)
                    } catch {
                        self?.requestedTaiwanDrawings.remove(key)
                        self?.model.boundaryDataUnavailable = true
                    }
                }
            }
        }

        private func performPendingRequest() {
            guard isReady, let map, let request = pendingRequest else { return }
            pendingRequest = nil
            switch request.action {
            case .captureBookmark:
                let rect = map.visibleMapRect
                guard !rect.isNull, !rect.isEmpty else { return }
                model.capturedBookmark = MapBookmark(name: options.focus?.name ?? model.regionDetails?.region?.name
                                                       ?? zoom.displayedLevel(for: options.mode)?.title ?? "地图视角",
                                                     rect: rect, mode: options.mode,
                                                     automaticLevel: zoom.displayedLevels(for: .automatic).first, datum: options.datum)
                return
            case .exportMap:
                exportMap()
                return
            case .openMapPoint:
                openMapPoint(on: map)
                return
            case .clearMapPoint:
                clearMapPoint(on: map)
                refreshCamera()
                return
            case .endMeasurement:
                setMeasurement(nil, on: map)
                refreshCamera()
                return
            default:
                break
            }
            lookupTask?.cancel()
            lookupScope = nil
            clearMapPoint(on: map)
            model.regionDetails = nil
            model.availableJunction = nil
            endJunction()
            switch request.action {
            case .locate:
                clearHighlight()
                shouldCenterOnFix = true
                if let lastFix, abs(lastFix.timestamp.timeIntervalSinceNow) < 45 {
                    center(on: lastFix, animated: true, resetZoom: false)
                    shouldCenterOnFix = false
                } else {
                    updateAuthorization()
                }
            case .nationwide:
                shouldCenterOnFix = false
                map.setUserTrackingMode(.none, animated: false)
                clearHighlight()
                // Reserve space for the tab bar and the top row without zooming past
                // the threshold that hides province lines on compact landscape screens.
                let height = map.bounds.height
                let top = min(map.safeAreaInsets.top + 60, height * 0.115)
                let bottom = min(max(86, map.safeAreaInsets.bottom + 20), height * 0.115)
                map.setVisibleMapRect(options.datum.displayRect(for: BoundaryZoom.nationalExtent),
                                      edgePadding: UIEdgeInsets(top: top, left: 24, bottom: bottom, right: 24),
                                      animated: false)
                refreshCamera()
            case .show(let region):
                if model.measurement == nil { model.regionDetails = .found(region) }
                shouldCenterOnFix = false
                map.setUserTrackingMode(.none, animated: false)
                let marginTop = min(map.safeAreaInsets.top + 70, map.bounds.height * 0.20)
                let islandView = ["460000", "460300", "710000"].contains(region.id) && map.bounds.height > map.bounds.width
                let marginBottom = islandView
                    ? min(map.safeAreaInsets.bottom + 250, map.bounds.height * 0.49)
                    : min(map.safeAreaInsets.bottom + 138, map.bounds.height * 0.34)
                let bounds = BoundaryZoom.searchExtent(for: region)
                map.setVisibleMapRect(options.datum.displayRect(for: bounds),
                                      edgePadding: UIEdgeInsets(top: marginTop, left: 32,
                                                                bottom: marginBottom, right: 32),
                                      animated: true)
                if model.measurement == nil {
                    highlight(region.id, clipsToCounty: options.showsParent, usesLocalCoast: options.mode != .province)
                }
            case .showJunction(let junction):
                showJunction(junction)
            case .restore(let bookmark):
                shouldCenterOnFix = false
                map.setUserTrackingMode(.none, animated: false)
                clearHighlight()
                zoom.restore(automatic: bookmark.automaticLevel)
                map.setVisibleMapRect(bookmark.rect(in: options.datum), animated: false)
                refreshCamera()
            case .clearSelection:
                clearHighlight()
                refreshCamera()
            case .startMeasurement:
                clearHighlight()
                setMeasurement(MapMeasurement(), on: map)
                refreshCamera()
#if targetEnvironment(macCatalyst)
            case .zoom(let scale):
                shouldCenterOnFix = false
                map.setUserTrackingMode(.none, animated: false)
                let camera = map.camera
                camera.centerCoordinateDistance = min(45_000_000, max(60, camera.centerCoordinateDistance * scale))
                map.setCamera(camera, animated: true)
#endif
            case .captureBookmark, .exportMap, .clearMapPoint, .openMapPoint, .endMeasurement:
                break
            }
        }

        @objc private func lookupAtPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let map else { return }
            guard offshore?.inset?.contains(gesture.location(in: map)) != true else { return }
            lookup(at: map.convert(gesture.location(in: map), toCoordinateFrom: map))
        }

#if targetEnvironment(macCatalyst)
        @objc private func lookupAtSecondaryClick(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let map else { return }
            guard offshore?.inset?.contains(gesture.location(in: map)) != true else { return }
            lookup(at: map.convert(gesture.location(in: map), toCoordinateFrom: map))
        }
#endif

        @objc private func lookupAtCenter() -> Bool {
            guard let map else { return false }
            return lookup(at: map.centerCoordinate)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard gestureRecognizer === mapTap, let map, options.isActive, isReady else { return false }
            var hit = touch.view
            while let view = hit, view !== map {
                if view is UIControl || (model.measurement == nil && view is MKAnnotationView) { return false }
                hit = view.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === mapTap, let tap = otherGestureRecognizer as? UITapGestureRecognizer else { return false }
            return tap.numberOfTapsRequired > 1 || tap.numberOfTouchesRequired > 1
        }

        @objc private func didTapMap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, options.isActive, let map else { return }
            let point = gesture.location(in: map)
            guard offshore?.inset?.contains(point) != true else { return }
            let coordinate = map.convert(point, toCoordinateFrom: map)
            if model.measurement != nil {
                addMeasurementPoint(coordinate, on: map)
                return
            }
            guard CLLocationCoordinate2DIsValid(coordinate),
                  locationBadge(on: map)?.insetBy(dx: -3, dy: -3).contains(point) != true else { return }

            let previous = model.selectedMapPin
            if let previous { map.removeAnnotation(previous) }
            let pin = SelectedMapPin(coordinate: coordinate)
            model.selectedMapPin = pin
            map.addAnnotation(pin)
            shouldCenterOnFix = false
            refreshCamera()
        }

        private func clearMapPoint(on map: MKMapView) {
            guard let pin = model.selectedMapPin else { return }
            map.removeAnnotation(pin)
            model.selectedMapPin = nil
        }

        private func openMapPoint(on map: MKMapView) {
            guard let coordinate = model.selectedMapPin?.coordinate else { return }
            // The pin and Apple Maps both use the coordinates returned by MapKit.
            let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            let item = MKMapItem(location: location, address: nil)
            item.name = "所选位置"
            item.openInMaps(launchOptions: nil, from: map.window?.windowScene) { [weak self] opened in
                if !opened { Task { @MainActor [weak self] in self?.model.openMapsFailed = true } }
            }
        }

        @objc private func measureAtCenter() -> Bool {
            guard let map else { return false }
            return addMeasurementPoint(map.centerCoordinate, on: map)
        }

        @discardableResult
        private func addMeasurementPoint(_ coordinate: CLLocationCoordinate2D, on map: MKMapView) -> Bool {
            guard options.isActive, var measurement = model.measurement, measurement.points.count < 2,
                  CLLocationCoordinate2DIsValid(coordinate) else { return false }
            let source = options.datum.sourcePoint(for: MKMapPoint(coordinate)).coordinate
            guard CLLocationCoordinate2DIsValid(source) else { return false }
            shouldCenterOnFix = false
            measurement.points.append(source)
            setMeasurement(measurement, on: map)
            refreshCamera()
            return true
        }

        private func setMeasurement(_ measurement: MapMeasurement?, on map: MKMapView) {
            model.measurement = measurement
            updateMeasurementControls(on: map)
            redrawMeasurement(on: map)
        }

        private func updateMeasurementControls(on map: MKMapView) {
            let measurement = model.measurement
#if !targetEnvironment(macCatalyst)
            if measurement != nil, previousSelectableFeatures == nil {
                previousSelectableFeatures = map.selectableMapFeatures
                map.selectableMapFeatures = []
            } else if measurement == nil, let previousSelectableFeatures {
                map.selectableMapFeatures = previousSelectableFeatures
                self.previousSelectableFeatures = nil
            }
#endif
            if let measurement {
                let action = measurement.points.isEmpty ? "将地图中心设为测距起点" : "将地图中心设为测距终点"
                map.accessibilityCustomActions = measurement.points.count < 2
                    ? [UIAccessibilityCustomAction(name: action, target: self, selector: #selector(measureAtCenter))] : []
            } else {
                map.accessibilityCustomActions = [
                    UIAccessibilityCustomAction(name: "查询地图中心的区划", target: self, selector: #selector(lookupAtCenter))
                ]
            }
        }

        private func redrawMeasurement(on map: MKMapView) {
            if let measurementLine { map.removeOverlay(measurementLine) }
            map.removeAnnotations(measurementPins)
            measurementLine = nil
            guard let measurement = model.measurement else {
                measurementPins = []
                return
            }
            let coordinates = measurement.points.map { options.datum.displayPoint(for: MKMapPoint($0)).coordinate }
            measurementPins = coordinates.enumerated().map { MeasurementPin(index: $0.offset, coordinate: $0.element) }
            map.addAnnotations(measurementPins)
            if coordinates.count == 2, let distance = measurement.distance, distance > 0 {
                let line = MKGeodesicPolyline(coordinates: coordinates, count: coordinates.count)
                measurementLine = line
                map.addOverlay(line, level: .aboveLabels)
            }
        }

        @discardableResult
        private func lookup(at coordinate: CLLocationCoordinate2D) -> Bool {
            guard isReady, options.isActive, model.measurement == nil, !model.boundaryDataUnavailable,
                  !displayedLevels.isEmpty,
                  CLLocationCoordinate2DIsValid(coordinate) else { return false }
            if let map, model.hasSelectedMapPoint {
                clearMapPoint(on: map)
                refreshCamera()
            }
            let point = options.datum.sourcePoint(for: MKMapPoint(coordinate))
            let center = filtersByCenter ? model.centerScope : nil
            let scope = LookupScope(levels: displayedLevels, datum: options.datum, showsParent: options.showsParent,
                                    centerKey: center?.key)
            let isScoped = filtersByCenter
            let span = map.map { max($0.visibleMapRect.width / max(1, $0.bounds.width),
                                     $0.visibleMapRect.height / max(1, $0.bounds.height)) } ?? 0
            lookupTask?.cancel()
            if model.activeJunction != nil {
                endJunction()
                refreshCamera()
            }
            model.availableJunction = nil
            lookupScope = scope
            lookupTask = Task { [weak self] in
                do {
                    let region: AdministrativeRegion?
                    if let center {
                        let level = center.children.isEmpty ? center.parent.level : center.key.childLevel
                        let match = try await BoundaryDatabase.shared.region(at: point, level: level, clipsToCounty: true)
                        region = match.flatMap { center.includes($0.id) ? $0 : nil }
                    } else if isScoped {
                        region = nil
                    } else {
                        region = try await BoundaryDatabase.shared.region(at: point, levels: scope.levels,
                                                                         showsParent: scope.showsParent)
                    }
                    try Task.checkCancellation()
                    guard let self, self.lookupScope == scope else { return }
                    self.model.regionDetails = region.map(RegionLookup.found) ?? .outside
                    if let region {
                        self.highlight(region.id, clipsToCounty: scope.showsParent)
                        if scope.levels.contains(region.level) && span > 0 {
                            let junction = try? await BoundaryDatabase.shared.junction(
                                near: point, selected: region, radius: span * 39, clipsToCounty: scope.showsParent
                            )
                            guard !Task.isCancelled, self.lookupScope == scope else { return }
                            self.model.availableJunction = junction.flatMap { candidate in
                                if let center, !candidate.regions.allSatisfy({ center.includes($0.id) }) { return nil }
                                return candidate
                            }
                        }
                    } else {
                        self.clearHighlight()
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.clearHighlight()
                    self.model.regionDetails = .unavailable
                }
            }
            return true
        }

        private func showJunction(_ junction: BoundaryJunction) {
            clearHighlight()
            clearNames()
            model.activeJunction = junction
            canvas?.setSelection(junction.drawing)
            let datum = options.datum
            let clipsToCounty = options.showsParent
            junctionTask = Task { [weak self] in
                do {
                    let shapes = try await BoundaryDatabase.fillSource.junctionFills(
                        junction, datum: datum, clipsToCounty: clipsToCounty
                    )
                    try Task.checkCancellation()
                    guard let self, let map = self.map, self.model.activeJunction?.id == junction.id else { return }
                    let overlay = RegionFillOverlay(shapes: shapes, isFocus: true)
                    self.junctionOverlay = overlay
                    map.addOverlay(overlay, level: .aboveRoads)
                } catch is CancellationError {
                    return
                } catch {
                    self?.model.fillUnavailable = true
                }
            }
            refreshCamera()
        }

        private func endJunction() {
            guard model.activeJunction != nil else { return }
            junctionTask?.cancel()
            if let junctionOverlay { map?.removeOverlay(junctionOverlay) }
            junctionOverlay = nil
            model.activeJunction = nil
            clearHighlight()
            clearNames()
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            if let line = overlay as? MKGeodesicPolyline {
                let renderer = MKPolylineRenderer(polyline: line)
                renderer.strokeColor = .systemOrange
                renderer.lineWidth = 4
                renderer.lineCap = .round
                return renderer
            }
            if let fill = overlay as? RegionFillOverlay {
                let renderer = RegionFillRenderer(overlay: overlay)
                renderer.alpha = min(fillLimit, fill.isFocus ? 0.34 : options.fillOpacity)
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        private func exportMap() {
            guard let map, !model.isExporting else { return }
            let rect = map.visibleMapRect
            guard !rect.isEmpty, !rect.isNull, map.bounds.width > 0, map.bounds.height > 0 else { return }
            let size = map.bounds.size
            let factor = min(1, 1_000 / max(size.width, size.height))
            let exportSize = CGSize(width: size.width * factor, height: size.height * factor)
            let exportOptions = options
            let datum = exportOptions.datum
            let span = max(rect.width, rect.height) * MKMetersPerMapPointAtLatitude(map.centerCoordinate.latitude)
            let levels = displayedLevels
            let hainan = model.regionDetails?.region?.id == "460000" || options.focus?.id == "460000"
            let junction = model.activeJunction
            let tile = levels.contains(.township) ? activeTownshipTile : nil
            let scope = filtersByCenter ? model.centerScope : nil
            let focus = visibleFocus
            let plan = boundaryPlan(span: span, tile: tile)
            let viewport = BoundaryCameraProjection(map: map, viewport: rect, datum: datum).flatMap {
                nameViewport(levels: levels, map: map, projection: $0)
            }
            let nameRequests: [VisibleNameRequest]
            if let viewport {
                let catalog = names(for: viewport.levels)
                nameRequests = catalog.compactMap { entry -> (VisibleNameRequest, Double)? in
                    let overlap = entry.bounds.intersection(viewport.area)
                    guard !overlap.isEmpty, !overlap.isNull else { return nil }
                    let radius = labelRadius(for: entry.region.name, scale: viewport.scale, map: map)
                    return (VisibleNameRequest(region: entry.region, radius: radius,
                                               fixedInset: viewport.scale * 20, displayedAnchor: nil,
                                               clipsToCounty: entry.region.level == .township && exportOptions.showsParent),
                            overlap.width * overlap.height)
                }.sorted { $0.1 > $1.1 }.prefix(exportOptions.nameDensity.limit(wide: size.width >= 600)).map(\.0)
            } else {
                nameRequests = []
            }
            let traitCollection = map.traitCollection
            let selectionID = plan.showsSelection && !plan.layers.isEmpty ? selectedUIRegion : nil
            let readyFills = (junction != nil ? junctionOverlay : focus != nil ? focusOverlay : visibleFill)?.shapes
            model.isExporting = true
            model.exportFailed = false
            exportTask = Task { [weak self] in
                guard let self else { return }
                defer { self.model.isExporting = false }
                do {
                    let labels: [VisibleRegionName]
                    if let viewport {
                        labels = try await BoundaryDatabase.exportSource.visibleNames(nameRequests, viewport: viewport.area, avoiding: [])
                    } else {
                        labels = []
                    }
                    let fills: [RegionFillShape]
                    if let readyFills {
                        fills = readyFills
                    } else if let junction {
                        fills = try await BoundaryDatabase.exportSource.junctionFills(
                            junction, datum: datum, clipsToCounty: exportOptions.showsParent
                        )
                    } else if let focus {
                        let shape = try await BoundaryDatabase.exportSource.focusFill(for: focus.id, datum: datum)
                        fills = shape.map { [$0] } ?? []
                    } else if exportOptions.showsFill, let scope {
                        fills = try await BoundaryDatabase.exportSource.fills(in: scope, datum: datum)
                    } else if exportOptions.showsFill, !plan.layers.isEmpty {
                        fills = try await BoundaryDatabase.exportSource.fills(at: levels, datum: datum, townshipTile: tile,
                                                                             clipsToCounty: exportOptions.showsParent)
                    } else {
                        fills = []
                    }
                    let selection: IndexedBoundaryDrawing?
                    if let junction {
                        selection = junction.drawing
                    } else if let selectionID {
                        selection = try await BoundaryDatabase.exportSource.selectedDrawing(for: selectionID,
                                                                                           clipsToCounty: exportOptions.showsParent,
                                                                                           usesLocalCoast: BoundaryDrawingKey.Coast(levels: levels) != .none)
                    } else {
                        selection = nil
                    }
                    let selectedRegion: AdministrativeRegion?
                    if let selectionID {
                        selectedRegion = try await BoundaryDatabase.exportSource.region(id: selectionID)
                    } else {
                        selectedRegion = nil
                    }
                    let exportLevels = Set(plan.layers.map(\.key.level) + [focus?.level, selectedRegion?.level].compactMap { $0 })
                    var credits = ["CTAmap v2.0 · CC BY 4.0"]
                    if !exportLevels.isDisjoint(with: [.township, .hongKongDistrict, .macauParish]) {
                        credits.append("© OpenStreetMap 贡献者 / ODbL")
                    }
                    if !exportLevels.isDisjoint(with: [.taiwanCounty, .taiwanTownship]) {
                        credits.append("NLSC · 政府资料开放许可 v1")
                    }
                    let attribution = credits.joined(separator: " · ")
                    self.model.exportedMap = try await MapImageExporter.image(
                        rect: rect, configuration: exportOptions.basemap.configuration, traits: traitCollection,
                        rulerWidth: self.model.ruler.width,
                        size: exportSize, datum: datum, plan: plan, fills: fills,
                        fillOpacity: focus == nil && junction == nil ? exportOptions.fillOpacity : 0.34, labels: labels,
                        selection: selection, attribution: attribution, showContext: !levels.isEmpty, hainan: hainan)
                } catch is CancellationError {
                    return
                } catch {
                    self.model.exportFailed = true
                }
            }
        }

        private func updateFocus() {
            let focus = visibleFocus
            guard let map, appliedFocus != focus || appliedFocusDatum != options.datum else { return }
            appliedFocus = focus
            appliedFocusDatum = options.datum
            focusTask?.cancel()
            if model.fillUnavailable { model.fillUnavailable = false }
            if let focusOverlay { map.removeOverlay(focusOverlay) }
            focusOverlay = nil
            guard let region = focus else { return }
            let datum = options.datum
            focusTask = Task { [weak self] in
                do {
                    let shape = try await BoundaryDatabase.fillSource.focusFill(for: region.id, datum: datum)
                    try Task.checkCancellation()
                    guard let self, let map = self.map, let shape else { return }
                    let overlay = RegionFillOverlay(shapes: [shape], isFocus: true)
                    self.focusOverlay = overlay
                    map.addOverlay(overlay, level: .aboveRoads)
                } catch is CancellationError {
                    return
                } catch {
                    self?.model.fillUnavailable = true
                }
            }
        }

        private func updateFill(in map: MKMapView, levels: [BoundaryLevel], townshipTile: TownshipTile?, scope: CenterBoundaryScope?) {
            let datum = options.datum
            if fillDatum != datum {
                fillDatum = datum
                fillKey = nil
                fillTask?.cancel()
                if let visibleFill { map.removeOverlay(visibleFill) }
                visibleFill = nil
                fillCache.removeAll()
            }
            let nextKey = levels.isEmpty ? nil
                : FillKey(levels: scope.map { [$0.key.childLevel] } ?? levels, tile: scope == nil ? townshipTile : nil,
                          clipsToCounty: levels.contains(.township) && options.showsParent, centerKey: scope?.key)
            guard fillKey != nextKey else { return }
            fillKey = nextKey
            if model.fillUnavailable { model.fillUnavailable = false }
            fillTask?.cancel()
            if let visibleFill { map.removeOverlay(visibleFill) }
            visibleFill = nil
            guard let key = nextKey else { return }
            fillCache = fillCache.filter { $0.key.centerKey == nil || $0.key.centerKey == key.centerKey }
            if let ready = fillCache[key] {
                visibleFill = ready
                map.addOverlay(ready, level: .aboveRoads)
                return
            }
            fillTask = Task { [weak self, weak map] in
                do {
                    let shapes: [RegionFillShape]
                    if let scope {
                        shapes = try await BoundaryDatabase.fillSource.fills(in: scope, datum: datum)
                    } else {
                        shapes = try await BoundaryDatabase.fillSource.fills(at: key.levels, datum: datum,
                                                                            townshipTile: key.tile, clipsToCounty: key.clipsToCounty)
                    }
                    try Task.checkCancellation()
                    guard let self, let map, !shapes.isEmpty else { return }
                    let overlay = RegionFillOverlay(shapes: shapes)
                    self.fillCache[key] = overlay
                    self.visibleFill = overlay
                    map.addOverlay(overlay, level: .aboveRoads)
                } catch is CancellationError {
                    return
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    self.model.fillUnavailable = true
                }
            }
        }

        func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
            guard isReady else { return }
            updateAuthorization()
        }

        private func updateAuthorization() {
            switch location.authorizationStatus {
            case .notDetermined:
                model.locationStatus = .waiting
                if !requestedAuthorization {
                    requestedAuthorization = true
                    location.requestWhenInUseAuthorization()
                }
            case .authorizedAlways, .authorizedWhenInUse:
                if lastFix == nil || shouldCenterOnFix {
                    model.locationStatus = .waiting
                    startLocationTimeout()
                }
                if map?.showsUserLocation == false { map?.showsUserLocation = true }
            case .denied:
                stopLocation(status: .denied)
            case .restricted:
                stopLocation(status: .restricted)
            @unknown default:
                stopLocation(status: .unavailable)
            }
        }

        private func startLocationTimeout() {
            locationTimeout?.cancel()
            locationTimeout = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(15))
                    guard let self, self.model.locationStatus == .waiting else { return }
                    self.model.locationStatus = .unavailable
                } catch {}
            }
        }

        private func stopLocation(status: LocationStatus) {
            model.locationStatus = status
            locationTimeout?.cancel()
            locationDetailsTask?.cancel()
            lastFix = nil
            map?.showsUserLocation = false
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard let fix = userLocation.location, fix.horizontalAccuracy >= 0,
                  abs(fix.timestamp.timeIntervalSinceNow) < 45 else { return }
            lastFix = fix
            locationTimeout?.cancel()
            if model.locationStatus != .located { model.locationStatus = .located }
            if shouldCenterOnFix {
                shouldCenterOnFix = false
                center(on: fix, animated: false, resetZoom: true)
            } else {
                refreshCamera()
            }
        }

        func mapView(_ mapView: MKMapView, didFailToLocateUserWithError error: any Error) {
            if (error as? CLError)?.code == .denied {
                updateAuthorization()
            } else if (error as? CLError)?.code != .locationUnknown, lastFix == nil {
                model.locationStatus = .unavailable
            }
        }

        private func center(on fix: CLLocation, animated: Bool, resetZoom: Bool) {
            guard let map else { return }
            let pastWidth = map.visibleMapRect.width * MKMetersPerMapPointAtLatitude(fix.coordinate.latitude)
            let span = min(260_000, max(18_000, fix.horizontalAccuracy * 6))
            if resetZoom || !pastWidth.isFinite || pastWidth > span * 6 {
                map.setRegion(MKCoordinateRegion(center: fix.coordinate, latitudinalMeters: span,
                                                 longitudinalMeters: span), animated: false)
            }
            map.setUserTrackingMode(.follow, animated: animated)
            refreshCamera()
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            if let pin = annotation as? MeasurementPin,
               let view = mapView.dequeueReusableAnnotationView(withIdentifier: "distance-marker", for: pin) as? MKMarkerAnnotationView {
                view.glyphText = pin.index == 0 ? "A" : "B"
                view.markerTintColor = .systemOrange
                view.displayPriority = .required
                view.titleVisibility = .hidden
                view.isEnabled = false
                view.canShowCallout = false
                view.accessibilityLabel = pin.title
                view.accessibilityIdentifier = pin.index == 0 ? "distance-start-pin" : "distance-end-pin"
                return view
            }
            if let pin = annotation as? SelectedMapPin,
               let view = mapView.dequeueReusableAnnotationView(withIdentifier: "selected-map-pin", for: pin) as? MKMarkerAnnotationView {
                view.markerTintColor = .systemRed
                view.glyphImage = UIImage(systemName: "mappin")
                view.displayPriority = .required
                view.titleVisibility = .hidden
                view.canShowCallout = false
                view.isEnabled = false
                view.accessibilityLabel = "所选位置"
                view.accessibilityIdentifier = "selected-map-pin"
                return view
            }
            guard annotation is MKUserLocation,
                  let view = mapView.dequeueReusableAnnotationView(withIdentifier: "current-location",
                                                                   for: annotation) as? MKUserLocationView else { return nil }
            view.canShowCallout = false
            view.accessibilityLabel = "当前位置"
            view.accessibilityHint = "查看所在地的行政区划"
            view.accessibilityIdentifier = "current-location-pin"
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let user = view.annotation as? MKUserLocation,
                  let fix = user.location, fix.horizontalAccuracy >= 0 else { return }
            mapView.deselectAnnotation(user, animated: false)
            guard model.measurement == nil else { return }
            if model.hasSelectedMapPoint {
                clearMapPoint(on: mapView)
                refreshCamera()
            }
            let approximate = location.accuracyAuthorization == .reducedAccuracy
            locationDetailsTask?.cancel()
            locationDetailsTask = Task { [weak self] in
                do {
                    let regions = try await BoundaryDatabase.shared.locationHierarchy(at: fix.coordinate)
                    try Task.checkCancellation()
                    self?.model.locationDetails = LocationDetails(regions: regions, accuracy: fix.horizontalAccuracy,
                                                                    timestamp: fix.timestamp, approximate: approximate)
                } catch is CancellationError {
                    return
                } catch {
                    self?.model.locationDetails = LocationDetails(regions: [], accuracy: fix.horizontalAccuracy,
                                                                    timestamp: fix.timestamp, approximate: approximate,
                                                                    unavailable: true)
                }
            }
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) { refreshCamera() }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            cameraIsMoving = true
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            if cameraIsMoving { requestedNameViewport = nil }
            cameraIsMoving = false
            refreshCamera()
        }

        private func updateCenterScope(at point: MKMapPoint, movementThreshold: Double) {
            guard filtersByCenter else {
                centerQuery = nil
                resolvedCenterQuery = nil
                centerTask?.cancel()
                applyCenterScope(nil)
                return
            }
            guard options.isActive else { return }
            if let scope = model.centerScope, !displayedLevels.contains(scope.key.childLevel) {
                applyCenterScope(nil)
            }
            let next = CenterQuery(x: point.x, y: point.y, levels: displayedLevels)
            if let last = centerQuery, last.levels == next.levels,
               hypot(last.x - next.x, last.y - next.y) <= movementThreshold { return }
            centerQuery = next
            resolveCenterScope()
        }

        private func resolveCenterScope() {
            guard centerTask == nil, centerQuery != nil, centerQuery != resolvedCenterQuery else { return }
            centerTask = Task { [weak self] in
                guard let self else { return }
                defer {
                    self.centerTask = nil
                    self.resolveCenterScope()
                }
                do {
                    // Resolve the latest camera sample and keep one database lookup in flight.
                    try await Task.sleep(for: .milliseconds(55))
                    guard let query = self.centerQuery else { return }
                    let scope = try await BoundaryDatabase.centerSource.centerScope(at: query.point, levels: query.levels)
                    try Task.checkCancellation()
                    guard self.centerQuery == query else { return }
                    if let scope { try await self.prepareCenterDrawings(for: scope) }
                    try Task.checkCancellation()
                    guard self.centerQuery == query else { return }
                    self.resolvedCenterQuery = query
                    self.applyCenterScope(scope)
                    self.refreshCamera()
                } catch is CancellationError {
                    return
                } catch {
                    self.resolvedCenterQuery = self.centerQuery
                    self.applyCenterScope(nil)
                    self.model.boundaryDataUnavailable = true
                    self.refreshCamera()
                }
            }
        }

        private func prepareCenterDrawings(for scope: CenterBoundaryScope) async throws {
            if let index = cachedCenterDrawings.firstIndex(where: { $0.first?.centerScope == scope.key }) {
                cachedCenterDrawings.append(cachedCenterDrawings.remove(at: index))
                return
            }
            let plan = BoundaryRenderPlan(scope: scope, bold: options.bold, lowerStyle: options.lowerStyle,
                                          highContrast: options.highContrast)
            let keys = plan.layers.map(\.key)
            for key in keys {
                let drawing = try await BoundaryDatabase.centerSource.drawing(for: key)
                try Task.checkCancellation()
                canvas?.store(drawing, for: key)
            }
            if cachedCenterDrawings.count >= 6 {
                for key in cachedCenterDrawings.removeFirst() { canvas?.discard(key) }
            }
            cachedCenterDrawings.append(keys)
        }

        private func applyCenterScope(_ scope: CenterBoundaryScope?) {
            guard model.centerScope?.key != scope?.key else { return }
            model.centerScope = scope
            clearNames()
            if let active = model.activeJunction, scope == nil || !active.regions.allSatisfy({ scope?.includes($0.id) == true }) {
                endJunction()
            }
            if let lookupScope, lookupScope.centerKey != scope?.key {
                lookupTask?.cancel()
                self.lookupScope = nil
                model.availableJunction = nil
                if model.regionDetails?.region.map({ scope?.includes($0.id) == true }) != true {
                    model.regionDetails = nil
                    clearHighlight()
                }
            }
        }

        private func boundaryPlan(span: Double, tile: TownshipTile?) -> BoundaryRenderPlan {
            if filtersByCenter {
                guard let scope = model.centerScope else { return BoundaryRenderPlan() }
                var plan = BoundaryRenderPlan(scope: scope, bold: options.bold, lowerStyle: options.lowerStyle,
                                              highContrast: options.highContrast)
                plan.showsSelection = selectedUIRegion.map(scope.includes) ?? true
                return plan
            }
            return BoundaryRenderPlan(levels: displayedLevels, span: span, showsParent: options.showsParent,
                                      bold: options.bold, lowerStyle: options.lowerStyle,
                                      highContrast: options.highContrast, townshipTile: tile)
        }

        private func refreshCamera() {
            guard isReady, let map else { return }
            let viewport = map.visibleMapRect
            guard !viewport.isNull, !viewport.isEmpty,
                  viewport.width.isFinite, viewport.height.isFinite else { return }
            model.ruler.refresh(in: map, datum: options.datum)
            let center = map.centerCoordinate
            let cameraCenter = MKMapPoint(center)
            let span = BoundaryZoom.span(of: viewport, at: center.latitude)
            let readyTile = townshipTile(for: cameraCenter, viewport: viewport, span: span)
            zoom.update(viewport: viewport, span: span,
                        allowsTownships: options.showsTownships, townshipDrawingReady: readyTile != nil)
            let levels = zoom.displayedLevels(for: options.mode)
            let tile = levels.contains(.township) ? readyTile : nil
            if activeTownshipTile != tile {
                activeTownshipTile = tile
                requestedNameViewport = nil
            }
            if let lookupScope, lookupScope.datum != options.datum || levels.isEmpty
                || (model.regionDetails?.region.map { !levels.contains($0.level) && !(options.showsParent && levels.contains(.township) && $0.level == .county) } ?? false)
                || (lookupScope.levels.contains(.township) && lookupScope.showsParent != options.showsParent) {
                lookupTask?.cancel()
                self.lookupScope = nil
                model.regionDetails = nil
                model.availableJunction = nil
                clearHighlight()
            }
            if let active = model.activeJunction, !levels.contains(active.first.level) { endJunction() }
            if model.zoom != zoom { model.zoom = zoom }
            if displayedLevels != levels {
                if displayedLevels.first != levels.first { clearNames() }
                displayedLevels = levels
                requestedNameViewport = nil
            }
            let threshold = cameraIsMoving ? 6 * viewport.width / max(1, map.bounds.width) : 0
            updateCenterScope(at: options.datum.sourcePoint(for: cameraCenter), movementThreshold: threshold)
            let plan = boundaryPlan(span: span, tile: tile)
            loadTaiwanCoastalDrawings(in: plan)
            updateFocus()
            let scope = filtersByCenter ? model.centerScope : nil
            let canFill = options.showsFill && visibleFocus == nil && model.activeJunction == nil
            updateFill(in: map, levels: canFill && (!filtersByCenter || scope != nil) ? levels : [],
                       townshipTile: tile, scope: scope)
            let projection = levels.isEmpty ? nil : BoundaryCameraProjection(map: map, viewport: viewport, datum: options.datum)
            if let projection {
                fillLimit = BoundaryOverview(transform: projection.transform, size: map.bounds.size, plan: plan).fillLimit
                for overlay in [visibleFill, focusOverlay, junctionOverlay].compactMap({ $0 }) {
                    let alpha = min(fillLimit, overlay.isFocus ? 0.34 : options.fillOpacity)
                    if let renderer = map.renderer(for: overlay), renderer.alpha != alpha { renderer.alpha = alpha }
                }
            }
            offshore?.update(projection: projection, ruler: model.ruler, excluded: labelExclusions(on: map),
                             province: model.regionDetails?.region?.id == "460000" || options.focus?.id == "460000")
            let ranks = offshore?.centerRanks ?? 0
            if model.centerRanks != ranks { model.centerRanks = ranks }
            let boundaryViewport = options.datum == .wgs84 ? viewport : (projection?.sourceRect(for: map.bounds) ?? viewport)
            defer { updateBoundaryCanvas(on: map, viewport: boundaryViewport, projection: projection, plan: plan) }
            guard options.showsNames || model.activeJunction != nil, let projection else {
                if currentNameViewport != nil || !presentedNames.isEmpty { clearNames() }
                return
            }
            currentNameViewport = nameViewport(levels: levels, map: map, projection: projection)
            updatePresentedNames()
            requestVisibleNames()
        }

        private func locationBadge(on map: MKMapView) -> CGRect? {
            guard map.showsUserLocation, let view = map.view(for: map.userLocation), !view.isHidden else { return nil }
            let center = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: map)
            guard map.bounds.contains(center) else { return nil }
            return CGRect(x: center.x - 12, y: center.y - 12, width: 24, height: 24)
        }

        private func labelExclusions(on map: MKMapView) -> [CGRect] {
            var frames = options.controls
            let bottom = map.safeAreaInsets.bottom + 27
            frames.append(CGRect(x: 0, y: map.bounds.height - bottom, width: map.bounds.width, height: bottom))
            if let pin = locationBadge(on: map) { frames.append(pin.insetBy(dx: -5, dy: -5)) }
            var pins = measurementPins.map(\.coordinate)
            if let selection = model.selectedMapPin { pins.append(selection.coordinate) }
            for pin in pins {
                let p = map.convert(pin, toPointTo: map)
                frames.append(CGRect(x: p.x - 21, y: p.y - 52, width: 42, height: 57))
            }
            return frames
        }

        private func updateBoundaryCanvas(on map: MKMapView, viewport: MKMapRect,
                                          projection: BoundaryCameraProjection?, plan: BoundaryRenderPlan) {
            let pin = locationBadge(on: map)?.insetBy(dx: -2, dy: -2)
            canvas?.update(map: map, viewport: viewport, camera: projection,
                           plan: plan, annotationFrames: pin.map { [$0] } ?? [])
        }

        private func nameViewport(levels: [BoundaryLevel], map: MKMapView,
                                  projection: BoundaryCameraProjection) -> NameViewport? {
            let extraLegendHeight = CGFloat(max(0, levels.count - 1)) * 24 + 30
            let actionHeight: CGFloat = model.measurement != nil ? 56 : (model.hasSelectedMapPoint ? 54 : 0)
            let area = map.bounds.inset(by: UIEdgeInsets(top: map.safeAreaInsets.top + 59, left: 9,
                                                        bottom: map.safeAreaInsets.bottom + 112 + extraLegendHeight + actionHeight, right: 9))
            guard !area.isEmpty else { return nil }
            let projected = projection.sourceRect(for: area)
            guard !projected.isEmpty, projected.width.isFinite, projected.height.isFinite,
                  projected.width < MKMapRect.world.width * 0.5 else { return nil }
            let scale = max(projected.width / area.width, projected.height / area.height)
            return NameViewport(levels: levels, area: projected, scale: scale, screen: area, transform: projection.transform)
        }

        private func loadNameCatalog() {
            guard nameCatalogTask == nil else { return }
            nameCatalogTask = Task { [weak self] in
                do {
                    var groups: [BoundaryLevel: [NameEntry]] = [:]
                    for level in BoundaryLevel.allCases where level != .township {
                        let regions = try await BoundaryDatabase.shared.names(at: level)
                        groups[level] = regions.map { NameEntry(region: $0, bounds: $0.geometryBounds.mapRect) }
                    }
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.nameCatalog = groups
                    self.nameCatalogTask = nil
                    self.refreshCamera()
                } catch {
                    self?.nameCatalogTask = nil
                }
            }
        }

        private func names(for levels: [BoundaryLevel]) -> [NameEntry] {
            if let junction = model.activeJunction {
                return junction.regions.map { NameEntry(region: $0, bounds: $0.geometryBounds.mapRect) }
            }
            if filtersByCenter {
                guard let scope = model.centerScope else { return [] }
                if scope.children.isEmpty { return [NameEntry(region: scope.parent, bounds: scope.parent.geometryBounds.mapRect)] }
                let entries = scope.key.childLevel == .township ? (activeTownshipTile.flatMap { townshipNames[$0] } ?? [])
                    : (nameCatalog[scope.key.childLevel] ?? [])
                return entries.filter { scope.children.contains($0.region.id) }
            }
            let replaced = BoundaryLevel.replacedRegions(in: levels)
            return levels.flatMap { level in
                if level == .township { return activeTownshipTile.flatMap { townshipNames[$0] } ?? [] }
                let names = nameCatalog[level] ?? []
                return replaced.isEmpty ? names : names.filter { !replaced.contains($0.region.id) }
            }
        }

        private func requestVisibleNames() {
            guard nameTask == nil, let map, let window = currentNameViewport,
                  requestedNameViewport?.isClose(to: window, pixels: 7, scaleTolerance: 0.05) != true else { return }
            let catalog = names(for: window.levels)
            guard !catalog.isEmpty else { return }
            requestedNameViewport = window
            let limit = options.nameDensity.limit(wide: map.bounds.width >= 600)
            let candidates = catalog.compactMap { entry -> (AdministrativeRegion, Double)? in
                let overlap = entry.bounds.intersection(window.area)
                guard overlap.width > window.scale * 24, overlap.height > window.scale * 18 else { return nil }
                return (entry.region, overlap.width * overlap.height)
            }.sorted { $0.1 > $1.1 }.prefix(limit)
            let existing = Dictionary(uniqueKeysWithValues: presentedNames.map { ($0.id, $0) })
            let edgeBand = min(42, max(20, min(window.screen.width, window.screen.height) * 0.065))
            let requests = candidates.map { region, _ in
                let name = existing[region.id]
                let margin = edgeBand + (name?.usesFixedAnchor == false ? 14 : 0)
                return VisibleNameRequest(region: region, radius: labelRadius(for: region.name, scale: window.scale, map: map),
                                          fixedInset: margin * window.scale, displayedAnchor: name?.anchor,
                                          clipsToCounty: region.level == .township && options.showsParent)
            }
            let exclusions: [MKMapRect] = locationBadge(on: map).map {
                let rect = $0.insetBy(dx: -6, dy: -6).applying(window.transform.inverted())
                return [MKMapRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)]
            } ?? []
            nameTask = Task { [weak self] in
                do {
                    // Keep a single solve in flight and use the newest camera on the next pass.
                    try await Task.sleep(for: .milliseconds(45))
                    let labels = try await BoundaryDatabase.nameSource.visibleNames(requests, viewport: window.area, avoiding: exclusions)
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.nameTask = nil
                    if let current = self.currentNameViewport,
                       window.isClose(to: current, pixels: 26, scaleTolerance: 0.12) {
                        self.applyVisibleNames(labels, in: current)
                    }
                    self.requestVisibleNames()
                } catch is CancellationError {
                    return
                } catch {
                    self?.nameTask = nil
                }
            }
        }

        private func labelRadius(for name: String, scale: Double, map: MKMapView) -> Double {
            let size = RegionNameView.badgeSize(for: name, traits: map.traitCollection)
            return RegionNameView.radius(for: size) * scale
        }

        private func applyVisibleNames(_ labels: [VisibleRegionName], in window: NameViewport) {
            guard let map, let nameSurface else { return }
            let existing = Dictionary(uniqueKeysWithValues: presentedNames.map { ($0.id, $0) })
            let time = CACurrentMediaTime()
            for name in presentedNames where name.missingSince == nil { name.missingSince = time }
            for label in labels.sorted(by: { $0.visibleArea > $1.visibleArea }) {
                let radius = labelRadius(for: label.region.name, scale: window.scale, map: map)
                let anchor = label.anchor
                guard window.contains(anchor, radius: radius) else { continue }
                if let name = existing[label.region.id] {
                    let distance = hypot(name.target.point.x - anchor.point.x, name.target.point.y - anchor.point.y)
                    let comfort = radius + window.scale * 16
                    let canStay = name.anchor.fits(radius: radius)
                        && window.area.insetBy(dx: comfort, dy: comfort).contains(name.anchor.point)
                    if name.usesFixedAnchor != label.usesFixedAnchor {
                        name.usesFixedAnchor = label.usesFixedAnchor
                        name.target = anchor
                        name.waypoints = label.waypoints
                    } else if (label.usesFixedAnchor || !cameraIsMoving || !canStay)
                                && (distance > window.scale * 5 || !window.contains(name.target, radius: radius)) {
                        name.target = anchor
                        name.waypoints = label.waypoints
                    } else if distance <= window.scale * 0.5 && !label.waypoints.isEmpty && name.waypoints.isEmpty {
                        name.waypoints = label.waypoints
                    }
                    name.missingSince = nil
                } else {
                    let name = PresentedName(label, traits: map.traitCollection, highContrast: options.highContrast)
                    presentedNames.append(name)
                    nameSurface.addSubview(name.view)
                }
            }
            updatePresentedNames()
        }

        private func updatePresentedNames() {
            guard let map, let window = currentNameViewport else {
                if !presentedNames.isEmpty { clearNames() }
                return
            }

            let time = CACurrentMediaTime()
            let elapsed = min(1.0 / 30, time - (lastNameFrame ?? time - 1.0 / 60))
            let reduceMotion = UIAccessibility.isReduceMotionEnabled
            var occupied = offshore?.occupied ?? []
            if let badge = locationBadge(on: map) { occupied.append(badge.insetBy(dx: -6, dy: -5)) }
            var needsFrame = false
            presentedNames.removeAll { name in
                let moving = name.advance(in: window, elapsed: elapsed, reduceMotion: reduceMotion)
                let view = name.view
                view.center = window.screenPoint(for: name.anchor.point)
                let frame = view.frame
                let radius = view.radiusInPoints * window.scale
                let edge = min(frame.minX - window.screen.minX, window.screen.maxX - frame.maxX,
                               frame.minY - window.screen.minY, window.screen.maxY - frame.maxY)
                let fitsRegion = name.anchor.fits(radius: radius)
                let missing = name.missingSince.map { time - $0 } ?? 0
                let stillFits = window.contains(name.anchor, radius: radius) || window.contains(name.target, radius: radius)
                let retiring = missing >= 0.19 && !stillFits
                let gap = options.nameDensity.gap
                let collisionFrame = frame.insetBy(dx: -gap, dy: -gap * 0.66)
                let available = fitsRegion && !retiring && !occupied.contains { $0.intersects(collisionFrame) }
                let desiredAlpha: CGFloat = available ? min(1, max(0, edge / 9)) : 0
                if reduceMotion || edge <= 0 || !fitsRegion {
                    view.alpha = desiredAlpha
                } else {
                    let step = elapsed / 0.13
                    view.alpha += max(-step, min(step, desiredAlpha - view.alpha))
                }
                if desiredAlpha > 0.01 { occupied.append(collisionFrame) }
                if retiring && view.alpha <= 0.001 {
                    view.removeFromSuperview()
                    return true
                }
                let canReveal = view.alpha == 0 && (edge <= 0 || !fitsRegion)
                    && (name.anchor.point.x != name.target.point.x || name.anchor.point.y != name.target.point.y)
                    && window.contains(name.target, radius: radius)
                needsFrame = needsFrame || moving || canReveal || abs(view.alpha - desiredAlpha) > 0.001
                    || (name.missingSince != nil && !stillFits && missing < 0.19)
                return false
            }

            if needsFrame {
                lastNameFrame = time
                if nameDisplayLink == nil {
                    let link = CADisplayLink(target: self, selector: #selector(advanceNamePresentation))
                    link.add(to: .main, forMode: .common)
                    nameDisplayLink = link
                }
            } else {
                lastNameFrame = nil
                nameDisplayLink?.invalidate()
                nameDisplayLink = nil
            }
        }

        @objc private func advanceNamePresentation(_ link: CADisplayLink) { updatePresentedNames() }

        private func clearNames() {
            for name in presentedNames { name.view.removeFromSuperview() }
            presentedNames.removeAll()
            nameTask?.cancel()
            nameTask = nil
            currentNameViewport = nil
            requestedNameViewport = nil
            lastNameFrame = nil
            nameDisplayLink?.invalidate()
            nameDisplayLink = nil
        }

        private func clearHighlight() {
            selectedUIRegion = nil
            selectionTask?.cancel()
            canvas?.setSelection(nil)
        }

        private func highlight(_ id: String, clipsToCounty: Bool = false, usesLocalCoast: Bool = false) {
            clearHighlight()
            selectedUIRegion = id
            selectionTask = Task { [weak self] in
                guard let self else { return }
                do {
                    let drawing = try await self.database.selectedDrawing(for: id, clipsToCounty: clipsToCounty,
                                                                          usesLocalCoast: usesLocalCoast)
                    try Task.checkCancellation()
                    guard self.selectedUIRegion == id else { return }
                    self.canvas?.setSelection(drawing)
                    if self.filtersByCenter { self.refreshCamera() }
                } catch is CancellationError {
                    return
                } catch {
                    self.model.boundaryDataUnavailable = true
                }
            }
        }

    }
}


private final class RegionNameView: UIView {
    private let label = UILabel()
    private let name: String
    private static let textInsets = CGSize(width: 10, height: 4)

    var radiusInPoints: Double { Self.radius(for: bounds.size) }

    static func radius(for size: CGSize) -> Double { hypot(size.width, size.height) / 2 + 2 }

    private static func font(compatibleWith traits: UITraitCollection) -> UIFont {
        UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits).withWeight(.semibold)
    }

    static func badgeSize(for text: String, traits: UITraitCollection) -> CGSize {
        let size = (text as NSString).size(withAttributes: [.font: font(compatibleWith: traits)])
        return CGSize(width: ceil(size.width) + textInsets.width * 2,
                      height: ceil(size.height) + textInsets.height * 2)
    }

    init(name: String, traits: UITraitCollection, highContrast: Bool) {
        self.name = name
        super.init(frame: .zero)
        backgroundColor = highContrast ? .black : UIColor(red: 0.06, green: 0.20, blue: 0.33, alpha: 1)
        layer.borderColor = UIColor.white.cgColor
        layer.borderWidth = highContrast ? 2 : 1.25
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 3
        label.textColor = .white
        label.textAlignment = .center
        addSubview(label)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = name
        accessibilityIdentifier = "map-region-name"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: RegionNameView, _) in
            view.updateSize(for: view.traitCollection)
        }
        updateSize(for: traits)
    }

    required init?(coder: NSCoder) { nil }

    private func updateSize(for traits: UITraitCollection) {
        label.font = Self.font(compatibleWith: traits)
        label.text = name
        bounds = CGRect(origin: .zero, size: Self.badgeSize(for: name, traits: traits))
        label.frame = bounds.insetBy(dx: Self.textInsets.width, dy: Self.textInsets.height)
        layer.cornerRadius = bounds.height / 2
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}
