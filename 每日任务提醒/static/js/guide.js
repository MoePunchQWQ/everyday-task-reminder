// ---------- 使用说明演示引擎 ----------
// 步骤结构：{route, sel, title, text, guide}。route 为 hash，sel 为页面内目标元素。
const GUIDE_STEPS=[
  // 任务提醒模块（6 步）
  {route:'#/reminder',sel:'.card.reminder .hd',title:'任务提醒 · 标题栏',text:'显示当前查看的日期与任务主题。开机首次启动、或每天 23:00 时，程序会自动弹出这个提醒窗口。',guide:'指引：这是整张卡片的标题，例如「今日任务 · 2026-12-21」。'},
  {route:'#/reminder',sel:'.card.reminder .prompt',title:'任务提醒 · 提示语',text:'一句话说明本页任务概况，例如任务条数，帮助你快速判断今天是否繁忙。',guide:'指引：文案由程序自动生成，无需手动填写。'},
  {route:'#/reminder',sel:'.card.reminder table',title:'任务提醒 · 任务列表',text:'按时间排序列出当天全部任务：内容、开始时间、结束时间。已完成的任务加删除线，重要度按颜色标注。',guide:'指引：列表为只读展示；增删改请点右下角「填写任务」。'},
  {route:'#/reminder',sel:'.card.reminder .ft .btn.primary',title:'任务提醒 · 填写任务',text:'点击后跳转到「任务管理」页并定位到当前日期，可添加、修改、完成或删除任务。',guide:'指引：这是最常用的入口，今日 / 明日任务都从这里录入。'},
  {route:'#/reminder',sel:'.card.reminder .ft a[href="#/settings"]',title:'任务提醒 · 设置',text:'打开设置页，可调整提醒开关、弹窗尺寸、提醒形式、忙碌度系数 a、重要度标色，以及自定义顶部快捷栏。',guide:'指引：设置页底部有「点击开始使用说明演示」，可随时重看本演示。'},
  {route:'#/reminder',sel:'.card.reminder .ft a[href="#/log"]',title:'任务提醒 · 任务日志',text:'查看被清空的历史任务记录，按原日期归档，便于回溯已完成事项。',guide:'指引：日志为只读，不影响当前任务数据。'},
  // 任务管理模块（按部分拆 7 步）
  {route:'#/tasks',sel:'.card .row',title:'任务管理 ① 日期与导航',text:'用日期框切换任意一天；「前一天 / 后一天」按天平移；「返回提醒」回到提醒页。',guide:'指引：所有编辑都针对当前显示的日期，先确认日期再修改。'},
  {route:'#/tasks',sel:'#tTable',title:'任务管理 ② 任务表格',text:'每行可直接改内容、起止时间、全天、重要度与完成状态；「删」按钮删除单条并自动保存。',guide:'指引：时间支持 9:5 / 早上9:10 / 下午3点半 等写法，自动转为 HH:mm。'},
  {route:'#/tasks',sel:'#tContent',title:'任务管理 ③ 添加任务',text:'填写内容、起止时间、是否全天、重要度，点「添加」写入当天任务。',guide:'指引：重要度决定显示颜色与忙碌度系数 c；默认「一般」c=0.5。'},
  {route:'#/tasks',sel:'#btnSave',title:'任务管理 ④ 保存与批量',text:'「保存」写盘；「一键完成 / 取消」批量切换完成状态；「清空已完成」把已完成任务移入任务日志。',guide:'指引：改动后记得点保存；删除与一键完成会自动保存。'},
  {route:'#/weekly',sel:'#wTable',title:'每周循环任务 · 规则与补生成',text:'独立页面：按指定星期自动生成任务，同一规则同一天只生成一次；可「生成到选中日期」手动补生成。',guide:'指引：改完规则点「保存规则」；顶部子导航可切回任务管理查看生成的任务。'},
  {route:'#/longterm',sel:'#lTable',title:'长期任务 · 规则与排期',text:'独立页面：在起止日期范围内，按忙碌度 I=N×a+Σ(T_i×c_i) 逐条选最空闲的日期分配，生成全天任务。',guide:'指引：数量即生成次数；「允许加入星期」可限定只在指定星期排期；点「排期生成」写入任务。'},
  {route:'#/alarms',sel:'#aTable',title:'定时闹钟 · 倒计时与每日定时',text:'独立页面：支持倒计时与每日定时，可添加多条；常驻进程每 15 秒检查，倒计时到期后自动停用。',guide:'指引：闹铃属于自动提醒，受设置页「开启提醒功能」总开关控制。'},
  // AI 识别模块（5 步：课表截图识别 3 步 + 文段解析 + 关键词配置）
  {route:'#/ai?tab=schedule',sel:'#aiDrop',title:'AI 识别 · 上传课表截图',text:'点击此处选择截图、把图片拖进来，或直接 Ctrl+V 粘贴剪贴板中的课表截图；支持 PNG / JPG / WebP / BMP。',guide:'指引：上传后默认由 DeepSeek API + DeepSeek V4.1 Flash（deepseek-flash）直接识别文字并解析成结构化课表。'},
  {route:'#/ai?tab=schedule',sel:'#aiConfigBox',title:'AI 识别 · 识别模型配置',text:'默认使用 DeepSeek API + DeepSeek V4.1 Flash（deepseek-flash），一个模型同时完成 OCR 与结构化解析；可填写或修改接口地址、模型名与 API Key，并点「测试连接」。',guide:'指引：也可换用其他 OpenAI 兼容视觉模型或本地视觉服务；配置保存在 %USERPROFILE%\\taskreminder\\ai-config.json，API Key 不回显明文。'},
  {route:'#/ai?tab=schedule',sel:'#aiResult',title:'AI 识别 · 结构化结果与导出',text:'识别结果以周课表网格与课程清单展示，可下载 JSON / CSV / ICS 日历、复制 Markdown，或一键导入到所选自然周的任务列表。',guide:'指引：结果同时保存到 %USERPROFILE%\\taskreminder\\schedules\\；导入任务时已存在的相同课程会自动跳过。'},
  {route:'#/ai?tab=text',sel:'#aiText',title:'AI 识别 · 文段解析',text:'粘贴一段文字，程序用本地规则解析出摘要、关键词与时间信息（不联网）；「创建任务」写入目标日期。',guide:'指引：例如「明天下午3点到4点开项目会议，准备汇报材料」。'},
  {route:'#/ai?tab=kw',sel:'#kwTable',title:'AI 识别 · 关键词配置',text:'自定义关键词到重要度的映射；文段解析命中关键词的任务按绑定重要度，未命中为「一般」。',guide:'指引：配置保存在 %USERPROFILE%\\taskreminder\\recurring.json，桌面版与 HTML 版共用。'},
  // 设置模块（3 步）
  {route:'#/settings',sel:'#s_reminder',title:'设置 · 提醒开关',text:'总开关：勾选时正常弹出早间、23:00 与闹钟提醒；取消后全部禁止，但任务数据与循环生成不受影响。',guide:'指引：这是控制「是否弹窗」的唯一总闸，按需关闭可避免打扰。'},
  {route:'#/settings',sel:'input[name=mode]',title:'设置 · 提醒形式与参数',text:'可选弹窗提醒或 HTML 页面提醒；弹窗尺寸、忙碌度系数 a、重要度标色开关都在此调整。',guide:'指引：HTML 模式需本地服务运行；改动后点「保存设置」生效。'},
  {route:'#/settings',sel:'.navChk',title:'设置 · 快捷栏显示',text:'勾选要在顶部快捷栏呈现的页面，改动即时生效；「设置」始终保留。下方「全部功能目录」列出按用途分类的全部页面入口。',guide:'指引：想让快捷栏更简洁，可取消勾选不常用的页面，仍能从设置页目录进入。'},
  {route:'#/settings',sel:'#btnStartGuide',title:'设置 · 重看演示',text:'任何时候点击「点击开始使用说明演示」，都会从第一个模块重新开始本演示。',guide:'指引：演示中可用「上一步 / 下一步」或左右方向键切换，Esc 退出。'},
  // 任务日志模块（1 步）
  {route:'#/log',sel:'#view .card table',title:'任务日志',text:'按归档时间倒序列出被清空的任务，含原日期、内容、起止时间与归档时间，便于回溯。',guide:'指引：日志为只读；本演示到此结束，祝使用顺利。'}
];
const Guide={
  idx:0, active:false, timer:null,
  start(){
    if(this.active)return; // 幂等：避免 route 与首屏 IIFE 双重触发导致定位错乱
    this.active=true; this.idx=0;
    document.getElementById('gBar').style.display='flex';
    document.getElementById('gBanner').style.display='block';
    document.getElementById('gSpot').style.display='block';
    document.getElementById('gTip').style.display='block';
    this.show();
  },
  stop(){
    this.active=false;
    document.getElementById('gBar').style.display='none';
    document.getElementById('gBanner').style.display='none';
    document.getElementById('gSpot').style.display='none';
    document.getElementById('gTip').style.display='none';
  },
  show(){
    if(!this.active)return;
    const s=GUIDE_STEPS[this.idx];
    if(location.hash!==s.route){ location.hash=s.route; }
    clearTimeout(this.timer);
    this.timer=setTimeout(()=>this.locate(s),160);
  },
  locate(s,tries){
    if(!this.active)return;
    tries=tries||0;
    // 路由切换后目标页仍是异步渲染；必须等 hash 已切到目标且元素确实出现再定位
    if(location.hash!==s.route){ this.timer=setTimeout(()=>this.locate(s,tries),120); return; }
    let el=document.querySelector(s.sel);
    // 部分元素（如提示语）仅在特定参数下才渲染，久等不到则回退到本页稳定元素，避免演示卡死
    if(!el){
      if(tries>12){
        const fb={ '#/reminder':'.card.reminder .hd','#/tasks':'.card .row','#/weekly':'#wTable','#/longterm':'#lTable','#/alarms':'#aTable','#/ai':'#aiDrop','#/ai?tab=schedule':'#aiDrop','#/ai?tab=text':'#aiText','#/ai?tab=kw':'#kwTable','#/settings':'#s_reminder','#/log':'#view .card table' }[s.route];
        el=fb?document.querySelector(fb):null;
      }
      if(!el){ this.timer=setTimeout(()=>this.locate(s,tries+1),160); return; }
    }
    // 目标在视口外时滚动到可见
    el.scrollIntoView({block:'center',behavior:'smooth'});
    setTimeout(()=>this.place(el,s),260);
  },
  place(el,s){
    if(!this.active)return;
    const r=el.getBoundingClientRect(), spot=document.getElementById('gSpot'), tip=document.getElementById('gTip');
    const pad=5;
    spot.style.left=(r.left-pad)+'px'; spot.style.top=(r.top-pad)+'px';
    spot.style.width=(r.width+pad*2)+'px'; spot.style.height=(r.height+pad*2)+'px';
    document.getElementById('gStep').textContent='第 '+(this.idx+1)+' 步 / 共 '+GUIDE_STEPS.length+' 步';
    document.getElementById('gTitle').textContent=s.title;
    document.getElementById('gText').textContent=s.text;
    document.getElementById('gGuide').textContent=s.guide;
    document.getElementById('gCnt').textContent=(this.idx+1)+' / '+GUIDE_STEPS.length;
    document.getElementById('gPrev').disabled=this.idx===0;
    document.getElementById('gNext').textContent=this.idx===GUIDE_STEPS.length-1?'完成':'下一步';
    const dots=document.getElementById('gDots'); dots.innerHTML='';
    GUIDE_STEPS.forEach((_,k)=>{const d=document.createElement('i');if(k===this.idx)d.className='on';dots.appendChild(d)});
    const tw=360, th=tip.offsetHeight, gap=14;
    let left=r.left+r.width/2-tw/2;
    left=Math.max(10,Math.min(left,window.innerWidth-tw-10));
    let top=r.bottom+gap;
    if(top+th>window.innerHeight-84) top=r.top-th-gap;
    if(top<48) top=48;
    tip.style.left=left+'px'; tip.style.top=top+'px';
  },
  next(){ if(this.idx<GUIDE_STEPS.length-1){this.idx++;this.show()} else {this.stop();toast('演示结束')} },
  prev(){ if(this.idx>0){this.idx--;this.show()} }
};
document.getElementById('gNext').onclick=()=>Guide.next();
document.getElementById('gPrev').onclick=()=>Guide.prev();
document.getElementById('gSkip').onclick=()=>Guide.stop();
document.addEventListener('keydown',e=>{
  if(!Guide.active)return;
  if(e.key==='ArrowRight')Guide.next();
  else if(e.key==='ArrowLeft')Guide.prev();
  else if(e.key==='Escape')Guide.stop();
});
window.addEventListener('resize',()=>{if(Guide.active){const s=GUIDE_STEPS[Guide.idx];const el=document.querySelector(s.sel);if(el)Guide.place(el,s)}});

// 首屏即带 guide=1 时（Guide 定义前已路由过一次），此处补启动（start 幂等，重复调用无害）
(function(){const m=location.hash.match(/guide=1/);if(m)setTimeout(()=>Guide.start(),300)})();
