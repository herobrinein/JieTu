import {LEVELS, colorFor, boundaryStroke, FILL, overlaps} from './data.js?v=20261229.4';

const themes = {
  voyager:['#eeeade','#cadfba','#fffcf6','#9ed7e5','#ffffff'],
  light:['#e9ebeb','#dce2dd','#f8f9f8','#cbdce4','#ffffff'],
  dark:['#303b38','#3f5842','#59605b','#366a81','#8d8773'],
  satellite:['#293c2b','#416149','#6a7058','#254c63','#ae9e73']
};
const labels = [
  ['云川省','临海省'],
  ['青山市','江湾市','东港市','新林市'],
  ['云麓区','青山区','银桥区','江湾区','河川区','南坪区','东港区','新林区'],
  ['云麓镇','书院街道','湖东镇','青山街道','银桥镇','江湾街道','南坪镇','新林街道']
];
const parks = [
  [[-.03,0],[.19,-.04],[.25,.14],[.18,.38],[.05,.44],[-.03,.65]],
  [[.62,.03],[.79,-.05],[.93,.17],[.8,.31],[.72,.25]],
  [[.68,.94],[.76,.63],[.95,.64],[1.04,.79],[1.02,1.01],[.71,1.04]],
  [[.18,.85],[.29,.71],[.39,.78],[.41,1.03],[.22,1.03]]
];
const steps = [[4,4],[4,2],[2,2],[1,1]];
const columns = [-.06,.11,.25,.41,.58,.69,.81,.93,1.06];
const rows = [-.05,.21,.53,.78,1.05];
const extent = {column:0,row:0,columns:8,rows:4};

function addLine(path, points, closed=false) {
  const [[x,y],...rest]=points;
  path.moveTo(x,y);
  for(const [x,y] of rest) path.lineTo(x,y);
  if(closed) path.closePath();
  return path;
}

function cells([columns,rows],area=extent) {
  const result=[];
  for(let row=area.row;row<area.row+area.rows;row+=rows) {
    for(let column=area.column;column<area.column+area.columns;column+=columns) {
      result.push({column,row,columns,rows});
    }
  }
  return result;
}

function drawNames(context, level, shown, density, highContrast, size, vertex) {
  const [width,height]=size;
  const [columns,rows]=steps[level];
  const labelCount=level===3?3:8/columns;
  const remaining=[];
  const placed=[];
  const max={sparse:2,standard:4,dense:8}[density];
  const margin=5;
  context.font=`650 ${level===3?10:11}px system-ui,sans-serif`;
  context.textAlign='center';
  context.textBaseline='middle';
  for(const cell of shown) {
    const a=vertex(cell.column,cell.row), b=vertex(cell.column+columns,cell.row+rows);
    const point=[(a[0]+b[0])/2,(a[1]+b[1])/2];
    const name=labels[level][(cell.column/columns+cell.row/rows*labelCount)%labels[level].length];
    const halfWidth=context.measureText(name).width/2+4;
    const [x,y]=point;
    const box=[x-halfWidth,y-7,x+halfWidth,y+7];
    if(box[0]>=margin&&box[1]>=margin&&box[2]<=width-margin&&box[3]<=height-margin) remaining.push({name,point,box});
  }
  const distance=(a,b)=>Math.hypot((a[0]-b[0])/width,(a[1]-b[1])/height);
  const score=point=>placed.length?Math.min(...placed.map(placed=>distance(placed,point))):-distance(point,[.34*width,.29*height]);
  while(remaining.length&&placed.length<max) {
    remaining.sort((a,b)=>score(b.point)-score(a.point));
    const item=remaining.shift();
    const [left,top,right,bottom]=item.box;
    context.beginPath();
    context.roundRect(left,top,right-left,bottom-top,7);
    context.fillStyle=highContrast?'#080c11':'#103453';
    context.fill();
    context.strokeStyle='white';
    context.lineWidth=highContrast?1.5:.75;
    context.stroke();
    context.fillStyle='white';
    context.fillText(item.name,item.point[0],item.point[1]+.5);
    placed.push(item.point);
    for(let index=remaining.length-1;index>=0;index--) {
      if(remaining[index].name===item.name||overlaps(remaining[index].box,[left-2,top-2,right+2,bottom+2])) remaining.splice(index,1);
    }
  }
}

export function drawPreview(canvas, settings, level, density, styleName) {
  const width=canvas.clientWidth, height=canvas.clientHeight;
  if(!width||!height) return;
  const ratio=Math.min(devicePixelRatio||1,2);
  canvas.width=Math.round(width*ratio);
  canvas.height=Math.round(height*ratio);
  const context=canvas.getContext('2d');
  const [sx,sy]=[canvas.width/width,canvas.height/height];
  context.scale(sx,sy);
  context.lineCap='round';
  context.lineJoin='round';
  const point=([x,y])=>[x*width,y*height];
  const vertex=(column,row)=>point([
    columns[column]+((column*7+row*3)%5-2)*.013,
    rows[row]+((column*3+row*7)%5-2)*.024
  ]);
  const path=(points,closed)=>addLine(new Path2D(),points,closed);
  const stroke=(path,color,width,dash=[])=>{
    context.strokeStyle=color;
    context.lineWidth=width;
    context.setLineDash(dash);
    context.stroke(path);
  };
  const [land,park,road,water,avenue]=themes[settings.basemap]??themes.voyager;
  context.fillStyle=land;
  context.fillRect(0,0,width,height);
  for(const shape of parks) {
    const area=path(shape.map(point),true);
    context.fillStyle=park;
    context.fill(area);
  }
  for(let index=0;index<14;index++) {
    const x=index*.081;
    stroke(path([[x-.13,0],[x-.045,.22],[x,.55],[x+.09,1]].map(point)),road,.9);
  }
  for(let index=1;index<=7;index++) {
    const y=index/8;
    stroke(path([[0,y+.12],[.34,y+.01],[.62,y-.07],[1,y+.02]].map(point)),road,.9);
  }
  const river=path(columns.map((_,column)=>vertex(column,2)));
  stroke(river,water,13);
  stroke(river,'#ffffff33',1);
  stroke(path([[.01,.83],[.27,.66],[.39,.36],[.63,.31],[.81,.44],[1.01,.39]].map(point)),avenue,3);

  const description=[`${styleName}底图`];
  if(level===null) {
    canvas.setAttribute('aria-label',[...description,'界线已隐藏'].join('，'));
    return;
  }
  description.push(LEVELS[level]);
  const polygon=cell=>{
    const {column,row,columns,rows}=cell;
    const endColumn=column+columns, endRow=row+rows;
    const points=[];
    for(let x=column;x<endColumn;x++) points.push(vertex(x,row));
    for(let y=row;y<endRow;y++) points.push(vertex(endColumn,y));
    for(let x=endColumn;x>column;x--) points.push(vertex(x,endRow));
    for(let y=endRow;y>row;y--) points.push(vertex(column,y));
    return path(points,true);
  };
  const boundaries=(area,[dx,dy],omit)=>{
    const result=new Path2D();
    for(let column=area.column+dx;column<area.column+area.columns;column+=dx) {
      if(!omit||column%omit[0]) addLine(result,Array.from({length:area.rows+1},(_,i)=>vertex(column,area.row+i)));
    }
    for(let row=area.row+dy;row<area.row+area.rows;row+=dy) {
      if(!omit||row%omit[1]) addLine(result,Array.from({length:area.columns+1},(_,i)=>vertex(area.column+i,row)));
    }
    return result;
  };
  const parent=settings.parent&&level>0?level-1:null;
  const parentStep=parent===null?null:steps[parent];
  const focus=settings.focusMode&&parentStep?
    cells(parentStep).find(cell=>context.isPointInPath(polygon(cell),canvas.width/2,canvas.height/2)):null;
  const area=focus??extent;
  const shown=cells(steps[level],area);
  if(settings.fill) {
    context.globalAlpha=1-Number(settings.transparency)/100;
    for(const cell of shown) {
      const tint=(cell.column/cell.columns+2*cell.row/cell.rows)%4;
      context.fillStyle=FILL[tint];
      context.fill(polygon(cell));
    }
    context.globalAlpha=1;
    description.push(`区划着色，透明度 ${Math.round(settings.transparency)}%`);
  }
  const outline=(path,level,lower)=>{
    const {width,dash,halo,haloWidth,color}=boundaryStroke(level,lower,settings);
    stroke(path,halo,haloWidth,dash);
    stroke(path,color,width,dash);
  };
  outline(boundaries(area,steps[level],parentStep),level,parent!==null);
  if(parentStep) {
    outline(focus?polygon(focus):boundaries(extent,parentStep),parent,false);
    description.push(`${LEVELS[parent]}为实线`,settings.lower==='dots'?'下级点线':'下级短虚线');
  }
  if(density) drawNames(context,level,shown,density,settings.contrast,[width,height],vertex);
  if(focus) {
    const dot=new Path2D();
    dot.arc(width/2,height/2,4,0,2*Math.PI);
    context.fillStyle='white';
    context.fill(dot);
    stroke(dot,colorFor(parent,settings.contrast),1.8);
    description.push('中心聚焦模式');
  }
  if(settings.bold) description.push('加粗界线');
  if(settings.contrast) description.push('高对比度');
  if(density) description.push(`${{sparse:'精简',standard:'标准',dense:'密集'}[density]}区划名`);
  canvas.setAttribute('aria-label',description.join('，'));
}
