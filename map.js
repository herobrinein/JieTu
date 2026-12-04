import {LEVELS, PARENT, FILL, colorFor, boundaryStroke, overlaps, contains, area, intersection, inPolygon} from './data.js';
import {distanceBetween, measureLine} from './distance.js';

const NATIONAL = [[17.8,73.5],[53.6,135.1]];
const REGIONS = [
  [4,[113.80,22.11,114.52,22.575],150000],
  [5,[113.50,22.08,113.615,22.24],72000],
  [6,[118.95,21.83,122.22,25.4],940000]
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
const osmTiles = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
const vectorStyles = {voyager:'liberty', light:'positron', dark:'dark'};
const vectorCredit = '<a href="https://openfreemap.org/" target="_blank" rel="noopener">OpenFreeMap</a> · <a href="https://openmaptiles.org/" target="_blank" rel="noopener">© OpenMapTiles</a> · ' + tileCredit;
const VectorLayer = window.MaplibreGLLeaflet?.MaplibreGL;
const BasemapVectorLayer = VectorLayer?.extend({
  onRemove(map) {
    if(this.getMaplibreMap()) VectorLayer.prototype.onRemove.call(this,map);
    else this.getContainer()?.remove();
  }
});
const imageryTiles = 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
const imageryCredit = '<a href="https://www.esri.com/en-us/legal/terms/data-attributions" target="_blank" rel="noopener">Imagery © Esri, Maxar, Earthstar Geographics, and the GIS User Community</a>';
const basemapFilters = {
  light:'saturate(.48) contrast(.84) brightness(1.14)',
  dark:'invert(.91) hue-rotate(180deg) saturate(.76) brightness(.98)'
};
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
    this.map.on('click',event=>{
      if(this.measurement) this.addMeasurementPoint(event.latlng);
      else if(Date.now()>(this.lastHold||0)+500) this.pick([event.latlng.lng,event.latlng.lat]);
    });
    this.map.on('contextmenu',event=>{ this.lastHold=Date.now(); this.pick([event.latlng.lng,event.latlng.lat]); });
    this.observePointer();
  }

  observePointer() {
    let timer, start;
    const reset = () => { clearTimeout(timer); start=null; };
    this.element.addEventListener('pointerdown',event=>{
      if (this.measurement || event.pointerType!=='touch' || !event.isPrimary || event.target.closest('.leaflet-control')) { reset(); return; }
      const rect=this.element.getBoundingClientRect();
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
    const name=this.settings.basemap;
    if (this.baseName===name) return;
    clearTimeout(this.vectorTimer);
    if(this.base) this.map.removeLayer(this.base);
    this.base=null;
    this.vectorReady=false;
    const request=this.basemapRequest=Symbol();
    this.baseName=name;
    this.element.classList.toggle('dark-map',name==='dark'||name==='satellite');
    if(vectorStyles[name]) this.useVectorBasemap(name,request);
    else this.useRasterBasemap(name);
  }

  useRasterBasemap(name) {
    const imagery=name==='satellite';
    this.base=L.tileLayer(imagery?imageryTiles:osmTiles,{
      attribution:imagery?imageryCredit:tileCredit,crossOrigin:'anonymous',
      maxNativeZoom:imagery?18:19,maxZoom:19,keepBuffer:2,noWrap:true
    }).addTo(this.map);
    this.map.getPane('tilePane').style.filter=basemapFilters[name]??'';
    this.element.dataset.basemap=imagery?'satellite':'raster';
  }

  useVectorBasemap(name,request) {
    const style=`https://tiles.openfreemap.org/styles/${vectorStyles[name]}`;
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
    this.element.dataset.basemap='vector-loading';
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
      this.useRasterBasemap(name);
      if(error) console.warn('OpenFreeMap:',error);
      this.events.onStatus('OpenFreeMap 暂时不可用，已切换到 OpenStreetMap');
    };
    this.vectorTimer=setTimeout(fallback,12000);
    try {
      const {createCanvasBasemap}=await import('./canvas-basemap.js');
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

  levelPlan(box,span) {
    const mode=this.settings.mode;
    const fullFit=Math.max(61.6/(box[2]-box[0]),35.8/(box[3]-box[1]));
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
      if (span>range || !overlaps(extent,box)) continue;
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
    const scoped=this.settings.parent&&this.settings.focusMode&&levels.some(level=>level!==0);
    try {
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
      this.payload={levels:visible,lines,labels:sameTiers&&sameScope?this.payload.labels:[],scope};
      this.updateAttribution(visible);
      this.schedulePaint();
      this.events.onPlan(lines.filter(line=>line.paths.some(path=>overlaps(path.box,box))),scope,visible);
      if (!this.settings.names && !this.namesHeld && !this.settings.fill) return;
      const hidden = new Set();
      if (levels.includes(4)) hidden.add('810000');
      if (levels.includes(5)) hidden.add('820000');
      if (levels.includes(6)||levels.includes(7)) hidden.add('710000');
      let candidates=(scope ? (scopeChildren.length?scopeChildren:[scope.parent]) : this.data.candidates(visible,padded))
        .filter(region=>overlaps(region.box,padded)&&(!hidden.has(region.id)||scope));
      candidates.sort((a,b)=>area(intersection(b.box,box))-area(intersection(a.box,box)));
      candidates=candidates.slice(0,this.settings.fill?180:85);
      const groups=[...new Set(candidates.map(region=>region.group))];
      const fills=new Map(await Promise.all(groups.map(async group=>[group,await this.data.group(group)])));
      if (generation!==this.generation) return;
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

  drawOverlay(context,size,point,box) {
    const {lines,labels,scope}=this.payload;
    const visibleSelection=this.selection && (!scope||this.selection.region.id===scope.parent.id||this.selection.region.parent===scope.parent.id);
    const opacity=1-Number(this.settings.transparency)/100;
    const drawFill=(paths,color,alpha)=>{
      this.addPaths(context,paths,point,box,true);
      context.globalAlpha=alpha;context.fillStyle=color;context.fill('evenodd');context.globalAlpha=1;
    };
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
    for (const layer of lines) {
      const {width,dash,halo,haloWidth,color}=boundaryStroke(layer.level,layer.lower,this.settings);
      this.addPaths(context,layer.paths,point,box);
      context.setLineDash(dash);
      context.strokeStyle=halo;context.lineWidth=haloWidth;context.stroke();
      context.strokeStyle=color;context.lineWidth=width;context.stroke();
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
    if(this.settings.names||this.namesHeld||this.junction) this.drawNames(context,size,point,box);
    if(this.location) {
      const [x,y]=point(this.location.lon,this.location.lat);
      const [edge]=point(this.location.lon+this.location.accuracy/(111195*Math.cos(this.location.lat*Math.PI/180)),this.location.lat);
      context.beginPath();context.arc(x,y,Math.max(8,Math.min(500,Math.abs(edge-x))),0,Math.PI*2);
      context.fillStyle='#1686d827';context.fill();
      context.beginPath();context.arc(x,y,7,0,Math.PI*2);context.fillStyle='#1878de';context.fill();context.strokeStyle='white';context.lineWidth=2.4;context.stroke();
    }
    if(this.measurement?.points.length) this.drawMeasurement(context,point);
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

  drawNames(context,size,point,box) {
    const limits={sparse:9,standard:30,dense:58};
    const labels=this.junction?this.junction.regions:this.payload.labels;
    const now=performance.now();
    const elapsed=Math.min(100,now-(this.lastNameFrame??now-16));
    const step=1-Math.exp(-elapsed/88);
    this.lastNameFrame=now;
    if(now>=(this.nextNamePlan??0)){this.planNames(labels,box);this.nextNamePlan=now+105;}
    const occupied=[];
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
      if(occupied.length>=limits[this.settings.density]||!inside([x,y])||state.alpha<.025) continue;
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
    if(move) this.fit(region.fit);
    const shape=await this.data.geometry(region);
    if(shape&&this.selectedID===region.id) this.selection={region,shape,point};
    this.schedulePaint();
  }

  fit([w,s,e,n]) {
    if(![w,s,e,n].every(Number.isFinite)) return;
    const desktop=innerWidth>680;
    this.map.fitBounds([[s,w],[n,e]],{maxZoom:15,paddingTopLeft:desktop?[340,36]:[25,95],paddingBottomRight:desktop?[60,60]:[24,115],animate:false});
  }

  nationwide() {
    const desktop=innerWidth>680;
    this.map.fitBounds(NATIONAL,{paddingTopLeft:desktop?[330,20]:[10,50],paddingBottomRight:desktop?[45,52]:[27,68],animate:false});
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

  exportImage() {
    this.paint();
    const size=this.map.getSize();
    const ratio=this.canvas.width/size.x;
    const output=document.createElement('canvas');
    output.width=this.canvas.width;output.height=this.canvas.height+Math.round(62*ratio);
    const context=output.getContext('2d');
    const mapRect=this.element.getBoundingClientRect();
    const vectorCanvas=this.vectorReady?this.base.getCanvas?.():null;
    const canvasBasemap=this.vectorReady&&this.base.drawTo?this.base:null;
    const rasterTiles=[...this.element.querySelectorAll('.leaflet-tile-loaded')].filter(tile=>tile.complete&&tile.naturalWidth);
    const draw=(withBase)=>{
      context.setTransform(ratio,0,0,ratio,0,0);
      context.fillStyle=this.element.classList.contains('dark-map')?'#24364b':'#dceaf2';context.fillRect(0,0,size.x,size.y);
      context.save();
      if(withBase&&vectorCanvas) {
        const rect=vectorCanvas.getBoundingClientRect();
        context.drawImage(vectorCanvas,rect.left-mapRect.left,rect.top-mapRect.top,rect.width,rect.height);
      } else if(withBase&&canvasBasemap) {
        canvasBasemap.drawTo(context,mapRect);
      } else if(withBase) {
        if('filter' in context)context.filter=basemapFilters[this.baseName]??'none';
        for(const tile of rasterTiles) {
          const rect=tile.getBoundingClientRect();
          context.drawImage(tile,rect.left-mapRect.left,rect.top-mapRect.top,rect.width,rect.height);
        }
      }
      context.restore();
      context.drawImage(this.canvas,0,0,size.x,size.y);
      context.fillStyle='#f6f9fd';context.fillRect(0,size.y,size.x,62);
      context.fillStyle='#1b334c';context.font='700 15px sans-serif';context.fillText('界图',14,size.y+22);
      let x=56;
      context.font='12px sans-serif';
      for(const layer of this.payload.lines.filter(line=>line.paths.length)) {
        context.fillStyle=colorFor(layer.level,this.settings.contrast);context.fillRect(x,size.y+13,13,4);
        const name=LEVELS[layer.level];context.fillText(name,x+17,size.y+19);x+=context.measureText(name).width+32;
      }
      context.fillStyle='#405873';
      context.font='11px sans-serif';
      const credit=withBase&&this.vectorReady?'CTAmap · NLSC · OpenFreeMap · © OpenMapTiles · © OpenStreetMap':
        withBase&&this.baseName==='satellite'?'CTAmap · OSM · NLSC · Imagery © Esri and contributors':
        'CTAmap · © OpenStreetMap contributors · NLSC';
      context.fillText(credit,14,size.y+43,size.x-28);
      return output.toDataURL('image/png');
    };
    let uri,hasTiles=this.vectorReady||rasterTiles.length>0;
    try{uri=draw(hasTiles);}catch{output.width=output.width;hasTiles=false;uri=draw(false);}
    const link=document.createElement('a');link.href=uri;link.download='界图区划地图.png';link.click();
    return hasTiles;
  }
}
