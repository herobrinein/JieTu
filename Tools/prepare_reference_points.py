#!/usr/bin/env python3
"""Read local copies of the State Council texts and the same offline basemap.
Prepares regression inputs for the internal map. No network calls or downloads.
"""
import argparse
import gzip
import json
import math
from pathlib import Path
import re
from mapbox_vector_tile import decode
from pmtiles.reader import MmapSource, Reader
from shapely.geometry import Point, shape, mapping
import numpy as np
from shapely import get_parts, transform


def controls(text, count):
    normalized = re.sub(r"\s+", "", text)
    if "WGS84" not in normalized:
        raise ValueError("Check the coordinate reference system in the source")
    expression = r"北纬(22)°([0-9]{1,2})′(?:([0-9.]+)″)?，东经(11[34])°([0-9]{1,2})′(?:([0-9.]+)″)?"
    values = []
    for y,m,s,x,o,d in re.findall(expression, normalized):
        values.append([float(x)+float(o)/60+float(d or 0)/3600,
                       float(y)+float(m)/60+float(s or 0)/3600])
    if len(values) != count:
        raise ValueError(f"Expected {count} reference points, got {len(values)}")
    return values


def water_area(tiles):
    # Locate this named lake in two existing Protomaps zooms. The seed is used
    # only to select a water body. Its position is never emitted as an anchor.
    seed = Point(128.057,42.015)
    common = None
    with tiles.open("rb") as stream:
        archive = Reader(MmapSource(stream))
        for z in (7,8):
            x = int((seed.x+180)/360*2**z)
            y = int((1-math.asinh(math.tan(math.radians(seed.y)))/math.pi)/2*2**z)
            water = decode(gzip.decompress(archive.get(z,x,y)),
                           default_options={"y_coord_down":True})["water"]
            n = water["extent"]
            def position(i,j):
                return (360*(x+i/n)/2**z-180,
                        np.degrees(np.arctan(np.sinh(np.pi*(1-2*(y+j/n)/2**z)))))
            bodies = [g for f in water["features"] if f["geometry"]["type"].endswith("Polygon")
                      for g in get_parts(transform(shape(f["geometry"]),position,interleaved=False)) if g.contains(seed)]
            if len(bodies)!=1 or not bodies[0].is_valid:
                raise ValueError(f"Recheck lake at zoom {z}")
            common = bodies[0] if common is None else common.intersection(bodies[0])
    return mapping(common)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input",type=Path,help="Local text directory with hk.txt and mo2.txt")
    parser.add_argument("overview",type=Path,help="Local overview.pmtiles")
    parser.add_argument("out",type=Path)
    args=parser.parse_args()
    refs={k+"-points":controls((args.input/(k+".txt")).read_text(encoding="utf-8"),n)
          for k,n in [("hk",31),("mo2",63)]}
    refs["shared-lake"]=water_area(args.overview)
    args.out.mkdir(parents=True, exist_ok=True)
    for name, values in refs.items():
        (args.out/(name+".json")).write_text(json.dumps(values,indent=1), encoding="utf-8")


if __name__=="__main__":
    main()
