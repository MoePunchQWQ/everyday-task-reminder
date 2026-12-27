// ---------- 独立页：定时闹钟 ----------
async function renderAlarmsPage(p){
  // 闹钟状态由常驻进程实时写入，独立拉取并绕过 settings 页面缓存
  const latest=await api('alarms');
  const alarms=JSON.parse(JSON.stringify(latest.alarms||[]));
  let daemonRunning=!!latest.daemonRunning;
  $('#view').innerHTML='<div class="card" id="cardAlarm">'+
    '<div class="hd">定时闹钟</div>'+
    '<div class="bd">'+
      '<p class="hint" id="aHint" style="margin:0 0 10px"></p>'+
      '<div class="form-line"><label><input type="radio" name="atype" value="countdown" checked> 倒计时</label><input type="number" id="aMin" value="10" min="1" max="1440"><span>分钟后</span></div>'+
      '<div class="form-line"><label><input type="radio" name="atype" value="scheduled"> 每日定时</label><input type="text" id="aTime" placeholder="9:5 / 21:30 / 下午3点"></div>'+
      '<div class="row"><button class="btn sm" id="aAdd">添加闹钟</button><button class="btn sm primary" id="aSave">保存闹钟</button></div>'+
      '<table id="aTable"><thead><tr><th>类型</th><th>设置</th><th>到期时间</th><th>上次触发</th><th>启用</th><th></th></tr></thead><tbody></tbody></table>'+
    '</div></div>';

  function renderAlarms(){
    const tb=$('#aTable tbody');
    tb.innerHTML=alarms.length?alarms.map(function(a,i){
      return '<tr><td>'+(a.type==='countdown'?'倒计时':'每日定时')+'</td><td>'+esc(a.value)+'</td><td>'+esc(a.deadline||'—')+'</td><td>'+esc(a.lastFiredDate||'—')+'</td>'+
        '<td><input type="checkbox" class="a-en" data-i="'+i+'" '+(a.enabled?'checked':'')+'></td><td><button class="btn sm danger" data-adel="'+i+'">删</button></td></tr>';
    }).join(''):'<tr><td colspan="6" class="empty">（暂无闹钟）</td></tr>';
    $$('.a-en',tb).forEach(c=>c.onchange=()=>alarms[+c.dataset.i].enabled=c.checked);
    $$('[data-adel]',tb).forEach(b=>b.onclick=()=>{alarms.splice(+b.dataset.adel,1);renderAlarms()});
  }
  function renderHint(){
    const el=$('#aHint'); if(!el) return;
    el.textContent='后台提醒进程：'+(daemonRunning?'运行中，闹钟到点会弹出 Windows 系统通知并打开提醒页':'未运行，保存闹钟或打开网页版时会自动启动')+'。每 15 秒检查一次，无需保持本页面打开。';
  }
  renderAlarms();
  renderHint();
  $('#aAdd').onclick=()=>{
    const type=$('input[name=atype]:checked').value;
    const id=String(Date.now())+Math.random().toString(36).slice(2);
    if(type==='countdown'){
      const raw=+$('#aMin').value;
      if(!isFinite(raw)||raw<1||raw>1440){toast('倒计时需为 1~1440 分钟');return;}
      const m=Math.floor(raw);
      $('#aMin').value=m;
      const d=new Date(Date.now()+m*60000);
      alarms.push({id,type,value:String(m),deadline:d.getFullYear()+'-'+p2(d.getMonth()+1)+'-'+p2(d.getDate())+' '+p2(d.getHours())+':'+p2(d.getMinutes())+':'+p2(d.getSeconds()),lastFiredDate:'',enabled:true});
    }else{
      const t=normTime($('#aTime').value);
      if(!t){toast('时间无法识别');return;}
      // 添加时该时间已过则记为今天已触发，避免保存后立即补弹，次日起正常提醒
      const now=new Date(), hhmm=p2(now.getHours())+':'+p2(now.getMinutes());
      alarms.push({id,type,value:t,deadline:'',lastFiredDate:t<=hhmm?today():'',enabled:true});
    }
    renderAlarms();toast('已添加（点「保存闹钟」生效）');
  };
  $('#aSave').onclick=async()=>{
    try{
      // 仅提交 alarms 字段；服务端合并回 settings.json 并保护已触发的闹钟状态
      const res=await api('alarms','POST',{alarms:JSON.parse(JSON.stringify(alarms))});
      alarms.splice(0,alarms.length,...JSON.parse(JSON.stringify(res.alarms||[])));
      resetCache('settings');
      if(res&&res.ok) daemonRunning=true;
      renderAlarms();
      renderHint();
      toast('闹钟已保存');
    }catch(err){toast('保存失败：'+err.message)}
  };
}
