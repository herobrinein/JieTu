#!/usr/bin/env python3
"""Build Protomaps extracts with a single administrative boundary source. No network I/O.

Keeps the source's license and attribution. Remove the provider's competing
administrative layers and reindex tag tables, without decoding or resampling
retained geometry. NOT a source of approved boundary data.
"""
import argparse
from collections import Counter
from functools import lru_cache
import gzip
from pathlib import Path
from mapbox_vector_tile.Mapbox.vector_tile_pb2 import tile as Tile
from pmtiles.reader import MmapSource, Reader, all_tiles
from pmtiles.tile import Compression, zxy_to_tileid
from pmtiles.writer import Writer

NAMES = {
    "Vladivostok": "符拉迪沃斯托克（海参崴）",
    "Ussuriysk": "乌苏里斯克（双城子）",
    "Khabarovsk": "哈巴罗夫斯克（伯力）",
    "Blagoveshchensk": "布拉戈维申斯克（海兰泡）",
    "Sakhalin": "萨哈林岛（库页岛）",
    "Sakhalin Island": "萨哈林岛（库页岛）",
    "Nerchinsk": "涅尔琴斯克（尼布楚）",
    "Nikolayevsk-on-Amur": "尼古拉耶夫斯克（庙街）",
    "Nikolaevsk-on-Amur": "尼古拉耶夫斯克（庙街）",
    "Stanovoy Range": "斯塔诺夫山脉（外兴安岭）",
    "Hong Kong": "香港特别行政区", "Macau": "澳门特别行政区", "Macao": "澳门特别行政区",
    "South China Sea": "南海", "East China Sea": "东海", "Taiwan Strait": "台湾海峡",
    "Scarborough Shoal": "黄岩岛（民主礁）", "James Shoal": "曾母暗沙",
    "Senkaku Islands": "钓鱼岛及其附属岛屿", "Senkaku-shoto": "钓鱼岛及其附属岛屿",
    "Diaoyu Islands": "钓鱼岛及其附属岛屿", "Diaoyu Dao": "钓鱼岛",
    "Uotsuri Island": "钓鱼岛", "Taisho Island": "赤尾屿", "Kuba Island": "黄尾屿"
}
CITY_NAMES = {"Taipei","Taipei City","New Taipei","New Taipei City","Taoyuan","Taichung","Tainan","Kaohsiung"}
SOURCES = ("world-low", "overview", "fuzhou-detail", "sansha-detail")


def clean_layer(layer, stats):
    # Drop unused strings and dictionaries as well as the affected features.
    new = type(layer)()
    new.name = layer.name
    new.version = layer.version
    new.extent = layer.extent
    key_ids, value_ids = {}, {}
    keys = list(layer.keys)
    values = list(layer.values)
    changed = False
    for feature in layer.features:
        tags = iter(feature.tags)
        attrs = {keys[k]:values[n] for k,n in zip(tags,tags)}
        def get(key):
            field = attrs.get(key)
            return field.string_value if field is not None else ''
        kind = get('kind')
        english = get('name:en') or get('name')
        if layer.name == 'places' and kind in ('region','country'):
            stats['removed_'+kind] += 1
            changed=True
            continue
        label = NAMES.get(english)
        if layer.name == 'earth' and kind == 'island' and english == 'Taiwan':
            label = '台湾岛'
        if layer.name == 'places' and kind == 'locality':
            if english in CITY_NAMES or get('name:zh-Hans') in {'台北市','新北市','桃园市','台中市','台南市','高雄市'}:
                if 'capital' in attrs:
                    del attrs['capital']
                    stats['removed_inconsistent_rank'] += 1
                    changed=True
        if label:
            # Keep the feature identity and all non-name fields.
            attrs = {k:v for k,v in attrs.items() if not k.startswith(('name','pgf:name','alt_name'))}
            for tag in ('name','name:zh-Hans'):
                attrs[tag]=Tile.value(string_value=label)
            stats['names'] += 1
            changed=True
        entry = new.features.add()
        entry.CopyFrom(feature)
        entry.ClearField('tags')
        for key,value in attrs.items():
            if key not in key_ids:
                key_ids[key]=len(new.keys)
                new.keys.append(key)
            encoded=value.SerializeToString()
            if encoded not in value_ids:
                value_ids[encoded]=len(new.values)
                new.values.add().CopyFrom(value)
            entry.tags.extend((key_ids[key],value_ids[encoded]))
    if changed:
        layer.CopyFrom(new)
    return changed


def archive(path, dest):
    stats = Counter()
    tmp=dest.with_suffix('.tmp')
    @lru_cache(maxsize=384)
    def convert(blob):
        content=gzip.decompress(blob)
        if not any(k in content for k in (b'boundaries',b'places',b'name:en')):
            return blob
        tile=Tile.FromString(content)
        changed=False
        for idx in reversed(range(len(tile.layers))):
            layer=tile.layers[idx]
            if layer.name=='boundaries':
                stats['removed_boundary_features']+=len(layer.features)
                del tile.layers[idx]
                changed=True
            elif layer.name in ('places','water','earth','natural'):
                changed=clean_layer(layer,stats) or changed
                if not len(layer.features):
                    del tile.layers[idx]
                    changed=True
        if not changed:
            return blob
        return gzip.compress(tile.SerializeToString(), compresslevel=6, mtime=0)
    with path.open('rb') as src, tmp.open('wb') as out:
        get=MmapSource(src)
        reader=Reader(get)
        h,meta=reader.header(),reader.metadata()
        if h['tile_compression']!=Compression.GZIP:
            raise ValueError("Unexpected archive")
        meta['vector_layers']=[l for l in meta['vector_layers'] if l.get('id')!='boundaries']
        meta['description']='JieTu internal derivative of '+meta.get('description','Protomaps')+' / boundaries removed'
        writer=Writer(out)
        for zxy,blob in all_tiles(get):
            writer.write_tile(zxy_to_tileid(*zxy),convert(blob))
        writer.finalize(h.copy(),meta)
    # PMTiles indexes must survive remapping. Check every addressed tile.
    with path.open('rb') as src, tmp.open('rb') as f:
        get=MmapSource(f)
        result=Reader(get)
        assert result.header()['addressed_tiles_count']==h['addressed_tiles_count']
        assert result.metadata().get('attribution')==meta.get('attribution')
        seen=set()
        for (p0,data0),(p1,data1) in zip(all_tiles(MmapSource(src)),all_tiles(get),strict=True):
            assert p0==p1
            if data1 in seen:continue
            seen.add(data1)
            for layer in Tile.FromString(gzip.decompress(data1)).layers:
                assert layer.name != 'boundaries'
                if layer.name!='places':continue
                for ft in layer.features:
                    tags=iter(ft.tags)
                    for k,n in zip(tags,tags):
                        if layer.keys[k]=='kind':
                            assert layer.values[n].string_value not in ('country','region')
        print(path.name,len(seen),'unique payloads',dict(stats),flush=True)
    tmp.replace(dest)

if __name__=='__main__':
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('src',type=Path)
    cli.add_argument('dest',type=Path)
    opt=cli.parse_args()
    if opt.src.resolve()==opt.dest.resolve():raise ValueError("Retain originals in a separate directory")
    opt.dest.mkdir(parents=True,exist_ok=True)
    for name in SOURCES:
        archive(opt.src/(name+'.pmtiles'),opt.dest/(name+'.pmtiles'))
