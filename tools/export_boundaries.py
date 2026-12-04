#!/usr/bin/env python3
"""Create the pilot map's WGS 84 overlay from the same databases as JieTu iOS."""

import argparse
import json
import sqlite3
from contextlib import closing
from pathlib import Path

from shapely import make_valid
from shapely.geometry import LineString, MultiPolygon, Point, Polygon, box, mapping
from shapely.geometry.polygon import orient

PILOT = (117.55, 24.75, 121.18, 27.25)
HAIKOU = "350181:11201396"


def paths(data):
    source = iter(data)

    def unsigned():
        value = 0
        for shift in range(0, 35, 7):
            byte = next(source)
            value |= (byte & 127) << shift
            if byte < 128:
                return value
        raise ValueError("Invalid boundary coordinate")

    def signed():
        value = unsigned()
        return (value >> 1) ^ -(value & 1)

    result = []
    for _ in range(unsigned()):
        lon = lat = 0
        line = []
        for _ in range(unsigned()):
            lon += signed()
            lat += signed()
            line.append((lon / 1_000_000, lat / 1_000_000))
        if len(line) >= 2:
            result.append(line)
    return result


def parts(geometry, geometry_type):
    if geometry.is_empty:
        return []
    if geometry.geom_type == geometry_type:
        return [geometry]
    return [part for child in getattr(geometry, "geoms", ()) for part in parts(child, geometry_type)]


def polygons(rings, area):
    rings = sorted((Polygon(ring) for ring in rings if len(ring) >= 4),
                   key=lambda ring: ring.area, reverse=True)
    ancestors, holes = [], {}
    for index, ring in enumerate(rings):
        interior = ring.representative_point()
        parent = next((i for i in reversed(range(index)) if rings[i].covers(interior)), None)
        depth = 0 if parent is None else ancestors[parent] + 1
        ancestors.append(depth)
        if depth % 2:
            holes.setdefault(parent, []).append(ring.exterior.coords)
    output = []
    for index, ring in enumerate(rings):
        if ancestors[index] % 2:
            continue
        shape = make_valid(Polygon(ring.exterior, holes.get(index, [])))
        output.extend(orient(p) for p in parts(shape.intersection(area), "Polygon"))
    return MultiPolygon(output)


def feature(geometry, **properties):
    return {"type": "Feature", "geometry": geometry, "properties": properties}


def write(destination, features):
    with destination.open("w", encoding="utf-8") as output:
        json.dump({"type": "FeatureCollection", "features": features}, output,
                  ensure_ascii=False, separators=(",", ":"))
    print(f"{destination.name}: {len(features)} features, {destination.stat().st_size:,} bytes")


def connect(resources, name):
    return closing(sqlite3.connect((resources / f"{name}.sqlite").resolve().as_uri() + "?mode=ro", uri=True))


def export(resources, output):
    output.mkdir(parents=True, exist_ok=True)
    area = box(*PILOT)
    west, south, east, north = PILOT
    overlap = (east, west, north, south)
    lines, fills, labels = [], [], []
    for dataset in ("Boundaries", "Townships"):
        with connect(resources, dataset) as db:
            is_township = dataset == "Townships"
            if is_township:
                rows = db.execute("""
                    SELECT level, inherited, path FROM stroke s JOIN stroke_extent e ON s.id=e.id
                    WHERE e.west<=? AND e.east>=? AND e.south<=? AND e.north>=?
                    """, overlap)
            else:
                rows = db.execute("""
                    SELECT level, inherited, path FROM stroke
                    WHERE (level=0 AND detail=0) OR (level IN (1,2) AND detail=2)
                    """)
            for level, inherited, blob in rows:
                for line in paths(blob):
                    if level == 0:
                        segments = [line]
                    else:
                        lon, lat = zip(*line)
                        if min(lon) > east or max(lon) < west or min(lat) > north or max(lat) < south:
                            continue
                        segments = [part.coords[:] for part in parts(LineString(line).intersection(area), "LineString")]
                    for segment in segments:
                        lines.append(feature({"type": "LineString", "coordinates": segment},
                                             level=level, inherited=inherited))

            for code, level, name, parents, lon, lat, raw, clipped, color in db.execute("""
                SELECT r.code,r.level,r.name,r.parents,r.label_x,r.label_y,r.outline,f.fallback_outline,f.color
                FROM region r LEFT JOIN region_fill f ON r.code=f.code AND r.level=f.level
                WHERE r.level=0 OR (r.west<=? AND r.east>=? AND r.south<=? AND r.north>=?)
                """, overlap):
                props = dict(level=level, code=code, name=name, parents=parents, color=(color or 0) % 8)
                if level != 0:
                    simplified = polygons(paths(clipped or raw), area).simplify(0.000015, preserve_topology=True)
                    geometry = MultiPolygon(parts(simplified, "Polygon"))
                    if geometry.is_empty:
                        continue
                    fills.append(feature(mapping(geometry), **props, extent=geometry.bounds))
                    if area.covers(Point(lon, lat)) and not geometry.covers(Point(lon, lat)):
                        anchor = max(geometry.geoms, key=lambda polygon: polygon.area).representative_point()
                        lon, lat = anchor.x, anchor.y
                if level == 0 or area.covers(Point(lon, lat)):
                    labels.append(feature({"type": "Point", "coordinates": [lon, lat]}, **props))

    assert any(value["properties"]["code"] == HAIKOU for value in fills)
    assert any(value["properties"]["code"] == HAIKOU for value in labels)
    write(output / "boundaries.geojson", lines)
    write(output / "regions.geojson", fills)
    write(output / "labels.geojson", labels)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("resources", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    export(args.resources, args.output)
