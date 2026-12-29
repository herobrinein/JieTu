#!/usr/bin/env python3
"""Export view-sized geometry groups from the JieTu SQLite resources."""

import argparse
import base64
import gzip
import json
import math
import sqlite3
import shutil
from collections import defaultdict
from contextlib import ExitStack, closing
from pathlib import Path

try:
    from pypinyin import lazy_pinyin
except ImportError:
    lazy_pinyin = None


def b64(blob):
    return base64.b64encode(blob).decode() if blob else None


def pack(path, values):
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = json.dumps(values, ensure_ascii=False, separators=(",", ":")).encode()
    path.write_bytes(gzip.compress(payload, compresslevel=5, mtime=0))


def path_bounds(blob):
    cursor = iter(blob)

    def read():
        result = 0
        for shift in range(0, 49, 7):
            byte = next(cursor)
            result |= (byte & 127) << shift
            if byte < 128:
                return result
        raise ValueError("Invalid outline encoding")

    west = south = 180_000_000
    east = north = -180_000_000
    for _ in range(read()):
        lon = lat = 0
        for _ in range(read()):
            x, y = read(), read()
            lon += (x >> 1) ^ -(x & 1)
            lat += (y >> 1) ^ -(y & 1)
            west, south, east, north = min(west, lon), min(south, lat), max(east, lon), max(north, lat)
    return [value / 1_000_000 for value in (west, south, east, north)]


def extend(current, extent):
    if current is None:
        return extent
    return [min(current[0], extent[0]), min(current[1], extent[1]),
            max(current[2], extent[2]), max(current[3], extent[3])]


def round_extent(values):
    return [math.floor(values[0] * 10000) / 10000, math.floor(values[1] * 10000) / 10000,
            math.ceil(values[2] * 10000) / 10000, math.ceil(values[3] * 10000) / 10000]


def export(resources, output):
    with ExitStack() as stack:
        databases = {name: stack.enter_context(closing(sqlite3.connect(resources / f"{name}.sqlite")))
                     for name in ("Boundaries", "Townships", "HongKongMacau", "TaiwanLocal")}
        main = databases["Boundaries"]
        owners = {}
        for parent, level, child in main.execute("SELECT parent, child_level, code FROM center_scope_child"):
            owners[child] = parent

        catalog, region_groups = [], {}
        for name, db in databases.items():
            grouped, extents = defaultdict(list), {}
            extras = "s.official_code" if name == "Townships" else "''"
            join = "LEFT JOIN township_spatial s ON s.code=r.code" if name == "Townships" else ""
            rows = db.execute(f"""SELECT r.code,r.level,r.name,r.kind,r.parents,r.pinyin,r.english,
                r.west,r.south,r.east,r.north,r.fit_west,r.fit_south,r.fit_east,r.fit_north,r.label_x,r.label_y,
                r.outline, f.fallback_outline,f.color,{extras}
                FROM region r LEFT JOIN region_fill f ON f.code=r.code AND f.level=r.level {join}
                ORDER BY r.code""")
            for row in rows:
                code, level, label, kind, parents, pinyin, english = row[:7]
                extent = list(row[7:11])
                parent = owners.get(code, "")
                group = (parent or code[:2]).replace(":", "_")
                group = f"{level}-{group}"
                if not pinyin and lazy_pinyin and level >= 3:
                    pinyin = " ".join(lazy_pinyin(label))
                catalog.append([code, level, label, kind, parents, pinyin, english, extent, list(row[11:15]),
                                list(row[15:17]), parent, group, row[20] or ""])
                grouped[group].append([code, b64(row[18] or row[17]), row[19]])
                extents[group] = extend(extents.get(group), extent)
            for key, values in grouped.items():
                path = f"regions/{key}.json.gz"
                pack(output / path, values)
                level = int(key.split("-", 1)[0])
                region_groups.setdefault(level, {})[key] = round_extent(extents[key])
            print(f"[regions] {name}: {len(grouped)} groups", flush=True)

        strokes = {}

        def write_lines(name, rows, known_extent=False):
            grouped, extents = defaultdict(list), {}
            for row in rows:
                level, detail, inherited, blob = row[:4]
                west, south, east, north = row[4:] if known_extent else path_bounds(blob)
                size = 0.85 if level == 3 else 6 if detail == 2 else 10
                block = f"{math.floor((west + east) / (2 * size))}_{math.floor((south + north) / (2 * size))}"
                key = f"{name}/{level}/{detail}"
                grouped[key, block].append([inherited, b64(blob)])
                extents[key, block] = extend(extents.get((key, block)), [west, south, east, north])
            for (key, block), values in grouped.items():
                path = f"lines/{key}/{block}.json.gz"
                pack(output / path, values)
                strokes.setdefault(key, []).append([path, round_extent(extents[key, block])])
            print(f"[lines] {name}: {len(grouped)} blocks", flush=True)

        for name in ("Boundaries", "HongKongMacau", "TaiwanLocal"):
            write_lines("base", databases[name].execute("SELECT level,detail,inherited,path FROM stroke"))
        for scope in range(1, 5):
            write_lines(f"coast{scope}", main.execute("""
                SELECT level,detail,inherited,path FROM coastal_stroke WHERE scope=?
                """, (scope,)))
        write_lines("base", databases["Townships"].execute("""
            SELECT level,detail,inherited,path,west,south,east,north
            FROM stroke s JOIN stroke_extent e ON s.id=e.id
            """), True)
        scopes = {}
        for parent, level, parent_level, w, s, e, n, outline, lines in main.execute("SELECT * FROM center_scope"):
            key = f"{parent.replace(':', '_')}-{level}"
            path = f"scopes/{key}.json.gz"
            pack(output / path, [b64(outline), b64(lines)])
            scopes.setdefault(level, []).append([parent, parent_level, round_extent([w, s, e, n]), path])
        shutil.copyfile(resources / 'PlaceLabels.json', output / 'PlaceLabels.json')
        pack(output / "catalog.json.gz", catalog)
        pack(output / "index.json.gz", {"regions": region_groups, "lines": strokes, "scopes": scopes})
        print(f"Exported {len(catalog)} regions", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("resources", type=Path)
    parser.add_argument("output", type=Path)
    options = parser.parse_args()
    export(options.resources, options.output)
