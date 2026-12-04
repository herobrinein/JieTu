#!/usr/bin/env python3
"""Import OSM township boundaries and index them for viewport-sized drawing requests."""

import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass
from itertools import chain
from pathlib import Path
import sqlite3
import tempfile

import numpy as np
import osmium
from shapely import STRtree, box, from_wkb, intersects, line_merge, make_valid, set_precision, unary_union
from shapely.geometry import Point, Polygon

from import_boundaries import SCALE, area, best_label_anchor, bounds, chunks, encode, point, polygons, rows, xy
from import_local_boundaries import COLOR_ORDER, parts

LEVEL = 3
STREET = 2
GRID = 20
GRID_WIDTH = 360 * GRID
COUNTY_STROKE_MARGIN = 0.00018
KINDS = {
    "town": "镇", "township": "乡", "subdistrict": "街道", "sum": "苏木",
    "ethnic_township": "乡", "ethnic_town": "镇", "ethnic_sum": "苏木",
}
SUFFIXES = ("街道", "县辖区", "苏木", "地区", "镇", "乡")
CODE_TAGS = ("ref:admin:CN:mca", "ref:admin:CN:nbs", "ref:admin:CN", "division_code")
# Township codes verified against the Fujian Civil Affairs directory.
# These coastal OSM polygons include waters beyond the CTAmap county extent.
CONFIRMED_CODES = {
    11201389: "350181116",  # 江阴镇
    11201396: "350181103",  # 海口镇
    11202292: "350181111",  # 三山镇
    11202293: "350181110",  # 沙埔镇
    11202294: "350181109",  # 高山镇
    11202295: "350181112",  # 东瀚镇
    12098776: "350105102",  # 琅岐镇
}


@dataclass
class Parent:
    code: str
    path: str
    geometry: object


@dataclass
class Township:
    relation: int
    name: str
    kind: str
    code: str
    pinyin: str
    english: str
    geometry: object


def extract_relations(source, output, levels):
    with osmium.BackReferenceWriter(output, source, overwrite=True) as writer:
        count = 0
        for relation in osmium.FileProcessor(source, osmium.osm.RELATION):
            if relation.tags.get("boundary") == "administrative" and relation.tags.get("admin_level") in levels:
                writer.add(relation)
                count += 1
    print(f"Selected {count:,} OSM administrative relations at levels {', '.join(levels)}", flush=True)


def valid_polygon(geometry):
    return set_precision(unary_union(list(parts(make_valid(geometry), "Polygon"))), 1 / SCALE)


def osm_code(tags, digits):
    values = (tags.get(key, "") for key in CODE_TAGS)
    return next((value for value in values
                 if len(value) >= digits and value.isascii() and value.isdigit()), "")


class TownshipAreas(osmium.SimpleHandler):
    def __init__(self):
        super().__init__()
        self.factory = osmium.geom.WKBFactory()
        self.regions = []
        self.skips = Counter()

    def area(self, feature):
        tags = feature.tags
        if feature.from_way() or tags.get("boundary") != "administrative" or tags.get("admin_level") != "8":
            return
        names = [tags.get(key, "").strip() for key in ("name:zh-Hans", "name:zh", "name", "official_name")]
        name = "沙埔镇" if feature.orig_id() == 11202293 else next(
            (value for value in names if value.endswith(SUFFIXES)), next((v for v in names if v), "")
        )
        kind = next((suffix for suffix in SUFFIXES if name.endswith(suffix)), KINDS.get(tags.get("admin_type:CN")))
        if not name or not kind:
            self.skips["unnamed or non-township"] += 1
            return
        code = CONFIRMED_CODES.get(feature.orig_id()) or osm_code(tags, 9)
        try:
            geometry = valid_polygon(from_wkb(self.factory.create_multipolygon(feature)))
        except (RuntimeError, ValueError):
            self.skips["bad geometry"] += 1
            return
        if geometry.is_empty:
            self.skips["empty geometry"] += 1
            return
        self.regions.append(Township(feature.orig_id(), name, kind, code, tags.get("name:zh-Latn-pinyin", ""),
                                     tags.get("name:en", ""), geometry))


def read_parents(base, administrative):
    metadata = {
        code: (level, " · ".join(filter(None, (parents, name))))
        for code, level, parents, name in base.execute("SELECT code,level,parents,name FROM region WHERE level IN (1,2)")
    }
    included = set()
    parents = []
    for source, level in (("county", 2), ("prefecture", 1)):
        if level == 1:
            # Some prefecture cities administer towns directly, without any county subdivisions.
            direct = {code for code, (tier, _) in metadata.items() if tier == 1} - {
                code[:4] + "00" for code in included
            }
        for code, _, _, _, _, _, _, raw in rows(sqlite3.connect(administrative / f"{source}.gpkg"), level):
            if code not in metadata or metadata[code][0] != level or (level == 1 and code not in direct):
                continue
            rings = (Polygon([tuple(value / SCALE for value in xy(p)) for p in ring[0]],
                             [[tuple(value / SCALE for value in xy(p)) for p in hole] for hole in ring[1:]])
                     for ring in polygons(raw))
            geometry = unary_union([valid_polygon(part) for part in rings])
            if not geometry.is_empty:
                parents.append(Parent(code, metadata[code][1], geometry))
                included.add(code)
    return parents


class OSMCountyAreas(osmium.SimpleHandler):
    def __init__(self, parents, tree):
        super().__init__()
        self.factory = osmium.geom.WKBFactory()
        self.parents = parents
        self.tree = tree
        self.parent_codes = {parent.code: i for i, parent in enumerate(parents)}
        self.matches = {}

    def area(self, feature):
        tags = feature.tags
        if feature.from_way() or tags.get("boundary") != "administrative" or tags.get("admin_level") not in ("5", "6"):
            return
        names = {tags.get(key, "").strip() for key in ("name:zh-Hans", "name:zh", "name", "official_name")}
        tagged = self.parent_codes.get(osm_code(tags, 6)[:6])
        try:
            geometry = valid_polygon(from_wkb(self.factory.create_multipolygon(feature)))
        except (RuntimeError, ValueError):
            return
        if geometry.is_empty:
            return
        candidates = []
        for index in self.tree.query(geometry):
            parent = self.parents[index]
            if index != tagged and parent.path.rsplit(" · ", 1)[-1] not in names:
                continue
            overlap = geometry.intersection(parent.geometry).area / min(geometry.area, parent.geometry.area)
            if overlap >= 0.65:
                candidates.append((index == tagged, overlap, index))
        candidates.sort(reverse=True)
        if candidates and (len(candidates) == 1 or candidates[0][0] > candidates[1][0]
                           or candidates[0][1] - candidates[1][1] >= 0.15):
            self.matches[feature.orig_id()] = (candidates[0][2], geometry)


def township_centres(source, relations):
    refs = {}
    for relation in osmium.FileProcessor(source, osmium.osm.RELATION):
        if relation.id not in relations:
            continue
        nodes = {m.ref for m in relation.members if m.type == "n" and m.role in ("admin_centre", "admin_center")}
        if len(nodes) == 1:
            refs[relation.id] = nodes.pop()
    if not refs:
        return {}
    wanted = set(refs.values())
    points = {node.id: Point(node.location.lon, node.location.lat)
              for node in osmium.FileProcessor(source, osmium.osm.NODE)
              if node.id in wanted and node.location.valid()}
    return {relation: points[node] for relation, node in refs.items() if node in points}


def recover_townships(unresolved, parents, tree, groups, township_source, county_source):
    county_areas = OSMCountyAreas(parents, tree)
    county_areas.apply_file(str(county_source), locations=True)
    counties = list(county_areas.matches.values())
    county_tree = STRtree([geometry for _, geometry in counties])
    subareas = defaultdict(set)
    missing = {township.relation for township in unresolved}
    for relation in osmium.FileProcessor(county_source, osmium.osm.RELATION):
        if relation.id in county_areas.matches:
            index, _ = county_areas.matches[relation.id]
            for member in relation.members:
                if member.type == "r" and member.role == "subarea" and member.ref in missing:
                    subareas[member.ref].add(index)
    centres = township_centres(township_source, missing)
    by_code = {parent.code: i for i, parent in enumerate(parents)}
    accepted, rejected = Counter(), Counter()
    for township in unresolved:
        raw = township.geometry
        overlaps = {}
        for index in tree.query(raw, predicate="intersects"):
            clipped = raw.intersection(parents[index].geometry)
            if clipped.area > 0:
                overlaps[index] = clipped
        if not overlaps:
            rejected["no overlap with county data"] += 1
            continue

        by_area = sorted(overlaps, key=lambda index: (-overlaps[index].area, parents[index].code))
        top = by_area[0]
        area = overlaps[top].area
        runner_up = overlaps[by_area[1]].area if len(by_area) > 1 else 0.0
        center = centres.get(township.relation)
        inside = tree.query(center, predicate="within") if center is not None and raw.covers(center) else []
        center_parent = inside[0] if len(inside) == 1 else None
        tagged_parent = by_code.get(township.code[:6])

        # Compare the township against the separately matched OSM county hierarchy.
        # Shared source boundaries still support parentage when the CTAmap coast cuts across the polygon.
        osm_parents = set(subareas.get(township.relation, ()))
        for hit in county_tree.query(raw, predicate="intersects"):
            index, osm_county = counties[hit]
            if raw.intersection(osm_county).area >= raw.area * 0.90:
                osm_parents.add(index)

        if len(osm_parents) > 1 or (osm_parents and tagged_parent is not None and tagged_parent not in osm_parents):
            rejected["conflicting parent evidence"] += 1
            continue
        if osm_parents:
            index = next(iter(osm_parents))
            reason = "matched OSM county"
        elif tagged_parent == top and (center_parent == top or (area >= raw.area * 0.12 and runner_up <= area * 0.15)):
            index, reason = top, "township code and spatial agreement"
        elif area >= raw.area * 0.70 and runner_up <= area * 0.35 and tagged_parent in (None, top):
            index, reason = top, "dominant full-polygon overlap"
        elif center_parent == top and area >= raw.area * 0.20 and runner_up <= area * 0.15 and tagged_parent in (None, top):
            index, reason = top, "administrative centre and spatial agreement"
        else:
            rejected["insufficient parent evidence"] += 1
            continue
        if index not in overlaps or (clipped := valid_polygon(overlaps[index])).is_empty:
            rejected["matched county has no comparable geometry"] += 1
            continue
        groups[index].append((township, clipped))
        accepted[reason] += 1
    print(f"Recovered from {len(unresolved):,} flagged polygons: {dict(accepted)}, still unresolved: {dict(rejected)}",
          flush=True)
    return accepted, rejected


def assign_parents(townships, parents, township_source=None, county_source=None):
    parent_shapes = [parent.geometry for parent in parents]
    tree = STRtree(parent_shapes)
    by_code = {parent.code: i for i, parent in enumerate(parents)}
    groups = defaultdict(list)
    skips = Counter()
    unresolved = []
    for township in sorted(townships, key=lambda item: item.relation):
        geometry = township.geometry
        confirmed = by_code.get(CONFIRMED_CODES.get(township.relation, "")[:6])
        if confirmed is not None:
            index = confirmed
            clipped = valid_polygon(geometry.intersection(parent_shapes[index]))
            if not clipped.is_empty:
                groups[index].append((township, clipped))
                continue
        anchor = geometry.representative_point()
        tagged = by_code.get(township.code[:6])
        candidates = list(tree.query(anchor, predicate="within"))
        if tagged is not None and tagged not in candidates:
            candidates.insert(0, tagged)
        if not candidates:
            skips["outside matched counties"] += 1
            unresolved.append(township)
            continue
        index, clipped = max(
            ((index, geometry.intersection(parent_shapes[index])) for index in candidates),
            key=lambda pair: pair[1].area,
        )
        if clipped.area < 0.70 * geometry.area:
            skips["ambiguous county"] += 1
            unresolved.append(township)
            continue
        groups[index].append((township, valid_polygon(clipped)))
    print(f"Matched {sum(map(len, groups.values())):,} regions in {len(groups):,} parent areas, skipped {dict(skips)}",
          flush=True)
    if unresolved and township_source is not None and county_source is not None:
        recover_townships(unresolved, parents, tree, groups, township_source, county_source)
        print(f"Final: {sum(map(len, groups.values())):,} regions in {len(groups):,} parent areas", flush=True)
    return groups


def outline(geometry):
    return [[[point(x, y) for x, y in ring.coords] for ring in (polygon.exterior, *polygon.interiors)]
            for polygon in parts(geometry, "Polygon")]


def add_coverage(geometry, covered):
    for polygon in parts(geometry, "Polygon"):
        west, south, east, north = polygon.bounds
        left, right = (int((x + 180) * GRID) for x in (west, east))
        bottom, top = (int((y + 90) * GRID) for y in (south, north))
        x, y = np.meshgrid(np.arange(left, right + 1), np.arange(bottom, top + 1))
        x, y = x.ravel(), y.ravel()
        cells = box(x / GRID - 180, y / GRID - 90, (x + 1) / GRID - 180, (y + 1) / GRID - 90)
        ids = (y * GRID_WIDTH + x)[intersects(polygon, cells)]
        covered.update(ids.tolist())


def insert_strokes(db, geometry, inherited):
    for line in parts(line_merge(geometry), "LineString"):
        vertices = [point(x, y) for x, y in line.coords]
        for segment in chunks(vertices):
            cursor = db.execute("INSERT INTO stroke (level,detail,inherited,path) VALUES (?,?,?,?)",
                                (LEVEL, STREET, inherited, encode([segment])))
            db.execute("INSERT INTO stroke_extent VALUES (?,?,?,?,?)",
                       (cursor.lastrowid, *(value / SCALE for value in bounds(segment))))


def insert_parent(db, parent, regions, covered):
    parent_interior = parent.geometry.buffer(-COUNTY_STROKE_MARGIN)
    geometries = [township.geometry for township, _ in regions]
    tree = STRtree(geometries)
    colors = {}
    for index, (township, clipped) in enumerate(regions):
        geometry = township.geometry
        raw_polygons = outline(geometry)
        raw_rings = list(chain.from_iterable(raw_polygons))
        display_polygons = outline(clipped)
        display_rings = list(chain.from_iterable(display_polygons))
        largest = max(display_polygons, key=lambda value: area(value[0]))
        fit = bounds(largest[0])
        anchor, clearance = best_label_anchor(largest, display_rings, fit)
        if clearance <= 0:
            # A very thin region can have a polygon but no usable text position.
            p = clipped.representative_point()
            anchor, clearance = (p.x, p.y), 0
        full = bounds(chain.from_iterable(raw_rings))
        code = f"{parent.code}:{township.relation}"
        db.execute("INSERT INTO region VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", (
            code, LEVEL, township.name, township.kind, parent.path, township.pinyin, township.english,
            *(value / SCALE for value in (*full, *fit)), *anchor, clearance, encode(raw_rings),
        ))
        cursor = db.execute("INSERT INTO township_spatial (code, parent_code, official_code) VALUES (?,?,?)",
                            (code, parent.code, township.code))
        db.execute("INSERT INTO township_extent VALUES (?,?,?,?,?)",
                   (cursor.lastrowid, *(value / SCALE for value in full)))
        neighbors = tree.query(geometry, predicate="intersects")
        occupied = {colors[i] for i in neighbors if i in colors
                    and geometry.boundary.intersection(geometries[i].boundary).length > 0}
        colors[index] = next((color for color in COLOR_ORDER if color not in occupied), COLOR_ORDER[index % len(COLOR_ORDER)])
        fallback = encode(display_rings) if geometry.difference(clipped).area > 1e-12 else None
        db.execute("INSERT INTO region_fill VALUES (?,?,?,?)", (LEVEL, code, colors[index], fallback))
        add_coverage(clipped, covered)

    edges = unary_union([geometry.boundary for geometry in geometries])
    # The same source lines are used in both modes. Inherited fragments disappear when
    # the county is also shown, including any fragments extending outside the county.
    insert_strokes(db, edges.intersection(parent_interior), 0)
    insert_strokes(db, edges.difference(parent_interior), 1)


def build(source, county_source, base_filename, administrative, output, snapshot=None):
    areas = TownshipAreas()
    areas.apply_file(str(source), locations=True)
    print(f"Loaded {len(areas.regions):,} candidate polygons, skipped {dict(areas.skips)}", flush=True)
    temporary = output.with_suffix(".tmp")
    temporary.unlink(missing_ok=True)
    try:
        with sqlite3.connect(base_filename) as base, sqlite3.connect(temporary) as db:
            parents = read_parents(base, administrative)
            groups = assign_parents(areas.regions, parents, source, county_source)
            for (sql,) in base.execute("""SELECT sql FROM sqlite_master WHERE sql IS NOT NULL
                AND name NOT LIKE 'coastal_%' AND name NOT LIKE 'center_scope%' ORDER BY type DESC"""):
                db.execute(sql)
            db.executescript("""
                CREATE VIRTUAL TABLE stroke_extent USING rtree(id, west, east, south, north);
                CREATE VIRTUAL TABLE township_extent USING rtree(id, west, east, south, north);
                CREATE TABLE township_spatial (
                    id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE, parent_code TEXT NOT NULL, official_code TEXT NOT NULL
                );
                CREATE INDEX township_parent ON township_spatial(parent_code);
                CREATE INDEX township_official_code ON township_spatial(official_code) WHERE official_code != '';
                CREATE TABLE coverage_cell (id INTEGER PRIMARY KEY);
                CREATE TABLE source (date TEXT NOT NULL);
            """)
            covered = set()
            for index, regions in sorted(groups.items()):
                insert_parent(db, parents[index], regions, covered)
            db.executemany("INSERT INTO coverage_cell VALUES (?)", ((cell,) for cell in sorted(covered)))
            db.execute("INSERT INTO source VALUES (?)", (snapshot or "",))
            print("Regions by province:", db.execute(
                "SELECT substr(code,1,2), count(*) FROM region GROUP BY 1 ORDER BY 1").fetchall(), flush=True)
            print(f"Coverage grid: {len(covered):,} cells", flush=True)
            assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
            db.commit()
            db.execute("VACUUM")
        temporary.replace(output)
    finally:
        temporary.unlink(missing_ok=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Geofabrik China PBF")
    parser.add_argument("base", type=Path, help="Bundled Boundaries.sqlite")
    parser.add_argument("administrative", type=Path, help="County and prefecture CTAmap GeoPackage directory")
    parser.add_argument("output", type=Path)
    parser.add_argument("--filtered", type=Path, help="Save/reuse a reference-complete district extract")
    parser.add_argument("--filtered-parents", type=Path, help="Save/reuse the county and prefecture extract")
    args = parser.parse_args()
    with osmium.io.Reader(args.source) as reader:
        snapshot = reader.header().get("osmosis_replication_timestamp")
    with tempfile.TemporaryDirectory(prefix="jietu-townships-") as directory:
        filtered = args.filtered or Path(directory, "townships.osm.pbf")
        filtered_parents = args.filtered_parents or Path(directory, "higher.osm.pbf")
        if not filtered.exists():
            extract_relations(args.source, filtered, ("8",))
        if not filtered_parents.exists():
            extract_relations(args.source, filtered_parents, ("5", "6"))
        build(filtered, filtered_parents, args.base, args.administrative, args.output, snapshot)


if __name__ == "__main__":
    main()
