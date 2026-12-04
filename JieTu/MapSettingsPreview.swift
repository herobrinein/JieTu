import SwiftUI

struct MapSettingsPreview: View {
    let height: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    private var preferences = MapPreferences()
    @State private var zoom = BoundaryLevel.township
    @State private var temporaryNames: NameDensity?

    init(height: CGFloat) { self.height = height }

    private var closestLevel: BoundaryLevel { preferences.showsTownships ? .township : .county }

    private var level: BoundaryLevel? {
        switch preferences.activeLayer {
        case .automatic: zoom.rawValue <= closestLevel.rawValue ? zoom : closestLevel
        case .province: .province
        case .prefecture: .prefecture
        case .county: .county
        case .township: .township
        case .off: nil
        }
    }

    private var names: NameDensity? {
        preferences.alwaysShowNames ? preferences.nameDensity : temporaryNames
    }

    var body: some View {
        let scene = PreviewMap(
            level: level, showsParent: preferences.showsParent, focuses: preferences.limitsToCenterParent,
            bold: preferences.bold, highContrast: preferences.highContrast, lowerStyle: preferences.lowerStyle,
            opacity: preferences.showsFill ? 1 - min(1, max(0, preferences.fillTransparency)) : 0,
            names: names, alignsForAmap: preferences.alignsForAmap,
            theme: .init(style: preferences.basemap, dark: colorScheme == .dark)
        )
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("地图预览").font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                Text(level?.title ?? "已隐藏界线")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                if preferences.activeLayer == .automatic {
                    HStack(spacing: 0) {
                        zoomButton("缩小预览", symbol: "minus", offset: -1, allowed: level != .province)
                        zoomButton("放大预览", symbol: "plus", offset: 1, allowed: level != closestLevel)
                    }
                    .background(.quaternary, in: .capsule)
                }
            }
            .frame(minHeight: 33)
            Canvas { context, size in scene.draw(in: context, size: size) }
                .frame(height: height)
                .clipShape(.rect(cornerRadius: 15))
                .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.09)) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("模拟地图")
                .accessibilityValue(scene.description)
                .accessibilityIdentifier("settings-map-preview")
        }
        .onChange(of: preferences.nameDensity) { _, density in
            if !preferences.alwaysShowNames { temporaryNames = density }
        }
        .onChange(of: preferences.alwaysShowNames) { _, _ in temporaryNames = nil }
        .task(id: temporaryNames) {
            guard temporaryNames != nil else { return }
            do {
                try await Task.sleep(for: .seconds(3))
                temporaryNames = nil
            } catch {}
        }
    }

    private func zoomButton(_ title: String, symbol: String, offset: Int, allowed: Bool) -> some View {
        Button {
            if let level, let next = BoundaryLevel(rawValue: level.rawValue + offset) { zoom = next }
        } label: {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .frame(width: 38, height: 33)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(allowed ? Color.primary : Color.secondary.opacity(0.45))
        .disabled(!allowed)
        .accessibilityLabel(title)
    }
}

private struct PreviewMap {
    let level: BoundaryLevel?
    let showsParent: Bool
    let focuses: Bool
    let bold: Bool
    let highContrast: Bool
    let lowerStyle: LowerBoundaryStyle
    let opacity: Double
    let names: NameDensity?
    let alignsForAmap: Bool
    let theme: Theme

    private var parent: BoundaryLevel? { showsParent ? level?.parent : nil }

    var description: String {
        let basemap = theme.style.title + "底图"
        guard let level else { return basemap + "，界线已隐藏" }
        var details = [basemap, level.legend]
        if let parent { details += [parent.legend + "实线", lowerStyle.title] }
        if focuses && parent != nil { details.append("中心聚焦模式") }
        if bold { details.append("加粗界线") }
        if highContrast { details.append("高对比度") }
        if opacity > 0 { details.append("区划着色，透明度" + (1 - opacity).formatted(.percent.precision(.fractionLength(0)))) }
        if let names { details.append(names.title + "区划名") }
        if !alignsForAmap { details.append("界线坐标未校正") }
        return details.joined(separator: "，")
    }

    func draw(in context: GraphicsContext, size: CGSize) {
        let grid = Grid(size: size)
        drawBasemap(in: context, grid: grid)
        guard let level else { return }
        let step = Grid.step(for: level)
        let parentStep = parent.map(Grid.step(for:))
        let focusedCell = focuses ? parentStep.flatMap { grid.cells(step: $0).first { grid.polygon($0).contains(grid.center) } } : nil
        let extent = focusedCell ?? Grid.extent
        let cells = grid.cells(step: step, inside: extent)
        var overlays = context
        if !alignsForAmap { overlays.translateBy(x: 4.5, y: 5.5) }
        if opacity > 0 {
            for cell in cells {
                let color = (cell.column / step.columns + 2 * (cell.row / step.rows)) % 4
                let tint = Color(cgColor: RegionFillShape.paletteColor(for: color)).opacity(opacity)
                overlays.fill(grid.polygon(cell), with: .color(tint))
            }
        }
        let children = grid.boundaries(in: extent, step: step, omitting: parentStep)
        stroke(children, level: level, lower: parent != nil, in: overlays)
        if let parent, let parentStep {
            let upper = focusedCell.map(grid.polygon) ?? grid.boundaries(in: Grid.extent, step: parentStep)
            stroke(upper, level: parent, lower: false, in: overlays)
        }
        if let names {
            drawNames(level: level, density: names, cells: cells, step: step, in: overlays, grid: grid)
        }
        if focusedCell != nil, let parent {
            let aim = Path(ellipseIn: CGRect(x: grid.center.x - 4, y: grid.center.y - 4, width: 8, height: 8))
            context.fill(aim, with: .color(.white))
            context.stroke(aim, with: .color(Color(cgColor: parent.strokeColor(highContrast: highContrast))), lineWidth: 1.8)
        }
    }

    private func stroke(_ path: Path, level: BoundaryLevel, lower: Bool, in context: GraphicsContext) {
        let width = level.strokeWidth(dotted: lower, bold: bold || highContrast)
        let halo = level.halo(for: width, dotted: lower, highContrast: highContrast)
        let dash = lower ? [lowerStyle.dashLength, width + 2] : []
        context.stroke(path, with: .color(Color(cgColor: halo.color)),
                       style: StrokeStyle(lineWidth: halo.width, lineCap: .round, lineJoin: .round, dash: dash))
        context.stroke(path, with: .color(Color(cgColor: level.strokeColor(highContrast: highContrast))),
                       style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
    }

    private func drawBasemap(in context: GraphicsContext, grid: Grid) {
        let size = grid.size
        func path(_ coordinates: [(Double, Double)], closed: Bool = false) -> Path {
            grid.path(coordinates.map { grid.point($0.0, $0.1) }, closed: closed)
        }

        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(theme.land))
        let parks: [[(Double, Double)]] = [
            [(-0.03, 0.0), (0.19, -0.04), (0.25, 0.14), (0.18, 0.38), (0.05, 0.44), (-0.03, 0.65)],
            [(0.62, 0.03), (0.79, -0.05), (0.93, 0.17), (0.8, 0.31), (0.72, 0.25)],
            [(0.68, 0.94), (0.76, 0.63), (0.95, 0.64), (1.04, 0.79), (1.02, 1.01), (0.71, 1.04)],
            [(0.18, 0.85), (0.29, 0.71), (0.39, 0.78), (0.41, 1.03), (0.22, 1.03)]
        ]
        for park in parks {
            let area = path(park, closed: true)
            context.fill(area, with: .color(theme.park))
            context.stroke(area, with: .color(theme.road.opacity(0.25)), lineWidth: 0.8)
        }
        for index in 0..<14 {
            let x = Double(index) * 0.081
            let street = path([(x - 0.13, 0), (x - 0.045, 0.22), (x, 0.55), (x + 0.09, 1)])
            context.stroke(street, with: .color(theme.road), lineWidth: 0.9)
        }
        for index in 1...7 {
            let y = Double(index) / 8
            let street = path([(0, y + 0.12), (0.34, y + 0.01), (0.62, y - 0.07), (1, y + 0.02)])
            context.stroke(street, with: .color(theme.road), lineWidth: 0.9)
        }
        let river = grid.path((0...8).map { grid.vertex(column: $0, row: 2) })
        context.stroke(river, with: .color(theme.water), style: StrokeStyle(lineWidth: 13, lineJoin: .round))
        context.stroke(river, with: .color(.white.opacity(0.2)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
        let avenue = path([(0.01, 0.83), (0.27, 0.66), (0.39, 0.36), (0.63, 0.31), (0.81, 0.44), (1.01, 0.39)])
        context.stroke(avenue, with: .color(theme.avenue), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
    }

    private func drawNames(level: BoundaryLevel, density: NameDensity, cells: [Grid.Cell], step: Grid.Step,
                           in context: GraphicsContext, grid: Grid) {
        let labels: [String]
        switch level {
        case .province: labels = ["云川省", "临海省"]
        case .prefecture: labels = ["青山市", "江湾市", "东港市", "新林市"]
        case .county: labels = ["云麓区", "青山区", "银桥区", "江湾区", "河川区", "南坪区", "东港区", "新林区"]
        default: labels = ["云麓镇", "书院街道", "湖东镇", "青山街道", "银桥镇", "江湾街道", "南坪镇", "新林街道"]
        }
        let limit = density == .sparse ? 2 : density == .standard ? 4 : 8
        let screen = CGRect(origin: .zero, size: grid.size).insetBy(dx: 5, dy: 5)
        var candidates: [(name: String, label: GraphicsContext.ResolvedText, point: CGPoint, box: CGRect)] = []
        for cell in cells {
            let point = grid.anchor(in: cell)
            let column = cell.column / step.columns
            let row = cell.row / step.rows
            let columns = level == .township ? 3 : 8 / step.columns
            let name = labels[(column + row * columns) % labels.count]
            let label = context.resolve(Text(name).font(.system(size: level == .township ? 8.5 : 10, weight: .semibold)).foregroundStyle(.white))
            let measured = label.measure(in: grid.size)
            let box = CGRect(x: point.x - measured.width / 2 - 4, y: point.y - measured.height / 2 - 1.5,
                             width: measured.width + 8, height: measured.height + 3)
            if screen.contains(box) { candidates.append((name, label, point, box)) }
        }

        func distance(_ first: CGPoint, _ second: CGPoint) -> Double {
            hypot((first.x - second.x) / grid.size.width, (first.y - second.y) / grid.size.height)
        }

        var placed: [CGPoint] = []
        // Keep the same first labels as density increases, then fill the widest gaps.
        func spacing(at point: CGPoint) -> Double {
            placed.map { distance($0, point) }.min() ?? -distance(grid.point(0.34, 0.29), point)
        }
        while placed.count < limit,
              let index = candidates.indices.max(by: { spacing(at: candidates[$0].point) < spacing(at: candidates[$1].point) }) {
            let candidate = candidates.remove(at: index)
            let badge = Path(roundedRect: candidate.box, cornerRadius: candidate.box.height / 2)
            context.fill(badge, with: .color(highContrast ? .black : Color(red: 0.06, green: 0.20, blue: 0.33)))
            context.stroke(badge, with: .color(.white), lineWidth: highContrast ? 1.5 : 0.75)
            context.draw(candidate.label, at: candidate.point)
            placed.append(candidate.point)
            let margin = candidate.box.insetBy(dx: -2, dy: -2)
            candidates.removeAll { $0.name == candidate.name || $0.box.intersects(margin) }
        }
    }

    struct Theme {
        let style: BasemapStyle
        let land: Color
        let park: Color
        let road: Color
        let water: Color
        let avenue: Color

        init(style: BasemapStyle, dark: Bool) {
            self.style = style
            let colors: (UInt32, UInt32, UInt32, UInt32, UInt32)
            switch (style, dark) {
            case (.standard, false): colors = (0xeeeade, 0xcadfba, 0xfffcf6, 0x9ed7e5, 0xffffff)
            case (.standard, true): colors = (0x303b38, 0x3f5842, 0x59605b, 0x366a81, 0x8d8773)
            case (.muted, false): colors = (0xe9ebeb, 0xdce2dd, 0xf8f9f8, 0xcbdce4, 0xffffff)
            case (.muted, true): colors = (0x34393d, 0x424a49, 0x535a5e, 0x394f62, 0x747b81)
            case (.satellite, _): colors = (0x293c2b, 0x416149, 0x6a7058, 0x254c63, 0xae9e73)
            }
            func color(_ rgb: UInt32) -> Color {
                Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
            }
            (land, park, road, water, avenue) = (color(colors.0), color(colors.1), color(colors.2), color(colors.3), color(colors.4))
        }
    }

    private struct Grid {
        struct Step { let columns: Int; let rows: Int }
        struct Cell { let column: Int; let row: Int; let width: Int; let height: Int }

        let size: CGSize
        static let extent = Cell(column: 0, row: 0, width: 8, height: 4)
        private static let columns = [-0.06, 0.11, 0.25, 0.41, 0.58, 0.69, 0.81, 0.93, 1.06]
        private static let rows = [-0.05, 0.21, 0.53, 0.78, 1.05]
        var center: CGPoint { point(0.50, 0.50) }

        static func step(for level: BoundaryLevel) -> Step {
            switch level {
            case .province: Step(columns: 4, rows: 4)
            case .prefecture: Step(columns: 4, rows: 2)
            case .county: Step(columns: 2, rows: 2)
            default: Step(columns: 1, rows: 1)
            }
        }

        func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }

        func vertex(column: Int, row: Int) -> CGPoint {
            let x = Self.columns[column] + Double((column * 7 + row * 3) % 5 - 2) * 0.013
            let y = Self.rows[row] + Double((column * 3 + row * 7) % 5 - 2) * 0.024
            return point(x, y)
        }

        func cells(step: Step, inside area: Cell = Self.extent) -> [Cell] {
            stride(from: area.row, to: area.row + area.height, by: step.rows).flatMap { row in
                stride(from: area.column, to: area.column + area.width, by: step.columns).map { column in
                    Cell(column: column, row: row, width: step.columns, height: step.rows)
                }
            }
        }

        func path(_ points: [CGPoint], closed: Bool = false) -> Path {
            Path { path in
                path.addLines(points)
                if closed { path.closeSubpath() }
            }
        }

        func polygon(_ cell: Cell) -> Path {
            let endColumn = cell.column + cell.width
            let endRow = cell.row + cell.height
            let top = (cell.column..<endColumn).map { vertex(column: $0, row: cell.row) }
            let right = (cell.row..<endRow).map { vertex(column: endColumn, row: $0) }
            let bottom = ((cell.column + 1)...endColumn).reversed().map { vertex(column: $0, row: endRow) }
            let left = ((cell.row + 1)...endRow).reversed().map { vertex(column: cell.column, row: $0) }
            return path(top + right + bottom + left, closed: true)
        }

        func boundaries(in cell: Cell, step: Step, omitting parent: Step? = nil) -> Path {
            var result = Path()
            for column in stride(from: cell.column + step.columns, to: cell.column + cell.width, by: step.columns) {
                if let parent, column.isMultiple(of: parent.columns) { continue }
                result.addLines((cell.row...(cell.row + cell.height)).map { vertex(column: column, row: $0) })
            }
            for row in stride(from: cell.row + step.rows, to: cell.row + cell.height, by: step.rows) {
                if let parent, row.isMultiple(of: parent.rows) { continue }
                result.addLines((cell.column...(cell.column + cell.width)).map { vertex(column: $0, row: row) })
            }
            return result
        }

        func anchor(in cell: Cell) -> CGPoint {
            let a = vertex(column: cell.column, row: cell.row)
            let b = vertex(column: cell.column + cell.width, row: cell.row + cell.height)
            return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
    }
}
