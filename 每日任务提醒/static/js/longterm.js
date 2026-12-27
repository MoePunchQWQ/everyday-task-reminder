// ---------- 独立页：长期任务 ----------
async function renderLongTerm(p){
  await loadTasks(); await loadRecurring(); await loadSettings(); await loadLog();
  $('#view').innerHTML='<div class="card" id="cardLong">'+
    '<div class="hd">长期任务</div>'+
    '<div class="bd">'+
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
        '<button class="btn sm" id="lUpdate">更新选中</button>'+
        '<button class="btn sm" id="lDel">删除选中</button>'+
        '<button class="btn sm" id="lPlan">排期生成</button>'+
        '<button class="btn sm primary" id="lSave">保存规则</button></div>'+
      '<table id="lTable"><thead><tr><th>内容</th><th>起止日期</th><th>数量</th><th>重要度</th><th>星期</th><th>启用</th><th>最近排期</th></tr></thead><tbody></tbody></table>'+
    '</div></div>';

  function longDays(r){
    if(['全周','工作日','周末'].includes(r.dayMode))return r.dayMode;
    return weekdayText(r.weekdays)||'自定义';
  }
  // 数量列：剩余/总数；统计当天任务与已归档日志中的完成数，避免清空已完成后退回未完成
  function longProgress(r){
    const total=Math.max(0,+r.count||0);
    let done=0;
    const days=(state.tasks&&state.tasks.days)||[];
    days.forEach(d=>(d.tasks||[]).forEach(t=>{
      if(t.sourceType==='longTerm'&&String(t.sourceId)===String(r.id)&&t.done)done++;
    }));
    const entries=(state.log&&state.log.entries)||[];
    entries.forEach(e=>{
      if(e.sourceType==='longTerm'&&String(e.sourceId)===String(r.id)&&e.done)done++;
    });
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
    if(!r)return;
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
  function syncEnabled(){
    if(!state.recurring)return;
    $$('.lEn').forEach(c=>{const r=state.recurring.longTerm[+c.dataset.i];if(r)r.enabled=c.checked});
  }
  function renderLong(){
    syncEnabled();
    const rs=(state.recurring&&state.recurring.longTerm)||[];
    const tb=$('#lTable tbody');
    tb.innerHTML=rs.length?rs.map((r,i)=>{
      return '<tr data-i="'+i+'"><td>'+esc(r.content)+'</td><td>'+esc(r.start)+' → '+esc(r.end)+'</td>'+
        '<td><span class="progress-num">'+esc(longProgress(r))+'</span></td>'+
        '<td><span class="badge '+impBadgeClass(r.importance||'一般')+'">'+esc(r.importance||'一般')+'</span></td><td>'+esc(longDays(r))+'</td>'+
        '<td><input type="checkbox" class="lEn" data-i="'+i+'" '+(r.enabled?'checked':'')+'></td><td>'+esc(r.lastScheduledDate||'—')+'</td></tr>';
    }).join(''):'<tr><td colspan="7" class="empty">（暂无长期任务）</td></tr>';
    $$('.lEn',tb).forEach(c=>c.onchange=()=>{const r=state.recurring.longTerm[+c.dataset.i];if(r)r.enabled=c.checked});
    // 仅真实规则行可点选，避免空状态占位行触发 undefined
    $$('#lTable tbody tr[data-i]',tb).forEach(tr=>tr.onclick=()=>{
      $$('#lTable tbody tr',tb).forEach(x=>x.classList.remove('sel-row'));
      tr.classList.add('sel-row');
      fillLongForm(rs[+tr.dataset.i]);
    });
  }
  function readLongForm(){
    const content=$('#lContent').value.trim();
    if(!content){toast('请填写任务内容');return null;}
    const s=normDate($('#lStart').value),e=normDate($('#lEnd').value);
    if(!s){toast('开始日期无法识别');return null;}
    if(!e){toast('结束日期无法识别');return null;}
    let mode='全周',days=[];
    if($('#lUseWeekdays').checked){
      mode=$('#lMode').value;
      days=getLDays();
      if(!days.length){toast('已勾选「允许加入星期」，请至少选择一个星期');return null;}
    }
    const count=Math.max(1,Math.min(365,+$('#lCount').value||1));
    const importance=$('#lImportance').value;
    return {content,start:s,end:e,count,importance,dayMode:mode,weekdays:days};
  }
  function clearLongForm(){
    $('#lContent').value='';$('#lStart').value='';$('#lEnd').value='';$('#lCount').value='1';
    $('#lImportance').value='一般';
    $('#lUseWeekdays').checked=false;setLDays([]);$('#lMode').value='全周';
  }
  renderLong();
  $('#lAdd').onclick=()=>{
    const f=readLongForm();
    if(!f)return;
    if(!state.recurring)state.recurring={schemaVersion:2,weekly:[],longTerm:[],aiKeywords:[],materialized:{weekly:[],longTerm:[]}};
    if(!state.recurring.longTerm)state.recurring.longTerm=[];
    state.recurring.longTerm.push({
      id:String(Date.now())+Math.random().toString(36).slice(2),content:f.content,start:f.start,end:f.end,
      count:f.count,importance:f.importance,c:impCoef(f.importance),dayMode:f.dayMode,weekdays:f.weekdays,enabled:true,lastScheduledDate:''
    });
    clearLongForm();
    renderLong();toast('已添加（保存后生效）');
  };
  $('#lUpdate').onclick=()=>{
    const tr=$('#lTable tbody tr.sel-row[data-i]');
    if(!tr){toast('请先点选要修改的规则行');return;}
    const r=state.recurring&&state.recurring.longTerm&&state.recurring.longTerm[+tr.dataset.i];
    if(!r){toast('未找到选中的规则，请刷新后重试');return;}
    const f=readLongForm();
    if(!f)return;
    Object.assign(r,f);
    r.c=impCoef(f.importance);
    clearLongForm();
    renderLong();toast('已更新（保存后生效）');
  };
  $('#lDel').onclick=()=>{
    const sel=$$('#lTable tbody tr.sel-row[data-i]');
    if(!sel.length){toast('请先点选规则行');return;}
    const all=$$('#lTable tbody tr[data-i]');
    sel.map(tr=>all.indexOf(tr)).sort((x,y)=>y-x).forEach(i=>state.recurring.longTerm.splice(i,1));
    renderLong();toast('已删除（保存后生效）');
  };
  $('#lSave').onclick=async()=>{
    try{
      await loadRecurring();
      syncEnabled();
      // 保存后保留内存中的最新规则，避免清空缓存导致后续删除/添加报错或覆盖其余规则
      await api('recurring','POST',state.recurring);toast('规则已保存');
    }catch(err){toast('保存失败：'+err.message)}
  };
  $('#lPlan').onclick=async()=>{
    try{
      // 可能刚点过「保存规则」导致缓存被清空，提交前先确保拿到最新规则
      await loadRecurring();
      syncEnabled();
      await api('recurring','POST',state.recurring);
      await loadSettings();
      const r=await api('recurring/schedule','POST',{a:+((state.settings&&state.settings.busyFactorA)||0.2)});
      resetCache('tasks');resetCache('recurring');
      await loadTasks();await loadRecurring();renderLong();
      toast('排期完成，新建 '+r.created+' 条全天任务');
    }catch(err){toast('排期失败：'+err.message)}
  };
}
