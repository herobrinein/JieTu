#!/usr/bin/env python3
"""Build the separate Hong Kong/Macau and Taiwan databases (osmium, shapely >= 2)."""

import argparse
import itertools
import json
import sqlite3
from dataclasses import dataclass
from pathlib import Path

import osmium
from shapely import STRtree, from_wkb, line_merge, make_valid, set_precision, unary_union
from shapely.geometry import GeometryCollection, LineString, Polygon, box, shape

from import_boundaries import FINE_TOLERANCE, SCALE, TOLERANCES, area, best_label_anchor, bounds, chunks, encode, point, simplify

HONG_KONG, MACAU, TAIWAN_COUNTY, TAIWAN_TOWNSHIP = 4, 5, 6, 7
HONG_KONG_NAMES = {
    2558879: "中西區", 2558880: "東區", 2558881: "南區", 2558883: "灣仔區",
    2670978: "油尖旺區", 2800200: "深水埗區", 2800201: "九龍城區", 2800276: "觀塘區",
    2800277: "黃大仙區", 7351646: "葵青區", 8189562: "西貢區", 8191142: "離島區",
    8368100: "荃灣區", 8477820: "沙田區", 8480494: "屯門區", 8480823: "元朗區",
    9159733: "北區", 9159737: "大埔區",
}
MACAU_NAMES = {
    5758865: "嘉模堂區", 5758866: "聖方濟各堂區", 5758867: "路氹填海區",
    9506156: "花地瑪堂區", 9506168: "花王堂區", 12107627: "大堂區",
    12107628: "望德堂區", 12107629: "風順堂區",
}
TAIWAN_LOCAL_EXTENT = box(119, 21.8, 124, 26)
TAIWAN_EXCLUDED = {"金門縣", "連江縣"}  # Already represented by the existing national dataset.
TAIWAN_MUNICIPALITIES = {"臺北市", "新北市", "桃園市", "臺中市", "臺南市", "高雄市"}
COLOR_ORDER = (2, 7, 0, 10, 3, 6, 9, 11, 4, 1, 8, 5)


@dataclass
class Region:
    id: str
    name: str
    kind: str
    parents: str
    geometry: object
    english: str = ""


class Relations(osmium.SimpleHandler):
    def __init__(self, ids):
        super().__init__()
        self.ids = ids
        self.geometries = {}
        self.factory = osmium.geom.WKBFactory()

    def area(self, feature):
        if feature.from_way() or feature.orig_id() not in self.ids:
            return
        geometry = from_wkb(self.factory.create_multipolygon(feature))
        if geometry.is_valid and not geometry.is_empty:
            self.geometries[feature.orig_id()] = (geometry, feature.tags.get("name:en", ""))


def parts(geometry, kind):
    if geometry.geom_type == kind and not geometry.is_empty:
        yield geometry
    elif hasattr(geometry, "geoms"):
        for member in geometry.geoms:
            yield from parts(member, kind)


def without_interior_holes(geometry):
    return unary_union([Polygon(polygon.exterior) for polygon in parts(geometry, "Polygon")])


def osm_regions(filename, names, parent, code, supplement=None):
    handler = Relations(names)
    handler.apply_file(str(filename), locations=True)
    if supplement is not None:
        handler.apply_file(str(supplement), locations=True)
    if set(handler.geometries) != names.keys():
        raise ValueError(f"{parent}: missing relations {names.keys() - handler.geometries.keys()}")
    return [
        Region(f"{code}:{relation}", name,
               "填海区" if name.endswith("填海區") else "堂区" if code == "820000" else "区",
               parent, set_precision(geometry, 1 / SCALE), english)
        for relation, name in sorted(names.items())
        for geometry, english in (handler.geometries[relation],)
    ]


def read_features(path):
    return json.loads(path.read_text(encoding="utf-8"))["features"]


def taiwan_geometry(feature):
    polygons = parts(make_valid(shape(feature["geometry"])), "Polygon")
    geometry = set_precision(unary_union([
        polygon for polygon in polygons if TAIWAN_LOCAL_EXTENT.covers(polygon.representative_point())
    ]), 1 / SCALE)
    if geometry.is_empty or not geometry.is_valid:
        raise ValueError(f"Invalid Taiwan geometry: {feature['properties']}")
    return geometry


def taiwan_regions(county_file, township_file):
    counties = {}
    for feature in read_features(county_file):
        props = feature["properties"]
        name = props["COUNTYNAME"]
        if name in TAIWAN_EXCLUDED:
            continue
        kind = "直辖市" if name in TAIWAN_MUNICIPALITIES else "县" if name.endswith("縣") else "市"
        counties[name] = Region(f"710000:{props['COUNTYCODE']}", name, kind, "台湾省", taiwan_geometry(feature))

    townships = []
    parents = set()
    for feature in read_features(township_file):
        props = feature["properties"]
        parent, name = props["COUNTYNAME"], props["TOWNNAME"]
        if parent in TAIWAN_EXCLUDED:
            continue
        geometry = taiwan_geometry(feature)
        if not counties[parent].geometry.buffer(0.00025).covers(geometry.representative_point()):
            raise ValueError(f"{parent} does not contain {name}")
        kind = {"區": "区", "鄉": "乡", "鎮": "镇", "市": "县辖市"}[name[-1]]
        townships.append(Region(f"{counties[parent].id}:{props['TOWNCODE']}", name, kind, f"台湾省 · {parent}", geometry))
        parents.add(parent)
    if len(counties) != 20 or len(townships) != 358 or parents != counties.keys():
        raise ValueError("Unexpected number of Taiwan counties or townships")
    return list(counties.values()), townships


def write_regions(db, level, regions, tolerances, parent_lines=None):
    regions = sorted(regions, key=lambda region: region.id)
    geometries = [region.geometry for region in regions]
    union = unary_union(geometries)
    overlap = (sum(geometry.area for geometry in geometries) - union.area) / union.area
    if overlap > 0.001 or not union.is_valid:
        raise ValueError(f"Level {level} has invalid coverage (overlap {overlap:.4%})")
    tree = STRtree(geometries)
    colors = {}
    for index, region in enumerate(regions):
        geometry = region.geometry
        polygons = [
            [[point(x, y) for x, y in ring.coords] for ring in (poly.exterior, *poly.interiors)]
            for poly in parts(geometry, "Polygon")
        ]
        rings = list(itertools.chain.from_iterable(polygons))
        largest = max(polygons, key=lambda poly: area(poly[0]))
        full = bounds(itertools.chain.from_iterable(rings))
        fit = bounds(largest[0]) if level in (TAIWAN_COUNTY, TAIWAN_TOWNSHIP) else full
        anchor, clearance = best_label_anchor(largest, rings, bounds(largest[0]))
        if clearance <= 0:
            raise ValueError(f"Missing interior label point for {region.id}")
        db.execute("INSERT INTO region VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", (
            region.id, level, region.name, region.kind, region.parents, "", region.english,
            *(value / SCALE for value in (*full, *fit)), *anchor, clearance, encode(rings),
        ))
        neighbors = tree.query(geometry, predicate="intersects")
        occupied = {colors[neighbor] for neighbor in neighbors if neighbor in colors
                    and geometry.boundary.intersection(geometries[neighbor].boundary).length > 0}
        colors[index] = next(color for color in COLOR_ORDER if color not in occupied)
        db.execute("INSERT INTO region_fill VALUES (?, ?, ?, NULL)", (level, region.id, colors[index]))

    edges = unary_union([geometry.boundary for geometry in geometries])
    edge_groups = [(0, edges)]
    if level in (HONG_KONG, MACAU, TAIWAN_COUNTY):
        # Draw this same perimeter as the upper layer when enabled.
        # Gaps between neighboring Taiwan counties are internal seams, not provincial borders.
        perimeter = (without_interior_holes(union) if level == TAIWAN_COUNTY else union).boundary
        write_strokes(db, -level, 0, perimeter, tolerances)
        edge_groups = [(0, edges.difference(perimeter)), (1, perimeter)]
    elif parent_lines is not None:
        # The county and township files were generalized separately. Treat lines within
        # about 20 m of a county boundary as inherited when the solid county line is on.
        parent_band = parent_lines.buffer(0.00018)
        edge_groups = [(0, edges.difference(parent_band)), (1, edges.intersection(parent_band))]
    for inherited, drawing in edge_groups:
        write_strokes(db, level, inherited, drawing, tolerances)
    print(f"Level {level}: {len(regions)} regions, overlap {max(0, overlap):.4%}")
    return edges


def write_strokes(db, level, inherited, drawing, tolerances):
    lines = [[point(x, y) for x, y in line.coords] for line in parts(line_merge(drawing), "LineString")]
    for detail, tolerance in tolerances.items():
        rows = ((level, detail, inherited, encode([chunk]))
                for line in lines for chunk in chunks(simplify(line, tolerance) if tolerance else line))
        db.executemany("INSERT INTO stroke (level, detail, inherited, path) VALUES (?, ?, ?, ?)", rows)


def build_database(schema, output, layers):
    temporary = output.with_suffix(".tmp")
    temporary.unlink(missing_ok=True)
    try:
        with sqlite3.connect(schema) as base, sqlite3.connect(temporary) as db:
            for (sql,) in base.execute("""SELECT sql FROM sqlite_master WHERE sql IS NOT NULL
                AND name NOT LIKE 'coastal_%' AND name NOT LIKE 'center_scope%' ORDER BY type DESC"""):
                db.execute(sql)
            parent_lines = None
            for level, regions, tolerances in layers:
                parent_lines = write_regions(db, level, regions, tolerances,
                                             parent_lines if level == TAIWAN_TOWNSHIP else None)
            if db.execute("PRAGMA integrity_check").fetchone() != ("ok",):
                raise ValueError(f"Database integrity check failed for {output}")
        temporary.replace(output)
    finally:
        temporary.unlink(missing_ok=True)


def decode_paths(blob):
    values = iter(blob)

    def unsigned():
        value = 0
        for shift in range(0, 49, 7):
            byte = next(values)
            value |= (byte & 127) << shift
            if byte < 128:
                return value
        raise ValueError("Bad geometry encoding")

    for _ in range(unsigned()):
        x = y = 0
        path = []
        for _ in range(unsigned()):
            dx, dy = unsigned(), unsigned()
            x += (dx >> 1) ^ -(dx & 1)
            y += (dy >> 1) ^ -(dy & 1)
            path.append((x / SCALE, y / SCALE))
        yield path


def write_coastal_strokes(schema):
    """Keep nearby CTAmap lines while the local datasets supply their own perimeters."""
    # Covers every viewport that can activate the Hong Kong or Macau overlay,
    # including the padding used by the vector renderer between camera updates.
    coast = box(111.5, 19.5, 117.5, 25.5)
    with sqlite3.connect(schema) as db:
        def region_mask(code):
            outline, = db.execute("SELECT outline FROM region WHERE code = ?", (code,)).fetchone()
            mask = GeometryCollection()
            for ring in decode_paths(outline):
                mask = mask.symmetric_difference(make_valid(Polygon(ring)))
            return mask

        masks = {flag: region_mask(code).buffer(0.00008) for flag, code in ((1, "810000"), (2, "820000"))}
        masks[3] = unary_union(list(masks.values()))
        db.execute("DROP TABLE IF EXISTS coastal_stroke")
        db.execute("""
            CREATE TABLE coastal_stroke (scope INTEGER NOT NULL, level INTEGER NOT NULL, detail INTEGER NOT NULL,
                                         inherited INTEGER NOT NULL, path BLOB NOT NULL)
        """)
        for level, inherited, raw in db.execute("SELECT level,inherited,path FROM stroke WHERE detail = 2"):
            for points in decode_paths(raw):
                if len(points) < 2:
                    continue
                xs, ys = zip(*points)
                if max(xs) < 111.5 or min(xs) > 117.5 or max(ys) < 19.5 or min(ys) > 25.5:
                    continue
                line = LineString(points).intersection(coast)
                for scope, mask in masks.items():
                    paths = [[point(x, y) for x, y in part.coords]
                             for part in parts(line.difference(mask), "LineString")]
                    if paths:
                        db.execute("INSERT INTO coastal_stroke VALUES (?,?,?,?,?)", (scope, level, 2, inherited, encode(paths)))

        # In CTAmap, the same Taiwan province placeholder appears at all three levels.
        # Cover that source's coastline even where it extends beyond the NLSC shapes.
        # The buffer allows for the simplification error of both stored paths.
        taiwan = region_mask("710000")
        taiwan_masks = {(level, detail): taiwan.buffer((tolerance + FINE_TOLERANCE + 2) / SCALE)
                        for level, tolerances in enumerate(TOLERANCES)
                        for detail, tolerance in enumerate(tolerances)}
        # Includes the widest Taiwan-local viewport and renderer padding.
        vicinity = box(105, 7, 137, 41)
        west, south, east, north = vicinity.bounds
        for level, detail, inherited, raw in db.execute("SELECT level, detail, inherited, path FROM stroke"):
            for points in decode_paths(raw):
                if len(points) < 2:
                    continue
                xs, ys = zip(*points)
                if max(xs) < west or min(xs) > east or max(ys) < south or min(ys) > north:
                    continue
                line = LineString(points)
                mask = taiwan_masks[level, detail]
                if mask.intersects(line):
                    line = line.difference(mask)
                if not vicinity.covers(line):
                    line = line.intersection(vicinity)
                paths = [[point(x, y) for x, y in part.coords] for part in parts(line, "LineString")]
                if paths:
                    db.execute("INSERT INTO coastal_stroke VALUES (?,?,?,?,?)", (4, level, detail, inherited, encode(paths)))
        db.execute("CREATE INDEX coastal_stroke_layer ON coastal_stroke(scope, level, detail)")
        print("Coastal stroke sets:", db.execute(
            "SELECT scope,level,count(*) FROM coastal_stroke GROUP BY scope,level ORDER BY scope,level").fetchall())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sources", type=Path, help="Source file names are listed in the project README")
    parser.add_argument("resources", type=Path, help="JieTu/Resources containing Boundaries.sqlite")
    args = parser.parse_args()
    source, output = args.sources, args.resources
    schema = output / "Boundaries.sqlite"
    hong_kong = osm_regions(source / "hong-kong-geofabrik.osm.pbf", HONG_KONG_NAMES, "香港特别行政区", "810000")
    macau = osm_regions(source / "macau.osm.pbf", MACAU_NAMES, "澳门特别行政区", "820000", source / "carmo.osm")
    build_database(schema, output / "HongKongMacau.sqlite", [
        (HONG_KONG, hong_kong, {2: 0}), (MACAU, macau, {2: 0}),
    ])
    counties, townships = taiwan_regions(source / "taiwan-counties-sample.geojson",
                                        source / "taiwan-townships-sample.geojson")
    build_database(schema, output / "TaiwanLocal.sqlite", [
        (TAIWAN_COUNTY, counties, {0: 2200, 1: 420, 2: 0}),
        (TAIWAN_TOWNSHIP, townships, {0: 900, 1: 140, 2: 0}),
    ])
    write_coastal_strokes(schema)


if __name__ == "__main__":
    main()
