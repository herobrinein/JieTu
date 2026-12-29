#!/usr/bin/env python3
"""Build the app's boundary database from CTAmap 2026 province/prefecture/county GeoPackages."""

import itertools
import math
import sqlite3
import struct
from collections import defaultdict
from pathlib import Path

from shapely.geometry import LineString

SCALE = 1_000_000
MASK = (1 << 32) - 1
LEVELS = ("province", "prefecture", "county")
TOLERANCES = ((8_500, 2_500, 28), (3_500, 650, 28), (2_000, 180, 28))
FINE_TOLERANCE = 28


def point(x, y):
    return (round(x * SCALE) << 32) | (round(y * SCALE) & MASK)


def xy(value):
    return value >> 32, value & MASK


def polygons(blob):
    if blob[:2] != b"GP":
        raise ValueError("Expected GeoPackage geometry")
    envelope_sizes = {0: 0, 1: 32, 2: 48, 3: 48, 4: 64}
    offset = 8 + envelope_sizes[(blob[3] >> 1) & 7]

    def header(expected_type):
        nonlocal offset
        endian = "<" if blob[offset] else ">"
        kind, count = struct.unpack_from(endian + "II", blob, offset + 1)
        if kind != expected_type:
            raise ValueError(f"Unexpected WKB type {kind}")
        offset += 9
        return endian, count

    _, polygon_count = header(6)
    for _ in range(polygon_count):
        endian, ring_count = header(3)
        rings = []
        for _ in range(ring_count):
            count, = struct.unpack_from(endian + "I", blob, offset)
            offset += 4
            coordinates = struct.iter_unpack(endian + "dd", memoryview(blob)[offset:offset + 16 * count])
            offset += count * 16
            ring = [key for key, _ in itertools.groupby(point(x, y) for x, y in coordinates)]
            if len(ring) >= 4 and ring[0] == ring[-1]:
                rings.append(ring)
        if rings:
            yield rings


def bounds(points):
    coordinates = list(map(xy, points))
    west, east = min(x for x, _ in coordinates), max(x for x, _ in coordinates)
    south, north = min(y for _, y in coordinates), max(y for _, y in coordinates)
    return west, east, south, north


def simplify(path, tolerance):
    if len(path) <= 2:
        return path
    coords = list(map(xy, path))
    keep = {0, len(path) - 1}
    stack = [(0, len(path) - 1)]
    limit = tolerance * tolerance
    while stack:
        first, last = stack.pop()
        x, y = coords[first]
        dx, dy = coords[last][0] - x, coords[last][1] - y
        length = dx * dx + dy * dy
        best, pivot = limit, None
        for index in range(first + 1, last):
            px, py = coords[index][0] - x, coords[index][1] - y
            projection = max(0, min(length, px * dx + py * dy)) / length if length else 0
            distance = (px - dx * projection) ** 2 + (py - dy * projection) ** 2
            if distance > best:
                best, pivot = distance, index
        if pivot is not None:
            keep.add(pivot)
            stack.extend(((first, pivot), (pivot, last)))
    # Never turn a small island into an open segment or an empty polygon.
    if path[0] == path[-1] and len(path) >= 4 and len(keep) < 4:
        return path if tolerance <= FINE_TOLERANCE else simplify(path, FINE_TOLERANCE)
    return [path[index] for index in sorted(keep)]


def simplify_shared(path, tolerance, protected):
    """Both banks of an administrative edge must retain the same nodes."""
    if not protected or protected.isdisjoint(path):
        return simplify(path, tolerance)
    indices = [0] + [i for i in range(1, len(path)-1) if path[i] in protected] + [len(path)-1]
    result = [path[0]]
    for i, j in zip(indices, indices[1:]):
        result.extend(simplify(path[i:j+1], tolerance)[1:])
    if path[0] == path[-1] and len(result) < 4:
        return path
    return result


def unsigned_varint(value, output):
    while value >= 128:
        output.append((value & 127) | 128)
        value >>= 7
    output.append(value)


def encode(paths):
    result = bytearray()
    unsigned_varint(len(paths), result)
    for path in paths:
        unsigned_varint(len(path), result)
        previous_x = previous_y = 0
        for key in path:
            x, y = xy(key)
            for delta in (x - previous_x, y - previous_y):
                unsigned_varint((delta << 1) ^ (delta >> 31), result)
            previous_x, previous_y = x, y
    return result


def add_edge(graph, start, end):
    graph[start].add(end)
    graph[end].add(start)


def chains(graph):
    # Break at junctions before simplification so adjacent borders meet at the same vertex.
    junctions = {node for node, neighbors in graph.items() if len(neighbors) != 2}

    def follow(start, end):
        path = [start]
        graph[start].remove(end)
        graph[end].remove(start)
        while end not in junctions and graph[end]:
            path.append(end)
            next_node = graph[end].pop()
            graph[next_node].remove(end)
            end = next_node
        return path + [end]

    for node in sorted(junctions):
        while graph[node]:
            yield follow(node, min(graph[node]))
    for node, neighbors in graph.items():
        while neighbors:
            yield follow(node, min(neighbors))


def chunks(path):
    start = 0
    start_x, start_y = xy(path[0])
    for index, key in enumerate(path[1:], 1):
        x, y = xy(key)
        if index - start >= 128 or abs(x - start_x) >= 600_000 or abs(y - start_y) >= 600_000:
            yield path[start:index + 1]
            start = index
            start_x, start_y = x, y
    if start < len(path) - 1:
        yield path[start:]


def area(ring):
    coordinates = list(map(xy, ring))
    return abs(sum(x1 * y2 - x2 * y1 for (x1, y1), (x2, y2)
                   in zip(coordinates, coordinates[1:])))


def label_points(polygon):
    # Pick a central interior point on the largest land component, accounting for holes.
    rings = [list(map(xy, ring)) for ring in polygon]
    west, east, south, north = bounds(polygon[0])
    center_y = (south + north) / 2
    candidates = []
    for fraction in (0.5, 0.4, 0.6, 0.3, 0.7, 0.2, 0.8, 0.1, 0.9, 0.02, 0.98):
        y = south + (north - south) * fraction
        crossings = sorted(x1 + (y - y1) * (x2 - x1) / (y2 - y1)
                           for ring in rings
                           for (x1, y1), (x2, y2) in zip(ring, ring[1:])
                           if (y1 > y) != (y2 > y))
        for left, right in zip(crossings[::2], crossings[1::2]):
            width = right - left
            score = width - abs(y - center_y) * 0.85
            if width > 0:
                candidates.append((score, (left + right) / 2, y))
    if not candidates:
        x, y = xy(polygon[0][0])
        return [(x / SCALE, y / SCALE)]
    return [(x / SCALE, y / SCALE) for _, x, y in sorted(candidates, reverse=True)]


def projected(lon, lat):
    world = 1 << 28
    sine = math.sin(math.radians(lat))
    return ((lon + 180) / 360 * world,
            (0.5 - math.log((1 + sine) / (1 - sine)) / (4 * math.pi)) * world)


def label_clearance(anchor, rings):
    px, py = projected(*anchor)
    inside = False
    closest = math.inf
    for points in rings:
        for (x1, y1), (x2, y2) in zip(points, points[1:]):
            dx, dy = x2 - x1, y2 - y1
            rel_x, rel_y = px - x1, py - y1
            if (y1 > py) != (y2 > py) and px < x1 + (py - y1) * dx / dy:
                inside = not inside
            length = dx * dx + dy * dy
            fraction = max(0, min(1, (rel_x * dx + rel_y * dy) / length)) if length else 0
            distance = (rel_x - fraction * dx) ** 2 + (rel_y - fraction * dy) ** 2
            closest = min(closest, distance)
    return max(0, math.sqrt(closest) - 1) if inside else 0


def best_label_anchor(polygon, outlines, component_bounds):
    candidates = label_points(polygon)
    anchor = candidates[0]
    projected_rings = [[projected(x / SCALE, y / SCALE) for x, y in map(xy, ring)]
                       for ring in outlines]
    clearance = label_clearance(anchor, projected_rings)
    west, east, south, north = (value / SCALE for value in component_bounds)
    x0, y0 = projected(west, north)
    x1, y1 = projected(east, south)
    if clearance >= 0.15 * min(x1 - x0, y1 - y0):
        return anchor, clearance

    # Keep a central location, but prefer a nearby interior site if the first is too close to the edge.
    center_x, center_y = projected(*anchor)
    score = clearance
    for candidate in candidates[1:13]:
        available = label_clearance(candidate, projected_rings)
        x, y = projected(*candidate)
        candidate_score = available - math.hypot(x - center_x, y - center_y) * 0.09
        if candidate_score > score:
            anchor, clearance, score = candidate, available, candidate_score
    return anchor, clearance


def rows(source, level):
    table, = source.execute("SELECT table_name FROM gpkg_geometry_columns").fetchone()
    parent_province = '"省级"' if level else "NULL"
    parent_city = '"地级"' if level == 2 else "NULL"
    name, code, kind = (
        ('"省"', '"省级码"', '"省类型"'),
        ('"地名"', '"区划码"', '"地级类"'),
        ('"地名"', '"区划码"', '"县级类"'),
    )[level]
    return source.execute(
        f'SELECT {code}, {name}, {kind}, {parent_province}, {parent_city}, '
        f'VAR_NAME, ENG_NAME, geom FROM "{table}" WHERE geom IS NOT NULL ORDER BY {code}'
    )


def useful_name(name):
    return name and name.strip() not in ("0", "不统计", "县级行政区划", "省直辖县级行政区划")


def closed_cycles(ring):
    """Separate loops touching at repeated nodes, keeping the even/odd fill."""
    if not ring or ring[0] != ring[-1]:
        raise ValueError("Open boundary ring")
    stack, positions = [], {}
    for node in ring:
        start = positions.get(node)
        if start is None:
            positions[node] = len(stack)
            stack.append(node)
            continue
        if len(stack) - start >= 3:
            yield stack[start:] + [node]
        while len(stack) > start + 1:
            del positions[stack.pop()]


def aligned_outlines(rings, code, retained, protected):
    # Separately imported local layers retain their full, checked perimeters.
    if code in ("710000", "810000", "820000"):
        return [simplify_shared(ring, 0, protected) for ring in rings]
    outlines = []
    for ring in rings:
        for cycle in closed_cycles(ring):
            # Ring starting points and traversal directions differ on either side.
            # Use the exact same vertices chosen for the fine stroke graph.
            chosen = [p for p in cycle[:-1] if p in retained]
            if len(chosen) >= 3:
                chosen.append(chosen[0])
                if area(chosen):
                    outlines.append(chosen)
                    continue
            # Preserve tiny islands even if their line collapsed to a few points.
            if area(cycle):
                outlines.append(cycle)
    if not outlines:
        raise ValueError(f"No closed outline for {code}")
    return outlines


def import_level(db, source_path, level, parent_edges, correction=None, protected=None):
    graphs = (defaultdict(set), defaultdict(set))
    own_edges = set()
    features = []
    with sqlite3.connect(f"{source_path.resolve().as_uri()}?mode=ro", uri=True) as source:
        for code, name, kind, province, prefecture, pinyin, english, blob in rows(source, level):
            geometry = list(polygons(blob))
            if correction:
                geometry = correction(code, level, geometry)
            if not geometry:
                continue
            rings = list(itertools.chain.from_iterable(geometry))
            for ring in rings:
                for start, end in zip(ring, ring[1:]):
                    first, second = sorted((start, end))
                    key = (first << 64) | second
                    add_edge(graphs[key in parent_edges], start, end)
                    if level < 2:
                        own_edges.add(key)

            features.append(((code, name, kind, province, prefecture, pinyin, english), geometry))
    print(f"{LEVELS[level]}: {sum(map(len, graphs)):,} vertices across both line classes", flush=True)

    # Split at inherited edges before simplification so the heavier parent stroke can draw them once.
    retained = set()
    for inherited, graph in enumerate(graphs):
        for path in chains(graph):
            for detail, tolerance in enumerate(TOLERANCES[level]):
                simplified = simplify_shared(path, tolerance, protected)
                if len(simplified) < 2 or simplified[0] == simplified[-1] and len(simplified) < 4:
                    continue
                if tolerance == FINE_TOLERANCE:
                    # A shortcut across a hairpin can cross the same boundary.
                    # Keep the input chain if the shortcut alone created the crossing.
                    if (len(simplified) >= 4 and len(simplified) < len(path)
                            and not LineString(list(map(xy, simplified))).is_simple
                            and LineString(list(map(xy, path))).is_simple):
                        simplified = path
                    retained.update(simplified)
                for line in chunks(simplified):
                    db.execute("INSERT INTO stroke (level, detail, inherited, path) VALUES (?,?,?,?)",
                               (level, detail, inherited, encode([line])))
    print(db.execute("SELECT level, inherited, count(*) FROM stroke GROUP BY level, inherited").fetchall(),
          flush=True)

    fallback = {}
    for (code, name, kind, province, prefecture, pinyin, english), geometry in features:
        rings = list(itertools.chain.from_iterable(geometry))
        outlines = aligned_outlines(rings, code, retained, protected)
        # Higher-layer placeholders keep the neighboring geometry intact while
        # the search catalog lists each administrative code at its true tier.
        if not useful_name(kind) or not code or not code.isascii() or not code.isdigit() or len(code) != 6:
            fallback[code] = encode(outlines)
            continue
        parents = " · ".join(parent for parent in (province, prefecture)
                             if useful_name(parent) and parent != name)
        fitted = max(geometry, key=lambda poly: area(poly[0]))
        all_bounds = bounds(itertools.chain.from_iterable(rings))
        largest_bounds = bounds(fitted[0])
        fit_bounds = largest_bounds if all_bounds[1] - all_bounds[0] > 2 * SCALE and (
            all_bounds[1] - all_bounds[0] > 4 * (largest_bounds[1] - largest_bounds[0])
            or all_bounds[3] - all_bounds[2] > 4 * (largest_bounds[3] - largest_bounds[2])
        ) else all_bounds
        if level == 0 or code in ("460300", "460302", "460303"):
            fit_bounds = all_bounds
        anchor, clearance = best_label_anchor(fitted, outlines, largest_bounds)
        db.execute("INSERT INTO region VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", (
            code, level, name, kind, parents, (pinyin or "").strip(), (english or "").strip(),
            *(value / SCALE for value in all_bounds),
            *(value / SCALE for value in fit_bounds), *anchor, clearance, encode(outlines),
        ))
    db.commit()
    return own_edges, fallback


def build_fill_palette(db, source, fallbacks, correction=None):
    db.execute("""CREATE TABLE region_fill (
        level INTEGER NOT NULL, code TEXT NOT NULL, color INTEGER NOT NULL,
        fallback_outline BLOB, PRIMARY KEY (level, code)
    ) WITHOUT ROWID""")
    for level, name in enumerate(LEVELS):
        neighbors = defaultdict(set)
        owners = defaultdict(set)
        fallback = fallbacks[level]
        with sqlite3.connect((source / f"{name}.gpkg").resolve().as_uri() + "?mode=ro", uri=True) as conn:
            for code, _, _, _, _, _, _, blob in rows(conn, level):
                geometry = list(polygons(blob))
                if correction:
                    geometry = correction(code, level, geometry)
                rings = list(itertools.chain.from_iterable(geometry))
                if not rings:
                    continue
                neighbors[code]
                for vertex in set(itertools.chain.from_iterable(rings)):
                    for other in owners[vertex] - {code}:
                        neighbors[code].add(other)
                        neighbors[other].add(code)
                    owners[vertex].add(code)
        colors = {}
        for code in sorted(neighbors, key=lambda code: (-len(neighbors[code]), code)):
            used = {colors[other] for other in neighbors[code] if other in colors}
            colors[code] = next(color for color in range(len(used) + 1) if color not in used)
        db.executemany("INSERT INTO region_fill VALUES (?, ?, ?, ?)",
                       [(level, code, color, fallback.get(code)) for code, color in sorted(colors.items())])
        print(f"{name}: {len(colors)} fill areas, {1 + max(colors.values(), default=-1)} colors", flush=True)


def build(source, output, correction=None, protected=None):
    temporary = output.with_suffix(".tmp")
    temporary.unlink(missing_ok=True)
    with sqlite3.connect(temporary) as db:
        db.executescript("""
            PRAGMA user_version = 3;
            CREATE TABLE region (
                code TEXT PRIMARY KEY, level INTEGER NOT NULL, name TEXT NOT NULL, kind TEXT NOT NULL,
                parents TEXT NOT NULL, pinyin TEXT NOT NULL, english TEXT NOT NULL,
                west REAL NOT NULL, east REAL NOT NULL, south REAL NOT NULL, north REAL NOT NULL,
                fit_west REAL NOT NULL, fit_east REAL NOT NULL, fit_south REAL NOT NULL, fit_north REAL NOT NULL,
                label_x REAL NOT NULL, label_y REAL NOT NULL, label_clearance REAL NOT NULL, outline BLOB NOT NULL
            ) WITHOUT ROWID;
            CREATE INDEX region_level ON region(level);
            CREATE TABLE stroke (
                id INTEGER PRIMARY KEY, level INTEGER NOT NULL, detail INTEGER NOT NULL,
                inherited INTEGER NOT NULL, path BLOB NOT NULL
            );
            CREATE INDEX stroke_layer ON stroke(level, detail);
        """)
        parent_edges = set()
        fallbacks = []
        for level, name in enumerate(LEVELS):
            parent_edges, fallback = import_level(
                db, source / f"{name}.gpkg", level, parent_edges, correction, protected)
            fallbacks.append(fallback)
        build_fill_palette(db, source, fallbacks, correction)
        assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
        db.commit()
        db.execute("VACUUM")
    temporary.replace(output)


if __name__ == "__main__":
    raise SystemExit("请用 build_review_data.py 生成带有港澳行政区域外界和小岛保护的图层。")
