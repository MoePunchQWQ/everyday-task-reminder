// ---------- 每页使用指引（通俗介绍，点击右上角「使用指引」查看） ----------
const PAGE_GUIDES={
  reminder:{
    title:'提醒 · 使用指引',
    paragraphs:[
      '这一页显示当天（或指定日期）的任务一览，按开始时间排好顺序，完成的任务会带上删除线，方便一眼看清要做什么。',
      '平时开机和每天晚上会自动打开这一页来提醒你。',
      '想添加或修改任务，点下方的「填写任务」；要调整提醒方式或顶部快捷栏，点顶部导航栏的「设置」；想找以前清空的任务，点「任务日志」。'
    ]
  },
  tasks:{
    title:'任务管理 · 使用指引',
    paragraphs:[
      '这一页用来安排具体某一天的任务。顶部可以选日期，也能点「前一天 / 后一天」切换，所有改动都针对当前显示的日期。',
      '在下方填写任务内容、开始和结束时间，选好重要度，点「添加」即可；表格里的内容、时间、重要度也能直接点开修改。',
      '时间写成 9:5、早上9:10、下午3点半 都行，程序会自动整理好。改完记得点「保存任务」；「一键完成」可以一次勾完或取消当天全部任务，「清空已完成」会把做完的任务收进任务日志。',
      '顶部导航栏的「每周循环 / 长期任务 / 定时闹钟」可以切换到其他计划页面，各页面彼此独立。'
    ]
  },
  weekly:{
    title:'每周循环 · 使用指引',
    paragraphs:[
      '每周都要做的事可以在这里设成固定规则，比如每周一、周三开会。填好内容、时间和星期，点「添加规则」，再点「保存规则」就会生效。',
      '到了对应的星期，程序会自动把任务加进当天，同一条规则同一天只生成一次；表格里的「启用」可以随时暂停或恢复某条规则。',
      '想临时补生成某一天，选好日期点「生成到选中日期」即可；点「查看当日任务」能直接去看生成结果。'
    ]
  },
  longterm:{
    title:'长期任务 · 使用指引',
    paragraphs:[
      '适合安排一段时间内要分几次做的事，比如复习备考、读书打卡。填好内容、起止日期、要做几次和重要度，点「添加」，再点「保存规则」。',
      '点「排期生成」，程序会挑这段日子里比较空闲的日期自动分配，生成的是全天任务。',
      '勾选「允许加入星期」可以限定只在全周、工作日、周末或指定星期安排；点表格中的一行会把规则填回上方方便修改，改完点「更新选中」，用「删除选中」可以移除规则。'
    ]
  },
  alarms:{
    title:'定时闹钟 · 使用指引',
    paragraphs:[
      '这里可以设置两种提醒：「倒计时」是过多少分钟后响，「每日定时」是每天固定时间响。',
      '选好类型、填好时间，点「添加闹钟」，再点「保存闹钟」就会生效，可以同时添加多条。',
      '表格里勾选「启用」可以临时开关某条闹钟，点「删」可以移除；倒计时响过一次后会自动停用，每日定时会每天重复。',
      '要让闹钟正常响，记得在设置页保持「开启提醒功能」为勾选状态。'
    ]
  },
  ai:{
    title:'AI 识别 · 使用指引',
    paragraphs:[
      '这一页有三个小标签，按需要切换使用：',
      '「课表截图识别」：把课表图片点选、拖进来，或直接按 Ctrl+V 粘贴，程序会自动认出课程并整理成一周课表；认出来后可以下载表格或日历文件，也能一键导入到任务里。首次使用需先在「识别模型配置」里填好 API Key 并保存。',
      '「文段解析」：粘贴一段话，比如「明天下午3点开会」，程序会帮你找出时间和要点，点「创建任务」就能放进指定日期的任务列表。',
      '「关键词配置」：可以设定「考试」这类词对应的重要度，文段里出现这些词时会自动标出重要程度。'
    ]
  },
  log:{
    title:'任务日志 · 使用指引',
    paragraphs:[
      '在任务管理页点「清空已完成」后，被清掉的任务会收进这里，不会直接消失。',
      '表格按归档时间从新到旧列出每条任务原来的日期、内容、起止时间和归档时间，方便回头查找。',
      '这一页只用来查看，不能修改；想继续安排任务，可通过顶部导航栏切换到「提醒」「任务管理」等页面。'
    ]
  }
};

const PageGuide={
  open(){
    const name=location.hash.replace(/^#\/?/,'').split('?')[0];
    const g=PAGE_GUIDES[name];
    if(!g)return; // 设置页等无需指引的页面不弹出
    document.getElementById('pgTitle').textContent=g.title;
    const body=document.getElementById('pgBody');
    body.innerHTML='';
    g.paragraphs.forEach(text=>{const p=document.createElement('p');p.textContent=text;body.appendChild(p)});
    document.getElementById('pageGuideMask').hidden=false;
  },
  close(){document.getElementById('pageGuideMask').hidden=true},
  get active(){return !document.getElementById('pageGuideMask').hidden}
};
// 兼容首次运行向导带的 guide=1 参数
const Guide={start(){PageGuide.open()},stop(){PageGuide.close()},get active(){return PageGuide.active}};

document.getElementById('btnPageGuide').onclick=()=>{PageGuide.active?PageGuide.close():PageGuide.open()};
document.getElementById('pgClose').onclick=()=>PageGuide.close();
document.getElementById('pgOk').onclick=()=>PageGuide.close();
document.getElementById('pageGuideMask').addEventListener('click',e=>{if(e.target.id==='pageGuideMask')PageGuide.close()});
document.addEventListener('keydown',e=>{if(e.key==='Escape'&&PageGuide.active)PageGuide.close()});
window.addEventListener('hashchange',()=>{if(PageGuide.active)PageGuide.close()});
setTimeout(()=>{if(/guide=1/.test(location.hash))PageGuide.open()},300);
