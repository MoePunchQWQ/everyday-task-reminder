// ---------- 页面一：提醒 ----------
async function renderReminder(p){
  await loadTasks(); await loadSettings();
  const date=p.get('date')||today();
  const title=p.get('title')||('今日任务 · '+date);
  const prompt=p.get('prompt')||'当日任务一览，按开始时间排序展示。';
  const evening=p.get('evening')==='1';
  const tasks=getTasks(date);
  const rows=tasks.length?sortTasks(tasks).map(t=>'<tr class="'+(t.done?'done':'')+'"><td><span class="'+impTextClass(t.importance)+'">'+esc(t.content)+'</span>'+(t.importance&&t.importance!=='一般'?'<span class="badge">'+esc(t.importance)+'</span>':'')+'</td><td>'+(t.allDay?'全天':esc(t.start))+'</td><td>'+(t.allDay?'—':esc(t.end))+'</td></tr>').join(''):'<tr><td class="empty" colspan="3">（暂无任务）</td></tr>';
  const target=encodeURIComponent(date);
  $('#view').innerHTML='<div class="card reminder '+(evening?'evening':'')+'">'+
    '<div class="hd">'+esc(title)+'</div>'+
    '<div class="bd">'+(prompt?'<p class="prompt">'+esc(prompt)+'</p>':'')+
      '<table><thead><tr><th>内容</th><th>开始时间</th><th>结束时间</th></tr></thead><tbody>'+rows+'</tbody></table></div>'+
    '<div class="ft"><a class="btn primary" href="#/tasks?date='+target+'">填写任务</a>'+
      '<a class="btn" href="#/settings">设置</a><a class="btn" href="#/log">任务日志</a>'+
      '<span class="nav-note">数据来自本地任务文件 · 各页面按钮可直接跳转</span></div></div>';
}

// ---------- 页面二：任务管理 ----------
async function renderTasks(p){
  await loadTasks(); await loadSettings();
  const date=p.get('date')||today();
  $('#view').innerHTML='<div class="card">'+
    '<div class="hd">任务管理 <span class="badge">'+esc(date)+'</span></div>'+
    '<div class="bd">'+
      '<div class="row"><label>日期</label><input type="date" id="tDate" value="'+esc(date)+'">'+
        '<button class="btn sm" id="btnPrev">前一天</button><button class="btn sm" id="btnNext">后一天</button>'+
        '<a class="btn sm" href="#/reminder?date='+encodeURIComponent(date)+'">返回提醒</a></div>'+
      '<table id="tTable"><thead><tr><th style="width:34%">内容</th><th>开始</th><th>结束</th><th>全天</th><th>重要度</th><th>完成 / 操作</th></tr></thead><tbody></tbody></table>'+
      '<div class="form-line" style="margin-top:16px">'+
        '<input type="text" id="tContent" placeholder="任务内容" style="flex:1;min-width:180px">'+
        '<input type="text" id="tStart" placeholder="开始 9:5 / 下午3点">'+
        '<input type="text" id="tEnd" placeholder="结束">'+
        '<label style="min-width:auto"><input type="checkbox" id="tAllDay"> 全天</label>'+
        '<select id="tImportance">'+importanceOptions()+'</select>'+
        '<button class="btn primary" id="btnAdd">添加</button></div>'+
      '<div class="row" style="margin-top:14px">'+
        '<button class="btn primary" id="btnSave">保存</button>'+
        '<button class="btn" id="btnBulk">一键完成</button>'+
        '<button class="btn" id="btnClear">清空已完成</button>'+
        '<a class="btn" href="#/log">任务日志</a><a class="btn" href="#/settings">设置</a></div>'+
      '<div id="clearBox"></div>'+
      '<p class="hint">时间支持 9:5 / 09：05 / 早上9:10 / 下午3点半 / 晚上8点30分，自动转为 HH:mm。改动后点「保存」写入本地文件。</p>'+
    '</div></div>'+
    '<div class="card" id="cardWeekly"><div class="hd">每周循环任务 <span class="badge">自动创建</span></div>'+
      '<div class="bd"><p class="hint" style="margin-top:0">按指定星期自动生成任务；同一规则同一天只生成一次。常驻进程在对应星期自动创建。</p>'+
        '<div class="form-line">'+
          '<input type="text" id="wContent" placeholder="任务内容" style="flex:1;min-width:180px">'+
          '<input type="text" id="wStart" placeholder="开始 9:5">'+
          '<input type="text" id="wEnd" placeholder="结束">'+
        '</div>'+
        '<div class="row"><label>星期</label>'+
          [1,2,3,4,5,6,7].map(n=>'<label style="min-width:auto"><input type="checkbox" class="wDay" value="'+n+'">'+({1:'一',2:'二',3:'三',4:'四',5:'五',6:'六',7:'日'}[n])+'</label>').join('')+
        '</div>'+
        '<div class="row"><button class="btn sm primary" id="wAdd">添加规则</button>'+
          '<button class="btn sm" id="wDel">删除选中</button>'+
          '<button class="btn sm" id="wGen">生成到选中日期</button>'+
          '<button class="btn sm primary" id="wSave">保存规则</button>'+
          '<span class="hint" style="margin:0">生成到选中日期：忽略星期匹配，手动补生成</span></div>'+
        '<table id="wTable"><thead><tr><th style="width:32%">内容</th><th>开始</th><th>结束</th><th>星期</th><th>启用</th><th>上次生成</th></tr></thead><tbody></tbody></table>'+
      '</div></div>'+
    '<div class="card" id="cardLong"><div class="hd">长期任务 <span class="badge">忙碌度排期</span></div>'+
      '<div class="bd"><p class="hint" style="margin-top:0">I = N×a + Σ(T_i×c_i)，a 默认 0.2。逐条选忙碌度最小的可用日期分配，分配后动态更新；生成任务为全天并排在列表末尾。</p>'+
        '<div class="form-line">'+
          '<input type="text" id="lContent" placeholder="任务内容" style="flex:1;min-width:180px">'+
          '<input type="text" id="lStart" placeholder="开始日期 12月10日 / 2026-12-10">'+
          '<input type="text" id="lEnd" placeholder="结束日期">'+
          '<input type="number" id="lCount" value="1" min="1" max="365" title="任务数量">'+
          '<select id="lImportance">'+importanceOptions()+'</select>'+
        '</div>'+
        '<div class="row"><label style="min-width:auto"><input type="checkbox" id="lUseWeekdays"> 允许加入星期</label>'+
          '<select id="lMode"><option>全周</option><option>工作日</option><option>周末</option><option>自定义</option></select>'+
          [1,2,3,4,5,6,7].map(n=>'<label style="min-width:auto"><input type="checkbox" class="lDay" value="'+n+'">'+({1:'一',2:'二',3:'三',4:'四',5:'五',6:'六',7:'日'}[n])+'</label>').join('')+
          '<button class="btn sm primary" id="lAdd">添加</button>'+
          '<button class="btn sm" id="lDel">删除选中</button>'+
          '<button class="btn sm" id="lPlan">排期生成</button>'+
          '<button class="btn sm primary" id="lSave">保存规则</button></div>'+
        '<p class="hint" style="margin:0 0 10px">日期支持汉字与中英文分隔符，缺少年份自动填当年；同一任务可重复分配到不同日期，数量即生成次数。</p>'+
        '<table id="lTable"><thead><tr><th>内容</th><th>起止日期</th><th>数量</th><th>重要度</th><th>星期</th><th>启用</th><th>最近排期</th></tr></thead><tbody></tbody></table>'+
      '</div></div>'+
    '<div class="card" id="cardAlarm"><div class="hd">定时闹钟 <span class="badge">常驻进程检查</span></div>'+
      '<div class="bd"><p class="hint" style="margin-top:0">倒计时与每日定时可同时添加多条；由常驻提醒进程每 15 秒检查，倒计时到期后自动停用。</p>'+
        '<div class="form-line"><label><input type="radio" name="atype" value="countdown" checked> 倒计时</label><input type="number" id="aMin" value="10" min="1" max="1440"><span>分钟后</span></div>'+
        '<div class="form-line"><label><input type="radio" name="atype" value="scheduled"> 每日定时</label><input type="text" id="aTime" placeholder="9:5 / 21:30 / 下午3点"></div>'+
        '<div class="row"><button class="btn sm" id="aAdd">添加闹钟</button><button class="btn sm primary" id="aSave">保存闹钟</button></div>'+
        '<table id="aTable" style="margin-top:12px"><thead><tr><th>类型</th><th>设置</th><th>到期时间</th><th>上次触发</th><th>启用</th><th></th></tr></thead><tbody></tbody></table>'+
      '</div></div>';

  function renderTable(){
    // 每次渲染都从 state.tasks 现取当前日期的任务数组，避免生成/排期刷新后仍操作旧数组
    const list=getTasks(date);
    const pairs=sortTasks(list).map(t=>({t,idx:list.indexOf(t)}));
    const tb=$('#tTable tbody');
    tb.innerHTML=pairs.length?pairs.map(function(x){
      const t=x.t,i=x.idx;
      return '<tr class="'+(t.done?'done':'')+'">'+
        '<td><input class="cell-input cell-content '+impTextClass(t.importance)+'" data-i="'+i+'" value="'+esc(t.content)+'"></td>'+
        '<td>'+(t.allDay?'<span class="badge all-day">全天</span>':'<input class="cell-input cell-start" data-i="'+i+'" value="'+esc(t.start)+'">')+'</td>'+
        '<td>'+(t.allDay?'<span class="badge all-day">—</span>':'<input class="cell-input cell-end" data-i="'+i+'" value="'+esc(t.end)+'">')+'</td>'+
        '<td><input type="checkbox" class="cell-allday" data-i="'+i+'" '+(t.allDay?'checked':'')+'></td>'+
        '<td><select class="cell-importance" data-i="'+i+'">'+importanceOptions(t.importance||'一般')+'</select></td>'+
        '<td><input type="checkbox" class="cell-done" data-i="'+i+'" '+(t.done?'checked':'')+'><button class="btn sm danger" data-del="'+i+'" style="margin-left:6px">删</button></td></tr>';
    }).join(''):'<tr><td colspan="6" class="empty">（暂无任务，请在下方添加）</td></tr>';
    $$('.cell-content',tb).forEach(el=>el.onchange=()=>{list[+el.dataset.i].content=el.value.trim()});
    $$('.cell-start',tb).forEach(el=>el.onchange=()=>{const t=list[+el.dataset.i],n=normTime(el.value);if(n===null){toast('时间无法识别');el.value=t.start;return;}t.start=n;el.value=n});
    $$('.cell-end',tb).forEach(el=>el.onchange=()=>{const t=list[+el.dataset.i],n=normTime(el.value);if(n===null){toast('时间无法识别');el.value=t.end;return;}t.end=n;el.value=n});
    $$('.cell-allday',tb).forEach(el=>el.onchange=()=>{const t=list[+el.dataset.i];t.allDay=el.checked;if(el.checked){t.start='';t.end=''}renderTable()});
    $$('.cell-importance',tb).forEach(el=>el.onchange=()=>{const t=list[+el.dataset.i];t.importance=el.value;t.c=impCoef(el.value);renderTable()});
    $$('.cell-done',tb).forEach(el=>el.onchange=()=>{const t=list[+el.dataset.i];t.done=el.checked;el.closest('tr').classList.toggle('done',el.checked);updateBulk();renderLong()});
    $$('[data-del]',tb).forEach(el=>el.onclick=async()=>{list.splice(+el.dataset.del,1);await saveTasks();renderTable();updateBulk();renderLong();toast('已删除并保存')});
    updateBulk();
  }
  function updateBulk(){
    const list=getTasks(date);
    const b=$('#btnBulk');if(b)b.textContent=(list.length>0&&list.every(t=>t.done))?'一键取消':'一键完成';
  }

  $('#btnAdd').onclick=async()=>{
    const content=$('#tContent').value.trim();
    if(!content){toast('请填写任务内容');return;}
    const allDay=$('#tAllDay').checked;
    const s=allDay?'':normTime($('#tStart').value),e=allDay?'':normTime($('#tEnd').value);
    if(s===null){toast('开始时间无法识别');return;}
    if(e===null){toast('结束时间无法识别');return;}
    const importance=$('#tImportance').value;
    const list=getTasks(date);
    list.push({content,start:s,end:e,done:false,allDay,importance,c:impCoef(importance)});
    await saveTasks();
    $('#tContent').value='';$('#tStart').value='';$('#tEnd').value='';$('#tAllDay').checked=false;
    renderTable();renderLong();toast('保存成功');$('#tContent').focus();
  };
  $('#btnSave').onclick=async()=>{try{await saveTasks();updateBulk();toast('保存成功')}catch(err){toast('保存失败：'+err.message)}};
  $('#btnBulk').onclick=async()=>{
    const list=getTasks(date);
    if(!list.length)return;
    const allDone=list.every(t=>t.done);
    list.forEach(t=>t.done=!allDone);
    await saveTasks();renderTable();renderLong();toast(allDone?'已一键取消':'已一键完成');
  };
  $('#btnClear').onclick=()=>{
    const cur=getTasks(date);
    const done=cur.map((t,i)=>({t,i})).filter(x=>x.t.done);
    if(!done.length){toast('当前日期没有已完成的任务');return;}
    const box=$('#clearBox');
    box.innerHTML='<div class="clear-box"><div style="font-weight:bold;margin-bottom:8px">选择要清空的任务（将移入任务日志）</div>'+
      done.map(function(x){return '<div class="item"><input type="checkbox" class="clr" data-i="'+x.i+'" checked><span>'+esc(x.t.content)+'　'+esc(x.t.start)+' - '+esc(x.t.end)+'</span></div>'}).join('')+
      '<div class="row" style="margin-top:10px"><button class="btn sm" id="clrAll">全选</button><button class="btn sm" id="clrNone">全不选</button>'+
      '<button class="btn sm primary" id="clrOk">清空选中</button><button class="btn sm" id="clrCancel">取消</button></div></div>';
    $('#clrAll').onclick=()=>$$('.clr',box).forEach(c=>c.checked=true);
    $('#clrNone').onclick=()=>$$('.clr',box).forEach(c=>c.checked=false);
    $('#clrCancel').onclick=()=>box.innerHTML='';
    $('#clrOk').onclick=async()=>{
      const idx=$$('.clr',box).filter(c=>c.checked).map(c=>+c.dataset.i);
      if(!idx.length){toast('未选择任务');return;}
      await loadLog();
      const list=getTasks(date);
      const archived=idx.map(i=>list[i]).filter(Boolean);
      const entries=state.log.entries||[];
      archived.forEach(t=>entries.push({originalDate:date,archivedAt:new Date().toLocaleString('zh-CN'),content:t.content,start:t.start,end:t.end,done:true}));
      state.log.entries=entries;
      for(let k=idx.length-1;k>=0;k--)list.splice(idx[k],1);
      await api('log','POST',state.log);
      await saveTasks();
      resetCache('log');
      box.innerHTML='';renderTable();renderLong();toast('已清空 '+archived.length+' 条并归档');
    };
  };
  const go=nd=>{if(nd)location.hash='#/tasks?date='+encodeURIComponent(nd)};
  $('#tDate').onchange=e=>go(e.target.value);
  const shift=n=>{const d=new Date(date+'T00:00:00');d.setDate(d.getDate()+n);go(d.getFullYear()+'-'+p2(d.getMonth()+1)+'-'+p2(d.getDate()))};
  $('#btnPrev').onclick=()=>shift(-1);
  $('#btnNext').onclick=()=>shift(1);
  renderTable();

  // ---------- 每周循环任务 ----------
  await loadRecurring();
  function syncEnabled(){
    if(!state.recurring)return;
    $$('.wEn').forEach(c=>{const r=state.recurring.weekly[+c.dataset.i];if(r)r.enabled=c.checked});
  }
  function rebindRows(){
    $$('#wTable tbody tr').forEach(tr=>tr.onclick=()=>{
      $$('#wTable tbody tr').forEach(x=>x.classList.remove('sel'));
      tr.classList.add('sel');
    });
  }
  function renderRules(){
    syncEnabled();
    const rs=(state.recurring&&state.recurring.weekly)||[];
    const tb=$('#wTable tbody');
    tb.innerHTML=rs.length?rs.map((r,i)=>'<tr>'+
      '<td>'+esc(r.content)+'</td><td>'+esc(r.start)+'</td><td>'+esc(r.end)+'</td>'+
      '<td>'+esc(weekdayText(r.weekdays))+'</td>'+
      '<td><input type="checkbox" class="wEn" data-i="'+i+'" '+(r.enabled?'checked':'')+'></td>'+
      '<td>'+esc(r.lastCreatedDate||'—')+'</td></tr>').join(''):'<tr><td colspan="6" class="empty">（暂无规则）</td></tr>';
    $$('.wEn',tb).forEach(c=>c.onchange=syncEnabled);
    rebindRows();
  }
  renderRules();
  $('#wAdd').onclick=()=>{
    const content=$('#wContent').value.trim();
    if(!content){toast('请填写任务内容');return;}
    const s=normTime($('#wStart').value),e=normTime($('#wEnd').value);
    if(s===null){toast('开始时间无法识别');return;}
    if(e===null){toast('结束时间无法识别');return;}
    const days=$$('.wDay:checked').map(c=>+c.value);
    if(!days.length){toast('请至少选择一个星期');return;}
    if(!state.recurring)state.recurring={schemaVersion:1,weekly:[],longTerm:[]};
    if(!state.recurring.weekly)state.recurring.weekly=[];
    state.recurring.weekly.push({id:String(Date.now())+Math.random().toString(36).slice(2),content,start:s,end:e,weekdays:days,enabled:true,lastCreatedDate:''});
    $('#wContent').value='';$('#wStart').value='';$('#wEnd').value='';$$('.wDay').forEach(c=>c.checked=false);
    renderRules();toast('已添加（保存后生效）');
  };
  $('#wDel').onclick=()=>{
    const sel=$$('#wTable tbody tr.sel');
    if(!sel.length){toast('请先在表格中点选规则行');return;}
    const tb=$$('#wTable tbody tr');
    const idx=sel.map(tr=>tb.indexOf(tr)).sort((x,y)=>y-x);
    idx.forEach(i=>state.recurring.weekly.splice(i,1));
    renderRules();toast('已删除（保存后生效）');
  };
  $('#wSave').onclick=async()=>{
    try{
      syncEnabled();
      await api('recurring','POST',state.recurring);resetCache('recurring');toast('规则已保存');
    }catch(err){toast('保存失败：'+err.message)}
  };
  $('#wGen').onclick=async()=>{
    try{
      syncEnabled();
      const r=await api('recurring/apply','POST',{date,automatic:false});
      resetCache('tasks');await loadTasks();renderTable();toast('已生成 '+r.created+' 条到 '+date);
    }catch(err){toast('生成失败：'+err.message)}
  };

  // ---------- 长期任务：录入 + 忙碌度排期 ----------
  function longDays(r){
    if(['全周','工作日','周末'].includes(r.dayMode))return r.dayMode;
    return weekdayText(r.weekdays)||'自定义';
  }
  // 数量列：剩余/总数；统计 tasks.json 全量数据，与筛选无关
  function longProgress(r){
    const total=Math.max(0,+r.count||0);
    let done=0;
    const days=(state.tasks&&state.tasks.days)||[];
    days.forEach(d=>(d.tasks||[]).forEach(t=>{
      if(t.sourceType==='longTerm'&&String(t.sourceId)===String(r.id)&&t.done)done++;
    }));
    return Math.max(0,total-done)+'/'+total;
  }
  // 「允许加入星期」双向联动：lSyncing 守卫防止事件循环，以用户最后一次操作为准
  let lSyncing=false;
  function setLDays(nums){$$('.lDay').forEach(c=>{c.checked=nums.indexOf(+c.value)>=0})}
  function getLDays(){return $$('.lDay:checked').map(c=>+c.value)}
  function syncFromUse(){
    if(lSyncing)return;lSyncing=true;
    try{
      if($('#lUseWeekdays').checked){setLDays([1,2,3,4,5,6,7]);$('#lMode').value='自定义'}
      else{setLDays([]);$('#lMode').value='全周'}
    }finally{lSyncing=false}
  }
  function syncFromDays(){
    if(lSyncing)return;lSyncing=true;
    try{
      const n=getLDays().length;
      if(n>0){$('#lUseWeekdays').checked=true;$('#lMode').value='自定义'}
      else{$('#lUseWeekdays').checked=false;$('#lMode').value='全周'}
    }finally{lSyncing=false}
  }
  function syncFromMode(){
    if(lSyncing)return;lSyncing=true;
    try{
      const m=$('#lMode').value;
      if(m==='全周'){$('#lUseWeekdays').checked=false;setLDays([])}
      else{
        $('#lUseWeekdays').checked=true;
        if(m==='工作日')setLDays([1,2,3,4,5]);
        else if(m==='周末')setLDays([6,7]);
        else if(!getLDays().length)setLDays([1,2,3,4,5,6,7]);
      }
    }finally{lSyncing=false}
  }
  $('#lUseWeekdays').addEventListener('change',syncFromUse);
  $$('.lDay').forEach(c=>c.addEventListener('change',syncFromDays));
  $('#lMode').addEventListener('change',syncFromMode);
  function fillLongForm(r){
    lSyncing=true;
    try{
      $('#lContent').value=r.content||'';
      $('#lStart').value=r.start||'';
      $('#lEnd').value=r.end||'';
      $('#lCount').value=Math.max(1,Math.min(365,+r.count||1));
      $('#lImportance').value=r.importance||'一般';
      const days=Array.isArray(r.weekdays)?r.weekdays.map(Number):[];
      setLDays(days);
      $('#lUseWeekdays').checked=days.length>0;
      $('#lMode').value=days.length?(['全周','工作日','周末'].includes(r.dayMode)?r.dayMode:'自定义'):'全周';
    }finally{lSyncing=false}
  }
  function renderLong(){
    syncEnabled();
    const rs=(state.recurring&&state.recurring.longTerm)||[];
    const tb=$('#lTable tbody');
    tb.innerHTML=rs.length?rs.map((r,i)=>{
      const c=impCoef(r.importance||'一般');
      return '<tr data-i="'+i+'"><td>'+esc(r.content)+'</td><td>'+esc(r.start)+' → '+esc(r.end)+'</td>'+
        '<td><span class="progress-num">'+esc(longProgress(r))+'</span></td>'+
        '<td><span class="badge '+impClass(c)+'">'+esc(r.importance||'一般')+'</span></td><td>'+esc(longDays(r))+'</td>'+
        '<td><input type="checkbox" class="lEn" data-i="'+i+'" '+(r.enabled?'checked':'')+'></td><td>'+esc(r.lastScheduledDate||'—')+'</td></tr>';
    }).join(''):'<tr><td colspan="7" class="empty">（暂无长期任务）</td></tr>';
    $$('.lEn',tb).forEach(c=>c.onchange=()=>{const r=state.recurring.longTerm[+c.dataset.i];if(r)r.enabled=c.checked});
    $$('#lTable tbody tr',tb).forEach(tr=>tr.onclick=()=>{
      $$('#lTable tbody tr',tb).forEach(x=>x.classList.remove('sel-row'));
      tr.classList.add('sel-row');
      fillLongForm(rs[+tr.dataset.i]);
    });
  }
  renderLong();
  $('#lAdd').onclick=()=>{
    const content=$('#lContent').value.trim();
    if(!content){toast('请填写任务内容');return;}
    const s=normDate($('#lStart').value),e=normDate($('#lEnd').value);
    if(!s){toast('开始日期无法识别');return;}
    if(!e){toast('结束日期无法识别');return;}
    let mode='全周',days=[];
    if($('#lUseWeekdays').checked){
      mode=$('#lMode').value;
      days=getLDays();
      if(!days.length){toast('已勾选「允许加入星期」，请至少选择一个星期');return;}
    }
    const count=Math.max(1,Math.min(365,+$('#lCount').value||1));
    const importance=$('#lImportance').value;
    if(!state.recurring)state.recurring={schemaVersion:2,weekly:[],longTerm:[],aiKeywords:[]};
    if(!state.recurring.longTerm)state.recurring.longTerm=[];
    state.recurring.longTerm.push({
      id:String(Date.now())+Math.random().toString(36).slice(2),content,start:s,end:e,
      count,importance,c:impCoef(importance),dayMode:mode,weekdays:days,enabled:true,lastScheduledDate:''
    });
    $('#lContent').value='';$('#lStart').value='';$('#lEnd').value='';
    $('#lUseWeekdays').checked=false;setLDays([]);$('#lMode').value='全周';
    renderLong();toast('已添加（保存后生效）');
  };
  $('#lDel').onclick=()=>{
    const sel=$$('#lTable tbody tr.sel-row');
    if(!sel.length){toast('请先点选规则行');return;}
    const all=$$('#lTable tbody tr');
    sel.map(tr=>all.indexOf(tr)).sort((x,y)=>y-x).forEach(i=>state.recurring.longTerm.splice(i,1));
    renderLong();toast('已删除（保存后生效）');
  };
  $('#lSave').onclick=async()=>{
    try{
      syncEnabled();
      await api('recurring','POST',state.recurring);resetCache('recurring');toast('规则已保存');
    }catch(err){toast('保存失败：'+err.message)}
  };
  $('#lPlan').onclick=async()=>{
    try{
      syncEnabled();
      await api('recurring','POST',state.recurring);resetCache('recurring');
      await loadSettings();
      const r=await api('recurring/schedule','POST',{a:+((state.settings&&state.settings.busyFactorA)||0.2)});
      resetCache('tasks');resetCache('recurring');
      await loadTasks();await loadRecurring();renderTable();renderLong();
      toast('排期完成，新建 '+r.created+' 条全天任务');
    }catch(err){toast('排期失败：'+err.message)}
  };

  // ---------- 定时闹钟（任务管理页末尾） ----------
  const alarms=JSON.parse(JSON.stringify((state.settings&&state.settings.alarms)||[]));
  function renderAlarms(){
    const tb=$('#aTable tbody');
    tb.innerHTML=alarms.length?alarms.map(function(a,i){
      return '<tr><td>'+(a.type==='countdown'?'倒计时':'每日定时')+'</td><td>'+esc(a.value)+'</td><td>'+esc(a.deadline||'—')+'</td><td>'+esc(a.lastFiredDate||'—')+'</td>'+
        '<td><input type="checkbox" class="a-en" data-i="'+i+'" '+(a.enabled?'checked':'')+'></td><td><button class="btn sm danger" data-adel="'+i+'">删</button></td></tr>';
    }).join(''):'<tr><td colspan="6" class="empty">（暂无闹钟）</td></tr>';
    $$('.a-en',tb).forEach(c=>c.onchange=()=>alarms[+c.dataset.i].enabled=c.checked);
    $$('[data-adel]',tb).forEach(b=>b.onclick=()=>{alarms.splice(+b.dataset.adel,1);renderAlarms()});
  }
  renderAlarms();
  $('#aAdd').onclick=()=>{
    const type=$('input[name=atype]:checked').value;
    const id=String(Date.now())+Math.random().toString(36).slice(2);
    if(type==='countdown'){
      const m=+$('#aMin').value||10;
      const d=new Date(Date.now()+m*60000);
      alarms.push({id,type,value:String(m),deadline:d.getFullYear()+'-'+p2(d.getMonth()+1)+'-'+p2(d.getDate())+' '+p2(d.getHours())+':'+p2(d.getMinutes())+':'+p2(d.getSeconds()),lastFiredDate:'',enabled:true});
    }else{
      const t=normTime($('#aTime').value);
      if(t===null){toast('时间无法识别');return;}
      alarms.push({id,type,value:t,deadline:'',lastFiredDate:'',enabled:true});
    }
    renderAlarms();toast('已添加（点「保存闹钟」生效）');
  };
  $('#aSave').onclick=async()=>{
    try{
      const out=JSON.parse(JSON.stringify(state.settings||{}));
      out.alarms=alarms;
      await api('settings','POST',out);resetCache('settings');toast('闹钟已保存');
    }catch(err){toast('保存失败：'+err.message)}
  };

}
