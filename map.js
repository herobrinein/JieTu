import {LEVELS, PARENT, FILL, colorFor, boundaryStroke, overlaps, contains, area, intersection, inPolygon} from './data.js?v=20261229.4';
import {distanceBetween, measureLine} from './distance.js?v=20261229.4';

const NATIONAL = [[3.3,73.0],[54.1,135.5]];
// Bounds of the main island path in 460000. Used only to test visibility.
const HAINAN_ISLAND = [108.614575,18.159389,111.042195,20.16146];
const SOUTHERN_GROUPS = [109.460191,3.837902,117.841853,19.533255];
const DONGSHA_NORTH = 20.710606;
const insetLabels={'东沙群岛':[.77,.15],'西沙群岛':[.22,.24],'中沙群岛':[.22,.45],
  '黄岩岛':[.81,.46],'南沙群岛':[.22,.68],'曾母暗沙':[.76,.95]};
const nationalLabels=new Set(['钓鱼岛','赤尾屿',...Object.keys(insetLabels)]);
const covers = (box,[w,s,e,n]) => box[0]<=w && box[1]<=s && box[2]>=e && box[3]>=n;
const needsInset = box => covers(box,HAINAN_ISLAND) && (!covers(box,SOUTHERN_GROUPS)||box[3]<DONGSHA_NORTH);
const around = ([x,y],r) => [x-r,y-r,x+r,y+r];
const controlSelector='.legend-card,.map-tools,.sidebar,.leaflet-control-attribution,.measurement-card,.measure-reticle';
const REGIONS = [
  [4,[113.80,22.11,114.52,22.575],150000],
  [5,[113.50,22.06,113.65,22.24],72000],
  [6,[119.30,21.74,122.22,25.66],940000]
];
const L = window.L;
const spanLevel = (span, last) => {
  if (span < (last === 2 ? 195000 : 160000)) return 2;
  if (span < (last > 0 ? 975000 : 850000)) return 1;
  return 0;
};
const detailFor = (level, span) => {
  const limits = [[175000,1250000],[110000,610000],[65000,170000],[Infinity,Infinity],
    [Infinity,Infinity],[Infinity,Infinity],[110000,610000],[55000,145000]];
  const [street, regional] = limits[level];
  return span < street ? 2 : span < regional ? 1 : 0;
};
const tileCredit = '<a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">© OpenStreetMap contributors</a>';
const nlscCredit = '<a href="https://data.gov.tw/dataset/7442" target="_blank" rel="noopener">台湾地区地方区划 · NLSC</a>';

const vectorStyles = {voyager:'liberty', light:'positron', dark:'dark'};
const vectorCredit = '<a href="https://openfreemap.org/" target="_blank" rel="noopener">OpenFreeMap</a> · <a href="https://openmaptiles.org/" target="_blank" rel="noopener">© OpenMapTiles</a> · ' + tileCredit;
const VectorLayer = window.MaplibreGLLeaflet?.MaplibreGL;
const BasemapVectorLayer = VectorLayer?.extend({
  onRemove(map) {
    if(this.getMaplibreMap()) VectorLayer.prototype.onRemove.call(this,map);
    else this.getContainer()?.remove();
  }
});
// Both renderers receive the same inspected object. Never draw the provider's
// boundary or administrative label layers, even briefly during a style swap.
export function reviewStyle(style) {
  if (style?.version!==8 || !Array.isArray(style.layers) || style.imports?.length)
    throw new Error('无法核对底图样式');
  const normalizedNames = [
    'Hong Kong','香港特别行政区',['Macau','Macao'],'澳门特别行政区',
    'Vladivostok','符拉迪沃斯托克（海参崴）','Ussuriysk','乌苏里斯克（双城子）',
    'Khabarovsk','哈巴罗夫斯克（伯力）','Blagoveshchensk','布拉戈维申斯克（海兰泡）',
    'Nerchinsk','涅尔琴斯克（尼布楚）',['Nikolayevsk-on-Amur','Nikolaevsk-on-Amur'],'尼古拉耶夫斯克（庙街）'
  ];
  const english=['coalesce',['get','name:en'],['get','name_en'],['get','name:latin'],['get','name'],''];
  const physical=new Set(['water','waterway','landuse','landcover','park','aeroway',
    'transportation','building','transportation_name','poi','aerodrome_label']);
  const placeIDs=new Set(['label_village','label_town','label_city','place_suburb',
    'place_village','place_town','place_city','place_city_large']);
  const layers=style.layers.flatMap(layer=>{
    const source=layer['source-layer'];
    if (layer.type==='background' || physical.has(source)) return [layer];
    if (source!=='place' || !placeIDs.has(layer.id)) return [];
    const local=['match',['get','class'],['village','town','city','suburb'],true,false];
    const filter=['all',local,['!=',['get','capital'],2]];
    // Suppress overlapping external city labels while our two-tier key is present.
    const city=['match',english,['Taipei','New Taipei','Taoyuan District','Tainan','Taichung','Kaohsiung'],true,false];
    filter.push(['any',['!',city],['<',['zoom'],6],['>=',['zoom'],11]]);
    if(layer.filter)filter.push(layer.filter);
    const layout={...layer.layout,'text-field':['match',english,...normalizedNames,
       ['coalesce',['get','name:zh-Hans'],['get','name:zh'],layer.layout?.['text-field']??['get','name']]]};
    return [{...layer,layout,filter}];
  });
  if(!layers.some(l=>l['source-layer']==='water')) throw new Error('不支持的底图结构');
  return {...style,layers};
}
const parentFor = (level, span, coast) => {
  const above = PARENT[level];
  if (above === null) return null;
  if ([4,5,6].includes(level)) return ['base',-level,detailFor(level,span),above];
  return [above < 3 && coast ? `coast${coast}` : 'base',above,coast > 0 && coast < 4 && above < 3 ? 2 : detailFor(above,span),above];
};

function projected(scale, lon, lat) {
  const sin = Math.sin(Math.max(-85.05112878,Math.min(85.05112878,lat))*Math.PI/180);
  return [(lon+180)/360*scale, (0.5-Math.log((1+sin)/(1-sin))/(4*Math.PI))*scale];
}

export class Atlas {
  constructor(element,data,settings,events) {
    this.element = element;
    this.data = data;
    this.settings = settings;
    this.events = events;
    this.map = L.map(element,{zoomControl:false,zoomSnap:0,zoomDelta:.75,minZoom:2,maxZoom:19,worldCopyJump:false,preferCanvas:true}).setView([25.99,119.31], innerWidth <= 680 ? 8.35 : 8.7);
    this.canvas = document.createElement('canvas');
    this.canvas.className = 'boundary-canvas';
    this.canvas.setAttribute('aria-hidden','true');
    element.append(this.canvas);
    this.payload = {levels:[],lines:[],labels:[],scope:null};
    this.namePositions = new Map();
    this.generation = 0;
    this.map.attributionControl.setPrefix(false);
    this.map.attributionControl.addAttribution('<a href="https://doi.org/10.5281/zenodo.22179207" target="_blank" rel="noopener">CTAmap</a> · <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OSM 区划</a>');
    this.useBasemap();
    this.map.on('move zoom resize',()=>this.schedulePaint());
    this.map.on('moveend zoomend resize',()=>this.queueRefresh());
    const controlResize=new ResizeObserver(()=>this.schedulePaint());
    for(const control of element.parentElement.querySelectorAll(controlSelector)) controlResize.observe(control);
    this.map.on('click',event=>{
      if(this.overInset(event.containerPoint)) return;
      if(this.measurement) this.addMeasurementPoint(event.latlng);
      else if(Date.now()>(this.lastHold||0)+500) this.pick([event.latlng.lng,event.latlng.lat]);
    });
    this.map.on('contextmenu',event=>{
      if(this.overInset(event.containerPoint)) return;
      this.lastHold=Date.now(); this.pick([event.latlng.lng,event.latlng.lat]);
    });
    this.observePointer();
  }

  overInset({x,y}) {
    return this.insetRect && contains(this.insetRect,[x,y]);
  }

  observePointer() {
    let timer, start;
    const reset = () => { clearTimeout(timer); start=null; };
    this.element.addEventListener('pointerdown',event=>{
      if (this.measurement || event.pointerType!=='touch' || !event.isPrimary || event.target.closest('.leaflet-control')) { reset(); return; }
      const rect=this.element.getBoundingClientRect();
      if(this.overInset({x:event.clientX-rect.left,y:event.clientY-rect.top})){reset();return;}
      start=[event.clientX,event.clientY];
      timer=setTimeout(()=>{
        if (!start) return;
        const point=this.map.containerPointToLatLng([start[0]-rect.left,start[1]-rect.top]);
        this.lastHold=Date.now(); this.pick([point.lng,point.lat]);
      },520);
    });
    this.element.addEventListener('pointermove',event=>{ if(start && Math.hypot(event.clientX-start[0],event.clientY-start[1])>9) reset(); });
    for (const event of ['pointerup','pointercancel','pointerleave']) this.element.addEventListener(event,reset);
  }

  useBasemap() {
    const name=Object.hasOwn(vectorStyles,this.settings.basemap)?this.settings.basemap:'voyager';
    if (this.baseName===name) return;
    clearTimeout(this.vectorTimer);
    if(this.base) this.map.removeLayer(this.base);
    this.base=null;
    this.vectorReady=false;
    const request=this.basemapRequest=Symbol();
    this.baseName=name;
    this.element.classList.toggle('dark-map', name==='dark');
    this.useVectorBasemap(name,request);
  }

  showOutlines(request) {
    if(this.basemapRequest!==request)return;
    clearTimeout(this.vectorTimer);
    if(this.base)this.map.removeLayer(this.base);
    this.base=null;
    this.vectorReady=false;
    this.element.dataset.basemap='outlines';
    // The offline notice is inside the legend and never covers the selected map.
  }

  async useVectorBasemap(name,request) {
    this.element.dataset.basemap='vector-loading';
    let style;
    try {
      const response=await fetch(`https://tiles.openfreemap.org/styles/${vectorStyles[name]}`,
        {signal:AbortSignal.timeout(10000)});
      if(!response.ok)throw new Error('底图服务暂不可用');
      style=reviewStyle(await response.json());
    } catch(error) {
      this.showOutlines(request);
      return;
    }
    if(this.basemapRequest!==request)return;
    let layer, styleReady=false;
    const fallback=(error)=>{
      if(this.basemapRequest!==request||this.base!==layer) return;
      clearTimeout(this.vectorTimer);
      if(layer) this.map.removeLayer(layer);
      this.base=null;
      this.vectorReady=false;
      if(error) console.debug('OpenFreeMap WebGL:',error.message);
      this.useCanvasBasemap(name,style,request);
    };
    this.map.getPane('tilePane').style.filter='';
    if(!BasemapVectorLayer) {
      layer=this.base;
      fallback();
      return;
    }
    layer=new BasemapVectorLayer({
      style,
      attributionControl:{customAttribution:vectorCredit}, renderWorldCopies:false,
      localIdeographFontFamily:'sans-serif', interactive:false, trackResize:false,
      canvasContextAttributes:{preserveDrawingBuffer:true}
    });
    this.base=layer;
    try {
      layer.addTo(this.map);
      const vectorMap=layer.getMaplibreMap();
      vectorMap.once('style.load',()=>{styleReady=true;});
      vectorMap.on('error',event=>{if(!styleReady) fallback(event.error);});
      vectorMap.on('webglcontextlost',()=>fallback());
      vectorMap.once('load',()=>{
        if(this.base!==layer) return;
        clearTimeout(this.vectorTimer);
        this.vectorReady=true;
        this.element.dataset.basemap='vector';
      });
      this.vectorTimer=setTimeout(fallback,10000);
    } catch(error) {
      fallback(error);
    }
  }

  async useCanvasBasemap(name,style,request) {
    this.element.dataset.basemap='canvas-loading';
    const active=()=>this.basemapRequest===request&&this.element.dataset.basemap==='canvas-loading';
    const fallback=error=>{
      if(!active()) return;
      clearTimeout(this.vectorTimer);
      if(this.base) this.map.removeLayer(this.base);
      this.base=null;
      this.showOutlines(request);
      if(error) console.warn('OpenFreeMap:',error);
    };
    this.vectorTimer=setTimeout(fallback,12000);
    try {
      const {createCanvasBasemap}=await import('./canvas-basemap.js?v=20261229.4');
      if(!active()) return;
      const layer=await createCanvasBasemap({style,attribution:vectorCredit});
      if(!active()) return;
      this.base=layer;
      layer.addTo(this.map);
      if(!(await layer.ready)||!active()) return;
      clearTimeout(this.vectorTimer);
      this.vectorReady=true;
      this.element.dataset.basemap='vector-canvas';
    } catch(error) {
      fallback(error);
    }
  }

  metersPerPixel() {
    const {x,y}=this.map.getSize();
    if(x<32||!y) return 0;
    const span=Math.min(x/4,32);
    const west=this.map.containerPointToLatLng([x/2-span/2,y/2]);
    const east=this.map.containerPointToLatLng([x/2+span/2,y/2]);
    return distanceBetween(west,east)/span;
  }

  setMeasurement(active) {
    if(active&&!this.measurement) {
      this.restoreDoubleClickZoom=this.map.doubleClickZoom.enabled();
      this.map.doubleClickZoom.disable();
    } else if(!active&&this.measurement&&this.restoreDoubleClickZoom) {
      this.map.doubleClickZoom.enable();
    }
    this.measurement=active?{points:[],line:null}:null;
    this.events.onMeasurement(this.measurement);
    this.schedulePaint();
  }

  addMeasurementPoint(point) {
    const measurement=this.measurement;
    if(!measurement||measurement.points.length>=2) return;
    measurement.points.push(point);
    if(measurement.points.length===2) measurement.line=measureLine(...measurement.points);
    this.events.onMeasurement(measurement);
    this.schedulePaint();
  }

  queueRefresh() {
    clearTimeout(this.refreshTimer);
    this.refreshTimer=setTimeout(()=>this.refresh(),85);
  }

  viewport() {
    const bounds=this.map.getBounds();
    const box=[bounds.getWest(),bounds.getSouth(),bounds.getEast(),bounds.getNorth()];
    const center=this.map.getCenter();
    const point=[center.lng,center.lat];
    const width=Math.min(20020000,Math.abs(box[2]-box[0])*111195*Math.cos(center.lat*Math.PI/180));
    const height=Math.abs(box[3]-box[1])*111195;
    return {box,point,span:Math.max(width,height)};
  }

  isOverview(box=this.viewport().box) {
    return covers(box,[73.51,3.84,135.08,53.56]);
  }

  hasOverlays() {
    return !!(this.payload.enabled || this.selection || this.focused || this.junction);
  }

  separateOverview(box) {
    // Whole-region images, including the southern groups, should not be
    // combined with an unrelated provider's depiction of neighboring coasts.
    return (this.isOverview(box) || covers(box,SOUTHERN_GROUPS)) && this.hasOverlays();
  }

  visiblePlaces(box,scale) {
    if(!this.hasOverlays())return [];
    const province=this.data.byID?.get('710000');
    // Allow the key and city symbols together on narrow full-province fits.
    // Cap the exception before they merge into a single mark on regional maps.
    const fullProvince=province && covers(box,province.box) && scale<=3200;
    const fullCountry=this.isOverview(box) && this.payload.enabled;
    return (this.data.places??[]).filter(p=>contains(box,[p.lon,p.lat]) && p.minimum<=scale &&
      (scale<=p.maximum || (p.rank && fullProvince) || (fullCountry && nationalLabels.has(p.name))));
  }

  centerTypes() {
    return this.visiblePlaces(this.viewport().box,this.metersPerPixel())
      .reduce((r,p)=>r|(p.rank??0),0);
  }

  levelPlan(box,span) {
    const mode=this.settings.mode;
    const size=this.map.getSize();
    const {paddingTopLeft:[left,top],paddingBottomRight:[right,bottom]}=this.viewPadding(true);
    const panelWidth=left+right, heightInset=top+bottom;
    const sw=this.map.latLngToContainerPoint(NATIONAL[0]);
    const ne=this.map.latLngToContainerPoint(NATIONAL[1]);
    const fullFit=Math.max((ne.x-sw.x)/Math.max(1,size.x-panelWidth),
      (sw.y-ne.y)/Math.max(1,size.y-heightInset));
    if (mode==='off' || fullFit<0.65) return {levels:[],coast:0};
    if (mode==='0') return {levels:[0],coast:0};
    const last=this.autoLevel ?? 0;
    this.autoLevel=spanLevel(span,last);
    let active=mode==='auto'?this.autoLevel:Number(mode);
    if (this.settings.townships && (active===3 || (mode==='auto'&&active===2&&span<18000))) {
      active=span<135000 && this.data.lineBlocks('base',3,2,box).length ? 3:2;
    }
    if (!this.settings.townships && active===3) active=2;
    const local=[];
    for (const [level,extent,range] of REGIONS) {
      const islands=level===6 && overlaps([123.40,25.69,124.59,25.96],box);
      if (span>range || (!islands && !overlaps(extent,box))) continue;
      local.push(level===6 && this.settings.townships && mode!=='1' && span<145000 ? 7:level);
    }
    const coast=local.includes(6)||local.includes(7)?4:(local.includes(4)?1:0)+(local.includes(5)?2:0);
    return {levels:[active,...local],coast};
  }

  async findScope(levels,point) {
    for (const level of [...levels].reverse()) {
      for (const [code,parentLevel,box,path] of this.data.index.scopes[level] ?? []) {
        if (!contains(box,point)) continue;
        const parent=this.data.byID.get(code);
        if (!parent) continue;
        const item=await this.data.scope(path);
        const rim=item.rim.length?item.rim:(await this.data.geometry(parent))?.paths??[];
        if (inPolygon(rim,point)) return {parent,parentLevel,level,rim,inner:item.inner};
      }
    }
    return null;
  }

  async prepareLines(levels,coast,span,box) {
    const keys=new Map();
    const identity = key => key.slice(0,3).join('/');
    for (const level of levels) {
      const source=level<3 && coast?`coast${coast}`:'base';
      const detail=level<3 && coast>0 && coast<4?2:detailFor(level,span);
      const parent=this.settings.parent?parentFor(level,span,coast):null;
      const key=[source,level,detail,level];
      const id=identity(key);
      if (!keys.has(id)) keys.set(id,{key,lower:!!parent});
      if (parent) keys.set(identity(parent),{key:parent,lower:false});
    }
    return Promise.all([...keys.values()].map(async ({key,lower})=>{
      const [source,level,detail,style]=key;
      const blocks=this.data.lineBlocks(source,level,detail,box);
      const result=await Promise.all(blocks.map(([path])=>this.data.paths(path)));
      const paths=result.flat().filter(line=>!(lower&&line.inherited)).flatMap(line=>line.paths);
      return {level:style,lower,paths};
    }));
  }

  async refresh() {
    if (!this.data.index) return;
    const generation=++this.generation;
    const {box,point,span}=this.viewport();
    const {levels,coast}=this.levelPlan(box,span);
    const padded=[box[0]-(box[2]-box[0])*.09,box[1]-(box[3]-box[1])*.09,box[2]+(box[2]-box[0])*.09,box[3]+(box[3]-box[1])*.09];
    const complete=this.isOverview(box)||covers(box,SOUTHERN_GROUPS);
    const scoped=!complete&&this.settings.parent&&this.settings.focusMode&&levels.some(level=>level!==0);
    try {
      if(needsInset(box) && !this.insetPaths) this.prepareInset();
      const scope=scoped?await this.findScope(levels,point):null;
      if (generation!==this.generation) return;
      const scopeChildren=scope?(this.data.children.get(scope.parent.id)??[]).filter(r=>r.level===scope.level):null;
      const visible=scope?(scopeChildren.length?[scope.level]:[scope.parentLevel]):scoped?[]:levels;
      let lines;
      if (scope) {
        lines=[{level:scope.level,lower:true,paths:scope.inner},{level:scope.parentLevel,lower:false,paths:scope.rim}];
      } else lines=await this.prepareLines(visible,coast,span,padded);
      if (generation!==this.generation) return;
      const sameTiers=visible.join(',')===this.payload.levels.join(',');
      const sameScope=scope?.parent.id===this.payload.scope?.parent.id;
      this.payload={levels:visible,lines,labels:sameTiers&&sameScope?this.payload.labels:[],scope,
        enabled:levels.length>0,land:complete?this.payload.land:null};
      this.updateAttribution(visible);
      this.schedulePaint();
      this.events.onPlan(lines.filter(line=>line.paths.some(path=>overlaps(path.box,box))),scope,visible);
      const overview=this.separateOverview(box);
      const needsShapes=this.settings.names || this.namesHeld || this.settings.fill;
      if (!needsShapes && !overview) return;
      const hidden = new Set();
      if (levels.includes(4)) hidden.add('810000');
      if (levels.includes(5)) hidden.add('820000');
      if (levels.includes(6)||levels.includes(7)) hidden.add('710000');
      let candidates=!needsShapes?[]:(scope ? (scopeChildren.length?scopeChildren:[scope.parent]) : this.data.candidates(visible,padded))
        .filter(region=>overlaps(region.box,padded)&&(!hidden.has(region.id)||scope));
      candidates.sort((a,b)=>area(intersection(b.box,box))-area(intersection(a.box,box)));
      candidates=candidates.slice(0,this.settings.fill?180:85);
      // The capped name list or a manually chosen lower tier is not a land mask.
      const provinces=overview?this.data.candidates([0],padded):[];
      const groups=[...new Set([...provinces,...candidates].map(region=>region.group))];
      const fills=new Map(await Promise.all(groups.map(async group=>[group,await this.data.group(group)])));
      if (generation!==this.generation) return;
      this.payload.land=provinces.map(region=>fills.get(region.group)?.get(region.id)).filter(Boolean);
      this.payload.labels=candidates.map(region=>({region,shape:fills.get(region.group)?.get(region.id)}));
      this.nextNamePlan=0;
      this.schedulePaint();
    } catch(error) {
      if (generation===this.generation) this.events.onStatus(error.message || '暂时无法加载此处界线');
    }
  }

  updateAttribution(levels) {
    const hasNLSC=levels.includes(6)||levels.includes(7);
    if(hasNLSC===this.hasNLSC) return;
    this.hasNLSC=hasNLSC;
    if(hasNLSC) this.map.attributionControl.addAttribution(nlscCredit);
    else this.map.attributionControl.removeAttribution(nlscCredit);
  }

  schedulePaint() {
    if (this.paintFrame) return;
    this.paintFrame=requestAnimationFrame(()=>{this.paintFrame=0;this.paint();});
  }

  drawingTransform() {
    const scale=256*2**this.map.getZoom();
    const center=this.map.getCenter();
    const size=this.map.getSize();
    const [x,y]=projected(scale,center.lng,center.lat);
    return (lon,lat)=>{const [wx,wy]=projected(scale,lon,lat); return [wx-x+size.x/2,wy-y+size.y/2];};
  }

  addPaths(context,paths,point,box,closed=false) {
    context.beginPath();
    for (const path of paths) {
      if (box&&!overlaps(path.box,box)) continue;
      const list=path.coordinates;
      let [x,y]=point(list[0],list[1]);
      context.moveTo(x,y);
      for (let i=2;i<list.length;i+=2) {
        [x,y]=point(list[i],list[i+1]);
        context.lineTo(x,y);
      }
      if(closed) context.closePath();
    }
  }

  paint() {
    const size=this.map.getSize(), ratio=Math.min(devicePixelRatio||1,2.5);
    if(this.canvas.width!==Math.round(size.x*ratio)||this.canvas.height!==Math.round(size.y*ratio)) {
      this.canvas.width=Math.round(size.x*ratio);this.canvas.height=Math.round(size.y*ratio);
      this.canvas.style.width=`${size.x}px`;this.canvas.style.height=`${size.y}px`;
    }
    const context=this.canvas.getContext('2d');
    context.setTransform(ratio,0,0,ratio,0,0);
    context.clearRect(0,0,size.x,size.y);
    const point=this.drawingTransform(),{box}=this.viewport();
    this.drawOverlay(context,size,point,box);
  }

  async prepareInset() {
    if(this.loadingInset) return;
    this.loadingInset=true;
    try {
      const [hainan,guangdong]=await Promise.all(['460000','440000'].map(id=>this.data.geometry(this.data.byID.get(id))));
      const dongsha=this.data.places.find(p=>p.name==='东沙群岛');
      const east=guangdong.paths.filter(path=>inPolygon([path],[dongsha.lon,dongsha.lat]));
      this.insetPaths=[...hainan.paths,...east];
      this.schedulePaint();
    } catch {
      this.events.onStatus('南海诸岛附图加载失败，请检查网络');
    } finally { this.loadingInset=false; }
  }

  obstacles(point) {
    const occupied=[];
    const frame=this.element.getBoundingClientRect();
    for (const el of this.element.parentElement.querySelectorAll(controlSelector)) {
      const rect=el.getBoundingClientRect();
      if(rect.width && rect.height)occupied.push([rect.left-frame.left-3,rect.top-frame.top-3,
        rect.right-frame.left+3,rect.bottom-frame.top+3]);
    }
    for(const p of this.measurement?.points??[])occupied.push(around(point(p.lng,p.lat),14));
    if(this.location)occupied.push(around(point(this.location.lon,this.location.lat),10));
    return occupied;
  }

  insetPosition(size,point,occupied) {
    const [w,s,e,n]=HAINAN_ISLAND;
    const island=[...point(w,n),...point(e,s)];
    let best,cost=Infinity;
    // Test corners and the edges of floating controls before shrinking the card.
    const max=size.x>740&&size.y>480?154:118;
    for(const [width,height] of [[max,Math.round(max*1.42)],[104,148],[94,133],[106,96]]) {
      const xs=[size.x-width-10,10],ys=[size.y-height-10,10];
      for(const [l,t,r,b] of occupied) {
        xs.push(l-width-3,r+3);ys.push(t-height-3,b+3);
      }
      for(const x of xs)for(const y of ys) {
        if(x<5||y<5||x+width>size.x-5||y+height>size.y-5)continue;
        const rect=[x,y,x+width,y+height];
        const score=occupied.reduce((v,r)=>v+area(intersection(rect,r))*100,0)+area(intersection(rect,island));
        if(!score)return rect;
        if(score<cost){best=rect;cost=score;}
      }
    }
    return best;
  }

  drawInset(context,rect,title) {
    const [x,y,r,b]=rect,w=r-x,h=b-y;
    const scale=(h-32)/(projected(1,0,3)[1]-projected(1,0,21.5)[1]);
    const [cx,top]=projected(scale,113.25,21.5);
    const project=(lon,lat)=>{
      const [u,v]=projected(scale,lon,lat);
      return [x+w/2+u-cx,y+22+v-top];
    };
    context.save();
    context.beginPath();context.roundRect(x,y,w,h,10);
    context.fillStyle='#eef7ff';context.fill();
    context.lineWidth=1.2;context.strokeStyle='#92abc3';context.stroke();context.clip();
    context.textAlign='center';context.textBaseline='middle';
    context.fillStyle='#173b5c';context.font='700 12px sans-serif';context.fillText(title,x+w/2,y+13);
    this.addPaths(context,this.insetPaths,project,null,true);
    context.fillStyle='#fff';context.fill('evenodd');
    context.strokeStyle='#6752cc';context.lineWidth=1.25;context.stroke();
    // Only label offsets are schematic. Every leader terminates at the
    // catalogued site, and no connecting maritime boundary is inferred.
    const font=w>=140?11:9.5;
    context.font=`600 ${font}px sans-serif`;
    for(const {name,lon,lat} of this.data.places) {
      if(!Object.hasOwn(insetLabels,name))continue;
      const [px,py]=project(lon,lat),[u,v]=insetLabels[name];
      const tx=x+w*u,ty=y+22+(h-32)*v;
      context.beginPath();context.moveTo(px,py);context.lineTo(tx,ty);
      context.strokeStyle='#426682';context.lineWidth=.8;context.stroke();
      context.beginPath();context.arc(px,py,1.55,0,2*Math.PI);context.fillStyle='#294b74';context.fill();
      context.lineWidth=2.6;context.strokeStyle='#fff';context.strokeText(name,tx,ty);
      context.fillStyle='#173b5c';context.fillText(name,tx,ty);
    }
    context.restore();
  }

  drawOffshore(context,size,markers,scale,occupied) {
    if(!markers.length)return;
    const obstructions=occupied.slice();
    for(const {xy} of markers)occupied.push(around(xy,4));
    const font=size.x>640 && size.y>500 ? 12:10.5, step=font+5;
    context.save();
    context.font=`600 ${font}px -apple-system,"PingFang SC","Microsoft YaHei",sans-serif`;
    context.textBaseline='middle';context.textAlign='left';context.fillStyle='#173b5c';
    context.setLineDash([]);context.lineJoin='round';
    for(const {name,side,rank,placement,xy:[x,y]} of markers){
      const covered=obstructions.some(r=>contains(r,[x,y]));
      if(rank && !covered){
        const factor=Math.min(1,1270/scale);
        const radius=(rank===1?4:2.7)*factor;
        context.beginPath();context.arc(x,y,radius,0,2*Math.PI);
        context.fillStyle='white';context.fill();context.strokeStyle='#173b5c';context.lineWidth=Math.max(.85,1.3*factor);context.stroke();
        context.fillStyle='#173b5c';
        if(rank===1){context.beginPath();context.arc(x,y,1.65*factor,0,2*Math.PI);context.fill();}
      } else if(!covered && ((scale>2300 && !name.endsWith('群岛')) || name==='东沙群岛')) {
        context.beginPath();context.arc(x,y,1.7,0,2*Math.PI);
        context.lineWidth=1;context.strokeStyle='#fff';context.stroke();
        context.fillStyle='#173b5c';context.fill();
      }
      const title=name==='黄岩岛' && scale*(this.rulerWidth||38)<40000 ? '黄岩岛（民主礁）':name;
      const width=context.measureText(title).width;
      const broad=scale>2300,indent=broad && (name.endsWith('群岛')||name==='钓鱼岛')?18:10;
      const prefer=broad && ['赤尾屿','中沙群岛'].includes(name)?-step:0;
      const locked=placement==='northwest';
      place:for(const gap of locked?[indent,18,24]:[indent,24,42,64]){
        for(const direction of locked?[-1]:[side,-side]){
          for(const dy of locked?[-step,-step*2]:[prefer,0,-step,step,-step*2,step*2,-step*3,step*3]){
            if(locked&&(width+gap+3>180||Math.abs(dy)+step/2+2>44))continue;
            const left=direction===1?x+gap:x-gap-width;
            const rect=[left-2,y+dy-step/2,left+width+2,y+dy+step/2];
            if(rect[0]<3||rect[1]<4||rect[2]>size.x-3||rect[3]>size.y-6
               ||occupied.some(other=>overlaps(other,rect)))continue;
            if(dy||gap>10){
              context.lineWidth=.85;context.strokeStyle='#173b5cad';context.beginPath();
              context.moveTo(x+direction*4,y);context.lineTo(x+direction*(gap-2),y+dy);context.stroke();
            }
            context.lineWidth=2.5;context.strokeStyle='#fffffff0';
            context.strokeText(title,left,y+dy);context.fillText(title,left,y+dy);
            occupied.push(rect);break place;
          }
        }
      }
    }
    context.restore();
  }

  drawOverlay(context,size,point,box) {
    const {lines,labels,scope}=this.payload;
    const visibleSelection=this.selection && (!scope||this.selection.region.id===scope.parent.id||this.selection.region.parent===scope.parent.id);
    const opacity=1-Number(this.settings.transparency)/100;
    const drawFill=(paths,color,alpha)=>{
      this.addPaths(context,paths,point,box,true);
      context.globalAlpha=alpha;context.fillStyle=color;context.fill('evenodd');context.globalAlpha=1;
    };
    // A country-wide overview uses this single set of province outlines. Avoid
    // adding foreign coastlines from a second, unrelated base at this scale.
    if (this.separateOverview(box)) {
      context.fillStyle=this.baseName==='dark'?'#172940':'#edf4fc';
      context.fillRect(0,0,size.x,size.y);
      for (const shape of this.payload.land??[]) drawFill(shape.paths,this.baseName==='dark'?'#2d475b':'#ffffff',1);
    }
    if (this.settings.fill && !this.focused && !this.junction) {
      context.save();
      if(scope){this.addPaths(context,scope.rim,point,box,true);context.clip('evenodd');}
      for(const {shape} of labels) if(shape?.color != null) drawFill(shape.paths,FILL[shape.color%FILL.length],opacity);
      context.restore();
    }
    if (this.focused && (!scope||scope.parent.id===this.focused.region.id||scope.parent.id===this.focused.region.parent)) {
      drawFill(this.focused.shape.paths,'#df8c23',.24);
    }
    if(this.junction) for(const [index,item] of this.junction.regions.entries()) drawFill(item.shape.paths,index?'#df872e':'#268ec2',.28);
    context.lineCap='round';context.lineJoin='round';
    const nation=this.isOverview(box);
    for (const layer of lines) {
      const {width,dash,halo,haloWidth,color}=boundaryStroke(layer.level,layer.lower,this.settings);
      const factor=nation ? (layer.level===0 ? .74 : layer.level===1 ? .49 : .36) : 1;
      this.addPaths(context,layer.paths,point,box);
      context.setLineDash(dash);
      context.strokeStyle=halo;context.lineWidth=haloWidth*factor;context.stroke();
      context.strokeStyle=color;context.lineWidth=width*factor;context.stroke();
    }
    context.setLineDash([]);
    if(visibleSelection) {
      this.addPaths(context,this.selection.shape.paths,point,box,true);
      context.strokeStyle='rgba(255,252,234,.97)';context.lineWidth=5.7;context.stroke();
      context.strokeStyle='#ee9d24';context.lineWidth=3.2;context.stroke();
    }
    if(this.junction) {
      this.addPaths(context,this.junction.paths,point,box);
      context.strokeStyle='white';context.lineWidth=6;context.stroke();
      context.strokeStyle='#e88a15';context.lineWidth=3.7;context.stroke();
    }
    const scale=this.metersPerPixel();
    const markers=this.visiblePlaces(box,scale).map(p=>({...p,xy:point(p.lon,p.lat)}));
    const showInset=this.insetPaths && needsInset(box) && this.hasOverlays();
    const showNames=this.settings.names||this.namesHeld||this.junction;
    const occupied=markers.length||showInset||showNames?this.obstacles(point):[];
    this.insetRect=showInset?this.insetPosition(size,point,occupied):null;
    if(this.insetRect)occupied.push(this.insetRect);
    if(this.location) {
      const [x,y]=point(this.location.lon,this.location.lat);
      const [edge]=point(this.location.lon+this.location.accuracy/(111195*Math.cos(this.location.lat*Math.PI/180)),this.location.lat);
      context.beginPath();context.arc(x,y,Math.max(8,Math.min(500,Math.abs(edge-x))),0,Math.PI*2);
      context.fillStyle='#1686d827';context.fill();
      context.beginPath();context.arc(x,y,7,0,Math.PI*2);context.fillStyle='#1878de';context.fill();context.strokeStyle='white';context.lineWidth=2.4;context.stroke();
    }
    if(this.measurement?.points.length) this.drawMeasurement(context,point);
    this.drawOffshore(context,size,markers,scale,occupied);
    if(showNames)this.drawNames(context,size,point,box,occupied,markers);
    if(this.insetRect) {
      const title=this.selectedID==='460000' || scope?.parent.id==='460000'?'海南省全图':'南海诸岛';
      if(this.element.dataset.inset!==title)this.element.dataset.inset=title;
      this.drawInset(context,this.insetRect,title);
    } else if(this.element.dataset.inset)delete this.element.dataset.inset;
  }

  drawMeasurement(context,project) {
    const {points,line}=this.measurement;
    const coordinates=line?.coordinates??points.map(point=>[point.lng,point.lat]);
    const center=this.map.getCenter().lng;
    const middle=coordinates[Math.floor(coordinates.length/2)][0];
    const offset=360*Math.round((center-middle)/360);
    const pixels=coordinates.map(([lon,lat])=>project(lon+offset,lat));
    const color='#b94d0b';
    context.save();
    if(line?.meters>0) {
      context.beginPath();
      pixels.forEach(([x,y],index)=>index?context.lineTo(x,y):context.moveTo(x,y));
      context.strokeStyle='white';context.lineWidth=7;context.stroke();
      context.strokeStyle=color;context.lineWidth=4;context.stroke();
    }
    context.font='700 13px sans-serif';
    context.textAlign='center';
    context.textBaseline='middle';
    points.forEach((point,index)=>{
      const [x,y]=index?pixels.at(-1):pixels[0];
      context.beginPath();
      context.arc(x,y,11,0,Math.PI*2);
      context.fillStyle=color;context.fill();
      context.lineWidth=2;context.strokeStyle='white';context.stroke();
      context.fillStyle='white';context.fillText(index?'B':'A',x,y+.5);
    });
    context.restore();
  }

  visibleNameAnchor(region,shape,box) {
    const pad=.09;
    const safe=[box[0]+(box[2]-box[0])*pad,box[1]+(box[3]-box[1])*pad,box[2]-(box[2]-box[0])*pad,box[3]-(box[3]-box[1])*pad];
    if(contains(safe,region.anchor)) return region.anchor;
    const [w,s,e,n]=intersection(region.box,safe);
    if(!shape||e<=w||n<=s) return null;
    // Try the center of the visible bounds, then nearby points inside the actual polygon.
    const positions=[[.5,.5],[.35,.5],[.65,.5],[.5,.35],[.5,.65],[.27,.27],[.73,.27],[.27,.73],[.73,.73],[.5,.17],[.83,.5],[.17,.5],[.5,.83]];
    return positions.map(([x,y])=>[w+(e-w)*x,s+(n-s)*y]).find(candidate=>inPolygon(shape.paths,candidate))??null;
  }

  planNames(labels,box) {
    const active=new Set();
    for(const {region,shape} of labels) {
      const target=this.visibleNameAnchor(region,shape,box);
      if(!target) continue;
      active.add(region.id);
      const state=this.namePositions.get(region.id);
      if(!state){this.namePositions.set(region.id,{region,position:target,target,alpha:0});continue;}
      const existing=state.target??state.next;
      if(existing&&existing[0]===target[0]&&existing[1]===target[1]) continue;
      const [x,y]=state.position;
      if(shape&&[.25,.5,.75].some(t=>!inPolygon(shape.paths,[x+(target[0]-x)*t,y+(target[1]-y)*t]))) {
        state.next=target;
        state.target=null;
      } else {
        state.target=target;
        state.next=null;
      }
    }
    for(const [id,state] of this.namePositions) if(!active.has(id)){state.target=null;state.next=null;}
  }

  drawNames(context,size,point,box,occupied,markers) {
    const limits={sparse:9,standard:30,dense:58};
    const labels=this.junction?this.junction.regions:this.payload.labels;
    const now=performance.now();
    const elapsed=Math.min(100,now-(this.lastNameFrame??now-16));
    const step=1-Math.exp(-elapsed/88);
    this.lastNameFrame=now;
    if(now>=(this.nextNamePlan??0)){this.planNames(labels,box);this.nextNamePlan=now+105;}
    const limit=occupied.length+limits[this.settings.density];
    context.font='600 13px -apple-system, "PingFang SC", sans-serif';
    context.textAlign='center';context.textBaseline='middle';
    const inside=([x,y])=>x>25&&x<size.x-25&&y>20&&y<size.y-21;
    let animate=false;
    for(const [id,state] of this.namePositions) {
      if(!state.target&&state.alpha<.025) {
        if(!state.next){this.namePositions.delete(id);continue;}
        state.position=state.target=state.next;
        state.next=null;
      }
      const opacity=state.target?1:0;
      const delta=opacity-state.alpha;
      state.alpha=Math.abs(delta)<.022?opacity:state.alpha+delta*step;
      animate ||= state.alpha!==opacity;
      if(state.target) {
        const dx=state.target[0]-state.position[0],dy=state.target[1]-state.position[1];
        if(Math.abs(dx)+Math.abs(dy)>1e-6) {
          state.position=[state.position[0]+dx*step,state.position[1]+dy*step];
          animate=true;
        } else state.position=state.target;
      }
      const [x,y]=point(...state.position);
      if(occupied.length>=limit||!inside([x,y])||state.alpha<.025) continue;
      if(state.region.level===6 && markers.some(m=>m.rank&&m.name===state.region.name)) continue;
      const width=context.measureText(state.region.name).width+15;
      const pill=[x-width/2,y-10,x+width/2,y+10];
      if(occupied.some(b=>overlaps(b,pill))) continue;
      occupied.push(pill);
      context.globalAlpha=state.alpha;
      context.beginPath();context.roundRect(pill[0],pill[1],width,21,9);
      context.fillStyle=this.settings.contrast?'#101720':'#143753';context.fill();
      context.strokeStyle='#fff';context.lineWidth=1.05;context.stroke();
      context.fillStyle='white';context.fillText(state.region.name,x,y+.5);
    }
    context.globalAlpha=1;
    if(animate) this.schedulePaint();
  }

  async pick(point) {
    if(this.measurement||!this.data.index||!this.payload.levels.length) return;
    try {
      const scope=this.payload.scope?.parent;
      const levels=[...this.payload.levels].reverse();
      const region=await this.data.locate(point,levels,scope);
      if(region&&!this.measurement) this.events.onSelect(region,false,point);
    } catch(error){this.events.onStatus(error.message);}
  }

  async select(region,move,point) {
    this.junction=null;
    this.selection=null;
    this.selectedID=region?.id;
    if(!region){this.schedulePaint();return;}
    if(move) {
      const box=region.level===0 || ['460300','460302','460303'].includes(region.id) ? region.box : region.fit;
      // Include the northernmost group in the full-province camera, while
      // retaining its real Guangdong geometry and administrative affiliation.
      if(['460000','460300'].includes(region.id))this.fit([...box.slice(0,3),DONGSHA_NORTH]);
      else this.fit(box);
    }
    const shape=await this.data.geometry(region);
    if(shape&&this.selectedID===region.id) this.selection={region,shape,point};
    this.schedulePaint();
  }

  viewPadding(nationwide=false) {
    const {x:width,y:height}=this.map.getSize();
    if (innerWidth>680) {
      const left=innerWidth<=900?296:342;
      return {paddingTopLeft:[left,22],paddingBottomRight:[80,54]};
    }
    // On short landscape screens put the legend beside the map instead of above it.
    // The bottom clearance includes the collapsed detail panel and attribution.
    const bottom=Math.min(113,Math.floor(height*.29));
    if(width>=505 && height<455) {
      return {paddingTopLeft:[229,14],paddingBottomRight:[61,bottom]};
    }
    const top=Math.min(nationwide?166:244,Math.floor(height*.44));
    return {paddingTopLeft:[14,top],paddingBottomRight:[62,bottom]};
  }

  fit([w,s,e,n]) {
    if(![w,s,e,n].every(Number.isFinite)) return;
    this.map.fitBounds([[s,w],[n,e]],{maxZoom:15,...this.viewPadding(),animate:false});
  }

  nationwide() {
    this.map.fitBounds(NATIONAL,{...this.viewPadding(true),animate:false});
  }

  async showJunction() {
    if(!this.selection) return false;
    const {region,shape,point}=this.selection;
    const camera=this.viewport();
    const center=point??camera.point;
    const radius=Math.max(.005,Math.min(.12,(camera.box[2]-camera.box[0])*.045));
    const candidates=this.data.candidates([region.level],[center[0]-radius,center[1]-radius,center[0]+radius,center[1]+radius])
      .filter(candidate=>candidate.id!==region.id).slice(0,24);
    const segmentKey=(x,y,a,b)=>{
      const first=`${Math.round(x*1e5)},${Math.round(y*1e5)}`,second=`${Math.round(a*1e5)},${Math.round(b*1e5)}`;
      return first<second?`${first}|${second}`:`${second}|${first}`;
    };
    const reference=new Map();
    for(const {coordinates:list} of shape.paths) for(let i=2;i<list.length;i+=2) {
      const points=list.slice(i-2,i+2);
      const box=[Math.min(points[0],points[2]),Math.min(points[1],points[3]),Math.max(points[0],points[2]),Math.max(points[1],points[3])];
      reference.set(segmentKey(...points),{coordinates:points,box});
    }
    for(const candidate of candidates) {
      const second=await this.data.geometry(candidate);
      if(!second) continue;
      const common=[];
      for(const {coordinates:list} of second.paths) for(let i=2;i<list.length;i+=2) {
        const match=reference.get(segmentKey(list[i-2],list[i-1],list[i],list[i+1]));
        if(match) common.push(match);
      }
      if(common.some(segment=>overlaps(segment.box,[center[0]-radius,center[1]-radius,center[0]+radius,center[1]+radius]))) {
        this.junction={regions:[{region,shape},{region:candidate,shape:second}],paths:common};
        this.schedulePaint();return this.junction.regions;
      }
    }
    return false;
  }

  previewImage() {
    this.paint();
    const size=this.map.getSize();
    const ratio=this.canvas.width/size.x;
    const output=document.createElement('canvas');
    const {box}=this.viewport();
    const context=output.getContext('2d');
    // Place the complete legend below the image. Use the same visible tiers
    // as the map itself and wrap them independently of the map's aspect ratio.
    const rowItems=[],seen=new Set();
    context.font='12px sans-serif';
    let x=55,y=21;
    for (const layer of [...this.payload.lines].reverse()) {
      if (seen.has(layer.level)||!layer.paths.some(path=>overlaps(path.box,box))) continue;
      seen.add(layer.level);
      const name=LEVELS[layer.level],w=context.measureText(name).width+38;
      if (x+w>size.x-8) { x=14;y+=20; }
      rowItems.push({name,x,y,level:layer.level,lower:layer.lower});x+=w;
    }
    const ranks=this.centerTypes();
    const height=y+(ranks?76:56);
    output.width=this.canvas.width;output.height=this.canvas.height+Math.round(height*ratio);
    const mapRect=this.element.getBoundingClientRect();
    const vectorCanvas=this.vectorReady?this.base.getCanvas?.():null;
    const canvasBasemap=this.vectorReady&&this.base.drawTo?this.base:null;
    const draw=(withBase)=>{
      context.setTransform(ratio,0,0,ratio,0,0);
      context.fillStyle=this.element.classList.contains('dark-map')?'#24364b':'#dceaf2';context.fillRect(0,0,size.x,size.y);
      context.save();
      if(withBase&&vectorCanvas) {
        const rect=vectorCanvas.getBoundingClientRect();
        context.drawImage(vectorCanvas,rect.left-mapRect.left,rect.top-mapRect.top,rect.width,rect.height);
      } else if(withBase&&canvasBasemap) {
        canvasBasemap.drawTo(context,mapRect);
      }
      context.restore();
      context.drawImage(this.canvas,0,0,size.x,size.y);
      context.fillStyle='#f6f9fd';context.fillRect(0,size.y,size.x,height);
      context.fillStyle='#1b334c';context.font='700 15px sans-serif';context.fillText('界图',14,size.y+21);
      context.font='12px sans-serif';
      for(const item of rowItems) {
        const spec=boundaryStroke(item.level,item.lower,this.settings);
        const top=size.y+item.y;
        context.strokeStyle=spec.color;context.setLineDash(spec.dash);
        context.lineWidth=spec.width;context.lineCap='round';
        context.beginPath();context.moveTo(item.x,top-4);context.lineTo(item.x+19,top-4);context.stroke();
        context.fillStyle='#1b334c';context.fillText(item.name,item.x+25,top);
      }
      context.fillStyle='#405873';
      context.font='11px sans-serif';
      let top=size.y+y+20;
      if (ranks) {
        const key=(ranks&1?'◎ 省级行政中心  ':'')+(ranks&2?'○ 地级行政中心':'');
        context.fillText(key,14,top,size.x-28);top+=20;
      }
      const credit=withBase?'CTAmap · NLSC · OpenFreeMap · © OpenMapTiles · © OpenStreetMap':
        'CTAmap · © OpenStreetMap contributors · NLSC';
      context.fillText(credit,14,top,size.x-28);
      context.fillText('区划示意 · 仅供参考',14,top+20,size.x-28);
      return output.toDataURL('image/png');
    };
    try{return draw(this.vectorReady && !this.separateOverview(box));}catch{output.width=output.width;return draw(false);}
  }
}
