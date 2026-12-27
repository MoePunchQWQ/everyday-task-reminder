// ---------- 独立页：定时闹钟 ----------
async function renderAlarmsPage(p){
  await loadSettings();
  const alarms=JSON.parse(JSON.stringify((state.settings&&state.settings.alarms)||[]));
  let baseIds=new Set(alarms.map(a=>String(a.id||'')));
  const touchedEnabled=new Set();
  $('#view').innerHTML='<div class="card" id="cardAlarm">'+
    '<div class="hd">定时闹钟</div>'+
    '<div class="bd">'+
      '<div class="form-line"><label><input type="radio" name="atype" value="countdown" checked> 倒计时</label><input type="number" id="aMin" value="10" min="1" max="1440"><span>分钟后</span></div>'+
      '<div class="form-line"><label><input type="radio" name="atype" value="scheduled"> 每日定时</label><input type="text" id="aTime" placeholder="9:5 / 21:30 / 下午3点"></div>'+
      '<div class="row"><button class="btn sm" id="aAdd">添加闹钟</button><button class="btn sm primary" id="aSave">保存闹钟</button></div>'+
      '<table id="aTable"><thead><tr><th>类型</th><th>设置</th><th>到期时间</th><th>上次触发</th><th>启用</th><th></th></tr></thead><tbody></tbody></table>'+
    '</div></div>';

  function fmtDt(d){return d.getFullYear()+'-'+p2(d.getMonth()+1)+'-'+p2(d.getDate())+' '+p2(d.getHours())+':'+p2(d.getMinutes())+':'+p2(d.getSeconds())}
  // 重新勾选启用倒计时：清掉上次触发标记；若原到期时间已过则按原分钟数顺延
  function rearmCountdown(a){
    if(a.type!=='countdown'||!a.enabled)return;
    const dl=Date.parse(String(a.deadline||'').replace(/-/g,'/'));
    const mins=parseInt(a.value,10);
    if(a.lastFiredDate||isNaN(dl)||dl<=Date.now()){
      a.lastFiredDate='';
      if(mins>=1&&mins<=1440)a.deadline=fmtDt(new Date(Date.now()+mins*60000));
    }
  }
  function renderAlarms(){
    const tb=$('#aTable tbody');
    tb.innerHTML=alarms.length?alarms.map(function(a,i){
      return '<tr><td>'+(a.type==='countdown'?'倒计时':'每日定时')+'</td><td>'+esc(a.value)+'</td><td>'+esc(a.deadline||'—')+'</td><td>'+esc(a.lastFiredDate||'—')+'</td>'+
        '<td><input type="checkbox" class="a-en" data-i="'+i+'" '+(a.enabled?'checked':'')+'></td><td><button class="btn sm danger" data-adel="'+i+'">删</button></td></tr>';
    }).join(''):'<tr><td colspan="6" class="empty">（暂无闹钟）</td></tr>';
    $$('.a-en',tb).forEach(c=>c.onchange=()=>{
      const a=alarms[+c.dataset.i];
      a.enabled=c.checked;
      touchedEnabled.add(String(a.id||''));
      rearmCountdown(a);
      renderAlarms();
    });
    $$('[data-adel]',tb).forEach(b=>b.onclick=()=>{alarms.splice(+b.dataset.adel,1);renderAlarms()});
  }
  renderAlarms();
  $('#aAdd').onclick=()=>{
    const type=$('input[name=atype]:checked').value;
    const id=String(Date.now())+Math.random().toString(36).slice(2);
    if(type==='countdown'){
      const raw=String($('#aMin').value==null?'':$('#aMin').value).trim();
      if(!/^\d+$/.test(raw)){toast('倒计时分钟数须为 1~1440 的整数');return;}
      const m=parseInt(raw,10);
      if(m<1||m>1440){toast('倒计时分钟数须在 1~1440 之间');return;}
      const d=new Date(Date.now()+m*60000);
      alarms.push({id,type,value:String(m),deadline:fmtDt(d),lastFiredDate:'',enabled:true});
    }else{
      const t=normTime($('#aTime').value);
      if(!t){toast('时间无法识别');return;}
      alarms.push({id,type,value:t,deadline:'',lastFiredDate:'',enabled:true});
    }
    renderAlarms();toast('已添加（点「保存闹钟」生效）');
  };
  $('#aSave').onclick=async()=>{
    try{
      // 保存前从服务端重读最新 settings，保留全部设置字段并合并后台刚写入的触发状态
      const fresh=await api('settings');
      const freshAlarms=Array.isArray(fresh&&fresh.alarms)?fresh.alarms:[];
      const serverMap=new Map(freshAlarms.map(a=>[String(a.id||''),a]));
      const seenIds=new Set(),merged=[];
      for(const local of alarms){
        const id=String(local.id||'');
        const item=JSON.parse(JSON.stringify(local));
        if(!touchedEnabled.has(id)&&serverMap.has(id)){
          const sv=serverMap.get(id);
          item.enabled=!!sv.enabled;
          item.lastFiredDate=sv.lastFiredDate||'';
        }
        if(item.enabled)rearmCountdown(item);
        seenIds.add(id);merged.push(item);
      }
      // 页面打开后由其他客户端新增的闹钟保留；页面原有但被用户删除的不恢复
      for(const sa of freshAlarms){
        const sid=String(sa.id||'');
        if(sid&&!baseIds.has(sid)&&!seenIds.has(sid))merged.push(JSON.parse(JSON.stringify(sa)));
      }
      const out=Object.assign({},fresh,{alarms:merged});
      await api('settings','POST',out);
      // 更新内存缓存而非置空，保证连续点「保存闹钟」仍提交完整设置
      state.settings=out;
      alarms.length=0;out.alarms.forEach(a=>alarms.push(JSON.parse(JSON.stringify(a))));
      baseIds=new Set(alarms.map(a=>String(a.id||'')));
      touchedEnabled.clear();
      renderAlarms();
      toast('闹钟已保存');
    }catch(err){toast('保存失败：'+err.message)}
  };
}
