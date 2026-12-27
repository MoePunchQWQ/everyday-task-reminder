// ---------- 路由：所有按钮通过 hash 跳转，稳定可用 ----------
const ROUTES={reminder:renderReminder,tasks:renderTasks,weekly:renderWeekly,longterm:renderLongTerm,alarms:renderAlarmsPage,ai:renderAi,settings:renderSettings,log:renderLog};
async function route(){
  const raw=location.hash.replace(/^#\/?/,'');
  const parts=raw.split('?');
  const name=parts[0];
  const p=new URLSearchParams(parts[1]||'');
  try{ await loadSettings(); applyNav(); }catch(e){}
  $$('#nav a').forEach(a=>a.classList.toggle('active',a.dataset.v===name));
  // 设置页不提供使用指引
  document.getElementById('btnPageGuide').hidden=(name==='settings');
  // guide=1：首次运行向导选择「开始指引」时自动弹出当前页指引
  try{ if(p.get('guide')==='1' && !PageGuide.active){ setTimeout(()=>PageGuide.open(),400); } }catch(e){}
  const fn=ROUTES[name]||renderReminder;
  fn(p).catch(err=>{
    $('#view').innerHTML='<div class="card"><div class="bd"><p style="color:#A32B1F">加载失败：'+esc(err.message)+'</p>'+
      '<p class="hint">请确认本地服务已启动：双击目录中的「HTML版任务提醒.cmd」。</p></div></div>';
  });
}
window.addEventListener('hashchange',route);
if(!location.hash)location.hash='#/reminder';else route();

// 心跳：页面打开期间每 20 秒通知本地服务保持存活；页面关闭后心跳停止，
// 服务空闲 90 秒后自动退出，避免残留后台控制台进程。
setInterval(()=>{fetch('/api/ping',{headers:{'X-App-Token':appToken()}}).catch(()=>{})},20000);
