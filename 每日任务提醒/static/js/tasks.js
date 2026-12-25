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

// ---------- 页面二：任务管理（当日任务；每周循环 / 长期任务 / 定时闹钟各自独立成页） ----------
async function renderTasks(p){
  await loadTasks(); await loadSettings();
  const date=p.get('date')||today();
  $('#view').innerHTML='<div class="card">'+
    '<div class="hd">任务管理 <span class="badge">'+esc(date)+'</span></div>'+
    planLinks('tasks',date)+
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
    renderTable();toast('保存成功');$('#tContent').focus();
  };
  $('#btnSave').onclick=async()=>{try{await saveTasks();updateBulk();toast('保存成功')}catch(err){toast('保存失败：'+err.message)}};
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
      archived.forEach(t=>entries.push({originalDate:date,archivedAt:new Date().toLocaleString('zh-CN'),content:t.content,start:t.start,end:t.end,done:true}));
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
