import {BoundaryData, LEVELS, MODES, colorFor, contains} from './data.js?v=20261229.4';
import {Atlas} from './map.js?v=20261229.4';
import {defaultRulerWidth, distanceText} from './distance.js?v=20261229.4';
import {drawPreview} from './preview.js?v=20261229.4';

const $ = id => document.getElementById(id);
const svg = {
  search:'<circle cx="10.7" cy="10.7" r="6.8"/><path d="m16 16 4 4"/>',
  navigation:'<path d="m3 11 17-7-7 17-2.3-7.7L3 11Z"/><path d="m10.7 13.3 4-4"/>',
  settings:'<circle cx="12" cy="12" r="3"/><path d="m10 3-.6 2.7-2 .9-2.4-1.3-1.6 2.8 2 1.6v2.5L3.4 14l1.6 2.8 2.4-1.2 2 .9.6 2.7h3.2l.7-2.7 2-.9 2.3 1.2 1.7-2.8-2.1-1.8v-2.4l2.1-1.6-1.7-2.8-2.3 1.3-2-.9-.7-2.7H10Z"/>',
  layers:'<path d="m12 3 9 5-9 5-9-5 9-5Z"/><path d="m3 12 9 5 9-5M3 16l9 5 9-5"/>',
  bookmark:'<path d="M6 4h12v16l-6-4-6 4V4Z"/>',
  plus:'<path d="M12 5v14M5 12h14"/>',minus:'<path d="M5 12h14"/>',x:'<path d="m6 6 12 12M6 18 18 6"/>',
  globe:'<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c3 3 4 5.8 4 9s-1 6-4 9c-3-3-4-6-4-9s1-6 4-9Z"/>',
  tag:'<path d="M3 5h9l8 7-8 7H3V5Z"/><circle cx="7.5" cy="12" r="1"/>',
  ruler:'<rect x="3" y="7" width="18" height="10" rx="2"/><path d="M7 7v4m3-4v2m4-2v4m3-4v2"/>',
  photo:'<rect x="3" y="4" width="18" height="16" rx="3"/><circle cx="9" cy="10" r="2"/><path d="m4 18 5-4 3 2 5-5 4 5"/>',
  'chevron-up':'<path d="m6 15 6-6 6 6"/>','chevron-down':'<path d="m6 9 6 6 6-6"/>','chevron-right':'<path d="m9 6 6 6-6 6"/>',
  pin:'<path d="M19 10c0 5-7 10-7 10s-7-5-7-10a7 7 0 1 1 14 0Z"/><circle cx="12" cy="10" r="2.3"/>',
  scope:'<circle cx="12" cy="12" r="7"/><path d="M12 2v5m0 10v5M2 12h5m10 0h5"/>',
  book:'<path d="M12 6a8 8 0 0 0-8-2v14a8 8 0 0 1 8 2 8 8 0 0 1 8-2V4a8 8 0 0 0-8 2Zm0 0v14"/>',
  external:'<path d="M13 4h7v7m0-7L10 14M9 5H5a1 1 0 0 0-1 1v13a1 1 0 0 0 1 1h13a1 1 0 0 0 1-1v-4"/>',
  trash:'<path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13M10 10v7m4-7v7"/>',
  split:'<path d="M12 3v18M5 9l-3 3 3 3m14-6 3 3-3 3M2 12h5m10 0h5"/>',
  clock:'<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>'
};

function icons(root=document) {
  for(const span of root.querySelectorAll('[data-icon]')) {
    const path=svg[span.dataset.icon];
    if(path&&!span.firstChild) span.innerHTML=`<svg viewBox="0 0 24 24" aria-hidden="true" focusable="false">${path}</svg>`;
  }
}
const el=(tag,cls,text)=>{const node=document.createElement(tag); if(cls)node.className=cls;if(text!=null)node.textContent=text;return node;};
const icon=(key)=>{const node=el('span');node.dataset.icon=key;return node;};
function action(text,key,callback,cls='action-pill') {
  const button=el('button',cls);button.type='button';
  if(key)button.append(icon(key));button.append(document.createTextNode(text));button.addEventListener('click',callback);
  return button;
}
function iconButton(title,key,callback) {
  const button=el('button','icon-button');button.type='button';button.title=title;button.setAttribute('aria-label',title);
  button.append(icon(key));button.addEventListener('click',callback);return button;
}
function read(key,fallback) {try{return JSON.parse(localStorage.getItem(`jietu.web.${key}`))??fallback;}catch{return fallback;}}
function write(key,value) {try{localStorage.setItem(`jietu.web.${key}`,JSON.stringify(value));}catch{}}

const defaults={mode:'auto',parent:true,focusMode:false,lower:'dash',bold:false,contrast:false,fill:false,transparency:76,names:false,density:'dense',townships:true,basemap:'voyager',wiki:'baidu'};
const prefs={...defaults,...read('settings',{})};
if (!['voyager','light','dark'].includes(prefs.basemap)) prefs.basemap='voyager';
const data=new BoundaryData();
let selected=null, contextRegion=null, currentTab='browse', nearby=[], legendRows=[], drawer=false;
let stars=read('favorites',[]).map(entry=>typeof entry==='string'?{id:entry,group:''}:entry).filter(entry=>typeof entry?.id==='string');
let savedViews=read('views',[]);
let planTick=0,statusTimer=0;
let rulerKey, rulerWidth=defaultRulerWidth, rulerFrame;
let previewZoom=3, previewNames=null, previewTimer;
const sidebar=document.querySelector('.sidebar');
const legend=document.querySelector('.legend-card');
new ResizeObserver(()=>{
  sidebar.style.setProperty('--legend-height',Math.ceil(legend.getBoundingClientRect().height)+'px');
}).observe(legend);
const atlas = new Atlas($('map'),data,prefs,{onPlan,onSelect:selectRegion,onStatus:status,onMeasurement:renderMeasurement});

function status(message) {
  const item=$('status');clearTimeout(statusTimer);
  if(!message){item.hidden=true;return;}
  item.textContent=message;item.hidden=false;statusTimer=setTimeout(()=>{item.hidden=true;},4500);
}

function readRulerWidth() {
  const display=[screen.width,screen.height].sort((a,b)=>a-b).join('x');
  const key=`ruler.${display}.${devicePixelRatio}`;
  if(key!==rulerKey) {
    rulerKey=key;
    const saved=read(key,null);
    rulerWidth=Number.isFinite(saved)&&saved>=12&&saved<=110?saved:defaultRulerWidth;
  }
  return rulerWidth;
}

function renderScale() {
  rulerFrame=0;
  const width=readRulerWidth();
  if (atlas.rulerWidth!==width) { atlas.rulerWidth=width;atlas.schedulePaint(); }
  const distance=atlas.metersPerPixel()*width;
  if(!Number.isFinite(distance)||distance<=0) return;
  $('scale-mark').style.width=`${rulerWidth}px`;
  $('scale-value').textContent=distanceText(distance).replace('公里','km').replace('米','m');
  $('scale').setAttribute('aria-label','比例尺，一厘米约为'+distanceText(distance)+'。打开校准');
  $('scale').hidden=false;
}

function startMeasurement() {
  selected=null;
  atlas.focused=null;
  atlas.select(null,false);
  tab('browse');
  showDrawer(false);
  atlas.setMeasurement(true);
}

function renderMeasurement(measurement) {
  const count=measurement?.points.length??0;
  $('measure').setAttribute('aria-pressed',String(!!measurement));
  $('measurement').hidden=!measurement;
  $('measure-reticle').hidden=!measurement||count===2;
  $('measurement-label').hidden=count!==2;
  $('measurement-value').textContent=count===2?distanceText(measurement.line.meters):
    count===1?'在地图上选取终点':'在地图上选取起点';
  $('measure-reset').hidden=count===0;
  const center=$('measure-center');
  const hadCenterFocus=document.activeElement===center;
  center.hidden=count===2;
  center.setAttribute('aria-label',count===0?'将地图中心设为起点':'将地图中心设为终点');
  if(count===2&&hadCenterFocus)$('measure-reset').focus();
  const map=$('map');
  map.setAttribute('aria-label',measurement?'行政区划地图，点击选取测距点':'行政区划地图，点击或长按选择区划');
  map.closest('.workspace').classList.toggle('is-measuring',!!measurement);
}

function showDrawer(value) {
  drawer=value;sidebar.classList.toggle('expanded',value);
  $('panel-toggle').setAttribute('aria-expanded',String(value));
  $('panel-toggle').setAttribute('aria-label',value?'收起区划面板':'展开区划面板');
}

function tab(name,expand=false) {
  currentTab=name;
  for(const button of document.querySelectorAll('[data-tab]')) {
    button.classList.toggle('is-active',button.dataset.tab===name);
    button.setAttribute('aria-pressed',String(button.dataset.tab===name));
  }
  if(expand)showDrawer(true);
  renderPanel();
}

function onPlan(lines,scope,levels) {
  legendRows=lines;
  const box=$('legend-rows');box.replaceChildren();
  const seen=new Set();
  for(const item of [...lines].reverse()) {
    if(seen.has(item.level))continue;
    seen.add(item.level);
    const row=el('div','legend-item');
    const sample=el('i',item.lower?(prefs.lower==='dots'?'dotted':'dashed'):'');
    sample.style.setProperty('--tier',colorFor(item.level,prefs.contrast));
    row.append(sample,el('span','',LEVELS[item.level]));box.append(row);
  }
  const ranks=atlas.centerTypes();
  if(ranks&1)box.append(el('div','legend-item','◎  省级行政中心'));
  if(ranks&2)box.append(el('div','legend-item','○  地级行政中心'));
  const mode=MODES.find(([value])=>value===prefs.mode)?.[1]??'随缩放切换';
  $('layer-summary').textContent=scope?`聚焦 ${scope.parent.name}`:mode;
  renderLayerMenu();
  if(!selected&&currentTab==='browse') {
    const revision=++planTick;
    const view=atlas.viewport();
    if (atlas.isOverview(view.box)) {
      contextRegion=null;nearby=data.byLevel[0];renderPanel();return;
    }
    nearby=data.candidates(levels.slice(-1),view.box).filter(region=>contains(view.box,region.anchor)).slice(0,7);
    if(scope){contextRegion=scope.parent;renderPanel();return;}
    data.locate(view.point,[0]).then(region=>{if(revision===planTick&&!selected){contextRegion=region;renderPanel();}}).catch(()=>{});
  }
}

function regionSummary(region) {
  if(['810000','820000'].includes(region.id))return '特别行政区 · 含海域';
  if(region.level===6 && region.kind.endsWith('行政中心'))return '台湾省 · '+region.kind;
  return region.parents||region.kind||LEVELS[region.level];
}

function row(region,click=()=>selectRegion(region,true)) {
  const button=action('',null,click,'region-row');
  const label=el('span');label.append(el('strong','',region.name),el('small','',regionSummary(region)));
  button.append(icon('pin'),label,icon('chevron-right'));return button;
}

function wikiLink(region) {
  const gulou={320106:'15301',320302:'10574900',350102:'10574917',410204:'10574910'};
  const wikipediaTitles={350527:'金门县_(中华人民共和国)',710000:'台湾省_(中华人民共和国)'};
  const parents=region.parents.split(' · ').filter(Boolean);
  const qualified=region.level===3||region.level===7||data.byName.get(region.name)>1;
  const terms=qualified?[...(region.level>=4?parents.slice(-1):parents),region.name].join(' '):region.name;
  const encode=encodeURIComponent;
  if(prefs.wiki==='wikipedia') {
    const title=wikipediaTitles[region.id]||(gulou[region.id]&&parents.length?`${region.name}_(${parents.at(-1)})`:null);
    return title?`https://zh.wikipedia.org/wiki/${encode(title)}`:`https://zh.wikipedia.org/wiki/Special:Search?search=${encode(terms)}`;
  }
  return gulou[region.id]?`https://baike.baidu.com/item/${encode(region.name)}/${gulou[region.id]}`:`https://baike.baidu.com/search/word?word=${encode(terms)}`;
}

function removeStar(id) {
  stars=stars.filter(entry=>entry.id!==id);
  write('favorites',stars);
  renderPanel();
}

function editStar(region,favorite) {
  const dialog=$('favorite-dialog');
  $('favorite-title').textContent=favorite?'移动收藏分组':`收藏 ${region.name}`;
  $('favorite-group').value=favorite?.group??'';
  $('favorite-submit').textContent=favorite?'保存':'收藏';
  $('favorite-form').onsubmit=event=>{
    event.preventDefault();
    const group=$('favorite-group').value.trim();
    if(favorite)favorite.group=group;
    else stars.unshift({id:region.id,group});
    write('favorites',stars);
    dialog.close();
    renderPanel();
  };
  dialog.showModal();
}

function renderPanel() {
  const panel=$('panel-content');
  $('browse-caption').textContent=selected?.name??'区划';
  if(!data.index) return;
  panel.replaceChildren();
  if(currentTab==='saved'){renderSaved(panel);icons(panel);return;}
  const region=selected??contextRegion;
  if (!selected && atlas.isOverview()) {
    const heading=el('div','region-head');
    const summary=el('div');
    summary.append(el('h1','','全国区划概览'),el('p','','选择省级区划，查看范围与下辖地区'));
    heading.append(summary);
    const ref=el('a','action-pill','对照官方中国地图');
    ref.href='https://www.mfa.gov.cn/web/ziliao_674904/zgdt/';
    ref.target='_blank';ref.rel='noopener noreferrer';
    panel.append(heading,ref,el('div','list-heading','省级行政区'));
    for(const item of data.byLevel[0])panel.append(row(item));
    icons(panel);return;
  }
  const header=el('div','region-head');
  const text=el('div');
  if(selected)text.append(el('span','region-chip',LEVELS[region.level].replace('界线','')));
  text.append(el('h1','',region?.name??'浏览区划'),el('p','',selected?(regionSummary(region)):(region?'当前地图视野':'搜索地点或在地图上选择区划')));
  header.append(text);
  if(selected)header.append(iconButton('关闭区划详情','x',()=>{selected=null;atlas.select(null,false);renderPanel();atlas.queueRefresh();}));
  panel.append(header);
  if(selected) {
    const toolbar=el('div','detail-actions');
    const favorite=stars.find(entry=>entry.id===region.id);
    toolbar.append(action(favorite?'取消收藏':'收藏区划','bookmark',()=>favorite?removeStar(region.id):editStar(region)),action(atlas.focused?.region.id===region.id?'退出专注':'专注查看','scope',async()=>{
      if(atlas.focused?.region.id===region.id)atlas.focused=null;
      else {const shape=await data.geometry(region);if(shape)atlas.focused={region,shape};}
      atlas.schedulePaint();renderPanel();
    }),action('查看交界','split',async()=>{
      if(atlas.junction){atlas.junction=null;atlas.schedulePaint();return;}
      try{const pair=await atlas.showJunction();status(pair?`${pair[0].region.name}与${pair[1].region.name}的交界`:'请在两处区划的共有界线附近选择');}catch(error){status(error.message);}
    }));
    const wiki=el('a','action-pill','');wiki.href=wikiLink(region);wiki.target='_blank';wiki.rel='noopener noreferrer';wiki.append(icon('book'),document.createTextNode('百科'));toolbar.append(wiki);
    panel.append(toolbar);
    const parent=data.byID.get(region.parent);
    if(parent) {
      panel.append(el('div','list-heading','上级区划'),row(parent));
    }
  }
  const children=region?(data.children.get(region.id)??[]):[];
  const list=children.length?children:(!selected?nearby:[]);
  if(list.length) {
    const heading=el('div','list-heading',children.length?'下辖区划':'视野内区划');
    heading.append(el('small','',`${list.length} 个`));panel.append(heading);
    const section=el('div'); (selected?list:list.slice(0,region?6:7)).forEach(child=>section.append(row(child)));panel.append(section);
    if(!selected&&region&&children.length>6) panel.append(action('查看全部',null,()=>selectRegion(region,false)));
  } else if(selected) panel.append(el('p','panel-note',region.level===2?'当前图资未收录此处街镇。':`区划代码 ${region.official||region.id}`));
  icons(panel);
}

function selectRegion(region,move=true,point) {
  if(!region)return;
  if(atlas.measurement)atlas.setMeasurement(false);
  selected=region;
  // Keep the complete search result visible. Long press still opens details.
  if(move)showDrawer(false);
  tab('browse',!move && innerWidth<=680);
  atlas.select(region,move,point).catch(error=>status(error.message));
}

function renderSaved(panel) {
  panel.append(el('div','list-heading','地图视角'));
  const form=el('form','saved-create');
  const name=el('input');name.placeholder='给当前视角命名';name.maxLength=40;name.setAttribute('aria-label','视角名称');
  const submit=el('button','primary-button','收藏');submit.type='submit';form.append(name,submit);
  form.addEventListener('submit',event=>{
    event.preventDefault();const center=atlas.map.getCenter();const label=name.value.trim()||selected?.name||contextRegion?.name||'地图视角';
    savedViews=[{id:Date.now(),name:label,lat:center.lat,lon:center.lng,z:atlas.map.getZoom(),mode:prefs.mode},...savedViews];
    write('views',savedViews);renderPanel();status('已收藏当前视角');
  });panel.append(form);
  for(const view of savedViews) {
    const wrap=el('div','row-wrap');const entry=action('',null,()=>{
      if(view.mode)updatePrefs('mode',view.mode);
      selected=null;atlas.select(null,false);atlas.map.setView([view.lat,view.lon],view.z);tab('browse');if(innerWidth<=680)showDrawer(false);
    },'save-row');
    const title=el('span');title.append(el('strong','',view.name),el('small','',`${view.lat.toFixed(3)}°, ${view.lon.toFixed(3)}°`));entry.append(icon('clock'),title);
    wrap.append(entry,iconButton('删除此视角','trash',()=>{savedViews=savedViews.filter(v=>v.id!==view.id);write('views',savedViews);renderPanel();}));panel.append(wrap);
  }
  panel.append(el('div','list-heading','收藏的区划'));
  if(!stars.length)panel.append(el('p','panel-note','从区划详情收藏常看的地区。'));
  const groups=new Map();
  for(const favorite of stars) {
    const region=data.byID.get(favorite.id);if(!region)continue;
    const group=favorite.group||'未分组';
    if(!groups.has(group)){
      const section=el('section','favorite-list');
      section.append(el('h3','',group));groups.set(group,section);panel.append(section);
    }
    const wrap=el('div','row-wrap');wrap.append(row(region),iconButton('移动分组','tag',()=>editStar(region,favorite)),iconButton('取消收藏','trash',()=>removeStar(region.id)));groups.get(group).append(wrap);
  }
}

function renderLayerMenu() {
  const menu=$('layer-menu');menu.replaceChildren();
  for(const [value,title] of MODES) {
    if(value==='3'&&!prefs.townships)continue;
    const option=action(title,'layers',()=>{updatePrefs('mode',value);toggleLayers(false);},'');
    option.setAttribute('aria-pressed',String(value===prefs.mode));menu.append(option);
  }
  icons(menu);
}
function toggleLayers(open) {
  $('layer-menu').hidden=!open;$('layers-open').setAttribute('aria-expanded',String(open));
  if(open)renderLayerMenu();
}

const menus={
  mode:MODES,lower:[['dash','短虚线'],['dots','点线']],density:[['sparse','精简'],['standard','标准'],['dense','密集']],
  basemap:[['voyager','标准 · 矢量'],['light','简洁 · 矢量'],['dark','深色 · 矢量']],
  wiki:[['baidu','百度百科'],['wikipedia','中文维基百科']]
};

function updatePrefs(key,value) {
  prefs[key]=value;
  if(!prefs.townships&&prefs.mode==='3')prefs.mode='auto';
  write('settings',prefs);
  if(key==='basemap')atlas.useBasemap();
  atlas.schedulePaint();
  if(key!=='transparency')atlas.queueRefresh();
  if(key==='names')$('show-names').setAttribute('aria-pressed',String(prefs.names));
  if(key==='names'||key==='density') {
    clearTimeout(previewTimer);
    previewNames=key==='density'&&!prefs.names?prefs.density:null;
    if(previewNames)previewTimer=setTimeout(()=>{previewNames=null;paintPreview();},3000);
  }
  if(key==='wiki')renderPanel();
  if($('settings-dialog').open)paintPreview();
}

function settingField(key,title,type='check') {
  const label=el('label');label.append(el('span','',title));
  let input;
  if(type==='select') {
    input=el('select');
    for(const [value,name]of menus[key]){if(key==='mode'&&value==='3'&&!prefs.townships)continue;const option=el('option','',name);option.value=value;input.append(option);}
    input.value=prefs[key];
  } else {
    input=el('input');input.type=type==='range'?'range':'checkbox';
    if(type==='range'){input.step='any';input.min=0;input.max=100;input.value=prefs[key];}
    else input.checked=!!prefs[key];
  }
  label.append(input);
  input.addEventListener(type==='range'?'input':'change',()=>{
    if(type==='range')label.firstChild.textContent=`${title} ${Math.round(input.value)}%`;
    updatePrefs(key,type==='check'?input.checked:type==='range'?Number(input.value):input.value);
    if(['parent','fill','townships'].includes(key))renderSettings();
  });
  if(type==='range')label.firstChild.textContent=`${title} ${Math.round(input.value)}%`;
  return label;
}

function renderSettings() {
  const fields=$('settings-fields');fields.replaceChildren();
  const section=(name,rows)=>{const set=el('fieldset');set.append(el('legend','',name),...rows);fields.append(set);};
  section('区划名称',[settingField('names','始终显示区划名'),settingField('density','地名密度','select')]);
  const boundaries=[settingField('mode','界线层级','select'),settingField('townships','乡镇街道界线'),settingField('parent','显示上级界线')];
  if(prefs.parent)boundaries.push(settingField('lower','下级线型','select'),settingField('focusMode','中心聚焦模式'));
  boundaries.push(settingField('bold','加粗界线'),settingField('contrast','高对比度'),settingField('fill','区划着色'));
  if(prefs.fill)boundaries.push(settingField('transparency','着色透明度','range'));
  section('行政区界线',boundaries);
  section('底图与详情',[settingField('basemap','底图样式','select'),settingField('wiki','百科来源','select')]);
  const links=el('div','settings-links');
  links.append(action('设置项说明','book',()=>info('help')),action('数据来源','layers',()=>info('sources')));
  for(const [name,url] of [['GitHub','https://github.com/herobrinein/JieTu'],['Gitee','https://gitee.com/herobrinein/JieTu']]) {
    const link=el('a','action-pill',name);
    link.href=url;link.target='_blank';link.rel='noopener noreferrer';
    link.title='在新标签页打开 '+name;link.prepend(icon('external'));
    links.append(link);
  }
  fields.append(links);
  icons(fields);requestAnimationFrame(paintPreview);
}

function paintPreview() {
  if(!$('settings-dialog').open)return;
  const automatic=prefs.mode==='auto';
  const max=prefs.townships?3:2;
  const level=automatic?Math.min(max,previewZoom):prefs.mode==='off'?null:Number(prefs.mode);
  $('preview-tier').textContent=LEVELS[level]?.replace('界线','')??'已隐藏界线';
  $('preview-zoom').hidden=!automatic;
  $('preview-out').disabled=level===0;
  $('preview-in').disabled=level===max;
  const density=prefs.names?prefs.density:previewNames;
  const style=menus.basemap.find(([value])=>value===prefs.basemap)?.[1].split(' · ')[0]??'标准';
  drawPreview($('preview'),prefs,level,density,style);
}

function info(kind) {
  if($('settings-dialog').open)$('settings-dialog').close();
  const contents=$('info-content');contents.replaceChildren();
  const add=(name,description,links=[])=>{
    contents.append(el('h3','',name),el('p','',description));
    if(links.length){const list=el('p');links.forEach(([label,url],index)=>{if(index)list.append(document.createTextNode(' · '));const a=el('a','',label);a.href=url;a.target='_blank';a.rel='noopener noreferrer';list.append(a);});contents.append(list);}
  };
  $('info-title').textContent=kind==='sources'?'数据来源':'设置项说明';
  if(kind==='sources') {
    add('区划资料与对照','区划界线和地名供浏览参考，不能用于定界。港澳行政区域包含海域，澳门堂区和填海区另作地方分区。核对行政区域请查阅相应的批准图。',
      [['中国地图','https://www.mfa.gov.cn/web/ziliao_674904/zgdt/'],['钓鱼岛及部分附属岛屿公布坐标','https://www.fmprc.gov.cn/diaoyudao/chn/zrhj/201510/t20151009_8520998.htm'],['香港行政区域图','https://www.hmo.gov.cn/2026/08/21/ARTIQs4UPhwNh2jSc65woA4v260821.shtml'],
       ['澳门行政区域图','https://www.hmo.gov.cn/2026/08/21/ARTILryBdEqoiIjAxVYDoRr1260821.shtml']]);
    add('省、市及区县','CTAmap v2.0 的 2025 年末区划，经过线段合并和缩放级别简化。',[['数据与引用','https://doi.org/10.5281/zenodo.22179207'],['CC BY 4.0','https://creativecommons.org/licenses/by/4.0/']]);
    add('乡镇街道、香港与澳门','OpenStreetMap 中国区域快照。图资覆盖随地区而异。',[['OpenStreetMap 贡献者 · ODbL','https://www.openstreetmap.org/copyright'],['Geofabrik 快照','https://download.geofabrik.de/asia/china/']]);
    add('台湾地区地方区划','国土测绘中心 2025 年 3 月 18 日版县市与乡镇市区图资的转换版。',[['县市界线','https://data.gov.tw/dataset/7442'],['乡镇市区界线','https://data.gov.tw/dataset/7441'],['资料开放授权','https://data.gov.tw/license']]);
    add('网页底图','标准、简洁和深色都使用经过图层筛选的 OpenFreeMap。全国概览仅绘制本地区划，底图失败时保留本地界线。',[['OpenFreeMap','https://openfreemap.org/'],['OpenMapTiles','https://openmaptiles.org/'],['OpenStreetMap','https://www.openstreetmap.org/copyright']]);
  } else {
    add('地图预览','示意地图随设置即时更新。自动层级可用加号和减号体验缩放后的区划变化。调整地名密度时会短暂显示地名。');
    add('显示上级界线','当缩放进入下一级时，上一级用实线，当前一级可以用短虚线或点线。');
    add('中心聚焦模式','同时显示上级时，聚焦地图中心所在的上级区划和下辖区划。');
    add('区划名称与着色','地名密度调节可见标签的数量。着色透明度可以连续拖动。地图右侧按钮也可临时打开地名。');
    add('点击与长按','点击、长按或右键可查询当前层级。选中区划后可以查看共有界线、专注着色、收藏或查百科。');
    add('比例尺和测距','点击比例尺可用实体尺校准。点击右侧的尺子进入两点测距，再依次选取起点和终点。地图支持直接点击选点，也可以平移后选取地图中心。');
    add('快捷键','⌘K 或 Ctrl+K 打开搜索。加号、减号和方向键可操作地图。');
  }
  $('info-dialog').showModal();
}

function renderSearch() {
  const input=$('search-input');const output=$('search-results');output.replaceChildren();
  if(!data.index){output.append(el('p','panel-note','正在载入搜索索引…'));return;}
  const results=input.value.trim()?data.search(input.value):['350100','350200','350500','110000','310000','440100','810000','820000','710000'].map(code=>data.byID.get(code)).filter(Boolean);
  if(!results.length)output.append(el('p','panel-note','没有找到匹配的区划。'));
  for(const place of results)output.append(row(place,()=>{$('search-dialog').close();selectRegion(place,true);}));
  icons(output);
}

function searchOpen() {
  const dialog=$('search-dialog');if(dialog.open)return;dialog.showModal();renderSearch();$('search-input').focus();
}
function locate(quiet=false) {
  if(!navigator.geolocation){if(!quiet)status('此浏览器无法获取位置');return;}
  navigator.geolocation.getCurrentPosition(async ({coords})=>{
    atlas.location={lon:coords.longitude,lat:coords.latitude,accuracy:coords.accuracy};
    atlas.map.setView([coords.latitude,coords.longitude],Math.max(12,atlas.map.getZoom()));atlas.schedulePaint();
    if(!quiet) {
      try {const region=await data.locate([coords.longitude,coords.latitude],[3,7,4,5,2,6,1,0]);status(`${region?.name??'已定位'} · 精度约 ${Math.round(coords.accuracy)} 米`);}catch{status('已获取当前位置');}
    }
  },error=>{if(!quiet)status(error.code===1?'无法定位。请在浏览器中允许位置权限。':'暂时无法获取位置，请重试。');},{enableHighAccuracy:true,timeout:12000,maximumAge:15000});
}

icons();
for(const dialog of document.querySelectorAll('dialog')) {
  dialog.querySelector('[data-close]').addEventListener('click',()=>dialog.close());
  dialog.addEventListener('click',event=>{if(event.target===dialog)dialog.close();});
}
$('search-open').onclick=searchOpen;
$('search-input').oninput=renderSearch;
$('search-input').onkeydown=event=>{if(event.key==='Enter')$('search-results').querySelector('button')?.click();};
$('settings-open').onclick=()=>{$('settings-dialog').showModal();renderSettings();};
$('settings-dialog').addEventListener('close',()=>{
  clearTimeout(previewTimer);
  previewNames=null;
});
function stepPreview(offset) {
  const max=prefs.townships?3:2;
  previewZoom=Math.max(0,Math.min(max,Math.min(max,previewZoom)+offset));
  paintPreview();
}
$('preview-out').onclick=()=>stepPreview(-1);
$('preview-in').onclick=()=>stepPreview(1);
$('scale').onclick=()=>{
  $('calibration-width').value=readRulerWidth();
  $('calibration-width').oninput();
  $('scale-dialog').showModal();
};
$('calibration-width').oninput=()=>{
  $('calibration-mark').style.width=`${$('calibration-width').value}px`;
};
$('calibration-reset').onclick=()=>{
  $('calibration-width').value=defaultRulerWidth;
  $('calibration-width').oninput();
};
$('scale-form').onsubmit=event=>{
  event.preventDefault();
  readRulerWidth();
  const value=$('calibration-width').valueAsNumber;
  rulerWidth=Math.abs(value-defaultRulerWidth)<.05?defaultRulerWidth:value;
  write(rulerKey,rulerWidth===defaultRulerWidth?null:rulerWidth);
  renderScale();
  $('scale-dialog').close();
};
$('measure').onclick=()=>atlas.measurement?atlas.setMeasurement(false):startMeasurement();
$('measure-center').onclick=()=>atlas.addMeasurementPoint(atlas.map.getCenter());
$('measure-reset').onclick=()=>{startMeasurement();$('measure-center').focus();};
$('measure-end').onclick=()=>{atlas.setMeasurement(false);$('measure').focus();};
$('locate').onclick=()=>locate();
$('zoom-in').onclick=()=>atlas.map.zoomIn();
$('zoom-out').onclick=()=>atlas.map.zoomOut();
$('nationwide').onclick=()=>{showDrawer(false);selected=null;contextRegion=null;atlas.focused=null;atlas.select(null,false);if(!['0','auto'].includes(prefs.mode))updatePrefs('mode','auto');atlas.nationwide();tab('browse');};
$('show-names').onclick=()=>updatePrefs('names',!prefs.names);
$('show-names').setAttribute('aria-pressed',String(prefs.names));
$('export').onclick=()=>{
  $('review-image').src=atlas.previewImage();
  $('review-dialog').showModal();
};
$('review-dialog').addEventListener('close',()=>$('review-image').removeAttribute('src'));
$('layers-open').onclick=()=>toggleLayers($('layer-menu').hidden);
$('panel-toggle').onclick=()=>showDrawer(!drawer);
$('status').onclick=()=>status();
for(const button of document.querySelectorAll('[data-tab]'))button.onclick=()=>tab(button.dataset.tab,innerWidth<=680);
document.addEventListener('click',event=>{if(!event.target.closest('.legend-card'))toggleLayers(false);});
document.addEventListener('keydown',event=>{
  if((event.metaKey||event.ctrlKey)&&event.key.toLowerCase()==='k'){event.preventDefault();searchOpen();}
  if(event.key==='Escape'&&!document.querySelector('dialog[open]')){
    if(atlas.measurement){atlas.setMeasurement(false);$('measure').focus();}
    toggleLayers(false);
    showDrawer(false);
  }
});
new ResizeObserver(()=>{if($('settings-dialog').open)paintPreview();}).observe($('settings-dialog'));
atlas.map.on('move zoom resize',()=>{if(!rulerFrame)rulerFrame=requestAnimationFrame(renderScale);});
renderScale();

data.load().then(()=>{
  contextRegion=data.byID.get('350000');renderPanel();renderLayerMenu();atlas.refresh();renderSearch();
  navigator.permissions?.query({name:'geolocation'}).then(permission=>{if(permission.state==='granted')locate(true);}).catch(()=>{});
}).catch(error=>{$('panel-content').textContent='无法读取区划图资';status(error.message);});
