// ---------- 页面一：提醒 ----------
async function renderReminder(p){
  await Promise.all([loadTasks(),loadSettings()]);
  const date=p.get('date')||today();
  const title=p.get('title')||('今日任务 · '+date);
  const prompt=p.get('prompt')||'';
  const evening=p.get('evening')==='1';
  const tasks=getTasks(date);
  const rows=tasks.length?sortTasks(tasks).map(t=>{
    const bcls=impBadgeClass(t.importance);
    return '<tr class="'+(t.done?'done':'')+'"><td><span class="'+impTextClass(t.importance)+'">'+esc(t.content)+'</span>'+(t.importance&&t.importance!=='一般'?'<span class="badge '+(bcls||'')+'">'+esc(t.importance)+'</span>':'')+'</td><td>'+(t.allDay?'全天':esc(t.start))+'</td><td>'+(t.allDay?'—':esc(t.end))+'</td></tr>';
  }).join(''):'<tr><td class="empty" colspan="3">（暂无任务）</td></tr>';
  const target=encodeURIComponent(date);
  $('#view').innerHTML='<div class="card reminder '+(evening?'evening':'')+'">'+
    '<div class="hd">'+esc(title)+'</div>'+
    '<div class="bd">'+(prompt?'<p class="prompt">'+esc(prompt)+'</p>':'')+
      '<table><thead><tr><th>内容</th><th>开始时间</th><th>结束时间</th></tr></thead><tbody>'+rows+'</tbody></table></div>'+
    '<div class="ft"><a class="btn primary" href="#/tasks?date='+target+'">填写任务</a>'+
      '<a class="btn" href="#/log">任务日志</a>'+
      '<span class="nav-note">数据来自本地任务文件 · 可通过顶部导航切换页面</span></div></div>';
}

// ---------- 页面二：任务管理（当日任务；每周循环 / 长期任务 / 定时闹钟各自独立成页） ----------
async function renderTasks(p){
  await Promise.all([loadTasks(),loadSettings()]);
  const date=p.get('date')||today();
  $('#view').innerHTML='<div class="card">'+
    '<div class="hd">任务管理</div>'+
    '<div class="bd">'+
      '<div class="row"><label>日期</label><input type="date" id="tDate" value="'+esc(date)+'">'+
        '<button class="btn sm" id="btnPrev">前一天</button><button class="btn sm" id="btnNext">后一天</button></div>'+
      '<table id="tTable"><thead><tr><th style="width:34%">内容</th><th>开始</th><th>结束</th><th>全天</th><th>重要度</th><th>完成 / 操作</th></tr></thead><tbody></tbody></table>'+
      '<div class="form-line" style="margin-top:16px">'+
        '<input type="text" id="tContent" placeholder="任务内容" style="flex:1;min-width:180px">'+
        '<input type="text" id="tStart" placeholder="开始 9:5 / 下午3点">'+
        '<input type="text" id="tEnd" placeholder="结束">'+
        '<label style="min-width:auto"><input type="checkbox" id="tAllDay"> 全天</label>'+
        '<select id="tImportance">'+importanceOptions()+'</select>'+
        '<button class="btn primary" id="btnAdd">添加</button></div>'+
      '<div class="row" style="margin-top:14px">'+
        '<button class="btn primary" id="btnSave">保存任务</button>'+
        '<button class="btn" id="btnBulk">一键完成</button>'+
        '<button class="btn" id="btnClear">清空已完成</button>'+
        '<a class="btn" href="#/log">任务日志</a></div>'+
      '<div id="clearBox"></div>'+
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
    $$('.cell-done',tb).forEach(el=>el.onchange=()=>{const t=list[+el.dataset.i];t.done=el.checked;el.closest('tr').classList.toggle('done',el.checked);updateBulk()});
    $$('[data-del]',tb).forEach(el=>el.onclick=async()=>{list.splice(+el.dataset.del,1);await saveTasks();renderTable();updateBulk();toast('已删除并保存')});
    updateBulk();
  }
  function updateBulk(){
    const list=getTasks(date);
    const b=$('#btnBulk');if(b)b.textContent=(list.length>0&&list.every(t=>t.done))?'一键取消':'一键完成';
  }

  // 把上方输入框的内容加入当前日期（「添加」与「保存任务」共用，避免输入后直接点保存被静默忽略）
  async function addTaskFromForm(){
    const content=$('#tContent').value.trim();
    if(!content){toast('请填写任务内容');return false;}
    const allDay=$('#tAllDay').checked;
    const s=allDay?'':normTime($('#tStart').value),e=allDay?'':normTime($('#tEnd').value);
    if(s===null){toast('开始时间无法识别');return false;}
    if(e===null){toast('结束时间无法识别');return false;}
    const importance=$('#tImportance').value;
    // 用 getDay 创建/取得当天的真实数组：getTasks 在当天尚无记录时返回临时空数组，push 后保存会丢失
    const day=getDay(date);
    day.tasks.push({content,start:s,end:e,done:false,allDay,importance,c:impCoef(importance)});
    $('#tContent').value='';$('#tStart').value='';$('#tEnd').value='';$('#tAllDay').checked=false;
    return true;
  }
  $('#btnAdd').onclick=async()=>{
    if(!await addTaskFromForm())return;
    try{await saveTasks();renderTable();toast('保存成功');$('#tContent').focus()}
    catch(err){renderTable();toast('保存失败：'+err.message)}
  };
  $('#btnSave').onclick=async()=>{
    try{
      // 输入框里还有未点「添加」的内容时一并入库，保存成功即表示新任务已写入
      if($('#tContent').value.trim()){if(!await addTaskFromForm())return;}
      await saveTasks();renderTable();toast('保存成功');
    }catch(err){toast('保存失败：'+err.message)}
  };
  ['#tContent','#tStart','#tEnd'].forEach(sel=>{
    const el=$(sel);if(el)el.onkeydown=ev=>{if(ev.key==='Enter'){ev.preventDefault();$('#btnAdd').click();}};
  });
  $('#btnBulk').onclick=async()=>{
    const list=getTasks(date);
    if(!list.length)return;
    const allDone=list.every(t=>t.done);
    list.forEach(t=>t.done=!allDone);
    await saveTasks();renderTable();toast(allDone?'已一键取消':'已一键完成');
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
      // 归档时保留来源字段：用于同一规则同一天不重复生成，以及长期任务进度不因清空而倒退
      archived.forEach(t=>entries.push({originalDate:date,archivedAt:new Date().toLocaleString('zh-CN'),content:t.content,start:t.start,end:t.end,done:true,
        sourceType:t.sourceType||'',sourceId:t.sourceId||'',sourceDate:t.sourceDate||'',scheduleKey:t.scheduleKey||''}));
      state.log.entries=entries;
      for(let k=idx.length-1;k>=0;k--)list.splice(idx[k],1);
      await api('log','POST',state.log);
      await saveTasks();
      resetCache('log');
      box.innerHTML='';renderTable();toast('已清空 '+archived.length+' 条并归档');
    };
  };
  const go=nd=>{if(nd)location.hash='#/tasks?date='+encodeURIComponent(nd)};
  $('#tDate').onchange=e=>go(e.target.value);
  const shift=n=>{const d=new Date(date+'T00:00:00');d.setDate(d.getDate()+n);go(d.getFullYear()+'-'+p2(d.getMonth()+1)+'-'+p2(d.getDate()))};
  $('#btnPrev').onclick=()=>shift(-1);
  $('#btnNext').onclick=()=>shift(1);
  renderTable();
}
