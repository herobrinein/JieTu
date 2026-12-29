#!/usr/bin/env python3
"""Index the bundled boundaries by the upper-level region shown in center mode."""

import argparse
import sqlite3
from collections import defaultdict
from contextlib import closing
from pathlib import Path

from shapely import line_merge, make_valid, unary_union
from shapely.geometry import Polygon

from import_boundaries import chunks, encode, point
from import_local_boundaries import TAIWAN_COUNTY, decode_paths, parts, without_interior_holes


def geometry(blob):
    polygons = [Polygon(ring) for ring in decode_paths(blob) if len(ring) >= 4]
    # Mirror the renderer’s even/odd fill, including holes and island enclaves.
    shapes = [p if p.is_valid else make_valid(p) for p in polygons]
    while len(shapes) > 1:
        shapes = [shapes[i].symmetric_difference(shapes[i+1]) if i+1<len(shapes)
                  else shapes[i] for i in range(0, len(shapes), 2)]
    return shapes[0] if shapes else Polygon()


def encoded_paths(lines):
    return encode([chunk for line in parts(line_merge(lines), "LineString")
                   for chunk in chunks([point(x, y) for x, y in line.coords])])


def encoded_outline(shape):
    return encode([[point(x, y) for x, y in ring.coords]
                   for p in parts(shape, "Polygon") for ring in (p.exterior, *p.interiors)])


def write_scope(db, parent, level, parent_level, outline, members):
    areas = [geometry(blob) for _, blob in members]
    local_perimeter = level in (4, 5, TAIWAN_COUNTY)
    # The parent is authoritative for focus and hit testing. In particular
    # the union of the Macau parishes does not cover the entire SAR.
    mask = geometry(outline)
    if mask.is_empty:
        raise ValueError(f"Empty parent outline: {parent}")
    # The upper outline already draws edges near the perimeter as a solid line.
    interior = mask.buffer(-0.00018)
    strokes = unary_union([area.boundary for area in areas]).intersection(interior)
    db.execute("INSERT INTO center_scope VALUES (?,?,?,?,?,?,?,?,?)", (
        parent, level, parent_level, *mask.bounds,
        encoded_outline(mask) if local_perimeter else None, encoded_paths(strokes),
    ))
    db.executemany("INSERT INTO center_scope_child VALUES (?,?,?)",
                   ((parent, level, code) for code, _ in members))


def build(resources):
    with closing(sqlite3.connect(resources / "Boundaries.sqlite", uri=True)) as db, db:
        for alias, filename in (("townships", "Townships.sqlite"), ("special", "HongKongMacau.sqlite"),
                                ("taiwan", "TaiwanLocal.sqlite")):
            db.execute(f"ATTACH DATABASE ? AS {alias}", ((resources / filename).resolve().as_uri() + "?mode=ro",))
        catalog = {code: (level, name, parents) for code, level, name, parents in db.execute(
            "SELECT code,level,name,parents FROM main.region")}
        by_path = {(code[:2], " · ".join(filter(None, (parents, name)))): code
                   for code, (_, name, parents) in catalog.items()}
        outlines = dict(db.execute("SELECT code,outline FROM main.region"))
        children = defaultdict(list)
        for code, (level, _, parents) in catalog.items():
            province = code[:2] + "0000"
            if level < 2:
                children[code, level + 1]
            else:
                children[code, 3]
            if level == 1 and province in catalog:
                children[province, level].append((code, outlines[code]))
            if level == 2:
                parent = by_path.get((code[:2], parents), code[:4] + "00")
                if parent not in catalog or catalog[parent][0] >= level:
                    parent = province
                if parent in catalog:
                    children[parent, level].append((code, outlines[code]))
        for parent, code, outline in db.execute("""
            SELECT s.parent_code, r.code, COALESCE(f.fallback_outline, r.outline)
            FROM townships.township_spatial s JOIN townships.region r USING(code)
            JOIN townships.region_fill f USING(code) ORDER BY s.parent_code, r.code
            """):
            children[parent, 3].append((code, outline))
        for code, level, outline in db.execute("SELECT code,level,outline FROM special.region"):
            children[code.split(":")[0], level].append((code, outline))
        for code, level, outline in db.execute("SELECT code,level,outline FROM taiwan.region"):
            parent = code.rsplit(":", 1)[0]
            children[parent, level].append((code, outline))
            if level == 6:
                outlines[code] = outline
                catalog[code] = (level, "", "")

        # Stage the derived tables in the base database so app binaries and data stay in sync.
        db.executescript("""
            BEGIN IMMEDIATE;
            DROP TABLE IF EXISTS center_scope_child;
            DROP TABLE IF EXISTS center_scope;
            CREATE TABLE center_scope (
                parent TEXT NOT NULL, child_level INTEGER NOT NULL, parent_level INTEGER NOT NULL,
                west REAL NOT NULL, south REAL NOT NULL, east REAL NOT NULL, north REAL NOT NULL,
                outline BLOB, strokes BLOB NOT NULL,
                PRIMARY KEY (parent, child_level)
            ) WITHOUT ROWID;
            CREATE INDEX center_scope_level ON center_scope(child_level, parent_level DESC);
            CREATE TABLE center_scope_child (
                parent TEXT NOT NULL, child_level INTEGER NOT NULL, code TEXT NOT NULL,
                PRIMARY KEY (parent, child_level, code)
            ) WITHOUT ROWID;
            """)
        for (parent, level), members in sorted(children.items()):
            if parent not in outlines:
                raise ValueError(f"Missing parent outline: {parent}")
            write_scope(db, parent, level, catalog[parent][0], outlines[parent], members)
        assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
        print(db.execute("SELECT child_level,count(*) FROM center_scope GROUP BY child_level").fetchall())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("resources", type=Path)
    build(parser.parse_args().resources)
