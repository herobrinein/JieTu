#!/usr/bin/env python3
"""Index the iOS boundary data for viewport queries on Android."""

import argparse
import math
import sqlite3
import shutil
import unicodedata
from contextlib import closing
from pathlib import Path

from export_boundaries import connect, paths

try:
    from pypinyin import lazy_pinyin
except ImportError:
    lazy_pinyin = None


SCHEMA = """
CREATE TABLE region (
 code TEXT PRIMARY KEY, level INTEGER NOT NULL, name TEXT NOT NULL, kind TEXT NOT NULL,
 parents TEXT NOT NULL, parent TEXT NOT NULL, pinyin TEXT NOT NULL, official TEXT NOT NULL,
 west REAL, east REAL, south REAL, north REAL,
 fit_west REAL, fit_east REAL, fit_south REAL, fit_north REAL,
 lon REAL, lat REAL, outline BLOB NOT NULL, clipped BLOB, color INTEGER NOT NULL
);
CREATE INDEX region_parent ON region(parent, name);
CREATE INDEX region_official ON region(official);
CREATE INDEX region_level_bounds ON region(level, west, east, south, north);
CREATE TABLE stroke (id INTEGER PRIMARY KEY, level INTEGER, detail INTEGER, inherited INTEGER, path BLOB);
CREATE INDEX stroke_level_detail ON stroke(level, detail);
CREATE TABLE stroke_extent (id INTEGER PRIMARY KEY, west REAL, east REAL, south REAL, north REAL);
CREATE TABLE stroke_cell (cell INTEGER, id INTEGER, PRIMARY KEY(cell,id)) WITHOUT ROWID;
CREATE TABLE scope (parent TEXT, level INTEGER, outline BLOB, strokes BLOB,
                    PRIMARY KEY(parent, level)) WITHOUT ROWID;
"""


def extent(blob):
    all_paths = paths(blob)
    xs, ys = zip(*(point for line in all_paths for point in line))
    return min(xs), max(xs), min(ys), max(ys)


def parent_for(code, level, owners, linked):
    if level == 0:
        return ""
    if code in linked:
        return linked[code]
    if (code, level) in owners:
        return owners[code, level]
    if level >= 4:
        return code.rsplit(":", 1)[0]
    if level == 2:
        city = code[:4] + "00"
        if city in linked:
            return city
    return code[:2] + "0000"


def copy_strokes(source, target, township, coastal=False):
    sql = "SELECT s.level,s.detail,s.inherited,s.path FROM stroke s"
    if coastal:
        # Keep level 0/1/2 for the unmodified view and store clipped layer
        # variants in the 10/20/30/40 ranges. These are never catalog levels.
        sql = "SELECT scope*10+level,detail,inherited,path FROM coastal_stroke"
    if township:
        sql = sql.replace("s.path", "s.path,e.west,e.east,e.south,e.north")
        sql += " JOIN stroke_extent e ON s.id=e.id"
    strokes, rectangles, cells = [], [], []
    next_id = target.execute("SELECT COALESCE(max(id),0)+1 FROM stroke").fetchone()[0]
    for order, row in enumerate(source.execute(sql), next_id):
        strokes.append((order, *row[:4]))
        bounds = row[4:] if township else extent(row[3])
        rectangles.append((order, *bounds))
        if row[0] in (3, 7) and row[1] == 2:
            west, east, south, north = map(math.floor, bounds)
            cells.extend(((y + 90) * 360 + x + 180, order)
                         for y in range(south, north + 1) for x in range(west, east + 1))
        if len(strokes) == 4000:
            target.executemany("INSERT INTO stroke VALUES (?,?,?,?,?)", strokes)
            target.executemany("INSERT INTO stroke_extent VALUES (?,?,?,?,?)", rectangles)
            target.executemany("INSERT INTO stroke_cell VALUES (?,?)", cells)
            strokes.clear()
            rectangles.clear()
            cells.clear()
    target.executemany("INSERT INTO stroke VALUES (?,?,?,?,?)", strokes)
    target.executemany("INSERT INTO stroke_extent VALUES (?,?,?,?,?)", rectangles)
    target.executemany("INSERT INTO stroke_cell VALUES (?,?)", cells)


def build(resources, output):
    temporary = output.with_suffix(".incomplete")
    temporary.unlink(missing_ok=True)
    with connect(resources, "Boundaries") as base:
        owners = {(child, level): parent for parent, level, child in base.execute(
            "SELECT parent,child_level,code FROM center_scope_child")}
        cities = {code: code[:2] + "0000" for code, in base.execute("SELECT code FROM region WHERE level=1")}

    with closing(sqlite3.connect(temporary)) as target, target:
        target.executescript(SCHEMA)
        for name in ("Boundaries", "HongKongMacau", "TaiwanLocal", "Townships"):
            township = name == "Townships"
            with connect(resources, name) as source:
                joined = "LEFT JOIN township_spatial t ON t.code=r.code" if township else ""
                official = "COALESCE(t.official_code, '')" if township else "''"
                linked = dict(cities)
                if township:
                    linked.update(source.execute("SELECT code,parent_code FROM township_spatial"))
                sql = f"""
                    SELECT r.code,r.level,r.name,r.kind,r.parents,r.pinyin,
                        r.west,r.east,r.south,r.north,r.fit_west,r.fit_east,r.fit_south,r.fit_north,
                        r.label_x,r.label_y,r.outline,f.fallback_outline,COALESCE(f.color,0),{official}
                    FROM region r LEFT JOIN region_fill f ON f.level=r.level AND f.code=r.code {joined}
                """
                records = []
                for code, level, label, kind, parents, pinyin, *shape, official_code in source.execute(sql):
                    if not pinyin and lazy_pinyin:
                        pinyin = "".join(lazy_pinyin(label))
                    parts = unicodedata.normalize("NFKD", (pinyin or "").lower())
                    spelling = "".join(letter for letter in parts if not unicodedata.combining(letter)
                                       and not letter.isspace())
                    records.append((code, level, label, kind, parents, parent_for(code, level, owners, linked),
                                    spelling, official_code, *shape))
                target.executemany("INSERT INTO region VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)", records)
                if name == "Boundaries":
                    target.executemany("INSERT INTO scope VALUES (?,?,?,?)", source.execute(
                        "SELECT parent,child_level,outline,strokes FROM center_scope"))
                copy_strokes(source, target, township)
                if name == "Boundaries":
                    copy_strokes(source, target, False, coastal=True)
                print(f"{name}: {len(records):,} regions indexed", flush=True)
        assert target.execute("SELECT name FROM region WHERE code='350181:11201396'").fetchone() == ("海口镇",)
        assert not target.execute(
            "SELECT code FROM region WHERE parent<>'' AND parent NOT IN (SELECT code FROM region) LIMIT 1"
        ).fetchone()
    if (resources/'PlaceLabels.json').resolve() != (output.parent/'PlaceLabels.json').resolve():
        shutil.copyfile(resources/'PlaceLabels.json',output.parent/'PlaceLabels.json')
    temporary.replace(output)
    output.with_suffix(".size").write_text(str(output.stat().st_size), encoding="ascii")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("resources", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    build(args.resources, args.output)
