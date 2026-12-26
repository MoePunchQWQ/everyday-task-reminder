// ---------- 页面：设置（含快捷栏自定义与全部功能目录） ----------
async function renderSettings(){
  await loadSettings();
  const s=state.settings;
  const def={displayMode:'html',busyFactorA:0.2,reminderEnabled:true,alarms:[]};
  const v=k=>(s[k]!==undefined&&s[k]!==null)?s[k]:def[k];
  // 任务文字颜色：三种分类配色 + 实时预览
  const impNow=impColors();
  const colorByImp=s.colorByImportance!==false;
  const colorFieldset='<fieldset><legend>任务文字颜色</legend>'+
    '<div class="form-line"><label style="min-width:auto"><input type="checkbox" id="s_color" '+(colorByImp?'checked':'')+'> <b>按重要程度给任务文字上色</b></label>'+
      '<span class="hint" style="margin:0">默认开启；关闭后任务内容统一恢复默认文字色，重要度标签仍保留</span></div>'+
    '<div class="color-grid">'+IMP_TIERS.map(t=>
      '<div class="color-item"><span class="ci-dot" data-dot="'+t.key+'" style="background:'+impNow[t.key]+'"></span>'+
        '<div class="ci-text"><b>'+t.label+'</b><span>'+t.desc+'</span></div>'+
        '<input type="color" class="impColor" data-tier="'+t.key+'" value="'+impNow[t.key]+'" title="选择「'+t.label+'」的文字颜色" aria-label="'+t.label+'文字颜色">'+
      '</div>').join('')+'</div>'+
    '<div class="imp-preview'+(colorByImp?'':' off')+'" id="impPreview">'+
      '<div class="pv-item"><span class="pv-time">08:00</span><span class="imp-text-high">十分重要紧急：赶在截止前提交课程报告</span><span class="badge imp-high">紧急重要</span></div>'+
      '<div class="pv-item"><span class="pv-time">14:00</span><span class="imp-text-mid">一般：整理课堂笔记并完成课后练习</span><span class="badge imp-mid">一般</span></div>'+
      '<div class="pv-item"><span class="pv-time">21:00</span><span class="imp-text-low">可以放弃：刷刷资讯、整理收藏夹</span><span class="badge imp-low">不紧急不重要</span></div>'+
    '</div>'+
    '<div class="row" style="margin-bottom:2px"><button type="button" class="btn sm" id="btnResetImpColors">恢复默认配色</button>'+
      '<span class="hint" style="margin:0">点选色块即可实时预览，松手自动保存；三类文字与下方示例同步变色</span></div>'+
    '<p class="hint">分类规则：数据仍保留原有 5 档重要度，显示时合并为 3 种字体颜色——「紧急重要」＝十分重要紧急；「紧急不重要 / 不紧急重要 / 一般」＝一般；「不紧急不重要」＝可以放弃。排期与加权仍按原 5 档权重计算，历史任务无需改动。</p>'+
  '</fieldset>';
  $('#view').innerHTML='<div class="card"><div class="hd">设置</div><div class="bd">'+
    '<fieldset><legend>提醒开关</legend><div class="form-line"><label style="min-width:auto"><input type="checkbox" id="s_reminder" '+(v('reminderEnabled')!==false?'checked':'')+'> <b>开启提醒功能</b></label><span class="hint">勾选：正常弹出早间、23:00 与定时闹钟提醒；取消勾选：全部禁止弹出（任务数据与循环生成不受影响）</span></div></fieldset>'+
    '<fieldset><legend>提醒形式</legend>'+
      '<label><input type="radio" name="mode" value="popup" '+(v('displayMode')==='popup'?'checked':'')+'> 弹窗提醒（WinForms 浮窗）</label>'+
      '<label style="margin-left:24px"><input type="radio" name="mode" value="html" '+(v('displayMode')==='html'?'checked':'')+'> HTML 页面提醒</label>'+
      '<p class="hint">HTML 模式由本地服务提供页面，可通过顶部导航在提醒、任务管理等页面间切换。</p></fieldset>'+
    '<fieldset><legend>长期任务参数</legend><div class="form-line"><label>忙碌度权重</label><input type="number" id="s_a" min="0" max="1" step="0.05" value="'+v('busyFactorA')+'"><span>默认 0.2，数值越大，日期已有任务数量对排期的影响越大</span></div></fieldset>'+
    colorFieldset+
    '<fieldset><legend>快捷栏显示</legend><p class="hint" style="margin:0 0 10px">勾选要在顶部快捷栏呈现的页面，改动即时生效；「设置」始终保留，方便随时恢复。隐藏的页面仍可从下方全部功能目录进入。</p>'+
      '<div class="row">'+NAV_ITEMS.map(x=>'<label style="min-width:auto"><input type="checkbox" class="navChk" value="'+x.key+'" '+(getNavItems().indexOf(x.key)>=0?'checked':'')+(x.fixed?' disabled':'')+'> '+x.label+'</label>').join('')+'</div></fieldset>'+
    '<fieldset><legend>全部功能目录</legend><p class="hint" style="margin:0 0 10px">按用途分类的全部页面入口，不受快捷栏显示设置影响。</p>'+
      NAV_GROUPS.map(g=>'<div class="nav-group"><b>'+g+'</b>'+
        NAV_ITEMS.filter(x=>x.group===g).map(x=>'<a class="btn sm" href="#/'+x.key+'">'+x.label+'</a>').join('')+
        '</div>').join('')+
      '<p class="hint" style="margin:8px 0 0">定时闹钟已独立成页，可在「计划规则」中打开。</p></fieldset>'+
    '<div class="ft" style="margin:0 -18px -18px"><button class="btn primary" id="btnSaveSettings">保存设置</button></div>'+
  '</div></div>';

  function navFromForm(){
    const out=$$('.navChk:checked').map(c=>c.value);
    if(out.indexOf('settings')<0)out.push('settings');
    return out;
  }
  async function savePatch(patch,msg){
    const out=JSON.parse(JSON.stringify(state.settings||s));
    Object.assign(out,patch);
    await api('settings','POST',out);
    state.settings=out;
    applyNav();
    if(msg)toast(msg);
  }
  $$('.navChk').forEach(c=>c.onchange=async()=>{
    try{await savePatch({navItems:navFromForm()},'快捷栏已更新')}
    catch(err){toast('快捷栏保存失败：'+err.message)}
  });
  // ---------- 任务文字颜色：三档取色、实时预览、自动保存 ----------
  function collectImpColors(){
    const c={};
    $$('.impColor').forEach(i=>{c[i.dataset.tier]=isHexColor(i.value)?i.value.toUpperCase():impColors()[i.dataset.tier]});
    return c;
  }
  function syncImpColorUI(c){
    IMP_TIERS.forEach(t=>{
      const inp=$('.impColor[data-tier="'+t.key+'"]');if(inp)inp.value=c[t.key];
      const dot=$('.ci-dot[data-dot="'+t.key+'"]');if(dot)dot.style.background=c[t.key];
    });
  }
  $$('.impColor').forEach(inp=>{
    inp.oninput=()=>{const c=collectImpColors();applyImportanceColors(c);syncImpColorUI(c)};
    inp.onchange=async()=>{
      const c=collectImpColors();
      try{await savePatch({importanceColors:c});applyImportanceColors(c);toast('任务文字颜色已保存')}
      catch(err){toast('颜色保存失败：'+err.message);syncImpColorUI(impColors());applyImportanceColors()}
    };
  });
  const btnResetImp=$('#btnResetImpColors');
  if(btnResetImp)btnResetImp.onclick=async()=>{
    const defs={};IMP_TIERS.forEach(t=>defs[t.key]=t.def);
    applyImportanceColors(defs);syncImpColorUI(defs);
    try{await savePatch({importanceColors:defs},'已恢复默认配色')}
    catch(err){toast('保存失败：'+err.message);syncImpColorUI(impColors());applyImportanceColors()}
  };
  $('#s_color').onchange=async()=>{
    const on=$('#s_color').checked;
    $('#impPreview').classList.toggle('off',!on);
    try{await savePatch({colorByImportance:on})}
    catch(err){
      toast('开关保存失败：'+err.message);
      $('#s_color').checked=!on;
      $('#impPreview').classList.toggle('off',on);
    }
  };
  $('#s_reminder').onchange=async()=>{
    try{
      await savePatch({reminderEnabled:$('#s_reminder').checked});
      toast($('#s_reminder').checked?'已开启提醒':'已关闭提醒');
    }catch(err){toast('开关保存失败：'+err.message)}
  };
  $('#btnSaveSettings').onclick=async()=>{
    const out=JSON.parse(JSON.stringify(state.settings||s));
    out.displayMode=$('input[name=mode]:checked').value;
    const a=parseFloat($('#s_a').value);
    out.busyFactorA=isFinite(a)?Math.min(1,Math.max(0,a)):0.2;
    out.colorByImportance=$('#s_color').checked;
    out.importanceColors=collectImpColors();
    out.reminderEnabled=$('#s_reminder').checked;
    out.navItems=navFromForm();
    try{await api('settings','POST',out);resetCache('settings');await loadSettings();applyNav();toast('设置已保存')}catch(err){toast('保存失败：'+err.message)}
  };
}
