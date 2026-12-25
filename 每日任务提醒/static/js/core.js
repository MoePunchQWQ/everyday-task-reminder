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
  catch(err){ throw new Error('无法连接本地服务，请确认已双击「HTML版任务提醒.cmd」启动'); }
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
  {key:'settings', label:'设置',     group:'辅助工具', fixed:true},
  {key:'log',      label:'任务日志', group:'辅助工具'}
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
// 四个任务类页面之间的子导航（内容独立成页，互跳保留当前日期）
const PLAN_PAGES=[['tasks','任务管理'],['weekly','每周循环'],['longterm','长期任务'],['alarms','定时闹钟']];
function planLinks(active,date){
  const q=date?('?date='+encodeURIComponent(date)):'';
  return '<div class="quick-links">'+PLAN_PAGES.map(function(x){
    return x[0]===active?'<span class="ql cur">'+x[1]+'</span>':'<a class="ql" href="#/'+x[0]+q+'">'+x[1]+'</a>';
  }).join('')+'</div>';
}

const state={tasks:null,settings:null,log:null,recurring:null};
async function loadTasks(){if(!state.tasks)state.tasks=await api('tasks')}
async function loadSettings(){if(!state.settings)state.settings=await api('settings')}
async function loadLog(){if(!state.log)state.log=await api('log')}
async function loadRecurring(){if(!state.recurring)state.recurring=await api('recurring')}
function resetCache(key){state[key]=null}
function isoWeekday(d){const n=d.getDay();return n===0?7:n}
function weekdayText(nums){
  if(!nums||!nums.length)return '';
  const names={1:'一',2:'二',3:'三',4:'四',5:'五',6:'六',7:'日'};
  return nums.slice().sort((a,b)=>a-b).map(n=>'周'+(names[n]||n)).join(' ');
}
const IMPORTANCES=[['紧急重要',1],['紧急不重要',0.75],['不紧急重要',0.75],['一般',0.5],['不紧急不重要',0.25]];
function importanceOptions(selected){
  return IMPORTANCES.map(x=>'<option value="'+x[0]+'"'+(x[0]===(selected||'一般')?' selected':'')+'>'+x[0]+'（c='+x[1]+'）</option>').join('');
}
function impCoef(label){const hit=IMPORTANCES.find(x=>x[0]===label);return hit?hit[1]:0.5}
function impClass(c){return c===1?'imp-1':(c===0.75?'imp-075':(c===0.5?'imp-05':'imp-025'))}
function impTextClass(label){
  if(!state.settings||state.settings.colorByImportance===false)return '';
  const c=impCoef(label||'一般');
  return c===1?'imp-text-1':(c===0.75?'imp-text-075':(c===0.5?'imp-text-05':'imp-text-025'));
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
    else if(period==='中午'&&h<12)h=12;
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
