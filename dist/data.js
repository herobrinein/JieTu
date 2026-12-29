const cache = new Map();
const simplified = new Map(Object.entries({臺:'台',縣:'县',區:'区',鄉:'乡',鎮:'镇',園:'园',門:'门',義:'义',東:'东',龍:'龙',蘭:'兰',雲:'云',連:'连',華:'华',澎:'澎',馬:'马',烏:'乌',龜:'龟',頭:'头',苓:'苓',聖:'圣',濟:'济',離:'离',島:'岛',灣:'湾',觀:'观',線:'线',與:'与',填:'填',氹:'氹',廣:'广',開:'开',萬:'万',壽:'寿',橋:'桥',陽:'阳',寧:'宁'}));

export const LEVELS = ['省级界线', '地市级界线', '区县级界线', '乡镇街道界线', '香港十八区界线', '澳门堂区与填海区界线', '台湾地区县市界线', '台湾地区乡镇市区界线'];
export const COLOR = ['#6752cc','#038578','#1764c3','#ba682c','#2c69d1','#306acf','#356f5d','#a34d32'];
const CONTRAST = ['#3e21b8','#005a48','#064095','#8a390b','#10489d','#10489d','#275342','#7a2d23'];
export const colorFor = (level, high) => (high ? CONTRAST : COLOR)[Math.abs(level)];
export function boundaryStroke(level, lower, settings) {
  const width=[3.55,2.6,2.05,1.55,2.1,2.1,2.6,1.55][level]*(settings.bold||settings.contrast?1.38:1);
  const dash=lower?(settings.lower==='dots'?[.9,width+3]:[4,width+2.2]):[];
  const halo=settings.contrast?'white':'rgba(255,255,255,.85)';
  return {width,dash,halo,haloWidth:width+(lower?1:1.8),color:colorFor(level,settings.contrast)};
}
export const FILL = ['#cc4076','#378fd1','#d89c18','#6c54b5','#218260','#d86c3c','#43a8a8','#938236','#414b9d','#9e5d35','#6a9233','#b34bb5'];
export const MODES = [['auto','随缩放切换'],['0','省级界线'],['1','地市级界线'],['2','区县级界线'],['3','乡镇街道界线'],['off','隐藏界线']];
export const PARENT = [null,0,1,2,0,0,0,6];

async function fetchPack(path) {
  const url = new URL('./data/' + path, import.meta.url);
  url.search = new URL(import.meta.url).search;
  const response = await fetch(url);
  if (!response.ok) throw new Error(`图资请求失败（${response.status}）`);
  const buffer = new Uint8Array(await response.arrayBuffer());
  if (buffer[0] === 31 && buffer[1] === 139) {
    const stream = new Blob([buffer]).stream().pipeThrough(new DecompressionStream('gzip'));
    return new Response(stream).json();
  }
  return JSON.parse(new TextDecoder().decode(buffer));
}

function cached(key, factory) {
  if (cache.has(key)) {
    const entry = cache.get(key);
    cache.delete(key);
    cache.set(key, entry);
    return entry;
  }
  const job = Promise.resolve().then(factory).catch(error => { cache.delete(key); throw error; });
  cache.set(key, job);
  if (cache.size > 160) cache.delete(cache.keys().next().value);
  return job;
}

export function decode(encoded) {
  if (!encoded) return [];
  const bytes = atob(encoded);
  let offset = 0;
  function read() {
    let total = 0, scale = 1;
    while (offset < bytes.length) {
      const byte = bytes.charCodeAt(offset++);
      total += (byte & 127) * scale;
      if (byte < 128) return total;
      scale *= 128;
    }
    throw new Error('界线图资不完整');
  }
  const paths = [];
  const count = read();
  for (let index = 0; index < count; index++) {
    const length = read();
    const coordinates = new Float64Array(length * 2);
    let lon = 0, lat = 0;
    let w = Infinity, s = Infinity, e = -Infinity, n = -Infinity;
    for (let vertex = 0; vertex < length; vertex++) {
      const x = read(), y = read();
      lon += (x >>> 1) ^ -(x & 1);
      lat += (y >>> 1) ^ -(y & 1);
      const a = lon / 1e6, b = lat / 1e6;
      coordinates[vertex * 2] = a;
      coordinates[vertex * 2 + 1] = b;
      w = Math.min(w,a); s = Math.min(s,b); e = Math.max(e,a); n = Math.max(n,b);
    }
    if (length > 1) paths.push({coordinates, box:[w,s,e,n]});
  }
  return paths;
}

export const overlaps = (a,b) => a[0] <= b[2] && a[2] >= b[0] && a[1] <= b[3] && a[3] >= b[1];
export const contains = (box,point) => point[0] >= box[0] && point[0] <= box[2] && point[1] >= box[1] && point[1] <= box[3];
export const area = box => Math.max(0,box[2]-box[0])*Math.max(0,box[3]-box[1]);
export const intersection = (a,b) => [Math.max(a[0],b[0]),Math.max(a[1],b[1]),Math.min(a[2],b[2]),Math.min(a[3],b[3])];

export function inPolygon(paths, point) {
  let inside = false;
  for (const path of paths) {
    if (!contains(path.box,point)) continue;
    const list = path.coordinates;
    for (let i=0,j=list.length-2;i<list.length;j=i,i+=2) {
      const ay=list[i+1], by=list[j+1];
      if ((ay > point[1]) !== (by > point[1]) && point[0] < list[i] + (list[j]-list[i])*(point[1]-ay)/(by-ay)) inside = !inside;
    }
  }
  return inside;
}

export function plain(text='') {
  return Array.from(text, character => simplified.get(character) ?? character).join('');
}
const normal = (text='') => plain(text).normalize('NFKD').toLowerCase().replace(/[\p{Diacritic}\s·-]+/gu,'');

export class BoundaryData {
  async load() {
    const [index, rows, places] = await Promise.all([
      fetchPack('index.json.gz'),fetchPack('catalog.json.gz'),fetchPack('PlaceLabels.json')
    ]);
    this.places = places;
    this.index = index;
    this.regions = rows.map(([id,level,name,kind,parents,pinyin,english,box,fit,anchor,parent,group,official]) => ({id,level,name:plain(name),kind:plain(kind),parents:plain(parents),pinyin,english,box,fit,anchor,parent,group,official,searchName:normal(name),searchPinyin:normal(pinyin),searchEnglish:normal(english)}));
    this.byID = new Map(this.regions.map(region => [region.id,region]));
    this.byName = new Map();
    this.byLevel = LEVELS.map((_,level) => this.regions.filter(region => region.level === level));
    this.children = new Map();
    for (const region of this.regions) {
      this.byName.set(region.name,(this.byName.get(region.name)??0)+1);
      if (!region.parent) continue;
      if (!this.children.has(region.parent)) this.children.set(region.parent,[]);
      this.children.get(region.parent).push(region);
    }
    return this;
  }

  group(name) {
    return cached(`region:${name}`, async () => new Map((await fetchPack(`regions/${name}.json.gz`)).map(([id,encoded,color]) => [id,{paths:decode(encoded),color}])));
  }

  async geometry(region) { return (await this.group(region.group)).get(region.id); }

  lineBlocks(source, level, detail, box) {
    const entries = this.index.lines[`${source}/${level}/${detail}`];
    return entries?.filter(([,extent]) => overlaps(extent,box)) ?? [];
  }

  paths(path) { return cached(path, async () => (await fetchPack(path)).map(([inherited,encoded])=>({inherited,paths:decode(encoded)}))); }

  scope(path) {
    return cached(path, async () => { const [rim,inner] = await fetchPack(path); return {rim:decode(rim),inner:decode(inner)}; });
  }

  candidates(levels, box) {
    return levels.flatMap(level => (this.byLevel[level] ?? []).filter(region => overlaps(region.box,box)));
  }

  search(query) {
    const term = normal(query.trim());
    if (!term) return [];
    return this.regions.map(region => {
      const code = normal(region.id);
      if ([region.searchName,code,region.official].includes(term)) return [region,0];
      if ([region.searchName,code,region.official].some(value => value?.startsWith(term))) return [region,1];
      if ([region.searchPinyin,region.searchEnglish].some(value => value?.startsWith(term))) return [region,2];
      if (region.searchName.includes(term)) return [region,3];
      return null;
    }).filter(Boolean).sort((a,b)=>a[1]-b[1] || a[0].level-b[0].level).slice(0,60).map(([region])=>region);
  }

  async locate(point, levels, scope) {
    for (const level of levels) {
      const candidates = (this.byLevel[level] ?? []).filter(region => contains(region.box,point) && (!scope || region.parent===scope.id || region.id===scope.id));
      candidates.sort((a,b)=>area(a.box)-area(b.box));
      for (const region of candidates) {
        const geometry = await this.geometry(region);
        if (geometry && inPolygon(geometry.paths,point)) return region;
      }
    }
    return null;
  }
}
