import CoreGraphics
import Foundation
import MapKit

enum BoundaryDetail: Int, CaseIterable, Sendable {
    case overview, regional, street
}

struct TownshipTile: Hashable, Sendable {
    private static let width = MKMapRect.world.width / 256
    private let x: Int
    private let y: Int
    private let wide: Bool

    init(containing point: MKMapPoint, wide: Bool = false) {
        x = Int(floor(point.x / Self.width))
        y = Int(floor(point.y / Self.width))
        self.wide = wide
    }

    var extent: MKMapRect {
        let size = Self.width
        return MKMapRect(x: Double(x) * size, y: Double(y) * size, width: size, height: size)
    }

    var paddedExtent: MKMapRect {
        let margin = Self.width * (wide ? 0.78 : 0.32)
        return extent.insetBy(dx: -margin, dy: -margin)
    }

    var drawingKey: BoundaryDrawingKey {
        BoundaryDrawingKey(level: .township, detail: .street, townshipTile: self)
    }
}

struct BoundaryDrawingKey: Hashable, Sendable {
    enum Coast: Int, Sendable {
        case none, hongKong, macau, both, taiwan

        init(levels: [BoundaryLevel]) {
            if levels.contains(.taiwanCounty) || levels.contains(.taiwanTownship) {
                self = .taiwan
                return
            }
            switch (levels.contains(.hongKongDistrict), levels.contains(.macauParish)) {
            case (true, true): self = .both
            case (true, false): self = .hongKong
            case (false, true): self = .macau
            case (false, false): self = .none
            }
        }
    }

    let level: BoundaryLevel
    let detail: BoundaryDetail
    var localParentOf: BoundaryLevel? = nil
    var townshipTile: TownshipTile? = nil
    var coast: Coast = .none
    var centerScope: CenterBoundaryScope.Key? = nil

    var usesNationalBoundaries: Bool {
        centerScope == nil && localParentOf == nil && !level.usesLocalBoundaries
    }

    static var preloadOrder: [Self] {
        let national = BoundaryDetail.allCases.flatMap { detail in
            [BoundaryLevel.province, .prefecture, .county].map { Self(level: $0, detail: detail) }
        }
        let local = BoundaryDetail.allCases.flatMap { detail in
            [Self(level: .province, detail: detail, localParentOf: .taiwanCounty),
             Self(level: .taiwanCounty, detail: detail), Self(level: .taiwanTownship, detail: detail)]
        }
        let coasts = [Coast.hongKong, .macau, .both].flatMap { coast in
            [BoundaryLevel.province, .prefecture, .county].map { Self(level: $0, detail: .street, coast: coast) }
        }
        return Array(national.prefix(3))
            + [BoundaryLevel.hongKongDistrict, .macauParish].flatMap { level in
                [Self(level: level, detail: .street), parentKey(for: level, parent: .province, span: 0)]
            }
            + coasts + national.dropFirst(3) + local
    }

    static func parentKey(for level: BoundaryLevel, parent: BoundaryLevel, span: Double) -> Self {
        if level == .taiwanCounty {
            return Self(level: parent, detail: level.detail(at: span), localParentOf: level)
        }
        if level == .hongKongDistrict || level == .macauParish {
            return Self(level: parent, detail: .street, localParentOf: level)
        }
        return Self(level: parent, detail: parent.detail(at: span))
    }

    func withCoast(_ coast: Coast) -> Self {
        guard coast != .none, localParentOf == nil,
              level == .province || level == .prefecture || level == .county else { return self }
        return Self(level: level, detail: coast == .taiwan ? detail : .street, coast: coast)
    }
}

enum LowerBoundaryStyle: String, CaseIterable, Sendable {
    case dots, shortDash

    var title: String { self == .dots ? "点线" : "短虚线" }
    var dashLength: CGFloat { self == .dots ? 0.75 : 4.5 }
}

/// Scale the *composited* overlay, so the many short segments in an island
/// group cannot accumulate to an opaque blot. Use the projected country fit
/// as well as point density for phone, tablet and resizable desktop windows.
struct BoundaryOverview {
    let widthFactor: CGFloat
    let opacity: CGFloat
    let fillLimit: CGFloat

    init(transform: CGAffineTransform, size: CGSize, plan: BoundaryRenderPlan) {
        let extent = BoundaryZoom.nationalExtent
        let scale = hypot(transform.a, transform.b)
        let fit = max(extent.width / max(1, size.width), extent.height / max(1, size.height)) * scale
        let density = MKMetersPerMapPointAtLatitude(34) / max(0.0000001, scale)
        let t = min(1, max(0, (2.5 - fit) / 1.3, (density - 2_000) / 5_000))
        let broad = t * t * (3 - 2 * t)
        let detailed = plan.layers.contains { $0.key.level != .province }
        widthFactor = 1 - broad * (detailed ? 0.77 : 0.71)
        opacity = 1 - broad * (plan.highContrast ? 0.32 : (detailed ? 0.55 : 0.46))
        fillLimit = 1 - broad * 0.83
    }
}

struct BoundaryRenderPlan: Equatable, Sendable {
    struct Layer: Equatable, Sendable {
        let key: BoundaryDrawingKey
        var parentKey: BoundaryDrawingKey? = nil
        var omitsInheritedLines: Bool { parentKey != nil }
    }

    var layers: [Layer] = []
    var bold = false
    var highContrast = false
    var lowerStyle: LowerBoundaryStyle = .shortDash
    var showsSelection = true

    init() {}

    init(scope: CenterBoundaryScope, bold: Bool, lowerStyle: LowerBoundaryStyle, highContrast: Bool) {
        self.bold = bold
        self.lowerStyle = lowerStyle
        self.highContrast = highContrast
        let parent = BoundaryDrawingKey(level: scope.parent.level, detail: .street, centerScope: scope.key)
        let children = BoundaryDrawingKey(level: scope.key.childLevel, detail: .street, centerScope: scope.key)
        layers = scope.children.isEmpty ? [Layer(key: parent)] : [Layer(key: children, parentKey: parent), Layer(key: parent)]
    }

    init(levels: [BoundaryLevel], span: Double, showsParent: Bool, bold: Bool, lowerStyle: LowerBoundaryStyle = .shortDash,
         highContrast: Bool = false, townshipTile: TownshipTile? = nil) {
        self.bold = bold
        self.highContrast = highContrast
        self.lowerStyle = lowerStyle
        let coast = BoundaryDrawingKey.Coast(levels: levels)
        var parents: [BoundaryDrawingKey] = []
        for level in levels {
            let parent = (showsParent ? level.parent : nil).map {
                BoundaryDrawingKey.parentKey(for: level, parent: $0, span: span).withCoast(coast)
            }
            if let parent, !parents.contains(parent) { parents.append(parent) }
            let key = BoundaryDrawingKey(level: level, detail: level.detail(at: span),
                                         townshipTile: level == .township ? townshipTile : nil).withCoast(coast)
            layers.append(Layer(key: key, parentKey: parent))
        }
        for parent in parents {
            layers.removeAll { $0.key == parent }
            layers.append(Layer(key: parent))
        }
    }

    private var usesLocalBoundaries: Bool { layers.contains { $0.key.level.usesLocalBoundaries } }

    func legendLayers(visibleLineLevels: Set<BoundaryLevel>) -> [Layer] {
        let showsLocal = usesLocalBoundaries
        var seen = Set<BoundaryLevel>()
        return layers.reversed().filter { layer in
            let key = layer.key
            return (!showsLocal || key.centerScope != nil || visibleLineLevels.contains(key.level))
                && seen.insert(key.level).inserted
        }
    }

    func visibleLineLevels(in viewport: MKMapRect,
                              index: (BoundaryDrawingKey) -> BoundarySegmentIndex?) -> Set<BoundaryLevel> {
        guard usesLocalBoundaries else { return [] }
        var nearby = Set<BoundaryLevel>()
        for layer in layers {
            let hidesParentEdges = layer.parentKey.flatMap(index) != nil
            if index(layer.key)?.intersects(viewport, omitsInheritedLines: hidesParentEdges) == true {
                nearby.insert(layer.key.level)
            }
        }
        return nearby
    }
}

struct BoundarySegment: Sendable {
    // Signed grid coordinates keep sub-metre precision without large Float map coordinates.
    static let unitsPerMapPoint = 4.0
    let start: SIMD2<Int32>
    let end: SIMD2<Int32>
    let distanceAlongLine: Float

    static func gridPoint(_ point: MKMapPoint) -> SIMD2<Int32> {
        func coordinate(_ value: Double) -> Int32 {
            Int32((value * unitsPerMapPoint).rounded().clamped(to: Double(Int32.min)...Double(Int32.max)))
        }
        return SIMD2(coordinate(point.x), coordinate(point.y))
    }

    static func mapPoint(_ point: SIMD2<Int32>) -> CGPoint {
        CGPoint(x: Double(point.x) / unitsPerMapPoint, y: Double(point.y) / unitsPerMapPoint)
    }
}

private extension Double {
    func clamped(to limits: ClosedRange<Double>) -> Double {
        min(limits.upperBound, max(limits.lowerBound, self))
    }
}

struct BoundarySegmentIndex: Sendable {
    fileprivate indirect enum Node: Sendable {
        case leaf(MKMapRect, Range<Int>)
        case branch(MKMapRect, Range<Int>, Node, Node)

        func intersects(_ viewport: MKMapRect) -> Bool {
            switch self {
            case .leaf(let bounds, _): bounds.intersects(viewport)
            case .branch(let bounds, _, let left, let right):
                bounds.intersects(viewport) && (left.intersects(viewport) || right.intersects(viewport))
            }
        }

        func collect(in viewport: MKMapRect, into ranges: inout [Range<Int>]) {
            let tileBounds: MKMapRect
            let range: Range<Int>
            switch self {
            case .leaf(let bounds, let indices), .branch(let bounds, let indices, _, _):
                tileBounds = bounds
                range = indices
            }
            guard tileBounds.intersects(viewport) else { return }
            if case .branch(_, _, let left, let right) = self, !viewport.contains(tileBounds) {
                left.collect(in: viewport, into: &ranges)
                right.collect(in: viewport, into: &ranges)
            } else if let previous = ranges.last, previous.upperBound == range.lowerBound {
                ranges[ranges.count - 1] = previous.lowerBound..<range.upperBound
            } else {
                ranges.append(range)
            }
        }
    }

    fileprivate let local: Node?
    fileprivate let inherited: Node?

    func intersects(_ viewport: MKMapRect, omitsInheritedLines: Bool) -> Bool {
        local?.intersects(viewport) == true || (!omitsInheritedLines && inherited?.intersects(viewport) == true)
    }

    func ranges(in viewport: MKMapRect, omitsInheritedLines: Bool) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        local?.collect(in: viewport, into: &ranges)
        if !omitsInheritedLines { inherited?.collect(in: viewport, into: &ranges) }
        return ranges
    }
}

struct IndexedBoundaryDrawing: Sendable {
    let index: BoundarySegmentIndex
    let segments: [BoundarySegment]

    struct Builder {
        private struct Cell: Hashable {
            let x: Int
            let y: Int
        }

        private struct Tile {
            var bounds: MKMapRect
            var segments: [BoundarySegment] = []
        }

        private var local: [Cell: Tile] = [:]
        private var inherited: [Cell: Tile] = [:]

        mutating func add(_ line: [BoundaryPoint], inherited: Bool) {
            guard let first = line.first?.mapPoint, line.count >= 2 else { return }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            var previous = first
            var from = BoundarySegment.gridPoint(first)
            var distance = 0.0
            var segments: [BoundarySegment] = []
            segments.reserveCapacity(line.count - 1)
            for point in line.dropFirst() {
                let next = point.mapPoint
                let to = BoundarySegment.gridPoint(next)
                if from != to {
                    segments.append(BoundarySegment(start: from, end: to, distanceAlongLine: Float(distance)))
                }
                distance += hypot(next.x - previous.x, next.y - previous.y)
                from = to
                previous = next
                minX = min(minX, next.x)
                maxX = max(maxX, next.x)
                minY = min(minY, next.y)
                maxY = max(maxY, next.y)
            }
            guard !segments.isEmpty else { return }
            let bounds = MKMapRect(x: minX - 1, y: minY - 1, width: maxX - minX + 2, height: maxY - minY + 2)
            let cell = Cell(x: Int(bounds.midX / 196_608), y: Int(bounds.midY / 196_608))
            if inherited {
                Self.add(segments, to: &self.inherited, cell: cell, bounds: bounds)
            } else {
                Self.add(segments, to: &local, cell: cell, bounds: bounds)
            }
        }

        private static func add(_ segments: [BoundarySegment], to tiles: inout [Cell: Tile], cell: Cell, bounds: MKMapRect) {
            let combined = tiles[cell]?.bounds.union(bounds) ?? bounds
            tiles[cell, default: Tile(bounds: bounds)].bounds = combined
            tiles[cell, default: Tile(bounds: bounds)].segments.append(contentsOf: segments)
        }

        func build() -> IndexedBoundaryDrawing {
            var segments: [BoundarySegment] = []
            segments.reserveCapacity(local.values.reduce(0) { $0 + $1.segments.count }
                                     + inherited.values.reduce(0) { $0 + $1.segments.count })
            let localNode = Self.build(Array(local.values), segments: &segments)
            let inheritedNode = Self.build(Array(inherited.values), segments: &segments)
            return IndexedBoundaryDrawing(index: BoundarySegmentIndex(local: localNode, inherited: inheritedNode),
                                          segments: segments)
        }

        private static func build(_ tiles: [Tile], segments: inout [BoundarySegment]) -> BoundarySegmentIndex.Node? {
            guard var bounds = tiles.first?.bounds else { return nil }
            let start = segments.count
            if tiles.count == 1 {
                segments.append(contentsOf: tiles[0].segments)
                return .leaf(bounds, start..<segments.count)
            }

            for tile in tiles.dropFirst() { bounds = bounds.union(tile.bounds) }
            let splitX = bounds.width >= bounds.height
            let ordered = tiles.sorted { splitX ? $0.bounds.midX < $1.bounds.midX : $0.bounds.midY < $1.bounds.midY }
            let split = ordered.count / 2
            guard let left = build(Array(ordered[..<split]), segments: &segments),
                  let right = build(Array(ordered[split...]), segments: &segments) else { return nil }
            return .branch(bounds, start..<segments.count, left, right)
        }
    }
}

extension BoundaryLevel {
    var strokeColor: CGColor {
        switch self {
        case .province: CGColor(red: 0.32, green: 0.20, blue: 0.62, alpha: 1)
        case .prefecture, .taiwanCounty: CGColor(red: 0.02, green: 0.41, blue: 0.36, alpha: 1)
        case .county, .hongKongDistrict, .macauParish: CGColor(red: 0.11, green: 0.33, blue: 0.71, alpha: 1)
        case .township, .taiwanTownship: CGColor(red: 0.59, green: 0.24, blue: 0.05, alpha: 1)
        }
    }

    func strokeColor(highContrast: Bool) -> CGColor {
        guard highContrast else { return strokeColor }
        switch self {
        case .province: return CGColor(red: 0.40, green: 0.12, blue: 0.77, alpha: 1)
        case .prefecture, .taiwanCounty: return CGColor(red: 0.02, green: 0.29, blue: 0.22, alpha: 1)
        case .county, .hongKongDistrict, .macauParish: return CGColor(red: 0.05, green: 0.24, blue: 0.64, alpha: 1)
        case .township, .taiwanTownship: return CGColor(red: 0.53, green: 0.19, blue: 0.03, alpha: 1)
        }
    }

    func halo(for width: CGFloat, dotted: Bool, highContrast: Bool) -> (width: CGFloat, color: CGColor) {
        (width + (highContrast ? (dotted ? 1.45 : 2.6) : (dotted ? 0.95 : 1.45)),
         CGColor(gray: 1, alpha: highContrast ? 1 : (dotted ? 0.74 : 0.88)))
    }

    func strokeWidth(dotted: Bool, bold: Bool) -> CGFloat {
        let width: CGFloat
        switch self {
        case .province: width = 4.0
        case .prefecture, .taiwanCounty: width = dotted ? 2.95 : 3.2
        case .county, .hongKongDistrict, .macauParish: width = dotted ? 2.55 : 2.0
        case .township, .taiwanTownship: width = dotted ? 1.85 : 1.65
        }
        return width * (bold ? 1.32 : 1)
    }
}
