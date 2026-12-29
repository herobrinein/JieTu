"""Derive small-scale name anchors from the bundled polygons, not map pins.

The search windows only select preexisting geometry. A label anchor has no
effect on area, ownership, hit-testing or distance measurement.
"""
import json
import sqlite3
from pathlib import Path
from contextlib import closing
from shapely.geometry import Polygon, box
from import_local_boundaries import decode_paths
# The labels identify the islands or groups near the chosen source components.
# Diaoyudao: https://www.fmprc.gov.cn/diaoyudao/chn/zrhj/201510/t20151009_8520998.htm
# Huangyan: https://www.mod.gov.cn/gfbw/qwfb/16350811.html
# Zengmu: https://scsi.xmu.edu.cn/info/1210/4370.htm
SITES = [
    # name, parent province, local component search window, preferred side, minimum m/point
    ('钓鱼岛', '710000', (123.44,25.71,123.51,25.78), 1, 3),
    ('赤尾屿', '710000', (124.55,25.92,124.57,25.93), 1, 3),
    ('曾母暗沙', '460000', (112.24,3.93,112.30,3.98), 1, 25),
    ('黄岩岛', '460000', (117.69,15.09,117.86,15.25), 1, 25),
    ('东沙群岛', '440000', (116.69,20.68,116.75,20.72), 1, 50),
    ('西沙群岛', '460000', (111.5,15.5,112.7,17.2), -1, 250),
    ('中沙群岛', '460000', (113.6,15.3,115.0,16.4), 1, 250),
    ('南沙群岛', '460000', (113.3,8.8,115.0,10.7), -1, 350),
    ('黄尾屿', '710000', (123.66,25.91,123.71,25.95), -1, 3),
    ('七星岩', '710000', (120.82,21.75,120.83,21.77), 1, 1),
    ('彭佳屿', '710000', (122.07,25.62,122.09,25.64), 1, 1),
    ('兰屿', '710000', (121.49,22.00,121.61,22.11), 1, 3),
    ('绿岛', '710000', (121.45,22.63,121.52,22.70), 1, 3),
    ('澎湖列岛', '710000', (119.5,23.42,119.7,23.7), -1, 100)
]


def build(resources, references):
    labels=[]
    with closing(sqlite3.connect((resources/'Boundaries.sqlite').resolve().as_uri()+'?mode=ro',uri=True)) as db:
        shapes={c: [Polygon(ring) for ring in decode_paths(blob)]
                for c,blob in db.execute("SELECT code,outline FROM region WHERE code IN ('710000','460000','440000')")}
    limits={'七星岩':2300, '黄尾屿':2300, '彭佳屿':870, '澎湖列岛':2200, '兰屿':1100, '绿岛':850}
    for name,code,rect,side,minimum in SITES:
        if name in ('钓鱼岛','黄尾屿','赤尾屿','曾母暗沙','黄岩岛'):
            minimum=0
        region=box(*rect)
        candidates=[s for s in shapes[code] if region.covers(s.representative_point())]
        if not candidates:
            raise ValueError(f'No matching polygon for {name}. Inspect source before changing the filter.')
        site=max(candidates,key=lambda g:g.area).representative_point()
        labels.append({'name':name,'lon':round(site.x,6),'lat':round(site.y,6),'side':side,
                       'minimum':minimum,'maximum':limits.get(name,30000)})
    # Official positions are given to a tenth of a minute. Never draw an
    # island from such a point, or infer ownership from a nearest match.
    reference=json.loads((references/'dy-compare.json').read_text(encoding='utf-8'))
    if [r[0] for r in reference]!=list(range(1,72)):
        raise ValueError("Recheck the official island position table")
    for number,name,side,minimum,maximum in [
        (48,'北小岛',1,1,120),(52,'南小岛',1,1,120),(64,'北屿',1,1,95),
        (69,'南屿',1,1,95),(70,'飞屿、飞仔岛',-1,8,55)]:
        _,official,x,y=reference[number-1]
        if number==70:
            if reference[number][2:]!=[x,y]:
                raise ValueError("Review the combined group label")
            official+='、'+reference[number][1]
        cell=box(x-1/1200, y-1/1200, x+1/1200, y+1/1200)
        matches=[a for a in shapes['710000'] if a.intersects(cell)]
        if len(matches)!=(2 if number==70 else 1) or name!=official:
            raise ValueError(f"Check label identity for {name}")
        # Two entries have one published position. At group scale use their
        # combined caption only. Do not attach a name to either single ring.
        if len(matches)==1:
            point=matches[0].representative_point()
            x,y=point.x,point.y
        labels.append({'name':name,'lon':round(x,6),'lat':round(y,6),'side':side,
                       'minimum':minimum,'maximum':maximum})
    # For this border lake the full caption must stay northwest of its
    # anchor, entirely in the Jilin polygon. Validate a conservative envelope
    # of 180 by 44 display units at the largest allowed ground scale.
    from shapely.geometry import shape
    from shapely.ops import polylabel
    from build_center_scopes import geometry
    lake=shape(json.loads((references/'shared-lake.json').read_text()))
    with closing(sqlite3.connect((resources/'Boundaries.sqlite').resolve().as_uri()+'?mode=ro',uri=True)) as db:
        province=geometry(db.execute("SELECT outline FROM region WHERE code='220000'").fetchone()[0])
    inside=lake.intersection(province)
    if inside.geom_type!='Polygon' or not inside.is_valid:
        raise ValueError("Recheck the common lake geometry")
    point=polylabel(inside,tolerance=1e-6)
    x,y=round(point.x,5),round(point.y,5)
    maximum=150
    envelope=box(x-180*maximum/81000,y-.001,x+.001,y+44*maximum/110000)
    if not province.contains(envelope):
        raise ValueError("Lake caption would be too close to the boundary")
    labels.append({'name':'长白山天池（白头山天池）','lon':x,'lat':y,'side':-1,
                   'minimum':0,'maximum':maximum,'placement':'northwest'})
    # Use generalized city name positions in the existing Protomaps extract.
    # These are not navigation targets, survey points or building locations.
    cities=json.loads((references/'cities.json').read_text(encoding='utf-8'))
    ids={'台北市':('TW-TPE',1),'新北市':('TW-NWT',-1),'桃园市':('TW-TAO',-1),
         '台中市':('TW-TXG',-1),'台南市':('TW-TNN',-1),'高雄市':('TW-KHH',1)}
    from shapely.geometry import Point
    with closing(sqlite3.connect((resources/'TaiwanLocal.sqlite').resolve().as_uri()+'?mode=ro',uri=True)) as db:
        for name,(code,side) in ids.items():
            z,lon,lat,en,wikidata=cities[name]
            raw,role=db.execute('SELECT outline,kind FROM region WHERE code=?',('710000:'+code,)).fetchone()
            assert geometry(raw).contains(Point(lon,lat)) and role in ('省级行政中心','地级行政中心')
            labels.append({'name':name,'rank':1 if role=='省级行政中心' else 2,'lon':round(lon,5),
                           'lat':round(lat,5),'side':side,'minimum':110,'maximum':2150})
    (resources/'PlaceLabels.json').write_text(json.dumps(labels,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')


if __name__=='__main__':
    import sys
    build(Path(sys.argv[1]),Path(sys.argv[2]))
