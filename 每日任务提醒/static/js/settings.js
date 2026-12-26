// ---------- 页面：设置（含快捷栏自定义与全部功能目录） ----------
async function renderSettings(){
  await loadSettings();
  const s=state.settings;
  const def={displayMode:'html',busyFactorA:0.2,reminderEnabled:true,alarms:[]};
  const v=k=>(s[k]!==undefined&&s[k]!==null)?s[k]:def[k];
  $('#view').innerHTML='<div class="card"><div class="hd">设置</div><div class="bd">'+
    '<fieldset><legend>提醒开关</legend><div class="form-line"><label style="min-width:auto"><input type="checkbox" id="s_reminder" '+(v('reminderEnabled')!==false?'checked':'')+'> <b>开启提醒功能</b></label><span class="hint">勾选：正常弹出早间、23:00 与定时闹钟提醒；取消勾选：全部禁止弹出（任务数据与循环生成不受影响）</span></div></fieldset>'+
    '<fieldset><legend>提醒形式</legend>'+
      '<label><input type="radio" name="mode" value="popup" '+(v('displayMode')==='popup'?'checked':'')+'> 弹窗提醒（WinForms 浮窗）</label>'+
      '<label style="margin-left:24px"><input type="radio" name="mode" value="html" '+(v('displayMode')==='html'?'checked':'')+'> HTML 页面提醒</label>'+
      '<p class="hint">HTML 模式由本地服务提供页面，页面上的「填写任务 / 设置 / 日志」按钮均可正常跳转。</p></fieldset>'+
    '<fieldset><legend>长期任务参数</legend><div class="form-line"><label>忙碌度权重</label><input type="number" id="s_a" min="0" max="1" step="0.05" value="'+v('busyFactorA')+'"><span>默认 0.2，数值越大，日期已有任务数量对排期的影响越大</span></div></fieldset>'+
    '<fieldset><legend>任务显示</legend><div class="form-line"><label style="min-width:auto"><input type="checkbox" id="s_color" '+(v('colorByImportance')?'checked':'')+'> 任务重要度标色</label><span class="hint">默认开启；关闭后任务内容恢复默认文本色，重要度文字标签仍保留</span></div></fieldset>'+
    '<fieldset><legend>快捷栏显示</legend><p class="hint" style="margin:0 0 10px">勾选要在顶部快捷栏呈现的页面，改动即时生效；「设置」始终保留，方便随时恢复。隐藏的页面仍可从下方全部功能目录进入。</p>'+
      '<div class="row">'+NAV_ITEMS.map(x=>'<label style="min-width:auto"><input type="checkbox" class="navChk" value="'+x.key+'" '+(getNavItems().indexOf(x.key)>=0?'checked':'')+(x.fixed?' disabled':'')+'> '+x.label+'</label>').join('')+'</div></fieldset>'+
    '<fieldset><legend>全部功能目录</legend><p class="hint" style="margin:0 0 10px">按用途分类的全部页面入口，不受快捷栏显示设置影响。</p>'+
      NAV_GROUPS.map(g=>'<div class="nav-group"><b>'+g+'</b>'+
        NAV_ITEMS.filter(x=>x.group===g).map(x=>'<a class="btn sm" href="#/'+x.key+'">'+x.label+'</a>').join('')+
        '</div>').join('')+
      '<p class="hint" style="margin:8px 0 0">定时闹钟已独立成页，可在「计划规则」中打开。</p></fieldset>'+
    '<div class="ft" style="margin:0 -18px -18px"><button class="btn primary" id="btnSaveSettings">保存设置</button><a class="btn" href="#/tasks">返回任务</a><a class="btn" href="#/reminder">返回提醒</a></div>'+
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
  $('#s_color').onchange=async()=>{
    try{await savePatch({colorByImportance:$('#s_color').checked})}
    catch(err){toast('开关保存失败：'+err.message)}
  };
  $('#s_reminder').onchange=async()=>{
    try{
      await savePatch({reminderEnabled:$('#s_reminder').checked});
      toast($('#s_reminder').checked?'已开启提醒':'已关闭提醒');
    }catch(err){toast('开关保存失败：'+err.message)}
  };
  $('#btnSaveSettings').onclick=async()=>{
    const out=JSON.parse(JSON.stringify(s));
    out.displayMode=$('input[name=mode]:checked').value;
    out.busyFactorA=+$('#s_a').value;
    out.colorByImportance=$('#s_color').checked;
    out.reminderEnabled=$('#s_reminder').checked;
    out.navItems=navFromForm();
    try{await api('settings','POST',out);resetCache('settings');applyNav();toast('设置已保存')}catch(err){toast('保存失败：'+err.message)}
  };
}
