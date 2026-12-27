// ---------- 独立页：每周循环任务 ----------
async function renderWeekly(p){
  await Promise.all([loadRecurring(),loadTasks()]);
  let date=p.get('date')||today();
  $('#view').innerHTML='<div class="card" id="cardWeekly">'+
    '<div class="hd">每周循环任务</div>'+
    '<div class="bd">'+
      '<div class="form-line">'+
        '<input type="text" id="wContent" placeholder="任务内容" style="flex:1;min-width:180px">'+
        '<input type="text" id="wStart" placeholder="开始 9:5">'+
        '<input type="text" id="wEnd" placeholder="结束">'+
      '</div>'+
      '<div class="row"><label>星期</label>'+
        [1,2,3,4,5,6,7].map(n=>'<label style="min-width:auto"><input type="checkbox" class="wDay" value="'+n+'">'+({1:'一',2:'二',3:'三',4:'四',5:'五',6:'六',7:'日'}[n])+'</label>').join('')+
      '</div>'+
      '<div class="row">'+
        '<button class="btn sm primary" id="wAdd">添加规则</button>'+
        '<button class="btn sm" id="wDel">删除选中</button>'+
        '<button class="btn sm primary" id="wSave">保存规则</button>'+
        '<span class="hint" style="margin:0">规则改动后点「保存规则」生效</span></div>'+
      '<div class="row" style="margin-top:14px;padding-top:12px;border-top:1px solid var(--line)">'+
        '<label>补生成到</label><input type="date" id="wDate" value="'+esc(date)+'">'+
        '<button class="btn sm" id="wGen">生成到选中日期</button>'+
        '<a class="btn sm" href="#/tasks?date='+encodeURIComponent(date)+'">查看当日任务</a>'+
        '<span class="hint" style="margin:0">忽略星期匹配，手动补生成</span></div>'+
      '<table id="wTable"><thead><tr><th style="width:32%">内容</th><th>开始</th><th>结束</th><th>星期</th><th>启用</th><th>上次生成</th></tr></thead><tbody></tbody></table>'+
    '</div></div>';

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
  $('#wDate').onchange=e=>{if(e.target.value)location.hash='#/weekly?date='+encodeURIComponent(e.target.value)};
  $('#wAdd').onclick=()=>{
    const content=$('#wContent').value.trim();
    if(!content){toast('请填写任务内容');return;}
    const s=normTime($('#wStart').value),e=normTime($('#wEnd').value);
    if(s===null){toast('开始时间无法识别');return;}
    if(e===null){toast('结束时间无法识别');return;}
    const days=$$('.wDay:checked').map(c=>+c.value);
    if(!days.length){toast('请至少选择一个星期');return;}
    if(!state.recurring)state.recurring={schemaVersion:2,weekly:[],longTerm:[],aiKeywords:[],materialized:{weekly:[],longTerm:[]}};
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
      await loadRecurring();
      syncEnabled();
      // 保存成功后保留内存中的最新规则，避免清空缓存后继续点删除/添加导致空引用或覆盖原规则
      await api('recurring','POST',state.recurring);toast('规则已保存');
    }catch(err){toast('保存失败：'+err.message)}
  };
  $('#wGen').onclick=async()=>{
    try{
      // 先保存尚未落盘的规则改动（添加/删除/启用），否则服务端仍按旧规则生成
      await loadRecurring();
      syncEnabled();
      await api('recurring','POST',state.recurring);
      const r=await api('recurring/apply','POST',{date,automatic:false});
      resetCache('tasks');resetCache('recurring');
      await loadTasks();await loadRecurring();renderRules();
      toast('已生成 '+r.created+' 条到 '+date);
    }catch(err){toast('生成失败：'+err.message)}
  };
}
