// ---------- 页面：设置（含快捷栏自定义与全部功能目录） ----------
async function renderSettings(){
  await loadSettings();
  const s=state.settings;
  const def={displayMode:'html',busyFactorA:0.2,reminderEnabled:true,alarms:[],theme:'auto',paperTexture:true};
  const v=k=>(s[k]!==undefined&&s[k]!==null)?s[k]:def[k];
  // 任务文字颜色：五档重要度 + 单色系深浅渐变（只选色系，深浅自动生成）
  const pal=impPalette();
  let curBase=pal.base;
  const colorByImp=s.colorByImportance!==false;
  const palButton=p=>{
    const ramp=impRamp(p.base);
    return '<button type="button" class="pal-btn'+(pal.id===p.id?' active':'')+'" data-pal="'+p.id+'" data-base="'+p.base+'" title="使用「'+p.name+'」色系">'+
      '<span class="pal-dots">'+ramp.map(c=>'<i style="background:'+c.rgba+'"></i>').join('')+'</span>'+p.name+'</button>';
  };
  const customPal='<label class="pal-btn pal-custom'+(pal.id==='custom'?' active':'')+'" data-pal="custom" title="自定义色系：点击选一个颜色作为色系基色">'+
    '<span class="pal-custom-mark" style="'+(pal.id==='custom'?('background:'+pal.base+';border-style:solid'):'')+'"></span>自定义'+
    '<input type="color" id="impCustomColor" value="'+pal.base+'" aria-label="自定义色系基色"></label>';
  const pvSample={'紧急重要':'赶在截止前提交课程报告','紧急不重要':'回复群里的临时通知','不紧急重要':'整理课堂笔记并完成课后练习','一般':'取快递、整理桌面','不紧急不重要':'刷刷资讯、整理收藏夹'};
  const pvTime=['08:00','10:30','14:00','16:30','21:00'];
  const pvRows=IMP_LEVELS.map(lv=>
    '<div class="pv-item"><span class="pv-time">'+pvTime[lv.n-1]+'</span>'+
    '<span class="imp-text-'+lv.n+'">'+lv.label+'：'+pvSample[lv.label]+'</span>'+
    '<span class="badge imp-'+lv.n+'">'+lv.label+'</span>'+
    '<span class="pv-lv">'+lv.desc+'</span></div>').join('');
  const colorFieldset='<fieldset><legend>任务文字颜色</legend>'+
    '<div class="form-line"><label style="min-width:auto"><input type="checkbox" id="s_color" '+(colorByImp?'checked':'')+'> <b>按重要程度给任务文字上色</b></label>'+
      '<span class="hint" style="margin:0">默认开启；关闭后任务内容统一恢复默认文字色，重要度标签仍保留</span></div>'+
    '<div class="pk-label">选择色系<span>同一色系内自动分出 5 档深浅，越重要越浓、越次要越淡</span></div>'+
    '<div class="pal-row" id="palRow">'+IMP_PALETTES.map(palButton).join('')+customPal+'</div>'+
    '<div class="imp-preview'+(colorByImp?'':' off')+'" id="impPreview">'+pvRows+'</div>'+
    '<div class="row" style="margin-bottom:2px"><button type="button" class="btn sm" id="btnResetImpColors">恢复默认色系</button>'+
      '<span class="hint" style="margin:0">点选色系立即生效并自动保存；「自定义」可点开调色盘任选一个基色</span></div>'+
    '<p class="hint">配色规则：五种重要度共用所选色系，按「紧急重要 → 紧急不重要 → 不紧急重要 → 一般 → 不紧急不重要」从第 1 档（最浓）到第 5 档（最淡）依次减弱；数据权重与排期规则保持不变，配色写入 settings.json 的 importancePalette。</p>'+
  '</fieldset>';
  const themeNow=(['auto','light','dark'].indexOf(s.theme)>=0)?s.theme:'auto';
  const paperOn=v('paperTexture')!==false;
  const themeOpt=(val,label,desc)=>'<label style="min-width:auto" title="'+esc(desc)+'"><input type="radio" name="theme" value="'+val+'" '+(themeNow===val?'checked':'')+'> '+label+'</label>';
  const appearanceFieldset='<fieldset><legend>外观与背景</legend>'+
    '<div class="form-line"><label style="min-width:auto"><b>界面主题</b></label>'+
      themeOpt('auto','跟随系统','跟随 Windows 的浅色/深色模式')+
      themeOpt('light','浅色','始终使用浅色纸面')+
      themeOpt('dark','深色','始终使用深色纸面')+
      '<span class="hint" style="margin:0">切换即生效并自动保存</span></div>'+
    '<div class="form-line"><label style="min-width:auto"><input type="checkbox" id="s_paper" '+(paperOn?'checked':'')+'> <b>显示纸纹背景</b></label>'+
      '<span class="hint" style="margin:0">关闭后使用纯色背景（仍跟随所选主题），适合更清爽的观感</span></div>'+
    '<p class="hint">外观偏好保存在 settings.json 的 theme / paperTexture，浏览器同时缓存一份以便首屏立即生效，不会出现先白后暗的闪烁。</p>'+
  '</fieldset>';
  $('#view').innerHTML='<div class="card"><div class="hd">设置</div><div class="bd">'+
    appearanceFieldset+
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
    applyAppearance();
    applyImportanceColors();
    applyNav();
    if(msg)toast(msg);
  }
  $$('input[name=theme]').forEach(r=>r.onchange=async()=>{
    if(!r.checked)return;
    try{await savePatch({theme:r.value},'主题已切换')}
    catch(err){toast('主题保存失败：'+err.message);syncThemeFromState()}
  });
  function syncThemeFromState(){
    const t=currentAppearance().theme;
    $$('input[name=theme]').forEach(r=>r.checked=(r.value===t));
    applyAppearance();
  }
  const paperChk=$('#s_paper');
  if(paperChk)paperChk.onchange=async()=>{
    const on=paperChk.checked;
    try{await savePatch({paperTexture:on},on?'已显示纸纹背景':'已关闭纸纹背景')}
    catch(err){
      toast('外观保存失败：'+err.message);
      paperChk.checked=!on;
      applyAppearance();
    }
  };
  $$('.navChk').forEach(c=>c.onchange=async()=>{
    try{await savePatch({navItems:navFromForm()},'快捷栏已更新')}
    catch(err){toast('快捷栏保存失败：'+err.message)}
  });

  // ---------- 任务文字颜色：色系选择、5 档深浅实时预览、自动保存 ----------
  function syncPaletteUI(base){
    const hit=IMP_PALETTES.find(p=>p.base.toUpperCase()===String(base).toUpperCase());
    const id=hit?hit.id:'custom';
    $$('.pal-btn').forEach(b=>b.classList.toggle('active',b.dataset.pal===id));
    const inp=$('#impCustomColor');if(inp)inp.value=base;
    const mark=$('.pal-custom-mark');
    if(mark){mark.style.background=(id==='custom')?base:'';mark.style.borderStyle=(id==='custom')?'solid':'dashed'}
  }
  async function pickPalette(base,okMsg){
    base=String(base||'').toUpperCase();
    if(!isHexColor(base))return;
    curBase=base;
    applyImportanceColors(base);
    syncPaletteUI(base);
    try{
      await savePatch({importancePalette:{base:base}});
      if(state.settings)delete state.settings.importanceColors;
      if(okMsg)toast(okMsg);
    }catch(err){
      toast('色系保存失败：'+err.message);
      const cur=impPalette();curBase=cur.base;
      applyImportanceColors(curBase);
      syncPaletteUI(curBase);
    }
  }
  $$('.pal-btn[data-pal]').forEach(btn=>{
    if(btn.dataset.pal==='custom')return;
    btn.onclick=()=>{
      if(btn.classList.contains('active'))return;
      const hit=IMP_PALETTES.find(p=>p.id===btn.dataset.pal);
      pickPalette(btn.dataset.base,'已切换为「'+(hit?hit.name:'')+'」色系');
    };
  });
  const customInp=$('#impCustomColor');
  if(customInp){
    // 拖动调色盘时先实时预览，松手（change）再保存
    customInp.oninput=()=>{
      const b=customInp.value.toUpperCase();
      applyImportanceColors(b);
      $$('.pal-btn').forEach(x=>x.classList.toggle('active',x.dataset.pal==='custom'));
      const mark=$('.pal-custom-mark');if(mark){mark.style.background=b;mark.style.borderStyle='solid'}
    };
    customInp.onchange=()=>pickPalette(customInp.value,'自定义色系已保存');
  }
  const btnResetImp=$('#btnResetImpColors');
  if(btnResetImp)btnResetImp.onclick=()=>pickPalette(DEFAULT_IMP_PALETTE.base,'已恢复默认「'+DEFAULT_IMP_PALETTE.name+'」色系');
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
    out.importancePalette={base:curBase};
    delete out.importanceColors;
    out.reminderEnabled=$('#s_reminder').checked;
    out.theme=($('input[name=theme]:checked')||{}).value||'auto';
    out.paperTexture=$('#s_paper').checked;
    out.navItems=navFromForm();
    try{await api('settings','POST',out);resetCache('settings');await loadSettings();applyAppearance();applyNav();toast('设置已保存')}catch(err){toast('保存失败：'+err.message)}
  };
}
