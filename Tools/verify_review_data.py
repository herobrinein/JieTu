#!/usr/bin/env python3
"""Check the current JieTu map dataset. This is not a map approval."""
import argparse
from contextlib import closing
from pathlib import Path
import json
import sqlite3
from shapely.geometry import Point, LineString, Polygon, box
from shapely import STRtree, get_parts, unary_union
from build_center_scopes import geometry
from import_local_boundaries import decode_paths
import import_boundaries as base_data

EXPECTED = {
    'Boundaries':{0:34,1:333,2:2845}, 'Townships':{3:19383},
    'HongKongMacau':{4:18,5:8}, 'TaiwanLocal':{6:20,7:358}
}
MAIN_TAIWAN = box(119.30,21.74,122.22,25.66)
OFFSHORE = box(123.40,25.69,124.59,25.96)
TOLERANCE = 1e-14


def require(test, issue):
    if not test:
        raise ValueError(issue)


def open_db(root, table):
    uri = (root/(table+'.sqlite')).resolve().as_uri()+'?mode=ro'
    return closing(sqlite3.connect(uri,uri=True))


def region(db, code):
    row=db.execute('SELECT outline FROM region WHERE code=?',(code,)).fetchone()
    require(row is not None, f"Missing region {code}")
    return geometry(row[0])


def check_shared_edges(db, source=None):
    """Check rendered rings and compare any same-level overlap with the input."""
    for level, layer in enumerate(base_data.LEVELS):
        ids, shapes = [], []
        for code, blob in db.execute("SELECT code,outline FROM region WHERE level=? ORDER BY code", (level,)):
            for ring in decode_paths(blob):
                require(len(ring) >= 4 and ring[0] == ring[-1] and Polygon(ring).is_valid,
                        f"Invalid closed ring in {code}")
            shape = geometry(blob)
            require(shape.is_valid and not shape.is_empty, f"Invalid fill in {code}")
            ids.append(code)
            shapes.append(shape)
        index = STRtree(shapes)
        remaining = {}
        for i, shape in enumerate(shapes):
            for j in index.query(shape):
                if j <= i:
                    continue
                overlap = shape.intersection(shapes[j]).area
                if overlap > TOLERANCE:
                    remaining[ids[i], ids[j]] = overlap
        if level == 0:
            require(not remaining, f"Overlapping province outlines {sorted(remaining)}")
        print(layer, len(shapes), "filled regions, overlapping pairs", len(remaining))
        if not remaining or source is None:
            continue
        pending = {code for pair in remaining for code in pair}
        original = {}
        uri = (source / f"{layer}.gpkg").resolve().as_uri() + "?mode=ro"
        with closing(sqlite3.connect(uri, uri=True)) as raw:
            for code, *_, blob in base_data.rows(raw, level):
                if code in pending:
                    rings = [r for group in base_data.polygons(blob) for r in group]
                    original[code] = geometry(base_data.encode(rings))
        for (a, b), overlap in remaining.items():
            prior = original[a].intersection(original[b]).area
            require(overlap <= prior + TOLERANCE, f"New overlap between {a} and {b}")


def verify(root, refs, source=None):
    for table, expected in EXPECTED.items():
        with open_db(root,table) as db:
            require(db.execute("PRAGMA integrity_check").fetchone()==("ok",), table)
            counts=dict(db.execute('SELECT level,count(*) FROM region GROUP BY level'))
            require(counts==expected, f"Reconcile changed coverage {table} {counts}")
            print(table,counts)
    labels=json.loads((root/'PlaceLabels.json').read_text(encoding='utf8'))
    places={s['name']:Point(s['lon'],s['lat']) for s in labels}
    require(len(places)==len(labels),'Duplicate review label')
    with open_db(root,'Boundaries') as base, open_db(root,'TaiwanLocal') as tw:
        check_shared_edges(base, source)
        for code,w,e,s,n,fw,fe,fs,fn,raw in base.execute("""SELECT code,west,east,south,north,
                fit_west,fit_east,fit_south,fit_north,outline FROM region
                WHERE level=0 OR code IN ('460300','460302','460303')"""):
            require((w,e,s,n)==(fw,fe,fs,fn),f"Incomplete default fit {code}")
            for ring in decode_paths(raw):
                require(len(ring)>=4 and ring[0]==ring[-1],f"Open ring in {code}")
                require(all(w<=x<=e and s<=y<=n for x,y in ring),f"Extent omits vertices in {code}")
        for name,code in [('钓鱼岛','710000'),('赤尾屿','710000'),('黄尾屿','710000'),('七星岩','710000'),
                          ('北小岛','710000'),('南小岛','710000'),('北屿','710000'),('南屿','710000'),
                          ('彭佳屿','710000'),('绿岛','710000'),('兰屿','710000'),
                          ('黄岩岛','460000'),('曾母暗沙','460000'),('东沙群岛','440000')]:
            pt=places[name]
            require(region(base,code).covers(pt), f"Review label placement {name}")
            if code=='710000':
                for level in (6,7):
                    local=tw.execute("""SELECT outline FROM region WHERE level=?
                          AND west<=? AND east>=? AND south<=? AND north>=?""",(level,pt.x,pt.x,pt.y,pt.y))
                    require(any(geometry(r[0]).covers(pt) for r in local),f"Check {name}, level {level}")
            print('Matched',name,code)
        coverage=unary_union([MAIN_TAIWAN,OFFSHORE])
        for code,raw in tw.execute('SELECT code,outline FROM region'):
            for path in decode_paths(raw):
                require(coverage.covers(LineString(path)),f"Outside local layer activation range {code}")
        require(coverage.covers(region(base,'710000')),'Incomplete province layer activation')
        for row in labels:
            if row.get('rank'):
                role={1:'省级行政中心',2:'地级行政中心'}[row['rank']]
                point=places[row['name']]
                candidates=tw.execute("SELECT outline FROM region WHERE level=6 AND kind=?",(role,))
                require(any(geometry(x[0]).contains(point) for x in candidates),f"Recheck city {row['name']}")
        require([r['rank'] for r in labels if 'rank' in r].count(1)==1,'Check provincial center')
        require([r['rank'] for r in labels if 'rank' in r].count(2)==5,'Check other centers')
        lake=next(s for s in labels if s['name']=='长白山天池（白头山天池）')
        x,y,scale=lake['lon'],lake['lat'],lake['maximum']
        require(lake.get('placement')=='northwest' and region(base,'220000').contains(
            box(x-180*scale/81000,y-.001,x+.001,y+44*scale/110000)),'Check lake caption')
        for code,level,other,count,adjacent in [
            ('810000',4,'hk',31,['440000','440300','440303','440304','440308']),
            ('820000',5,'mo2',63,['440000','440400','440402'])]:
            points=json.loads((refs/(other+'-points.json')).read_text())
            require(len(points)==count,'Missing control points')
            area=region(base,code)
            distances=[area.boundary.distance(Point(x,y)) for x,y in points]
            require(max(distances) < .000000708, f"Changed reference point {code}")
            for neighbor in adjacent:
                require(area.intersection(region(base,neighbor)).area<TOLERANCE, f"Overlap {code}/{neighbor}")
            w,s,e,n=area.bounds
            with open_db(root,'HongKongMacau') as db:
                for child,outline in db.execute('SELECT code,outline FROM region WHERE level=?',(level,)):
                    require(geometry(outline).difference(area).area<TOLERANCE, f"Review {child} perimeter")
                for detail, source, tier in [(0,base,0),(1,base,0),(2,base,0),(2,db,-level)]:
                    vertices=set()
                    for path, in source.execute("SELECT path FROM stroke WHERE level=? AND detail=?",(tier,detail)):
                        for line in decode_paths(path):
                            vertices.update((x,y) for x,y in line if w-.01<x<e+.01 and s-.01<y<n+.01)
                    missing=[i+1 for i,(x,y) in enumerate(points) if (round(x,6),round(y,6))not in vertices]
                    require(not missing,f"{code} stroke {tier}/{detail} missing controls {missing}")
            with open_db(root,'Townships') as db:
                candidates=0
                for town,raw,clip in db.execute("""SELECT code,outline,fallback_outline FROM region
                        JOIN region_fill USING(code) WHERE west<? AND east>? AND south<? AND north>?""",(e,w,n,s)):
                    candidates+=1
                    for outline in (raw,clip or raw):
                        require(area.intersection(geometry(outline)).area<TOLERANCE,f"Street overlap {town}")
                paths=0
                for number,path in db.execute("""SELECT id,path FROM stroke JOIN stroke_extent USING(id)
                        WHERE west<? AND east>? AND south<? AND north>?""",(e,w,n,s)):
                    paths+=1
                    for line in decode_paths(path):
                        require(area.relate_pattern(LineString(line),'FF*******'),f"Street line in SAR {number}")
                print(code,'controls',count,'x 4 stroke layers, nearby streets',candidates,'strokes',paths)
        print('Snapshot checks passed.')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('resources',type=Path)
    parser.add_argument('references',type=Path)
    parser.add_argument('--source', type=Path, help='CTAmap directory for checking residual overlap')
    opts=parser.parse_args()
    verify(opts.resources,opts.references,opts.source)
