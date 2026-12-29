#!/usr/bin/env python3
"""Build the shared application dataset from local sources and check shared edges.

The administrative perimeter and the union of subdistricts are different objects.
All clients and generalization levels use the same parent rings. Control point
distances below are regression checks, never a substitute for a map review.
"""
from pathlib import Path
from dataclasses import replace
import argparse
from contextlib import closing
import json
import sqlite3
import shutil
import math

from shapely import make_valid, set_precision, unary_union, snap, get_coordinates, contains_xy, prepare
from shapely.geometry import Point, Polygon, MultiPoint, LineString, box
import import_boundaries as base
import build_place_labels
import import_local_boundaries as local
import build_center_scopes as scopes

GRID = 1 / base.SCALE


def polygons(geom):
    return list(local.parts(geom, 'Polygon'))


def clean(geom):
    polys = polygons(make_valid(geom) if not geom.is_valid else geom)
    if not polys:
        raise ValueError("No polygon coverage")
    return set_precision(unary_union(polys), GRID)


def lists(geom):
    return [[[base.point(x, y) for x, y in ring.coords] for ring in (p.exterior, *p.interiors)]
            for p in polygons(geom)]


def from_lists(groups):
    def coords(ring):
        return [(x*GRID, y*GRID) for x, y in map(base.xy, ring)]
    return clean(unary_union([make_valid(Polygon(coords(group[0]), list(map(coords, group[1:]))))
                              for group in groups]))


def check_points(geom, controls, count, name):
    if len(controls) != count or not geom.is_valid:
        raise ValueError(f"Invalid {name} inputs")
    misses = [i for i, point in enumerate(controls,1)
              if geom.boundary.distance(Point(point)) > 0.000002]
    if misses:
        raise ValueError(f"{name} boundary misses reference points {misses}")
    print(f"{name}: {count} reference points, polygon range {geom.bounds}", flush=True)


def macau_reference(refs):
    # The numbered points in Order 665 use WGS84. Do not infer boundaries
    # from the temporary delegation of jurisdiction over nearby land.
    controls = json.loads((refs/'mo2-points.json').read_text())
    handler = local.Relations({1867188})
    handler.apply_file(str(refs/'macao-full.osm'), locations=True)
    # The largest OSM component has the wall and artificial-island detail.
    # Components outside the administrative area are not part of this outline.
    primary = max(polygons(handler.geometries[1867188][0]), key=lambda g:g.area)
    shape = list(primary.exterior.coords)[:-1]
    def index(n):
        pt = controls[n-1]
        i = min(range(len(shape)), key=lambda k:math.dist(pt,shape[k]))
        if math.dist(pt,shape[i]) > 0.000002:
            raise ValueError(f"Unmatched Macao reference point {n}")
        return i
    if (index(5)-index(4)) % len(shape) != 1:
        shape.reverse()
    ring = []
    for n, pt in enumerate(controls, 1):
        ring.append(pt)
        # The curved wall (5–9) and the completed bridge port (59–60)
        # need a terrestrial path. All other marine links are straight.
        if n in (5,6,7,8,59):
            i,j = index(n),index(n+1)
            count = (j-i) % len(shape)
            via = (shape+shape)[i+1:i+count]
            if count == 0 or count > 20:
                raise ValueError(f"Recheck Macau path at {n}")
            ring.extend(via)
    geom = set_precision(Polygon(ring), GRID)
    check_points(geom,controls,63,'Macao')
    return geom


def inside(regions, parent_for):
    result=[]
    for item in regions:
        parent = parent_for(item)
        geom = item.geometry
        if not parent.covers(geom):
            geom = clean(geom.intersection(parent))
        if geom.area < 0.70*item.geometry.area:
            raise ValueError(f"Review clipping of {item.id}")
        result.append(replace(item,geometry=geom))
    return result


def local_layers(inputs,refs):
    hk=local.osm_regions(inputs/'hong-kong-geofabrik.osm.pbf',local.HONG_KONG_NAMES,
                         '香港特别行政区','810000')
    mo=local.osm_regions(inputs/'macau.osm.pbf',local.MACAU_NAMES,
                         '澳门特别行政区','820000',inputs/'carmo.osm')
    county, town=local.taiwan_regions(inputs/'taiwan-counties-sample.geojson',
                                     inputs/'taiwan-townships-sample.geojson')
    hk_area=clean(unary_union([r.geometry for r in hk]))
    check_points(hk_area,json.loads((refs/'hk-points.json').read_text()),31,'Hong Kong')
    mo_area=macau_reference(refs)
    mo=inside(mo,lambda item:mo_area)
    tw_area=clean(local.without_interior_holes(unary_union([r.geometry for r in county])))
    by_id={r.id:r.geometry for r in county}
    town=inside(town,lambda item:by_id[item.id.rsplit(':',1)[0]])
    for code,lon,lat in [('TW-ILA',124.5583,25.922),('TW-ILA',123.4733,25.7433),
                         ('TW-ILA',123.6817,25.9233),('TW-PIF',120.826,21.758)]:
        probe = box(lon-.005,lat-.005,lon+.005,lat+.005)
        if not by_id['710000:'+code].intersects(probe) or not any(
                r.id.startswith('710000:'+code+':') and r.geometry.intersects(probe) for r in town):
            raise ValueError(f"Missing island geometry {code} at {lon},{lat}")
    print('Taiwan local levels:',len(county),len(town),tw_area.bounds,flush=True)
    return {'810000':hk_area,'820000':mo_area,'710000':tw_area},hk,mo,county,town


def vertices(shape):
    return {base.point(x, y) for x, y in get_coordinates(shape)}


def street_features(path, shape):
    w, s, e, n = shape.bounds
    with closing(sqlite3.connect(path.resolve().as_uri()+"?mode=ro", uri=True)) as db:
        regions = {c:scopes.geometry(raw) for c,raw in db.execute("""
            SELECT code, outline FROM region
            WHERE west<? AND east>? AND south<? AND north>?""", (e,w,n,s))}
        lines = {c:[LineString(p) for p in local.decode_paths(raw)] for c,raw in db.execute("""
            SELECT id, path FROM stroke JOIN stroke_extent USING(id)
            WHERE west<? AND east>? AND south<? AND north>?""", (e,w,n,s))}
    return regions, lines


def align_clipped_streets(db, perimeter, diagonal):
    """The county-visible mode uses a second polygon. Node it independently."""
    samples = MultiPoint(get_coordinates(perimeter))
    w, s, e, n = perimeter.bounds
    changed = set()
    for code, mask in db.execute("""SELECT r.code, f.fallback_outline
            FROM region r JOIN region_fill f USING(code)
            WHERE f.fallback_outline IS NOT NULL AND r.west<? AND r.east>?
              AND r.south<? AND r.north>?""",(e,w,n,s)).fetchall():
        area = scopes.geometry(mask)
        if area.intersection(perimeter).area <= 1e-14:
            continue
        adjusted = snap(area, samples, diagonal)
        if not adjusted.is_valid or not vertices(area) <= vertices(adjusted):
            raise ValueError(f"Recheck clipped street {code}")
        raw = scopes.encoded_outline(adjusted)
        fixed = scopes.geometry(raw)
        if (fixed.intersection(perimeter).area > 1e-14
                or fixed.boundary.hausdorff_distance(area.boundary) > diagonal):
            raise ValueError(f"Recheck local edge for clipped street {code}")
        db.execute("UPDATE region_fill SET fallback_outline=? WHERE code=? AND level=3", (raw,code))
        changed.add(code)
    return changed


def harmonize_streets(path, perimeter, diagonal, regions, lines):
    """Keep the same SAR edge in the all-streets and county-clipped variants.

    Only adjust features intersecting the SAR. The stroke index contains
    shared and unshared pieces separately, split at the county style margin.
    Never remove a vertex unless the replacement subpath is already part of
    the perimeter. Abort for a new conflict instead of generalizing a fix.
    """
    samples = MultiPoint(get_coordinates(perimeter))
    changed = strokes = 0
    with closing(sqlite3.connect(path)) as db, db:
        for code, area in regions.items():
            if not area.intersects(perimeter):
                continue
            new = snap(area, samples, diagonal)
            if not new.is_valid:
                raise ValueError(f"Check street {code}")
            raw = scopes.encoded_outline(new.difference(perimeter))
            fixed = scopes.geometry(raw)
            if (not fixed.is_valid or fixed.intersection(perimeter).area > 1e-14
                    or fixed.symmetric_difference(area).area > 5e-9
                    or fixed.boundary.hausdorff_distance(area.boundary) > 5*GRID):
                raise ValueError(f"Check street clipping at {code}")
            if area.equals(fixed):
                continue
            w,s,e,n = fixed.bounds
            db.execute("UPDATE region SET outline=?, west=?,east=?,south=?,north=? WHERE code=?",
                       (raw,w,e,s,n,code))
            db.execute("""UPDATE township_extent SET west=?,east=?,south=?,north=?
                WHERE id=(SELECT id FROM township_spatial WHERE code=?)""", (w,e,s,n,code))
            changed += 1
        changed += len(align_clipped_streets(db, perimeter, diagonal))
        for oid, paths in lines.items():
            revised = []
            if not any(line.intersects(perimeter) for line in paths):
                continue
            for line in paths:
                aligned = list(snap(line,samples,diagonal).coords)
                retained = [p for p in aligned if not perimeter.contains(Point(p))]
                if len(retained)<2 or retained[0]!=aligned[0] or retained[-1]!=aligned[-1]:
                    raise ValueError(f"Check edge endpoints {oid}")
                fixed = LineString(retained)
                if (not perimeter.relate_pattern(fixed, 'FF*******')
                        or not fixed.difference(LineString(aligned)).difference(perimeter.boundary).is_empty
                        or line.hausdorff_distance(fixed)>5*GRID):
                    raise ValueError(f"Unexpected SAR edge conflict in street stroke {oid}")
                revised.append([base.point(x,y) for x,y in retained])
            raw = base.encode(revised)
            if db.execute("SELECT path FROM stroke WHERE id=?", (oid,)).fetchone()[0] == raw:
                continue
            db.execute("UPDATE stroke SET path=? WHERE id=?", (raw,oid))
            db.execute("UPDATE stroke_extent SET west=?,east=?,south=?,north=? WHERE id=?",
                       (*(value/base.SCALE for value in base.bounds(pt for r in revised for pt in r)),oid))
            strokes += 1
    print(f"Checked {len(regions)} nearby streets, adjusted {changed} outlines and {strokes} strokes",flush=True)


def common_nodes(source, outlines, hk, mo, street_path):
    """Node the two sides of the same edge *after* quantizing intersections.

    Intersection points round to the database grid. Insert those nodes on the
    matching edge too. This avoids tiny triangles with two different owners.
    Never discard a pre-existing perimeter point or move the line more than
    the diagonal rounding error of one output grid cell.
    """
    coverage = unary_union([outlines['810000'], outlines['820000']])
    adjusted = {}
    for level, layer in enumerate(base.LEVELS):
        path = source / f"{layer}.gpkg"
        with closing(sqlite3.connect(path.resolve().as_uri()+"?mode=ro", uri=True)) as db:
            for code, *_, blob in base.rows(db, level):
                if not code or not (code == "440000" or code.startswith(("4403", "4404"))):
                    continue
                shape = from_lists(list(base.polygons(blob)))
                if not shape.intersects(coverage):
                    continue
                new = clean(shape.difference(coverage))
                if new.area < .98*shape.area:
                    raise ValueError(f"Review provincial overlap for {code}")
                if new.area < shape.area - 1e-12:
                    adjusted[code] = new

    protected = set()
    nearby = coverage.boundary.buffer(max(base.TOLERANCES[0])*GRID + 2*GRID)
    prepare(nearby)
    for shape in adjusted.values():
        locations = get_coordinates(shape)
        close = locations[contains_xy(nearby, locations[:,0], locations[:,1])]
        protected.update(base.point(x,y) for x,y in close)
    diagonal = (math.sqrt(0.5) + 1e-6) * GRID
    for code, items in (('810000', hk), ('820000', mo)):
        shape = outlines[code]
        # Only add points already on a rounded edge of an adjacent feature.
        adjacent = set(protected)
        regions, lines = street_features(street_path, shape)
        for area in regions.values():
            adjacent.update(vertices(area))
        for paths in lines.values():
            for line in paths:
                adjacent.update(vertices(line))
        for item in items:
            adjacent.update(vertices(item.geometry))
        additions = sorted(adjacent - vertices(shape))
        samples = [(x*GRID, y*GRID) for x,y in map(base.xy,additions)]
        samples = [p for p in samples if shape.boundary.distance(Point(p)) <= diagonal]
        noded = set_precision(snap(shape, MultiPoint(samples), diagonal), GRID)
        if (not noded.is_valid or not vertices(shape) <= vertices(noded)
                or noded.boundary.hausdorff_distance(shape.boundary) > diagonal):
            raise ValueError(f"Recheck perimeter precision of {code}")
        outlines[code] = noded
        protected.update(vertices(noded))
        # A third polygon can touch an existing shared edge. Insert that
        # intersection into both neighbors without changing any endpoints.
        samples = MultiPoint(get_coordinates(noded))
        for child, target in list(adjusted.items()):
            updated = set_precision(snap(target, samples, diagonal), GRID)
            if not updated.is_valid or not vertices(target) <= vertices(updated):
                raise ValueError(f"Recheck common vertices of {child}")
            adjusted[child] = updated
        for index, item in enumerate(items):
            original = set_precision(item.geometry, GRID)
            updated = set_precision(snap(original, samples, diagonal), GRID)
            if not updated.is_valid or not vertices(original) <= vertices(updated):
                raise ValueError(f"Recheck local vertices of {item.id}")
            items[index] = replace(item, geometry=updated)
        # Check the actual wire format, including rounding and even/odd fill.
        parent = scopes.geometry(base.encode([r for group in lists(noded) for r in group]))
        harmonize_streets(street_path, parent, diagonal, regions, lines)
        for child, target in adjusted.items():
            level = 0 if child.endswith("0000") else 1 if child.endswith("00") else 2
            for tolerance in base.TOLERANCES[level]:
                rings = [base.simplify_shared(r,tolerance,protected)
                         for group in lists(target) for r in group]
                overlap = scopes.geometry(base.encode(rings)).intersection(parent).area
                if overlap > 1e-14:
                    raise ValueError(f"Recheck overlap {code}/{child} at {tolerance}: {overlap}")
        for item in items:
            local_shape = scopes.geometry(base.encode([r for group in lists(item.geometry) for r in group]))
            if local_shape.difference(parent).area > 1e-14:
                raise ValueError(f"Recheck local spillover for {item.id}")
        print(f"{code}: {len(vertices(noded)-vertices(shape))} shared perimeter nodes",flush=True)

    replacement = {code:lists(g) for code,g in {**adjusted, **outlines}.items()}
    def adjusted_groups(code, level, groups):
        return replacement.get(code, groups)
    return adjusted_groups, protected


def build(args):
    results = args.output
    if results.resolve()==args.resources.resolve():
        raise ValueError("Choose a new output directory")
    results.mkdir(exist_ok=True, parents=True)
    extents,hk,mo,county,town=local_layers(args.local,args.refs)
    schema=results/'Boundaries.sqlite'
    street_path = results/'Townships.sqlite'
    shutil.copyfile(args.resources/'Townships.sqlite', street_path)
    adjust, protected = common_nodes(args.source,extents,hk,mo,street_path)
    base.build(args.source, schema, adjust, protected)
    local.build_database(schema,results/'HongKongMacau.sqlite',[
        (4,hk,{2:0}),(5,mo,{2:0})],{4:extents['810000'],5:extents['820000']})
    local.build_database(schema,results/'TaiwanLocal.sqlite',[
        (6,county,{0:2200,1:420,2:0}),(7,town,{0:900,1:140,2:0})],{6:extents['710000']})
    local.write_coastal_strokes(schema)
    scopes.build(results)
    build_place_labels.build(results, args.refs)
    for file in results.glob('*.sqlite'):
        with closing(sqlite3.connect(file)) as db:
            assert db.execute('PRAGMA quick_check').fetchone()==('ok',)
            print(file.name, db.execute('SELECT level,count(*) FROM region GROUP BY level').fetchall(),flush=True)


if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__)
    for option in ('source','local','refs','resources','output'):
        ap.add_argument('--'+option,type=Path,required=True)
    build(ap.parse_args())
