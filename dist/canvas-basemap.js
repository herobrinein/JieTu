const L=window.L;
let libraries;

function script(name) {
  return new Promise((resolve,reject)=>{
    const element=document.createElement('script');
    element.src=new URL(`./vendor/${name}`,import.meta.url);
    element.onload=resolve;
    element.onerror=()=>{
      element.remove();
      reject(new Error(`无法加载 ${name}`));
    };
    document.head.append(element);
  });
}

export async function createCanvasBasemap(options) {
  libraries??=(async()=>{
    if(!window.ol) await script('openlayers.js');
    if(!window.olms) await script('ol-mapbox-style.js');
  })().catch(error=>{libraries=null;throw error;});
  await libraries;
  return new CanvasBasemap(options);
}

const CanvasBasemap=L.Layer.extend({
  initialize(options) {
    L.setOptions(this,options);
  },

  getAttribution() {
    return this.options.attribution;
  },

  getEvents() {
    return {move:this.sync,zoom:this.sync,resize:this.sync,viewreset:this.sync};
  },

  onAdd(leafletMap) {
    const ol=window.ol;
    this.container=L.DomUtil.create('div','leaflet-canvas-basemap',leafletMap.getPane('tilePane'));
    const view=new ol.View({projection:'EPSG:3857',minZoom:0,maxZoom:22,multiWorld:true});
    const renderer=new ol.Map({view,controls:[],interactions:[]});
    this.renderer=renderer;
    // Some OpenLayers bundles omit TileState. In that case ol-mapbox-style's
    // custom request loader throws on failed tiles. Its native vector tile
    // loader already propagates load errors and needs no wrapper.
    const loader={};
    if(ol.TileState?.ERROR!==undefined) {
      this.request=new AbortController();
      const signal=this.request.signal;
      loader.transformRequest=url=>new Request(url,{signal});
    }

    this.ready=new Promise((resolve,reject)=>{
      this.finish=resolve;
      window.olms.apply(renderer.getLayerGroup(),this.options.style,loader).then(()=>{
        if(this.renderer!==renderer) return;
        const sources=new Set(renderer.getAllLayers().map(layer=>layer.getSource?.()).filter(Boolean));
        let hasTile=false;
        for(const source of sources) source.once('tileloadend',()=>{hasTile=true;});
        renderer.on('rendercomplete',()=>{
          if(hasTile) resolve(true);
        });
        this.sync();
        renderer.setTarget(this.container);
      }).catch(reject);
    });
  },

  sync() {
    const map=this._map;
    if(!map||!this.renderer) return;
    const size=map.getSize(), center=map.getCenter();
    L.DomUtil.setPosition(this.container,map.containerPointToLayerPoint([0,0]));
    if(this.width!==size.x||this.height!==size.y) {
      this.width=size.x;
      this.height=size.y;
      this.container.style.width=`${size.x}px`;
      this.container.style.height=`${size.y}px`;
      this.renderer.updateSize();
    }
    const view=this.renderer.getView();
    view.setCenter(window.ol.proj.fromLonLat([center.lng,center.lat]));
    view.setZoom(map.getZoom());
  },

  onRemove() {
    this.finish?.(false);
    this.request?.abort();
    this.renderer?.dispose();
    this.renderer=null;
    this.container?.remove();
  },

  drawTo(context,mapRect) {
    const viewport=this.renderer.getViewport();
    const rect=viewport.getBoundingClientRect();
    context.translate(rect.left-mapRect.left,rect.top-mapRect.top);
    const background=getComputedStyle(viewport).backgroundColor;
    context.fillStyle=background;
    context.fillRect(0,0,rect.width,rect.height);
    for(const canvas of viewport.querySelectorAll('.ol-layer canvas')) {
      if(!canvas.width||!canvas.height) continue;
      const parent=canvas.parentElement;
      const {backgroundColor,opacity}=getComputedStyle(parent);
      const transform=getComputedStyle(canvas).transform;
      context.save();
      context.globalAlpha=Number(opacity);
      context.fillStyle=backgroundColor;
      context.fillRect(0,0,rect.width,rect.height);
      if(transform==='none') {
        context.drawImage(canvas,0,0,canvas.clientWidth,canvas.clientHeight);
      } else {
        const {a,b,c,d,e,f}=new DOMMatrixReadOnly(transform);
        context.transform(a,b,c,d,e,f);
        context.drawImage(canvas,0,0);
      }
      context.restore();
    }
  }
});
