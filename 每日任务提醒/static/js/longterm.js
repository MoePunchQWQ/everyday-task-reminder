// ---------- 独立页：长期任务 ----------
async function renderLongTerm(p){
  await loadTasks(); await loadRecurring(); await loadSettings();
  $('#view').innerHTML='<div class="card" id="cardLong">'+
    '<div class="hd">长期任务 <span class="badge">忙碌度排期</span></div>'+
    planLinks('longterm')+
    '<div class="bd">'+
      '<p class="hint" style="margin-top:0">I = N×a + Σ(T_i×c_i)，a 默认 0.2。逐条选忙碌度最小的可用日期分配，分配后动态更新；生成任务为全天并排在列表末尾。</p>'+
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
    '</div></div>';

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
  function syncEnabled(){
    if(!state.recurring)return;
    $$('.lEn').forEach(c=>{const r=state.recurring.longTerm[+c.dataset.i];if(r)r.enabled=c.checked});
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
      await loadRecurring();
      syncEnabled();
      await api('recurring','POST',state.recurring);resetCache('recurring');toast('规则已保存');
    }catch(err){toast('保存失败：'+err.message)}
  };
  $('#lPlan').onclick=async()=>{
    try{
      // 可能刚点过「保存规则」导致缓存被清空，提交前先确保拿到最新规则
      await loadRecurring();
      syncEnabled();
      await api('recurring','POST',state.recurring);resetCache('recurring');
      await loadSettings();
      const r=await api('recurring/schedule','POST',{a:+((state.settings&&state.settings.busyFactorA)||0.2)});
      resetCache('tasks');resetCache('recurring');
      await loadTasks();await loadRecurring();renderLong();
      toast('排期完成，新建 '+r.created+' 条全天任务');
    }catch(err){toast('排期失败：'+err.message)}
  };
}
