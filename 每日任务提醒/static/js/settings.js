// ---------- 页面三：设置 ----------
async function renderSettings(){
  await loadSettings();
  const s=state.settings;
  const def={popupWidth:430,popupHeaderHeight:44,popupFooterHeight:52,popupRowHeight:26,popupPadding:16,popupMinHeight:180,popupMaxHeight:560,displayMode:'html',busyFactorA:0.2,reminderEnabled:true,alarms:[]};
  const v=k=>(s[k]!==undefined&&s[k]!==null)?s[k]:def[k];
  const fields=[['popupWidth','弹窗宽度',320,900],['popupHeaderHeight','标题栏高',32,100],['popupFooterHeight','按钮栏高',44,100],['popupRowHeight','任务行高',20,60],['popupPadding','内边距',8,40],['popupMinHeight','最小高度',140,400],['popupMaxHeight','最大高度',200,1000]];
  $('#view').innerHTML='<div class="card"><div class="hd">设置</div><div class="bd">'+
    '<fieldset><legend>提醒开关</legend><div class="form-line"><label style="min-width:auto"><input type="checkbox" id="s_reminder" '+(v('reminderEnabled')!==false?'checked':'')+'> <b>开启提醒功能</b></label><span class="hint">勾选：正常弹出早间、23:00 与定时闹钟提醒；取消勾选：全部禁止弹出（任务数据与循环生成不受影响）</span></div></fieldset>'+
    '<fieldset><legend>提醒形式</legend>'+
      '<label><input type="radio" name="mode" value="popup" '+(v('displayMode')==='popup'?'checked':'')+'> 弹窗提醒（WinForms 浮窗）</label>'+
      '<label style="margin-left:24px"><input type="radio" name="mode" value="html" '+(v('displayMode')==='html'?'checked':'')+'> HTML 页面提醒</label>'+
      '<p class="hint">HTML 模式由本地服务提供页面，页面上的「填写任务 / 设置 / 日志」按钮均可正常跳转。</p></fieldset>'+
    '<fieldset><legend>弹窗尺寸（仅弹窗模式生效）</legend><div class="form-line">'+
      fields.map(f=>'<div><label>'+f[1]+'</label><br><input type="number" id="s_'+f[0]+'" min="'+f[2]+'" max="'+f[3]+'" value="'+v(f[0])+'"></div>').join('')+
      '</div></fieldset>'+
    '<fieldset><legend>长期任务参数</legend><div class="form-line"><label>忙碌度系数 a</label><input type="number" id="s_a" min="0" max="1" step="0.05" value="'+v('busyFactorA')+'"><span>默认 0.2；忙碌度 I = N×a + Σ(T_i×c_i)</span></div></fieldset>'+
    '<fieldset><legend>任务显示</legend><div class="form-line"><label style="min-width:auto"><input type="checkbox" id="s_color" '+(v('colorByImportance')?'checked':'')+'> 任务重要度标色</label><span class="hint">默认开启；关闭后任务内容恢复默认文本色，重要度文字标签仍保留</span></div></fieldset>'+
    '<fieldset><legend>定时闹钟</legend><p class="hint" style="margin:0">定时闹钟已移至「任务管理」页末尾（长期任务下方）。</p></fieldset>'+
    '<fieldset><legend>使用说明演示</legend><p class="hint" style="margin:0 0 10px">依次介绍任务提醒、任务管理、AI 识别、设置、任务日志等模块的功能与按键用法。</p>'+
      '<button class="btn primary" id="btnStartGuide">点击开始使用说明演示</button></fieldset>'+
    '<div class="ft" style="margin:0 -18px -18px"><button class="btn primary" id="btnSaveSettings">保存设置</button><a class="btn" href="#/tasks">返回任务</a><a class="btn" href="#/reminder">返回提醒</a></div>'+
  '</div></div>';
  $('#s_color').onchange=async()=>{
    try{
      const patch=JSON.parse(JSON.stringify(s));
      patch.colorByImportance=$('#s_color').checked;
      await api('settings','POST',patch);
      state.settings=patch;
    }catch(err){toast('开关保存失败：'+err.message)}
  };
  $('#s_reminder').onchange=async()=>{
    try{
      const patch=JSON.parse(JSON.stringify(s));
      patch.reminderEnabled=$('#s_reminder').checked;
      await api('settings','POST',patch);
      state.settings=patch;
      toast($('#s_reminder').checked?'已开启提醒':'已关闭提醒');
    }catch(err){toast('开关保存失败：'+err.message)}
  };
  $('#btnSaveSettings').onclick=async()=>{
    const out=JSON.parse(JSON.stringify(s));
    fields.forEach(f=>out[f[0]]=+$('#s_'+f[0]).value);
    out.displayMode=$('input[name=mode]:checked').value;
    out.busyFactorA=+$('#s_a').value;
    out.colorByImportance=$('#s_color').checked;
    out.reminderEnabled=$('#s_reminder').checked;
    try{await api('settings','POST',out);resetCache('settings');toast('设置已保存')}catch(err){toast('保存失败：'+err.message)}
  };
  $('#btnStartGuide').onclick=()=>Guide.start();
}
