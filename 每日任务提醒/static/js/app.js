// ---------- 路由：所有按钮通过 hash 跳转，稳定可用 ----------
const ROUTES={reminder:renderReminder,tasks:renderTasks,weekly:renderWeekly,longterm:renderLongTerm,alarms:renderAlarmsPage,ai:renderAi,settings:renderSettings,log:renderLog};
function route(){
  const raw=location.hash.replace(/^#\/?/,'');
  const parts=raw.split('?');
  const name=parts[0];
  const p=new URLSearchParams(parts[1]||'');
  // 每次进入页面都重新读取任务与循环规则：桌面端/后台生成/其他标签页刚写入的改动才不会被旧缓存遮挡或覆盖
  try{ resetCache('tasks'); resetCache('recurring'); }catch(e){}
  // 设置（主题/纸纹/快捷栏）异步加载，不阻塞当前页面首屏渲染
  try{ loadSettings().then(applyNav).catch(()=>{}); }catch(e){}
  $$('#nav a').forEach(a=>a.classList.toggle('active',a.dataset.v===name));
  // 设置页不提供使用指引
  document.getElementById('btnPageGuide').hidden=(name==='settings');
  // guide=1：首次运行向导选择「开始指引」时自动弹出当前页指引
  try{ if(p.get('guide')==='1' && !PageGuide.active){ setTimeout(()=>PageGuide.open(),400); } }catch(e){}
  const fn=ROUTES[name]||renderReminder;
  fn(p).catch(err=>{
    $('#view').innerHTML='<div class="card"><div class="bd"><p style="color:#A32B1F">加载失败：'+esc(err.message)+'</p>'+
      '<p class="hint">请确认本地服务已启动：双击「启动器.cmd」→「打开网页版」。</p></div></div>';
  });
}
window.addEventListener('hashchange',route);
if(!location.hash)history.replaceState(null,'','#/reminder');
route();

// 心跳：页面打开期间每 20 秒通知本地服务保持存活；页面关闭后心跳停止，
// 服务空闲 90 秒后自动退出，避免残留后台控制台进程。
setInterval(()=>{fetch('/api/ping',{headers:{'X-App-Token':appToken()}}).catch(()=>{})},20000);

// 今日任务页自动刷新：任务可能由桌面端任务管理、循环/长期自动生成或其他标签页写入，
// 页面重新可见、窗口获得焦点或每 15 秒时仅当数据有变化才重绘，避免展示过期内容。
let reminderRefreshing=false;
async function refreshReminderIfNeeded(){
  if(reminderRefreshing||document.hidden)return;
  const raw=location.hash.replace(/^#\/?/,'');
  const parts=raw.split('?');
  if((parts[0]||'reminder')!=='reminder')return;
  const ae=document.activeElement;
  if(ae&&/^(INPUT|TEXTAREA|SELECT)$/.test(ae.tagName))return;
  reminderRefreshing=true;
  try{
    const before=JSON.stringify(state.tasks)+'|'+JSON.stringify(state.settings);
    resetCache('tasks');resetCache('settings');
    await Promise.all([loadSettings(),loadTasks()]);
    const after=JSON.stringify(state.tasks)+'|'+JSON.stringify(state.settings);
    if(after!==before)await renderReminder(new URLSearchParams(parts[1]||''));
  }catch(e){}
  finally{reminderRefreshing=false}
}
document.addEventListener('visibilitychange',()=>{if(!document.hidden)refreshReminderIfNeeded()});
window.addEventListener('focus',refreshReminderIfNeeded);
setInterval(refreshReminderIfNeeded,15000);
