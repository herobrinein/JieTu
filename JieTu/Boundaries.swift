import Foundation
import MapKit
import SQLite3

enum BoundaryLevel: Int, CaseIterable, Sendable, Codable {
    case province, prefecture, county, township
    case hongKongDistrict, macauParish, taiwanCounty, taiwanTownship

    var title: String {
        switch self {
        case .province: "省级"
        case .prefecture: "地市级"
        case .county: "区县级"
        case .township: "乡镇街道"
        case .hongKongDistrict: "香港十八区"
        case .macauParish: "澳门堂区与填海区"
        case .taiwanCounty: "台湾地区县市"
        case .taiwanTownship: "台湾地区乡镇市区"
        }
    }

    var legend: String { title + "界线" }

    var parent: Self? {
        switch self {
        case .province: nil
        case .prefecture, .hongKongDistrict, .macauParish, .taiwanCounty: .province
        case .county: .prefecture
        case .township: .county
        case .taiwanTownship: .taiwanCounty
        }
    }

    var localAttribution: String? {
        switch self {
        case .township, .hongKongDistrict, .macauParish: "© OpenStreetMap"
        case .taiwanCounty, .taiwanTownship: "台湾地区现行地方区划 · NLSC"
        default: nil
        }
    }

    var usesLocalBoundaries: Bool {
        switch self {
        case .hongKongDistrict, .macauParish, .taiwanCounty, .taiwanTownship: true
        default: false
        }
    }

    static func replacedRegions(in levels: [Self]) -> Set<String> {
        var codes = Set<String>()
        if levels.contains(.hongKongDistrict) { codes.insert("810000") }
        if levels.contains(.macauParish) { codes.insert("820000") }
        if levels.contains(.taiwanCounty) || levels.contains(.taiwanTownship) { codes.insert("710000") }
        return codes
    }

    func automaticLevel(for span: Double) -> Self {
        // Separate enter and exit thresholds prevent flicker during a slow pinch.
        switch self {
        case .county, .township, .hongKongDistrict, .macauParish, .taiwanTownship:
            if span <= 195_000 { return .county }
            if span <= 975_000 { return .prefecture }
            return .province
        case .prefecture, .taiwanCounty:
            if span < 160_000 { return .county }
            return span <= 975_000 ? .prefecture : .province
        case .province:
            if span < 160_000 { return .county }
            return span < 850_000 ? .prefecture : .province
        }
    }

    func detail(at span: Double) -> BoundaryDetail {
        let limits: (street: Double, regional: Double)
        switch self {
        case .province: limits = (175_000, 1_250_000)
        case .prefecture, .taiwanCounty: limits = (110_000, 610_000)
        case .county: limits = (65_000, 170_000)
        case .taiwanTownship: limits = (55_000, 145_000)
        case .township, .hongKongDistrict, .macauParish: return .street
        }
        if span < limits.street { return .street }
        return span < limits.regional ? .regional : .overview
    }

}

struct BoundaryZoom: Equatable {
    // Frame the entire bundled dataset, including the detached island groups.
    static let nationalExtent = GeographicBounds(west: 73.0, east: 135.5,
                                                 south: 3.3, north: 54.1).mapRect
    // Camera context only. Dongsha is a detached Guangdong component, not
    // part of the selected province or city and never added to its outline.
    static let southernIslands = GeographicBounds(west: 108.61457, east: 117.84186, south: 3.83790, north: 20.71061).mapRect

    static func searchExtent(for region: AdministrativeRegion) -> MKMapRect {
        let full = region.level == .province || ["460300", "460302", "460303"].contains(region.id)
        var bounds = (full ? region.geometryBounds : region.bounds).mapRect
        if region.id == "460000" || region.id == "460300" {
            let north = min(bounds.minY, southernIslands.minY)
            bounds = MKMapRect(x: bounds.minX, y: north, width: bounds.width, height: bounds.maxY - north)
        }
        return bounds
    }

    private(set) var automaticLevel: BoundaryLevel = .province
    private(set) var showsContinents = false
    private(set) var showsTownships = false
    private var localLevels: [BoundaryLevel] = []
    private var fixedTownshipReady = false
    private static let hongKong = GeographicBounds(west: 113.80, east: 114.52, south: 22.11, north: 22.575).mapRect
    private static let macau = GeographicBounds(west: 113.50, east: 113.65, south: 22.06, north: 22.24).mapRect
    private static let taiwan = [
        GeographicBounds(west: 119.30, east: 122.22, south: 21.74, north: 25.66).mapRect,
        GeographicBounds(west: 123.40, east: 124.59, south: 25.69, north: 25.96).mapRect
    ]

    mutating func restore(automatic level: BoundaryLevel?) {
        guard let level else { return }
        switch level {
        case .township, .taiwanTownship, .hongKongDistrict, .macauParish: automaticLevel = .county
        case .taiwanCounty: automaticLevel = .prefecture
        default: automaticLevel = level
        }
        localLevels = level.usesLocalBoundaries ? [level] : []
        showsTownships = level == .township
    }

    static func span(of viewport: MKMapRect, at latitude: Double) -> Double {
        let latitude = min(85, max(-85, latitude))
        return max(viewport.width, viewport.height) * MKMetersPerMapPointAtLatitude(latitude)
    }

    mutating func update(viewport: MKMapRect, span: Double,
                         allowsTownships: Bool, townshipDrawingReady: Bool) {
        automaticLevel = automaticLevel.automaticLevel(for: span)
        showsTownships = allowsTownships && automaticLevel == .county
            && span < (showsTownships ? 15_500 : 12_000) && townshipDrawingReady
        fixedTownshipReady = allowsTownships && townshipDrawingReady
        localLevels = visibleLocalLevels(in: viewport, span: span, allowsTownships: allowsTownships)

        // This is the fraction of the limiting dimension occupied by a China-wide fit.
        // A full-country view retains its province boundaries in portrait and landscape.
        let nationalFit = max(Self.nationalExtent.width / viewport.width,
                              Self.nationalExtent.height / viewport.height)
        if showsContinents {
            showsContinents = nationalFit < 0.71
        } else {
            showsContinents = nationalFit <= 0.64
        }
    }

    func displayedLevels(for mode: LayerMode) -> [BoundaryLevel] {
        guard !showsContinents else { return [] }
        switch mode {
        case .off: return []
        case .province: return [.province]
        case .automatic: return [showsTownships ? .township : automaticLevel] + localLevels
        case .prefecture: return [.prefecture] + localLevels.map { $0 == .taiwanTownship ? .taiwanCounty : $0 }
        case .county: return [.county] + localLevels
        case .township: return [fixedTownshipReady ? .township : .county] + localLevels
        }
    }

    func displayedLevel(for mode: LayerMode) -> BoundaryLevel? { displayedLevels(for: mode).last }

    private func visibleLocalLevels(in viewport: MKMapRect, span: Double, allowsTownships: Bool) -> [BoundaryLevel] {
        func covers(_ level: BoundaryLevel, _ bounds: MKMapRect, upTo limit: Double) -> Bool {
            let retaining = localLevels.contains(level)
                || (level == .taiwanCounty && localLevels.contains(.taiwanTownship))
            let margin = retaining ? min(bounds.width, bounds.height) * 0.035 : 0
            let occupies = max(bounds.width / viewport.width, bounds.height / viewport.height)
            // The new land-and-sea extents are taller. Keep the local tier
            // available on a short iPhone landscape viewport after a search.
            let sizeLimit = (level == .hongKongDistrict || level == .macauParish) &&
                occupies >= (retaining ? 0.29 : 0.34) ? limit * 2.45 : limit
            return span <= sizeLimit * (retaining ? 1.15 : 1) && bounds.insetBy(dx: -margin, dy: -margin).intersects(viewport)
        }
        var visible: [BoundaryLevel] = []
        if covers(.hongKongDistrict, Self.hongKong, upTo: 150_000) { visible.append(.hongKongDistrict) }
        if covers(.macauParish, Self.macau, upTo: 72_000) { visible.append(.macauParish) }
        if Self.taiwan.contains(where: { covers(.taiwanCounty, $0, upTo: 940_000) }) {
            visible.append(allowsTownships && span <= (localLevels.contains(.taiwanTownship) ? 157_000 : 135_000)
                ? .taiwanTownship : .taiwanCounty)
        }
        return visible
    }
}

enum LayerMode: String, CaseIterable, Identifiable, Codable {
    case automatic, province, prefecture, county, township, off

    var id: Self { self }

    var title: String {
        switch self {
        case .automatic: "随缩放切换"
        case .province: "省级界线"
        case .prefecture: "地市级界线"
        case .county: "区县级界线"
        case .township: "乡镇街道级界线"
        case .off: "隐藏界线"
        }
    }

    var icon: String {
        switch self {
        case .automatic: "square.3.layers.3d"
        case .province, .prefecture, .county, .township: "point.topleft.down.to.point.bottomright.curvepath"
        case .off: "eye.slash"
        }
    }

    static func choices(allowsTownships: Bool) -> [Self] {
        allCases.filter { allowsTownships || $0 != .township }
    }
}

struct GeographicBounds: Sendable {
    let west: Double
    let east: Double
    let south: Double
    let north: Double

    init(west: Double, east: Double, south: Double, north: Double) {
        self.west = west
        self.east = east
        self.south = south
        self.north = north
    }

    init(_ rect: MKMapRect) {
        let northwest = MKMapPoint(x: rect.minX, y: rect.minY).coordinate
        let southeast = MKMapPoint(x: rect.maxX, y: rect.maxY).coordinate
        // The country can fit on a landscape display whose eastern edge
        // has wrapped past 180°. Keep the query ordered in world coordinates.
        let west = rect.minX / MKMapSize.world.width * 360 - 180
        let east = rect.maxX / MKMapSize.world.width * 360 - 180
        self.init(west: west, east: east, south: southeast.latitude, north: northwest.latitude)
    }

    var mapRect: MKMapRect {
        let northwest = MKMapPoint(CLLocationCoordinate2D(latitude: north, longitude: west))
        let southeast = MKMapPoint(CLLocationCoordinate2D(latitude: south, longitude: east))
        return MKMapRect(x: northwest.x, y: northwest.y,
                         width: southeast.x - northwest.x, height: southeast.y - northwest.y)
    }
}

struct AdministrativeRegion: Identifiable, Equatable, Sendable {
    let id: String
    let level: BoundaryLevel
    let name: String
    let kind: String
    let parents: String
    let pinyin: String
    let english: String
    let bounds: GeographicBounds
    let geometryBounds: GeographicBounds
    let labelAnchor: RegionLabelAnchor

    var displayedParents: String { parents }

    // Also covers favorites saved with the v1.0 catalog.
    static func reviewSubtitle(id: String, original: String) -> String {
        switch id {
        case "710000:TW-TPE": return "台湾省 · 省级行政中心"
        case "710000:TW-NWT", "710000:TW-TAO", "710000:TW-TXG", "710000:TW-TNN", "710000:TW-KHH":
            return "台湾省 · 地级行政中心"
        case "810000", "820000": return "特别行政区 · 含海域"
        default: return original
        }
    }

    var subtitle: String {
        Self.reviewSubtitle(id: id, original: parents.isEmpty ? kind : parents + " · " + kind)
    }

    var hasTownshipCoverageSummary: Bool { level == .county || level == .taiwanCounty }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

struct CenterBoundaryScope: Equatable, Sendable {
    struct Key: Hashable, Sendable {
        let parentID: String
        let childLevel: BoundaryLevel

        func bind(to statement: OpaquePointer) {
            bindText(parentID, to: statement, at: 1)
            sqlite3_bind_int(statement, 2, Int32(childLevel.rawValue))
        }
    }

    let key: Key
    let parent: AdministrativeRegion
    let children: Set<String>

    func includes(_ id: String) -> Bool { id == key.parentID || children.contains(id) }
}

private enum BoundaryDataset: String {
    case base = "Boundaries"
    case townships = "Townships"
    case hongKongMacau = "HongKongMacau"
    case taiwan = "TaiwanLocal"

    init(level: BoundaryLevel) {
        switch level {
        case .township: self = .townships
        case .hongKongDistrict, .macauParish: self = .hongKongMacau
        case .taiwanCounty, .taiwanTownship: self = .taiwan
        default: self = .base
        }
    }

    init(regionID: String) {
        if regionID.hasPrefix("810000:") || regionID.hasPrefix("820000:") { self = .hongKongMacau }
        else if regionID.hasPrefix("710000:") { self = .taiwan }
        else { self = regionID.contains(":") ? .townships : .base }
    }
}

struct BoundaryPoint: Sendable {
    let longitude: Double
    let latitude: Double

    var mapPoint: MKMapPoint {
        MKMapPoint(CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
    }
}

struct BoundaryJunction: Identifiable, Sendable {
    let id = UUID()
    let first: AdministrativeRegion
    let second: AdministrativeRegion
    let drawing: IndexedBoundaryDrawing

    var regions: [AdministrativeRegion] { [first, second] }
}

private struct JunctionSegment {
    let start: MKMapPoint
    let end: MKMapPoint

    var midpoint: MKMapPoint { MKMapPoint(x: (start.x + end.x) * 0.5, y: (start.y + end.y) * 0.5) }

    func intersects(_ rect: MKMapRect) -> Bool {
        min(start.x, end.x) <= rect.maxX && max(start.x, end.x) >= rect.minX
            && min(start.y, end.y) <= rect.maxY && max(start.y, end.y) >= rect.minY
    }

    func distance(to point: MKMapPoint) -> Double {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = dx * dx + dy * dy
        let fraction = length == 0 ? 0 : min(1, max(0, ((point.x - start.x) * dx + (point.y - start.y) * dy) / length))
        return hypot(point.x - start.x - fraction * dx, point.y - start.y - fraction * dy)
    }

    func overlap(with other: Self, tolerance: Double) -> Self? {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        let otherDX = other.end.x - other.start.x, otherDY = other.end.y - other.start.y
        let otherLength = hypot(otherDX, otherDY)
        guard length > 0, otherLength > 0 else { return nil }
        let x = dx / length, y = dy / length
        let alignment = otherDX * x + otherDY * y
        guard abs(alignment) >= otherLength * 0.985 else { return nil }
        let a = (other.start.x - start.x) * x + (other.start.y - start.y) * y
        let b = a + alignment
        let low = max(0, min(a, b)), high = min(length, max(a, b))
        guard high - low > min(tolerance, 0.45 * min(length, otherLength)) else { return nil }
        let overlap = Self(start: MKMapPoint(x: start.x + low * x, y: start.y + low * y),
                           end: MKMapPoint(x: start.x + high * x, y: start.y + high * y))
        guard other.distance(to: overlap.start) <= tolerance, other.distance(to: overlap.end) <= tolerance else { return nil }
        return overlap
    }

    func separates(_ first: RegionInterior, from second: RegionInterior, tolerance: Double) -> Bool {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return false }
        let center = midpoint
        for distance in [0.4, 1, 1.8].map({ $0 * tolerance }) {
            let x = -dy / length * distance, y = dx / length * distance
            let a = MKMapPoint(x: center.x + x, y: center.y + y)
            let b = MKMapPoint(x: center.x - x, y: center.y - y)
            let firstA = first.anchor(at: a) != nil, firstB = first.anchor(at: b) != nil
            let secondA = second.anchor(at: a) != nil, secondB = second.anchor(at: b) != nil
            if firstA != firstB && secondA != secondB && firstA != secondA { return true }
        }
        return false
    }

    var path: [BoundaryPoint] {
        [start, end].map { point in
            let location = point.coordinate
            return BoundaryPoint(longitude: location.longitude, latitude: location.latitude)
        }
    }
}

enum BoundaryDatum: Equatable {
    case wgs84, amap

    func displayPoint(for source: MKMapPoint) -> MKMapPoint {
        guard self == .amap else { return source }
        let coordinate = source.coordinate
        let latitude = coordinate.latitude
        let longitude = coordinate.longitude
        guard (0...60).contains(latitude), (65...145).contains(longitude) else { return source }

        let x = longitude - 105, y = latitude - 35
        let root = sqrt(abs(x))
        let common = (20 * sin(6 * x * .pi) + 20 * sin(2 * x * .pi)) * 2 / 3
        var north = -100 + 2 * x + 3 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * root + common
        north += (20 * sin(y * .pi) + 40 * sin(y * .pi / 3)) * 2 / 3
        north += (160 * sin(y * .pi / 12) + 320 * sin(y * .pi / 30)) * 2 / 3
        var east = 300 + x + 2 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * root + common
        east += (20 * sin(x * .pi) + 40 * sin(x * .pi / 3)) * 2 / 3
        east += (150 * sin(x * .pi / 12) + 300 * sin(x * .pi / 30)) * 2 / 3

        let majorAxis = 6_378_245.0
        let eccentricitySquared = 0.006693421622965943
        let radians = latitude * .pi / 180
        let sine = sin(radians)
        let factor = 1 - eccentricitySquared * sine * sine
        let rootFactor = sqrt(factor)
        let latitudeOffset = 180 * north * factor * rootFactor / (.pi * majorAxis * (1 - eccentricitySquared))
        let longitudeOffset = 180 * east * rootFactor / (.pi * majorAxis * cos(radians))
        return MKMapPoint(CLLocationCoordinate2D(latitude: latitude + latitudeOffset,
                                                longitude: longitude + longitudeOffset))
    }

    func sourcePoint(for display: MKMapPoint) -> MKMapPoint {
        guard self == .amap else { return display }
        var source = display
        for _ in 0..<3 {
            let estimate = displayPoint(for: source)
            source.x += display.x - estimate.x
            source.y += display.y - estimate.y
        }
        return source
    }

    func displayRect(for source: MKMapRect) -> MKMapRect {
        guard self == .amap else { return source }
        let corners = [MKMapPoint(x: source.minX, y: source.minY), MKMapPoint(x: source.minX, y: source.maxY),
                       MKMapPoint(x: source.maxX, y: source.minY), MKMapPoint(x: source.maxX, y: source.maxY)]
            .map { displayPoint(for: $0) }
        let first = corners[0]
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in corners.dropFirst() {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        return MKMapRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

// The copied path and color are immutable and are shared with MapKit's drawing threads.
struct RegionFillShape: @unchecked Sendable {
    let path: CGPath
    let origin: MKMapPoint
    let bounds: MKMapRect
    let color: CGColor

    private static let palette: [UInt32] = [
        0xcc4076, 0x378fd1, 0xd89c18, 0x6c54b5, 0x218260, 0xd86c3c,
        0x43a8a8, 0x938236, 0x414b9d, 0x9e5d35, 0x6a9233, 0xb34bb5
    ]

    static func paletteColor(for index: Int) -> CGColor {
        let rgb = palette[index % palette.count]
        return CGColor(red: CGFloat((rgb >> 16) & 255) / 255,
                       green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    init?(rings: [[BoundaryPoint]], color: Int, datum: BoundaryDatum) {
        guard let first = rings.first(where: { $0.count >= 4 })?.first, color >= 0 else { return nil }
        let origin = datum.displayPoint(for: first.mapPoint)
        let path = CGMutablePath()
        for ring in rings where ring.count >= 4 {
            for (index, vertex) in ring.enumerated() {
                let projected = datum.displayPoint(for: vertex.mapPoint)
                let point = CGPoint(x: projected.x - origin.x, y: projected.y - origin.y)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
        self.init(path: path, origin: origin, color: Self.paletteColor(for: color))
    }

    private init?(path: CGPath, origin: MKMapPoint, color: CGColor) {
        let rect = path.boundingBoxOfPath
        guard !rect.isEmpty, !rect.isNull, let frozen = path.copy() else { return nil }
        self.path = frozen
        self.origin = origin
        self.color = color
        bounds = MKMapRect(x: origin.x + rect.minX, y: origin.y + rect.minY, width: rect.width, height: rect.height)
    }

    func clipped(to mask: Self) -> Self? {
        guard bounds.intersects(mask.bounds) else { return nil }
        var shift = CGAffineTransform(translationX: mask.origin.x - origin.x, y: mask.origin.y - origin.y)
        guard let translated = mask.path.copy(using: &shift) else { return nil }
        return Self(path: path.intersection(translated, using: .evenOdd), origin: origin, color: color)
    }
}

struct RegionLabelAnchor: Sendable {
    let point: MKMapPoint
    let clearance: Double

    func fits(radius: Double) -> Bool { clearance > radius }

    func canGlide(to other: Self, radius: Double) -> Bool {
        fits(radius: radius) && other.fits(radius: radius)
            && clearance + other.clearance - 2 * radius > hypot(other.point.x - point.x, other.point.y - point.y)
    }
}

struct VisibleNameRequest: Sendable {
    let region: AdministrativeRegion
    let radius: Double
    var fixedInset: Double? = nil
    var displayedAnchor: RegionLabelAnchor? = nil
    var clipsToCounty = false

    func fixedName(in viewport: MKMapRect, avoiding exclusions: [MKMapRect]) -> VisibleRegionName? {
        guard let fixedInset else { return nil }
        let anchor = region.labelAnchor
        let footprint = MKMapRect(x: anchor.point.x - radius, y: anchor.point.y - radius,
                                  width: radius * 2, height: radius * 2)
        let inner = viewport.insetBy(dx: fixedInset, dy: fixedInset)
        guard anchor.fits(radius: radius), !inner.isEmpty, inner.contains(footprint),
              !exclusions.contains(where: { $0.intersects(footprint) }) else { return nil }
        let visibleBounds = region.geometryBounds.mapRect.intersection(viewport)
        return VisibleRegionName(region: region, anchor: anchor,
                                 visibleArea: visibleBounds.width * visibleBounds.height, usesFixedAnchor: true)
    }
}

struct VisibleRegionName: Sendable {
    let region: AdministrativeRegion
    let anchor: RegionLabelAnchor
    let visibleArea: Double
    var usesFixedAnchor = false
    var waypoints: [RegionLabelAnchor] = []
}

struct RegionInterior {
    private struct Ring {
        let points: [MKMapPoint]
        let bounds: MKMapRect
    }

    private struct Slice {
        let y: Double
        let west: Double
        let east: Double

        var midX: Double { (west + east) / 2 }
        var width: Double { east - west }
    }

    private let rings: [Ring]

    init(_ outlines: [[BoundaryPoint]]) {
        rings = outlines.compactMap { outline in
            let points = outline.map(\.mapPoint)
            guard let first = points.first, points.count > 2 else { return nil }
            var west = first.x, east = first.x, north = first.y, south = first.y
            for point in points.dropFirst() {
                west = min(west, point.x)
                east = max(east, point.x)
                north = min(north, point.y)
                south = max(south, point.y)
            }
            return Ring(points: points, bounds: MKMapRect(x: west, y: north, width: east - west, height: south - north))
        }
    }

    func anchor(at point: MKMapPoint) -> RegionLabelAnchor? {
        var inside = false
        var distanceSquared = Double.infinity
        for ring in rings {
            let bx = max(ring.bounds.minX - point.x, point.x - ring.bounds.maxX, 0)
            let by = max(ring.bounds.minY - point.y, point.y - ring.bounds.maxY, 0)
            if bx * bx + by * by >= distanceSquared && !ring.bounds.contains(point) { continue }
            for (a, b) in zip(ring.points, ring.points.dropFirst()) {
                let dx = b.x - a.x, dy = b.y - a.y
                let ax = point.x - a.x, ay = point.y - a.y
                if (a.y > point.y) != (b.y > point.y), ax < ay * dx / dy {
                    inside.toggle()
                }
                let length = dx * dx + dy * dy
                let fraction = length > 0 ? min(1, max(0, (ax * dx + ay * dy) / length)) : 0
                let x = ax - fraction * dx, y = ay - fraction * dy
                distanceSquared = min(distanceSquared, x * x + y * y)
            }
        }
        guard inside else { return nil }
        return RegionLabelAnchor(point: point, clearance: max(0, distanceSquared.squareRoot() - 1))
    }

    func motionPath(from start: RegionLabelAnchor, to end: RegionLabelAnchor, radius: Double) -> [RegionLabelAnchor]? {
        func split(_ from: RegionLabelAnchor, _ to: RegionLabelAnchor, depth: Int) -> [RegionLabelAnchor]? {
            if from.canGlide(to: to, radius: radius) { return [to] }
            guard depth > 0,
                  let middle = anchor(at: MKMapPoint(x: (from.point.x + to.point.x) / 2,
                                                   y: (from.point.y + to.point.y) / 2)),
                  middle.fits(radius: radius),
                  let first = split(from, middle, depth: depth - 1),
                  let second = split(middle, to, depth: depth - 1) else { return nil }
            return first + second
        }
        guard start.fits(radius: radius), end.fits(radius: radius) else { return nil }
        return split(start, end, depth: 4)
    }

    func visibleName(for request: VisibleNameRequest, in viewport: MKMapRect,
                     avoiding exclusions: [MKMapRect]) -> VisibleRegionName? {
        let area = request.region.geometryBounds.mapRect.intersection(viewport)
        guard !area.isEmpty, !area.isNull else { return nil }

        let size = request.radius
        let rowCount = 13
        let height = area.height / Double(rowCount)
        var slices: [Slice] = []
        var weight = 0.0, sumX = 0.0, sumY = 0.0
        // The width-weighted scanlines approximate the centroid of the clipped pieces, including holes.
        for row in 0..<rowCount {
            let y = area.minY + (Double(row) + 0.5) * height
            var crossings: [Double] = []
            for ring in rings where ring.bounds.minY <= y && y < ring.bounds.maxY
                && ring.bounds.minX < area.maxX && ring.bounds.maxX > area.minX {
                for (a, b) in zip(ring.points, ring.points.dropFirst()) where (a.y > y) != (b.y > y) {
                    crossings.append(a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y))
                }
            }
            crossings.sort()
            for index in stride(from: 0, to: crossings.count - (crossings.count % 2), by: 2) {
                let west = max(area.minX, crossings[index])
                let east = min(area.maxX, crossings[index + 1])
                guard west < east else { continue }
                let slice = Slice(y: y, west: west, east: east)
                weight += slice.width
                sumX += (slice.midX - area.minX) * slice.width
                sumY += (y - area.minY) * slice.width
                if slice.width > size * 2 { slices.append(slice) }
            }
        }
        guard weight > 0 else { return nil }
        let centroid = MKMapPoint(x: area.minX + sumX / weight, y: area.minY + sumY / weight)

        func fits(_ site: RegionLabelAnchor) -> Bool {
            let footprint = MKMapRect(x: site.point.x - size, y: site.point.y - size,
                                      width: size * 2, height: size * 2)
            return site.fits(radius: size) && viewport.contains(footprint)
                && !exclusions.contains { $0.intersects(footprint) }
        }

        let visibleArea = weight * height
        if let site = anchor(at: centroid), fits(site) {
            return VisibleRegionName(region: request.region, anchor: site, visibleArea: visibleArea)
        }
        // Concave pieces and islands can have a centroid outside the district. Test nearby interior slices.
        var candidates = [request.region.labelAnchor.point]
        for slice in slices {
            let x = min(slice.east - size, max(slice.west + size, centroid.x))
            candidates.append(MKMapPoint(x: x, y: slice.y))
            if abs(x - slice.midX) > size * 0.5 {
                candidates.append(MKMapPoint(x: slice.midX, y: slice.y))
            }
        }
        let interiorViewport = viewport.insetBy(dx: size, dy: size)
        let ordered = candidates.filter { interiorViewport.contains($0) }.sorted { first, second in
            hypot(first.x - centroid.x, first.y - centroid.y) < hypot(second.x - centroid.x, second.y - centroid.y)
        }
        for point in ordered.prefix(17) {
            if let site = anchor(at: point), fits(site) {
                return VisibleRegionName(region: request.region, anchor: site, visibleArea: visibleArea)
            }
        }
        return nil
    }
}

enum BoundaryDataError: Error {
    case missing
    case sqlite(String)
    case malformedGeometry
}

actor BoundaryDatabase {
    static let shared = BoundaryDatabase()
    static let drawingSource = BoundaryDatabase()
    static let nameSource = BoundaryDatabase()
    static let fillSource = BoundaryDatabase()
    static let exportSource = BoundaryDatabase()
    static let centerSource = BoundaryDatabase()

    private var connections: [BoundaryDataset: Connection] = [:]
    private var scopeCache: [(scope: CenterBoundaryScope, outline: RegionInterior)] = []
    private var regions: [AdministrativeRegion]?
    private var searchableTownships: [AdministrativeRegion]?
    private var nameShapes: [String: RegionInterior] = [:]
    private var nameShapeOrder: [String] = []

    func search(_ input: String) throws -> [AdministrativeRegion] {
        let term = Self.normalized(Self.simplified(input))
        guard !term.isEmpty else { return [] }
        if term.count >= 9, term.utf8.allSatisfy({ (48...57).contains($0) }) {
            return try loadCatalog(from: database(.townships), filter: """
                WHERE code IN (SELECT code FROM township_spatial WHERE official_code = ?1)
                """, bind: { bindText(term, to: $0, at: 1) })
        }
        let catalog = try catalog() + townshipsForSearch()
        return catalog.compactMap { region -> (AdministrativeRegion, Int)? in
            let code = region.id.lowercased()
            let name = region.level == .macauParish ? Self.simplified(region.name) : region.name
            if name == term || code == term { return (region, 0) }
            if name.hasPrefix(term) || code.hasPrefix(term) { return (region, 1) }
            if name.contains(term) { return (region, 2) }
            if region.level.usesLocalBoundaries,
               Self.normalized(region.displayedParents + name).replacingOccurrences(of: "·", with: "").contains(term) {
                return (region, 2)
            }
            if region.pinyin.hasPrefix(term) || region.english.hasPrefix(term) {
                return (region, 3)
            }
            return nil
        }
        .sorted { left, right in
            if left.1 != right.1 { return left.1 < right.1 }
            if left.0.level != right.0.level { return left.0.level.rawValue < right.0.level.rawValue }
            return left.0.id < right.0.id
        }
        .prefix(80)
        .map(\.0)
    }

    func drawing(for key: BoundaryDrawingKey) throws -> IndexedBoundaryDrawing {
        var builder = IndexedBoundaryDrawing.Builder()
        if let scope = key.centerScope {
            let lines: [[BoundaryPoint]]
            if key.level == scope.childLevel {
                lines = try database().query("SELECT strokes FROM center_scope WHERE parent=?1 AND child_level=?2",
                                             bind: scope.bind, read: { try decodePaths(blob($0, 0)) }).first ?? []
            } else {
                lines = try scopeOutline(for: scope)
            }
            for line in lines {
                try Task.checkCancellation()
                builder.add(line, inherited: false)
            }
            return builder.build()
        }
        let source = key.localParentOf ?? key.level
        let storedLevel = key.localParentOf == nil ? source.rawValue : -source.rawValue
        let db = try database(BoundaryDataset(level: source))
        let add: (OpaquePointer) throws -> Void = { statement in
            let inherited = sqlite3_column_int(statement, 0) != 0
            for line in try decodePaths(blob(statement, 1)) { builder.add(line, inherited: inherited) }
        }
        if let tile = key.townshipTile {
            try db.scan("""
                SELECT s.inherited, s.path FROM stroke_extent e JOIN stroke s ON s.id = e.id
                WHERE e.west <= ?1 AND e.east >= ?2 AND e.south <= ?3 AND e.north >= ?4
                """, bind: { bindExtent(GeographicBounds(tile.paddedExtent), to: $0) }, read: add)
        } else if key.coast != .none, try db.containsTable("coastal_stroke") {
            try db.scan("SELECT inherited,path FROM coastal_stroke WHERE scope = ?1 AND level = ?2 AND detail = ?3", bind: {
                sqlite3_bind_int($0, 1, Int32(key.coast.rawValue))
                sqlite3_bind_int($0, 2, Int32(key.level.rawValue))
                sqlite3_bind_int($0, 3, Int32(key.detail.rawValue))
            }, read: add)
        } else if key.level != .township {
            try db.scan("SELECT inherited, path FROM stroke WHERE level = ?1 AND detail = ?2", bind: {
                sqlite3_bind_int($0, 1, Int32(storedLevel))
                sqlite3_bind_int($0, 2, Int32(key.detail.rawValue))
            }, read: add)
        }
        try Task.checkCancellation()
        return builder.build()
    }

    func hasNamesake(of region: AdministrativeRegion) throws -> Bool {
        try catalog().contains { $0.id != region.id && $0.name == region.name }
    }

    func region(id: String) throws -> AdministrativeRegion? {
        if BoundaryDataset(regionID: id) == .townships {
            return try loadCatalog(from: database(.townships), filter: "WHERE code = ?1",
                                   bind: { bindText(id, to: $0, at: 1) }).first
        }
        return try catalog().first { $0.id == id }
    }

    func hierarchy(for region: AdministrativeRegion) throws -> (ancestors: [AdministrativeRegion], children: [AdministrativeRegion]) {
        let catalog = try catalog()
        let byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })
        let ancestors: [AdministrativeRegion] = region.parents.components(separatedBy: " · ").compactMap { name in
            let prefix = String(region.id.prefix(6))
            for code in [String(prefix.prefix(2)) + "0000", String(prefix.prefix(4)) + "00", prefix] {
                if let ancestor = byID[code], ancestor.name == name, ancestor.level.rawValue < region.level.rawValue {
                    return ancestor
                }
            }
            return catalog.first { $0.level.rawValue < region.level.rawValue && $0.name == name
                && $0.id.prefix(2) == region.id.prefix(2) }
        }
        let path = region.parents.isEmpty ? region.name : region.parents + " · " + region.name
        let children = catalog.filter { $0.id != region.id && $0.parents == path && $0.id.prefix(2) == region.id.prefix(2) }
            .sorted { $0.id < $1.id }
        if region.level == .county || (region.level == .prefecture && children.isEmpty) {
            let townships = try loadCatalog(from: database(.townships), filter: """
                WHERE code IN (SELECT code FROM township_spatial WHERE parent_code = ?1) ORDER BY code
                """, bind: { bindText(region.id, to: $0, at: 1) })
            return (ancestors, children + townships)
        }
        return (ancestors, children)
    }

    func locationHierarchy(at coordinate: CLLocationCoordinate2D) throws -> [AdministrativeRegion] {
        let point = MKMapPoint(coordinate)
        return try BoundaryLevel.allCases.compactMap { try region(at: point, level: $0) }
    }

    func townshipCoverage() throws -> Set<Int> {
        Set(try database(.townships).query("SELECT id FROM coverage_cell", bind: { _ in }, read: {
            Int(sqlite3_column_int($0, 0))
        }))
    }

    static func townshipCell(at coordinate: CLLocationCoordinate2D) -> Int {
        let x = Int(floor((coordinate.longitude + 180) * 20))
        let y = Int(floor((coordinate.latitude + 90) * 20))
        return y * 7200 + x
    }

    static func coverage(_ cells: Set<Int>, intersects extent: MKMapRect) -> Bool {
        let bounds = GeographicBounds(extent)
        let left = Int(floor((bounds.west + 180) * 20))
        let right = Int(floor((bounds.east + 180) * 20))
        let bottom = Int(floor((bounds.south + 90) * 20))
        let top = Int(floor((bounds.north + 90) * 20))
        guard left <= right, bottom <= top else { return false }
        for y in bottom...top {
            let row = y * 7200
            for x in left...right where cells.contains(row + x) { return true }
        }
        return false
    }

    func names(at level: BoundaryLevel, townshipTile: TownshipTile? = nil) throws -> [AdministrativeRegion] {
        if level == .township {
            guard let townshipTile else { return [] }
            return try townships(in: GeographicBounds(townshipTile.paddedExtent))
        }
        return try catalog().filter { $0.level == level }
    }

    func region(at point: MKMapPoint, level: BoundaryLevel, clipsToCounty: Bool = false) throws -> AdministrativeRegion? {
        let candidates: [AdministrativeRegion]
        if level == .township {
            let coordinate = point.coordinate
            candidates = try townships(in: GeographicBounds(west: coordinate.longitude, east: coordinate.longitude,
                                                             south: coordinate.latitude, north: coordinate.latitude))
        } else {
            candidates = try catalog().filter { $0.level == level && $0.geometryBounds.mapRect.contains(point) }
        }
        for region in candidates {
            try Task.checkCancellation()
            let geometry = try outline(for: region.id, clipsToCounty: clipsToCounty)
            if RegionInterior(geometry).anchor(at: point) != nil { return region }
        }
        return nil
    }

    func region(at point: MKMapPoint, levels: [BoundaryLevel], showsParent: Bool) throws -> AdministrativeRegion? {
        let replaced = BoundaryLevel.replacedRegions(in: levels)
        for level in levels.reversed() {
            if let region = try region(at: point, level: level, clipsToCounty: showsParent), !replaced.contains(region.id) {
                return region
            }
        }
        return showsParent && levels.contains(.township) ? try region(at: point, level: .county) : nil
    }

    func centerScope(at point: MKMapPoint, levels: [BoundaryLevel]) throws -> CenterBoundaryScope? {
        let coordinate = point.coordinate
        for level in levels.reversed() where level.parent != nil {
            let candidates = try database().query("""
                SELECT parent FROM center_scope WHERE child_level=?1
                AND west<=?2 AND east>=?2 AND south<=?3 AND north>=?3 ORDER BY parent_level DESC, parent
                """, bind: {
                    sqlite3_bind_int($0, 1, Int32(level.rawValue))
                    sqlite3_bind_double($0, 2, coordinate.longitude)
                    sqlite3_bind_double($0, 3, coordinate.latitude)
                }, read: { string($0, 0) })
            for id in candidates {
                try Task.checkCancellation()
                let key = CenterBoundaryScope.Key(parentID: id, childLevel: level)
                if let cached = scopeCache.first(where: { $0.scope.key == key }) {
                    if cached.outline.anchor(at: point) != nil { return cached.scope }
                    continue
                }
                guard let parent = try region(id: id) else { continue }
                let outline = try RegionInterior(scopeOutline(for: key))
                let members = try database().query("SELECT code FROM center_scope_child WHERE parent=?1 AND child_level=?2",
                                                   bind: key.bind, read: { string($0, 0) })
                let scope = CenterBoundaryScope(key: key, parent: parent, children: Set(members))
                if scopeCache.count == 12 { scopeCache.removeFirst() }
                scopeCache.append((scope, outline))
                if outline.anchor(at: point) != nil { return scope }
            }
        }
        return nil
    }

    private func scopeOutline(for key: CenterBoundaryScope.Key) throws -> [[BoundaryPoint]] {
        let local = try database().query("""
            SELECT outline FROM center_scope WHERE parent=?1 AND child_level=?2 AND outline IS NOT NULL
            """, bind: key.bind, read: { try decodePaths(blob($0, 0)) }).first
        return try local ?? outline(for: key.parentID)
    }

    func junction(near point: MKMapPoint, selected: AdministrativeRegion, radius: Double,
                  clipsToCounty: Bool) throws -> BoundaryJunction? {
        let metersPerPoint = MKMetersPerMapPointAtLatitude(point.coordinate.latitude)
        let radius = min(radius, 5_000 / metersPerPoint)
        let tolerance = 12 / metersPerPoint
        let extent = MKMapRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
        let reach = extent.insetBy(dx: -radius * 2, dy: -radius * 2)

        func edges(_ outline: [[BoundaryPoint]]) -> [JunctionSegment] {
            outline.flatMap { ring in
                let points = ring.map(\.mapPoint)
                return zip(points, points.dropFirst()).compactMap { start, end in
                    let edge = JunctionSegment(start: start, end: end)
                    return edge.intersects(reach) ? edge : nil
                }
            }
        }

        let outline = try outline(for: selected.id, clipsToCounty: clipsToCounty)
        let localEdges = edges(outline)
        guard localEdges.contains(where: { $0.distance(to: point) <= radius }) else { return nil }
        let catalog: [AdministrativeRegion]
        if selected.level == .township {
            catalog = try townships(in: GeographicBounds(extent))
        } else {
            catalog = try names(at: selected.level).filter { $0.geometryBounds.mapRect.intersects(extent) }
        }
        let interior = RegionInterior(outline)
        var nearest = radius
        var best: BoundaryJunction?
        for neighbor in catalog where neighbor.id != selected.id {
            try Task.checkCancellation()
            let neighborOutline = try self.outline(for: neighbor.id, clipsToCounty: clipsToCounty)
            let neighborEdges = edges(neighborOutline)
            let matches = localEdges.flatMap { edge in
                neighborEdges.compactMap { edge.overlap(with: $0, tolerance: tolerance) }
            }
            let nearby = matches.map { ($0, $0.distance(to: point)) }.filter { $0.1 < nearest }
                .sorted { $0.1 < $1.1 }
            guard !nearby.isEmpty else { continue }
            let neighborInterior = RegionInterior(neighborOutline)
            guard let match = nearby.prefix(12).first(where: {
                $0.0.separates(interior, from: neighborInterior, tolerance: tolerance)
            }) else { continue }
            var builder = IndexedBoundaryDrawing.Builder()
            for edge in matches {
                builder.add(edge.path, inherited: false)
            }
            nearest = match.1
            best = BoundaryJunction(first: selected, second: neighbor, drawing: builder.build())
        }
        return best
    }

    func junctionFills(_ junction: BoundaryJunction, datum: BoundaryDatum, clipsToCounty: Bool) throws -> [RegionFillShape] {
        try junction.regions.enumerated().compactMap { index, region in
            RegionFillShape(rings: try outline(for: region.id, clipsToCounty: clipsToCounty),
                            color: index + 1, datum: datum)
        }
    }

    func fills(at levels: [BoundaryLevel], datum: BoundaryDatum, townshipTile: TownshipTile?,
               clipsToCounty: Bool) throws -> [RegionFillShape] {
        let replaced = BoundaryLevel.replacedRegions(in: levels)
        return try levels.flatMap { level in
            try fills(at: level, datum: datum, townshipTile: level == .township ? townshipTile : nil,
                      clipsToCounty: clipsToCounty, excluding: level.usesLocalBoundaries ? [] : replaced)
        }
    }

    func fills(in scope: CenterBoundaryScope, datum: BoundaryDatum) throws -> [RegionFillShape] {
        let mask = try RegionFillShape(rings: scopeOutline(for: scope.key), color: 0, datum: datum)
        guard let mask else { return [] }
        return try fills(at: scope.key.childLevel, datum: datum, clipsToCounty: true,
                         including: scope.children).compactMap { $0.clipped(to: mask) }
    }

    func fills(at level: BoundaryLevel, datum: BoundaryDatum, townshipTile: TownshipTile? = nil,
               clipsToCounty: Bool = false, excluding: Set<String> = [],
               including: Set<String>? = nil) throws -> [RegionFillShape] {
        if including?.isEmpty == true || (level == .township && townshipTile == nil && including == nil) { return [] }
        let outline = level == .township && !clipsToCounty ? "r.outline" : "COALESCE(f.fallback_outline, r.outline)"
        let spatialFilter = townshipTile == nil ? "" : "AND f.code IN (\(Self.townshipExtentQuery(firstParameter: 2)))"
        let codes = including?.sorted() ?? []
        let memberFilter = codes.isEmpty ? "" : "AND f.code IN (\(Array(repeating: "?", count: codes.count).joined(separator: ",")))"
        let firstMember = townshipTile == nil ? 2 : 6
        return try database(BoundaryDataset(level: level)).query("""
            SELECT f.color, \(outline), f.code
            FROM region_fill AS f
            LEFT JOIN region AS r ON r.code = f.code AND r.level = f.level
            WHERE f.level = ?1 \(spatialFilter) \(memberFilter) ORDER BY f.code
            """, bind: { statement in
                sqlite3_bind_int(statement, 1, Int32(level.rawValue))
                if let townshipTile { bindExtent(GeographicBounds(townshipTile.paddedExtent), to: statement, at: 2) }
                for (index, code) in codes.enumerated() { bindText(code, to: statement, at: Int32(firstMember + index)) }
            },
            read: { statement in
                try Task.checkCancellation()
                guard !excluding.contains(string(statement, 2)) else { return nil }
                return RegionFillShape(rings: try decodePaths(blob(statement, 1)),
                                       color: Int(sqlite3_column_int(statement, 0)), datum: datum)
            }).compactMap { $0 }
    }

    func visibleNames(_ requests: [VisibleNameRequest], viewport: MKMapRect,
                      avoiding exclusions: [MKMapRect]) throws -> [VisibleRegionName] {
        var results: [VisibleRegionName] = []
        for request in requests {
            try Task.checkCancellation()
            let fixed = request.fixedName(in: viewport, avoiding: exclusions)
            let start = request.displayedAnchor
            if let fixed, start.map({ $0.canGlide(to: fixed.anchor, radius: request.radius) }) != false {
                results.append(fixed)
                continue
            }
            let id = request.region.id
            let shapeID = request.clipsToCounty ? id + ":inside-county" : id
            let shape: RegionInterior
            if let cached = nameShapes[shapeID] {
                shape = cached
            } else {
                shape = RegionInterior(try outline(for: id, clipsToCounty: request.clipsToCounty))
                if nameShapeOrder.count >= 105 {
                    nameShapes.removeValue(forKey: nameShapeOrder.removeFirst())
                }
                nameShapes[shapeID] = shape
                nameShapeOrder.append(shapeID)
            }
            if var label = fixed ?? shape.visibleName(for: request, in: viewport, avoiding: exclusions) {
                if let start, viewport.insetBy(dx: request.radius, dy: request.radius).contains(start.point),
                   !start.canGlide(to: label.anchor, radius: request.radius),
                   let path = shape.motionPath(from: start, to: label.anchor, radius: request.radius) {
                    label.waypoints = Array(path.dropLast())
                }
                results.append(label)
            }
        }
        return results
    }

    func outline(for id: String, clipsToCounty: Bool = false) throws -> [[BoundaryPoint]] {
        let dataset = BoundaryDataset(regionID: id)
        let query = dataset == .townships && clipsToCounty
            ? """
                SELECT COALESCE(f.fallback_outline, r.outline) FROM region r
                LEFT JOIN region_fill f ON f.code = r.code AND f.level = r.level WHERE r.code = ?1
                """
            : "SELECT outline FROM region WHERE code = ?1"
        let outlines = try database(dataset).query(query,
                                           bind: { bindText(id, to: $0, at: 1) },
                                           read: { try decodePaths(blob($0, 0)) })
        return outlines.first ?? []
    }

    func focusFill(for id: String, datum: BoundaryDatum) throws -> RegionFillShape? {
        try RegionFillShape(rings: outline(for: id), color: 2, datum: datum)
    }

    func selectedDrawing(for id: String, clipsToCounty: Bool = false,
                         usesLocalCoast: Bool = false) throws -> IndexedBoundaryDrawing {
        if usesLocalCoast {
            let local: BoundaryLevel?
            switch id {
            case "810000": local = .hongKongDistrict
            case "820000": local = .macauParish
            case "710000": local = .taiwanCounty
            default: local = nil
            }
            if let local {
                return try drawing(for: BoundaryDrawingKey.parentKey(for: local, parent: .province, span: 0))
            }
        }
        var builder = IndexedBoundaryDrawing.Builder()
        for line in try outline(for: id, clipsToCounty: clipsToCounty) {
            try Task.checkCancellation()
            builder.add(line, inherited: false)
        }
        return builder.build()
    }

    private func database(_ dataset: BoundaryDataset = .base) throws -> Connection {
        if let connection = connections[dataset] { return connection }
        guard let url = Bundle.main.url(forResource: dataset.rawValue, withExtension: "sqlite") else {
            throw BoundaryDataError.missing
        }
        let opened = try Connection(url: url)
        connections[dataset] = opened
        return opened
    }

    private func catalog() throws -> [AdministrativeRegion] {
        if let regions { return regions }
        var loaded = try loadCatalog(from: database())
        for dataset in [BoundaryDataset.hongKongMacau, .taiwan] {
            loaded += try loadCatalog(from: database(dataset))
        }
        regions = loaded
        return loaded
    }

    private func townshipsForSearch() throws -> [AdministrativeRegion] {
        if let searchableTownships { return searchableTownships }
        let loaded = try loadCatalog(from: database(.townships))
        searchableTownships = loaded
        return loaded
    }

    private func townships(in bounds: GeographicBounds) throws -> [AdministrativeRegion] {
        try loadCatalog(from: database(.townships), filter: "WHERE code IN (\(Self.townshipExtentQuery()))",
                        bind: { bindExtent(bounds, to: $0) })
    }

    private static func townshipExtentQuery(firstParameter first: Int = 1) -> String {
        """
        SELECT s.code FROM township_extent e JOIN township_spatial s ON s.id = e.id
        WHERE e.west <= ?\(first) AND e.east >= ?\(first + 1)
          AND e.south <= ?\(first + 2) AND e.north >= ?\(first + 3)
        """
    }

    private func loadCatalog(from database: Connection, filter: String = "",
                             bind: (OpaquePointer) -> Void = { _ in }) throws -> [AdministrativeRegion] {
        try database.query("""
            SELECT code, level, name, kind, parents, pinyin, english,
                   fit_west, fit_east, fit_south, fit_north, label_x, label_y, label_clearance,
                   west, east, south, north
            FROM region \(filter)
            """, bind: bind, read: { statement -> AdministrativeRegion in
                guard let level = BoundaryLevel(rawValue: Int(sqlite3_column_int(statement, 1))) else {
                    throw BoundaryDataError.malformedGeometry
                }
                let sourceName = string(statement, 2)
                let simplifiedName = level.usesLocalBoundaries ? Self.simplified(sourceName) : sourceName
                // Keep the spelling used by Macau for place names containing 氹.
                let name = level == .macauParish && sourceName.contains("氹")
                    ? simplifiedName.replacingOccurrences(of: "凼", with: "氹") : simplifiedName
                let sourceParents = string(statement, 4)
                let parents = level.usesLocalBoundaries ? Self.simplified(sourceParents) : sourceParents
                let storedPinyin = string(statement, 5)
                let pinyin = (level == .township || level.usesLocalBoundaries) && storedPinyin.isEmpty
                    ? name.applyingTransform(.mandarinToLatin, reverse: false) ?? ""
                    : storedPinyin
                return AdministrativeRegion(
                    id: string(statement, 0), level: level, name: name,
                    kind: string(statement, 3), parents: parents,
                    pinyin: Self.normalized(pinyin), english: Self.normalized(string(statement, 6)),
                    bounds: GeographicBounds(west: sqlite3_column_double(statement, 7),
                                             east: sqlite3_column_double(statement, 8),
                                             south: sqlite3_column_double(statement, 9),
                                             north: sqlite3_column_double(statement, 10)),
                    geometryBounds: GeographicBounds(west: sqlite3_column_double(statement, 14),
                                                     east: sqlite3_column_double(statement, 15),
                                                     south: sqlite3_column_double(statement, 16),
                                                     north: sqlite3_column_double(statement, 17)),
                    labelAnchor: RegionLabelAnchor(
                        point: MKMapPoint(CLLocationCoordinate2D(latitude: sqlite3_column_double(statement, 12),
                                                                 longitude: sqlite3_column_double(statement, 11))),
                        clearance: sqlite3_column_double(statement, 13)
                    )
                )
            })
    }

    private static func simplified(_ text: String) -> String {
        text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .filter { !$0.isWhitespace }
    }
}

private final class Connection {
    private let handle: OpaquePointer

    init(url: URL) throws {
        var handle: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil)
        guard status == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open boundary data"
            sqlite3_close(handle)
            throw BoundaryDataError.sqlite(message)
        }
        self.handle = handle
    }

    deinit { sqlite3_close(handle) }

    func containsTable(_ name: String) throws -> Bool {
        try !query("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?1",
                   bind: { bindText(name, to: $0, at: 1) }, read: { _ in true }).isEmpty
    }

    func query<Row>(_ sql: String, bind: (OpaquePointer) -> Void,
                    read: (OpaquePointer) throws -> Row) throws -> [Row] {
        var rows: [Row] = []
        try scan(sql, bind: bind) { rows.append(try read($0)) }
        return rows
    }

    func scan(_ sql: String, bind: (OpaquePointer) -> Void,
              read: (OpaquePointer) throws -> Void) throws {
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &prepared, nil) == SQLITE_OK, let prepared else {
            throw BoundaryDataError.sqlite(String(cString: sqlite3_errmsg(handle)))
        }
        defer { sqlite3_finalize(prepared) }
        bind(prepared)
        var count = 0
        while true {
            switch sqlite3_step(prepared) {
            case SQLITE_ROW:
                if count.isMultiple(of: 64) { try Task.checkCancellation() }
                try read(prepared)
                count += 1
            case SQLITE_DONE:
                return
            default:
                throw BoundaryDataError.sqlite(String(cString: sqlite3_errmsg(handle)))
            }
        }
    }
}

private func bindText(_ text: String, to statement: OpaquePointer, at column: Int32) {
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    _ = sqlite3_bind_text(statement, column, text, -1, transient)
}

private func bindExtent(_ bounds: GeographicBounds, to statement: OpaquePointer, at column: Int32 = 1) {
    sqlite3_bind_double(statement, column, bounds.east)
    sqlite3_bind_double(statement, column + 1, bounds.west)
    sqlite3_bind_double(statement, column + 2, bounds.north)
    sqlite3_bind_double(statement, column + 3, bounds.south)
}

private func string(_ statement: OpaquePointer, _ column: Int32) -> String {
    sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
}

private func blob(_ statement: OpaquePointer, _ column: Int32) -> Data {
    guard let address = sqlite3_column_blob(statement, column) else { return Data() }
    return Data(bytes: address, count: Int(sqlite3_column_bytes(statement, column)))
}

private func decodePaths(_ data: Data) throws -> [[BoundaryPoint]] {
    var offset = 0

    func unsigned() throws -> Int {
        var value = 0
        for shift in stride(from: 0, to: 35, by: 7) {
            guard offset < data.count else { break }
            let byte = Int(data[offset])
            offset += 1
            value |= (byte & 127) << shift
            if byte < 128 { return value }
        }
        throw BoundaryDataError.malformedGeometry
    }

    func delta() throws -> Int {
        let value = try unsigned()
        return (value >> 1) ^ -(value & 1)
    }

    let lineCount = try unsigned()
    guard lineCount <= data.count else { throw BoundaryDataError.malformedGeometry }
    var paths: [[BoundaryPoint]] = []
    paths.reserveCapacity(lineCount)
    for _ in 0..<lineCount {
        let count = try unsigned()
        guard count <= (data.count - offset) / 2 else { throw BoundaryDataError.malformedGeometry }
        var longitude = 0
        var latitude = 0
        var points: [BoundaryPoint] = []
        points.reserveCapacity(count)
        for _ in 0..<count {
            longitude += try delta()
            latitude += try delta()
            points.append(BoundaryPoint(longitude: Double(longitude) / 1_000_000,
                                        latitude: Double(latitude) / 1_000_000))
        }
        if points.count >= 2 { paths.append(points) }
    }
    return paths
}
