const $=(s,r=document)=>r.querySelector(s);
const $$=(s,r=document)=>Array.from(r.querySelectorAll(s));
const esc=s=>String(s==null?'':s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
const p2=n=>String(n).padStart(2,'0');
function today(){const d=new Date();return d.getFullYear()+'-'+p2(d.getMonth()+1)+'-'+p2(d.getDate())}
function toast(msg){const t=document.createElement('div');t.className='toast';t.textContent=msg;document.body.appendChild(t);const close=()=>t.remove();t.onclick=close;setTimeout(close,1000)}

// 每次启动本地服务随机生成的会话令牌，由服务端注入首页 <meta name="app-token">；
// 所有 /api/* 请求必须通过 X-App-Token 请求头携带（跨站页面无法读取该标签）。
function appToken(){
  const m=document.querySelector('meta[name="app-token"]');
  return m?m.content:'';
}
async function api(path,method='GET',data){
  const opt={method,headers:{'X-App-Token':appToken()}};
  if(data!==undefined){
    opt.headers['Content-Type']='application/json; charset=utf-8';
    opt.body=JSON.stringify(data);
  }
  let r;
  try{ r=await fetch('/api/'+path,opt); }
  catch(err){ throw new Error('无法连接本地服务，请双击「启动器.cmd」选择「打开网页版」启动'); }
  let payload=null;
  try{ payload=await r.json(); }catch(err){}
  if(!r.ok){
    const msg=payload&&payload.error?payload.error:('请求失败 HTTP '+r.status);
    throw new Error(msg);
  }
  if(payload===null)throw new Error('服务返回内容不是合法 JSON');
  return payload;
}
function downloadText(filename,text,mime){
  const blob=new Blob([text],{type:mime||'text/plain;charset=utf-8'});
  const url=URL.createObjectURL(blob);
  const a=document.createElement('a');
  a.href=url;a.download=filename;document.body.appendChild(a);a.click();a.remove();
  setTimeout(()=>URL.revokeObjectURL(url),1000);
}
function copyText(text){
  if(navigator.clipboard&&navigator.clipboard.writeText)return navigator.clipboard.writeText(text);
  const ta=document.createElement('textarea');ta.value=text;ta.style.position='fixed';ta.style.left='-9999px';document.body.appendChild(ta);ta.select();
  const ok=document.execCommand('copy');ta.remove();return ok?Promise.resolve():Promise.reject(new Error('复制失败'));
}

// ---------- 页面目录与可配置快捷栏 ----------
// 按「日常操作 / 计划规则 / 辅助工具」分组；设置恒定保留，避免用户隐藏后无法恢复
const NAV_ITEMS=[
  {key:'reminder', label:'提醒',     group:'日常操作'},
  {key:'tasks',    label:'任务管理', group:'日常操作'},
  {key:'weekly',   label:'每周循环', group:'计划规则'},
  {key:'longterm', label:'长期任务', group:'计划规则'},
  {key:'alarms',   label:'定时闹钟', group:'计划规则'},
  {key:'ai',       label:'AI 识别',  group:'辅助工具'},
  {key:'log',      label:'任务日志', group:'辅助工具'},
  {key:'settings', label:'设置',     group:'辅助工具', fixed:true}
];
const NAV_GROUPS=['日常操作','计划规则','辅助工具'];
const DEFAULT_NAV_ITEMS=NAV_ITEMS.map(x=>x.key);
function getNavItems(){
  const raw=state.settings&&state.settings.navItems;
  const allow=Array.isArray(raw)?raw.filter(k=>NAV_ITEMS.some(x=>x.key===k)):DEFAULT_NAV_ITEMS.slice();
  if(allow.indexOf('settings')<0)allow.push('settings');
  return allow;
}
function applyNav(){
  const allow=getNavItems();
  $$('#nav a').forEach(a=>{a.hidden=allow.indexOf(a.dataset.v)<0});
}
const state={tasks:null,settings:null,log:null,recurring:null};
const _loadPromises={};

// ---------- 外观：深浅色主题 + 纸纹背景开关（与 settings.json 同步，缓存到 localStorage 供首屏秒开） ----------
const APPEARANCE_KEY='taskreminder.appearance.v1';
const THEMES=['auto','light','dark'];
let _darkMql=(window.matchMedia?window.matchMedia('(prefers-color-scheme: dark)'):null);
function currentAppearance(){
  const s=state.settings||{};
  const theme=THEMES.indexOf(s.theme)>=0?s.theme:'auto';
  const paperTexture=s.paperTexture!==false;
  return {theme:theme,paperTexture:paperTexture};
}
function appearanceIsDark(theme){
  if(theme==='dark')return true;
  if(theme==='light')return false;
  return !!(_darkMql&&_darkMql.matches);
}
function applyAppearance(){
  const a=currentAppearance();
  const dark=appearanceIsDark(a.theme);
  document.documentElement.setAttribute('data-theme',dark?'dark':'light');
  document.documentElement.setAttribute('data-paper',a.paperTexture?'on':'off');
  try{localStorage.setItem(APPEARANCE_KEY,JSON.stringify(a))}catch(e){}
  return a;
}
if(_darkMql){
  const onSchemeChange=()=>{if(currentAppearance().theme==='auto')applyAppearance()};
  if(_darkMql.addEventListener)_darkMql.addEventListener('change',onSchemeChange);
  else if(_darkMql.addListener)_darkMql.addListener(onSchemeChange);
}

function _cachedLoad(key,path){
  if(state[key])return Promise.resolve(state[key]);
  if(!_loadPromises[key]){
    _loadPromises[key]=api(path).then(v=>{state[key]=v;delete _loadPromises[key];return v},err=>{delete _loadPromises[key];throw err});
  }
  return _loadPromises[key];
}
function loadTasks(){return _cachedLoad('tasks','tasks')}
function loadLog(){return _cachedLoad('log','log')}
function loadRecurring(){return _cachedLoad('recurring','recurring')}
function loadSettings(){
  if(state.settings){applyNav();return Promise.resolve(state.settings)}
  if(!_loadPromises.settings){
    _loadPromises.settings=api('settings').then(s=>{
      state.settings=s;delete _loadPromises.settings;
      applyAppearance();applyImportanceColors();applyNav();
      return s;
    },err=>{delete _loadPromises.settings;throw err});
  }
  return _loadPromises.settings;
}
function resetCache(key){state[key]=null;delete _loadPromises[key]}
function isoWeekday(d){const n=d.getDay();return n===0?7:n}
function weekdayText(nums){
  if(!nums||!nums.length)return '';
  const names={1:'一',2:'二',3:'三',4:'四',5:'五',6:'六',7:'日'};
  return nums.slice().sort((a,b)=>a-b).map(n=>'周'+(names[n]||n)).join(' ');
}
const IMPORTANCES=[['紧急重要',1],['紧急不重要',0.75],['不紧急重要',0.75],['一般',0.5],['不紧急不重要',0.25]];
function importanceOptions(selected){
  return IMPORTANCES.map(x=>'<option value="'+x[0]+'"'+(x[0]===(selected||'一般')?' selected':'')+'>'+x[0]+'</option>').join('');
}
function impCoef(label){const hit=IMPORTANCES.find(x=>x[0]===label);return hit?hit[1]:0.5}
// ---------- 任务文字颜色：5 档重要度，同一色系按深浅区分 ----------
// 五种重要度从高到低依次变淡：第 1 档最浓最醒目，第 5 档最淡最弱化。
// 用户只选色系（色系基色），5 档深浅由程序自动生成；排期与加权仍用 impCoef 的原权重。
const IMP_LEVELS=[
  {n:1,label:'紧急重要',   desc:'第 1 档 · 最浓'},
  {n:2,label:'紧急不重要', desc:'第 2 档 · 较浓'},
  {n:3,label:'不紧急重要', desc:'第 3 档 · 中等'},
  {n:4,label:'一般',       desc:'第 4 档 · 较淡'},
  {n:5,label:'不紧急不重要',desc:'第 5 档 · 最淡'}
];
const IMP_PALETTES=[
  {id:'cinnabar',name:'朱砂',base:'#DE7A63'},
  {id:'amber',   name:'琥珀',base:'#D9A84E'},
  {id:'jade',    name:'松绿',base:'#7DB98D'},
  {id:'slate',   name:'黛蓝',base:'#7FA3D4'},
  {id:'violet',  name:'藕紫',base:'#B08CD4'},
  {id:'celadon', name:'青瓷',base:'#6DBDB8'}
];
const DEFAULT_IMP_PALETTE=IMP_PALETTES[0];
function isHexColor(v){return /^#[0-9a-fA-F]{6}$/.test(String(v||''))}
function impPalette(){
  const raw=(state.settings&&state.settings.importancePalette)||{};
  const base=isHexColor(raw.base)?raw.base.toUpperCase():DEFAULT_IMP_PALETTE.base;
  const hit=IMP_PALETTES.find(p=>p.base.toUpperCase()===base);
  return {id:hit?hit.id:'custom',name:hit?hit.name:'自定义',base};
}
function hexToHsl(hex){
  const n=parseInt(hex.slice(1),16),r=((n>>16)&255)/255,g=((n>>8)&255)/255,b=(n&255)/255;
  const mx=Math.max(r,g,b),mn=Math.min(r,g,b),d=mx-mn,l=(mx+mn)/2;
  let h=0,s=0;
  if(d){s=l>0.5?d/(2-mx-mn):d/(mx+mn);h=mx===r?((g-b)/d+(g<b?6:0)):mx===g?((b-r)/d+2):((r-g)/d+4);h/=6}
  return [h*360,s,l];
}
function hslToRgb(h,s,l){
  h=((h%360)+360)%360/360;
  const q=l<0.5?l*(1+s):l+s-l*s,p=2*l-q;
  const f=t=>{t=(t+1)%1;return t<1/6?p+(q-p)*6*t:t<1/2?q:t<2/3?p+(q-p)*(2/3-t)*6:p};
  return [Math.round(f(h+1/3)*255),Math.round(f(h)*255),Math.round(f(h-1/3)*255)];
}
// 深浅档位参数：饱和度递减 + 明度微升 + 透明度递减，在深色纸纹上呈现「浓→淡→弱化」的层次
const IMP_SHADE_STOPS=[
  {s:1.00,l:0.000,a:1.00},
  {s:0.86,l:0.020,a:0.94},
  {s:0.72,l:0.045,a:0.86},
  {s:0.58,l:0.075,a:0.76},
  {s:0.44,l:0.110,a:0.66}
];
// 由色系基色生成 5 档颜色：[{rgb:[r,g,b],rgba:'rgba(...)',solid:'#RRGGBB'}, ...]
function impRamp(baseHex){
  const [h,s,l]=hexToHsl(isHexColor(baseHex)?baseHex:DEFAULT_IMP_PALETTE.base);
  const s0=Math.max(0.15,Math.min(0.92,s));
  const l0=Math.max(0.56,Math.min(0.72,l));
  const hx=v=>('0'+v.toString(16)).slice(-2);
  return IMP_SHADE_STOPS.map(st=>{
    const rgb=hslToRgb(h,s0*st.s,Math.max(0,Math.min(0.9,l0+st.l)));
    return {rgb,rgba:'rgba('+rgb.join(',')+','+st.a+')',solid:'#'+rgb.map(hx).join('').toUpperCase()};
  });
}
function impLevelNumber(label){
  const hit=IMP_LEVELS.find(x=>x.label===(label||'一般'));
  return hit?hit.n:4;
}
// 把 5 档颜色写入 :root 的 --imp-1..5 与标签底色变量；不传参时读取已保存色系
function applyImportanceColors(baseHex){
  const base=isHexColor(baseHex)?baseHex.toUpperCase():impPalette().base;
  const ramp=impRamp(base),st=document.documentElement.style;
  ramp.forEach((c,i)=>{
    st.setProperty('--imp-'+(i+1),c.rgba);
    st.setProperty('--imp-'+(i+1)+'-bg','rgba('+c.rgb.join(',')+',0.16)');
  });
}
// 仅拿到权重时的兜底映射（0.75 两档按第 2 档处理）
function impClass(c){return 'imp-'+(c>=1?1:(c>=0.75?2:(c>=0.5?4:5)))}
function impBadgeClass(label){
  if(state.settings&&state.settings.colorByImportance===false)return '';
  return 'imp-'+impLevelNumber(label);
}
function impTextClass(label){
  if(state.settings&&state.settings.colorByImportance===false)return '';
  return 'imp-text-'+impLevelNumber(label);
}

// ---------- 时间规范化：与桌面版规则一致 ----------
const CN={'零':0,'〇':0,'一':1,'二':2,'两':2,'三':3,'四':4,'五':5,'六':6,'七':7,'八':8,'九':9};
function cnNum(s){
  s=s.trim();
  if(/^\d{1,2}$/.test(s))return +s;
  if(s==='十')return 10;
  let m=s.match(/^十([零〇一二两三四五六七八九])$/);if(m)return 10+CN[m[1]];
  m=s.match(/^([二三四五六七八九])十([零〇一二两三四五六七八九])?$/);
  if(m)return CN[m[1]]*10+(m[2]?CN[m[2]]:0);
  if(s.length===1&&CN[s]!==undefined)return CN[s];
  return null;
}
function normTime(text){
  if(text==null)return '';
  let s=String(text).trim();
  if(!s)return '';
  s=s.replace(/[\uFF10-\uFF19]/g,c=>String.fromCharCode(c.charCodeAt(0)-0xFEE0));
  s=s.replace(/[：∶；;]/g,':').replace(/\s+/g,'').replace(/点整/g,'点').replace(/时整/g,'时');
  let m=s.match(/^(\d{1,2}):(\d{1,2})$/);
  if(m){const h=+m[1],mi=+m[2];return (h<=23&&mi<=59)?p2(h)+':'+p2(mi):null;}
  let period=null;
  const ps=['凌晨','早上','早晨','上午','中午','下午','傍晚','晚上','夜里'];
  for(const p of ps){if(s.indexOf(p)===0){period=p;s=s.slice(p.length);break;}}
  let h=null,mi=null;
  // 形式一：时段词 + 数字冒号，如「早上9:10」「下午3：05」
  m=s.match(/^(\d{1,2}):(\d{1,2})$/);
  if(m){h=+m[1];mi=+m[2];}
  else{
    // 形式二：数字/中文 + 点/时 + 分钟，如「下午3点半」
    let rest='';
    m=s.match(/^(\d{1,2})(点|时)(.*)$/);
    if(m){h=+m[1];rest=m[3];}
    else{m=s.match(/^([零〇一二两三四五六七八九十]{1,3})(点|时)(.*)$/);if(m){h=cnNum(m[1]);rest=m[3];}}
    if(h!==null){
      mi=0;
      if(rest==='半')mi=30;
      else if(/^(\d{1,2})分?$/.test(rest))mi=+rest.match(/^(\d{1,2})/)[1];
      else if(/^([零〇一二两三四五六七八九十]{1,3})分?$/.test(rest))mi=cnNum(rest.replace('分',''));
      else if(rest!=='')return null;
    }
  }
  if(h===null||mi===null||h>23||mi>59)return null;
  if(period){
    if(['下午','傍晚','晚上','夜里'].includes(period)&&h<12)h+=12;
    else if(['凌晨','早上','早晨','上午'].includes(period)&&h===12)h=0;
    else if(period==='中午'&&h>=1&&h<=5)h+=12;
    // 晚上/夜里 12 点按次日 00:00 处理（中午 11 点保持 11:00，不误改为 12:00）
    if(['晚上','夜里'].includes(period)&&h===12)h=0;
  }
  return p2(h)+':'+p2(mi);
}
// 日期规范化：兼容汉字/中英文分隔符，缺年份自动填当年
function normDate(text){
  if(text==null)return '';
  let s=String(text).trim();
  if(!s)return '';
  s=s.replace(/[\uFF10-\uFF19]/g,c=>String.fromCharCode(c.charCodeAt(0)-0xFEE0));
  s=s.replace(/年|\/|\.|\\/g,'-').replace(/月/g,'-').replace(/日|号/g,'').replace(/\s+/g,'').replace(/-+/g,'-');
  let y=new Date().getFullYear(),m=null,d=null,mm=s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})$/);
  if(mm){y=+mm[1];m=+mm[2];d=+mm[3]}
  else{mm=s.match(/^(\d{1,2})-(\d{1,2})$/);if(mm){m=+mm[1];d=+mm[2]}}
  if(m===null||d===null)return null;
  const dt=new Date(y,m-1,d);
  if(dt.getFullYear()!==y||dt.getMonth()!==m-1||dt.getDate()!==d)return null;
  return y+'-'+p2(m)+'-'+p2(d);
}
function sortTasks(arr){
  return arr.slice().sort((a,b)=>{
    const ka=a.allDay?'ZZZZ':(a.start||'99:99'),kb=b.allDay?'ZZZZ':(b.start||'99:99');
    if(ka<kb)return -1;if(ka>kb)return 1;
    return String(a.content||'').localeCompare(String(b.content||''));
  });
}
function getDay(date,create=true){
  if(!state.tasks)state.tasks={schemaVersion:2,lastUpdated:'',days:[]};
  if(!state.tasks.days)state.tasks.days=[];
  let d=state.tasks.days.find(x=>x.date===date);
  if(!d&&create){d={date,tasks:[]};state.tasks.days.push(d);}
  return d;
}
function getTasks(date){const d=getDay(date,false);return d?d.tasks:[]}
async function saveTasks(){state.tasks.lastUpdated=new Date().toISOString();await api('tasks','POST',state.tasks)}
