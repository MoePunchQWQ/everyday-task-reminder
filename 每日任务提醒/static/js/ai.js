// ---------- 页面：AI 识别（课表截图识别 + 文段解析 + 关键词配置） ----------
const aiState={config:null,imageDataUrl:null,fileName:'',fileInfo:'',schedule:null,formattedText:'',saved:null,busy:false,subTab:'schedule',importDate:'',usedTextFallback:false};

function aiThisWeekMonday(){
  const d=new Date();const w=isoWeekday(d);d.setDate(d.getDate()-(w-1));
  return d.getFullYear()+'-'+p2(d.getMonth()+1)+'-'+p2(d.getDate());
}
function aiDayName(n){return ['','周一','周二','周三','周四','周五','周六','周日'][Number(n)]||''}
function compressRanges(nums){
  const arr=Array.from(new Set((nums||[]).map(Number).filter(n=>!isNaN(n)&&n>0))).sort((a,b)=>a-b);
  if(!arr.length)return '';
  const parts=[];let s=arr[0],p=arr[0];
  for(let i=1;i<arr.length;i++){if(arr[i]===p+1){p=arr[i];continue}parts.push(s===p?String(s):s+'-'+p);s=p=arr[i]}
  parts.push(s===p?String(s):s+'-'+p);
  return parts.join(',');
}
function aiKeyPlaceholder(sec){
  if(sec.hasKey){
    let extra='';
    if(sec.keySource==='env'&&sec.apiKeyEnv)extra='，来自环境变量 '+sec.apiKeyEnv;
    return '已配置（'+(sec.apiKeyMasked||'')+extra+'），留空保持不变';
  }
  if(sec.isLocal)return '本地接口可留空（服务需要鉴权时再填写）';
  return '未配置：粘贴 API Key'+(sec.apiKeyEnv?'，或设置环境变量 '+sec.apiKeyEnv:'');
}

function aiConfigBoxHtml(cfg){
  const vision=(cfg&&cfg.vision)||{};
  const sch=(cfg&&cfg.schedule)||{};
  const open=(!vision.ready)?' open':'';
  const pts=(sch.periodTimes||[]).map(p=>'第'+esc(p.index)+'节 '+esc(p.start)+'-'+esc(p.end)).join('　');
  return '<details class="cfg-box" id="aiConfigBox"'+open+'>'+
    '<summary>识别模型配置（默认 DeepSeek API + DeepSeek V4.1 Flash · 保存在 %USERPROFILE%\\taskreminder\\ai-config.json）</summary>'+
    '<div class="cfg-body">'+
      '<div class="cfg-grid">'+
        '<div class="cfg-card"><h4>识别模型（DeepSeek V4.1 Flash · 课表截图 → 结构化课表 JSON）</h4>'+
          '<div class="cfg-field"><label>接口地址 Base URL（DeepSeek API / OpenAI 兼容，需支持图片输入）</label><input type="text" id="cfgBase" value="'+esc(vision.baseUrl||'')+'" placeholder="https://api.deepseek.com"></div>'+
          '<div class="cfg-field"><label>模型名称</label><input type="text" id="cfgModel" value="'+esc(vision.model||'')+'" placeholder="deepseek-flash"></div>'+
          '<div class="cfg-field"><label>API Key</label><input type="password" id="cfgKey" autocomplete="new-password" placeholder="'+esc(aiKeyPlaceholder(vision))+'"></div>'+
          '<div class="cfg-field"><label>环境变量名（可选，apiKey 留空时读取）</label><input type="text" id="cfgEnv" value="'+esc(vision.apiKeyEnv||'')+'" placeholder="DEEPSEEK_API_KEY"></div>'+
          '<p class="cfg-tip">默认使用 DeepSeek API + DeepSeek V4.1 Flash（deepseek-flash）：用一个模型同时完成 OCR 与结构化解析，截图识别、字段解析、格式化输出都交给它。也可改用其他 OpenAI 兼容的视觉模型，或本地部署的视觉服务（如 http://127.0.0.1:8085/v1，API Key 可留空）。Base URL 填 https://api.deepseek.com 或完整的 /chat/completions 都可以。</p>'+
        '</div>'+
        '<div class="cfg-card"><h4>课表设置</h4>'+
          '<div class="cfg-field"><label>学期第 1 周周一（可选，用于按周次过滤与导出日历）</label><input type="date" id="cfgTermStart" value="'+esc(sch.termStartDate||'')+'"></div>'+
          '<p class="cfg-tip">留空时：导入任务不按周次过滤课程；导出 ICS 以所选周作为第 1 周。识别到截图中的「第 1 周日期」时优先使用截图信息。</p>'+
          '<h4 style="margin-top:14px">节次时间表（仅截图未给出时间时按节次补齐）</h4>'+
          '<div class="cfg-tip" style="line-height:1.9">'+(pts||'（使用内置默认作息，可在 %USERPROFILE%\\taskreminder\\ai-config.json 的 schedule.periodTimes 修改）')+'</div>'+
        '</div>'+
      '</div>'+
      '<div class="btn-row"><button class="btn primary" id="cfgSave">保存配置</button><button class="btn" id="cfgTest">测试连接</button></div>'+
      '<div id="cfgTestResult" class="cfg-tip"></div>'+
    '</div></details>';
}

// ---------- 课表识别面板 ----------
function aiPreviewHtml(){
  if(!aiState.imageDataUrl){
    return '<div class="dz-title">点击选择、拖拽或 Ctrl+V 粘贴课表截图</div><div class="dz-sub">支持 PNG / JPG / WebP / BMP，自动压缩到长边 1600px 后上传</div>';
  }
  return '<div class="preview-wrap"><img src="'+aiState.imageDataUrl+'" alt="课表截图预览"><div class="preview-meta"><b>'+esc(aiState.fileName||'截图')+'</b><br>'+esc(aiState.fileInfo||'')+'<br><span class="hint" style="margin:0">点击此处可重新选择图片</span></div></div>';
}
function aiUpdatePreviewDom(){
  const drop=$('#aiDrop');if(!drop)return;
  drop.classList.toggle('has-image',!!aiState.imageDataUrl);
  drop.innerHTML=aiPreviewHtml();
}
function aiSetStatus(msg,type){
  const el=$('#aiStatus');if(!el)return;
  if(!msg){el.className='status';el.textContent='';return}
  el.className='status show'+(type?' '+type:'');
  el.textContent=msg;
}
function aiSetBusy(busy){
  aiState.busy=!!busy;
  ['aiRecognizeBtn','aiClearBtn'].forEach(id=>{const b=$('#'+id);if(b)b.disabled=!!busy});
}

function aiCompressImage(file){
  return new Promise((resolve,reject)=>{
    if(!file||!file.type||file.type.indexOf('image/')!==0)return reject(new Error('请选择图片文件（PNG / JPG / WebP / BMP）'));
    if(file.size>15*1024*1024)return reject(new Error('图片过大（超过 15 MB），请压缩后再试'));
    const fr=new FileReader();
    fr.onerror=()=>reject(new Error('读取图片失败'));
    fr.onload=()=>{
      const img=new Image();
      img.onerror=()=>reject(new Error('图片格式无法解析'));
      img.onload=()=>{
        const w0=img.naturalWidth||img.width,h0=img.naturalHeight||img.height;
        if(!w0||!h0)return reject(new Error('图片尺寸无效'));
        const maxSide=1600;
        const scale=Math.min(1,maxSide/Math.max(w0,h0));
        const w=Math.max(1,Math.round(w0*scale)),h=Math.max(1,Math.round(h0*scale));
        const cv=document.createElement('canvas');cv.width=w;cv.height=h;
        const ctx=cv.getContext('2d');
        ctx.fillStyle='#ffffff';ctx.fillRect(0,0,w,h);
        ctx.drawImage(img,0,0,w,h);
        let dataUrl='';
        try{dataUrl=cv.toDataURL('image/jpeg',0.86)}catch(err){return reject(new Error('图片压缩失败'))}
        resolve({dataUrl,width:w,height:h,origKB:Math.round(file.size/1024),outKB:Math.round(dataUrl.length*0.75/1024)});
      };
      img.src=fr.result;
    };
    fr.readAsDataURL(file);
  });
}
async function aiHandleFile(file){
  if(!document.getElementById('aiDrop'))return;
  if(aiState.busy){toast('正在识别中，请稍候');return}
  try{
    const r=await aiCompressImage(file);
    if(!document.getElementById('aiDrop'))return;
    aiState.imageDataUrl=r.dataUrl;
    aiState.fileName=file.name||'剪贴板图片.png';
    aiState.fileInfo='上传尺寸 '+r.width+'×'+r.height+' · '+r.outKB+' KB（原图 '+r.origKB+' KB）';
    aiState.schedule=null;aiState.formattedText='';aiState.saved=null;aiState.usedTextFallback=false;
    aiUpdatePreviewDom();
    aiRenderResult();
    await aiRunRecognize();
  }catch(err){
    aiSetStatus('图片处理失败：'+err.message,'error');
  }
}
// 单模型识别：把截图直接交给具备 OCR/视觉能力的模型，返回结构化课表
async function aiRunRecognize(){
  if(aiState.busy)return;
  if(!aiState.imageDataUrl){toast('请先选择课表截图');return}
  aiSetBusy(true);
  aiSetStatus('正在调用识别模型识别课表截图并解析结构，请稍候…');
  try{
    const r=await api('ai/schedule/recognize','POST',{imageDataUrl:aiState.imageDataUrl});
    aiState.schedule=r.schedule||null;
    aiState.formattedText=r.formattedText||'';
    aiState.saved=r.saved||null;
    aiState.usedTextFallback=!!r.usedTextFallback;
    aiRenderResult();
    const n=(r.schedule&&r.schedule.courses)?r.schedule.courses.length:0;
    const extra=aiState.usedTextFallback?'（模型先输出文字，已由同一模型二次解析为课表）':'';
    aiSetStatus('识别完成：共 '+n+' 条上课安排'+extra+(aiState.saved?'，已保存到 '+aiState.saved.json:'')+'。','ok');
  }catch(err){
    aiSetStatus('课表识别失败：'+err.message+'\n可展开上方「识别模型配置」检查模型/地址/Key 并点「测试连接」；默认 DeepSeek API + DeepSeek V4.1 Flash（deepseek-flash）可直接使用，其他模型需具备 OCR/视觉能力且能按指令输出 JSON。','error');
  }
  aiSetBusy(false);
}

function aiBuildTimetable(schedule){
  const courses=Array.isArray(schedule.courses)?schedule.courses:[];
  if(!courses.length)return '<div class="hint" style="margin:0 0 10px">（暂无可展示的课程）</div>';
  const have=new Set(courses.map(c=>Number(c.dayOfWeek)).filter(d=>d>=1&&d<=7));
  const days=[1,2,3,4,5];if(have.has(6))days.push(6);if(have.has(7))days.push(7);
  const rowsMap=new Map();
  courses.forEach(c=>{
    const secs=Array.isArray(c.sections)?c.sections.map(Number).filter(n=>!isNaN(n)&&n>0):[];
    const sMin=secs.length?Math.min.apply(null,secs):null,sMax=secs.length?Math.max.apply(null,secs):null;
    const hasTime=!!(c.startTime||c.endTime);
    const key=hasTime?('t'+(c.startTime||'')+'-'+(c.endTime||'')):('s'+(sMin===null?'x':sMin+'-'+sMax));
    let row=rowsMap.get(key);
    if(!row){row={key,sMin:sMin===null?999:sMin,sMax:sMax===null?0:sMax,start:c.startTime||'',end:c.endTime||'',cells:{}};rowsMap.set(key,row)}
    if(sMin!==null&&sMin<row.sMin)row.sMin=sMin;
    if(sMax!==null&&sMax>row.sMax)row.sMax=sMax;
    if(c.startTime&&(!row.start||c.startTime<row.start))row.start=c.startTime;
    if(c.endTime&&(!row.end||c.endTime>row.end))row.end=c.endTime;
    if(!row.cells[c.dayOfWeek])row.cells[c.dayOfWeek]=[];
    row.cells[c.dayOfWeek].push(c);
  });
  const rows=Array.from(rowsMap.values()).sort((a,b)=>{
    const sa=a.start||'99:99',sb=b.start||'99:99';
    if(sa!==sb)return sa<sb?-1:1;
    if(a.sMin!==b.sMin)return a.sMin-b.sMin;
    return String(a.end||'').localeCompare(String(b.end||''));
  });
  const colorMap=new Map();
  function colorOf(name){if(!colorMap.has(name))colorMap.set(name,colorMap.size%6+1);return colorMap.get(name)}
  let html='<div class="timetable-wrap"><table class="timetable"><thead><tr><th>节次 / 时间</th>'+days.map(d=>'<th>'+aiDayName(d)+'</th>').join('')+'</tr></thead><tbody>';
  rows.forEach(row=>{
    const secLabel=(row.sMin>0&&row.sMin<999)?('第'+row.sMin+(row.sMax&&row.sMax!==row.sMin?'-'+row.sMax:'')+'节'):'';
    const timeLabel=(row.start||row.end)?esc(row.start)+'<br>'+esc(row.end):'';
    html+='<tr><td class="slot-cell">'+(secLabel?'<b>'+esc(secLabel)+'</b>':'')+timeLabel+'</td>';
    days.forEach(d=>{
      const list=row.cells[d]||[];
      html+='<td class="day-cell">'+list.map(c=>{
        const meta=[];
        if(c.location)meta.push('@'+c.location);
        if(c.teacher)meta.push(c.teacher);
        if(c.weekText)meta.push(c.weekText);
        return '<div class="course-card c'+colorOf(c.name)+'"><div class="cc-name">'+esc(c.name)+'</div>'+meta.map(m=>'<div class="cc-meta">'+esc(m)+'</div>').join('')+'</div>';
      }).join('')+'</td>';
    });
    html+='</tr>';
  });
  html+='</tbody></table></div>';
  return html;
}
function aiBuildCourseTable(courses){
  if(!courses.length)return '';
  let html='<div class="course-table-wrap"><table class="course-table"><thead><tr><th>星期</th><th>节次</th><th>时间</th><th>课程</th><th>教师</th><th>地点</th><th>周次</th></tr></thead><tbody>';
  courses.forEach(c=>{
    const secs=Array.isArray(c.sections)&&c.sections.length?compressRanges(c.sections)+'节':'—';
    const time=(c.startTime||c.endTime)?(esc(c.startTime)+'-'+esc(c.endTime)):'—';
    html+='<tr><td>'+esc(aiDayName(c.dayOfWeek))+'</td><td>'+esc(secs)+'</td><td>'+time+'</td><td>'+esc(c.name)+'</td><td>'+esc(c.teacher||'—')+'</td><td>'+esc(c.location||'—')+'</td><td>'+esc(c.weekText||'—')+'</td></tr>';
  });
  html+='</tbody></table></div>';
  return html;
}
function aiCsvField(v){
  const s=String(v==null?'':v);
  return /[",\r\n]/.test(s)?'"'+s.replace(/"/g,'""')+'"':s;
}
function aiBuildCsv(schedule){
  const lines=['星期,节次,开始时间,结束时间,课程名称,教师,地点,周次,原始文字'];
  ((schedule&&schedule.courses)||[]).forEach(c=>{
    const secs=Array.isArray(c.sections)&&c.sections.length?compressRanges(c.sections)+'节':'';
    lines.push([aiDayName(c.dayOfWeek),secs,c.startTime||'',c.endTime||'',c.name||'',c.teacher||'',c.location||'',c.weekText||'',c.raw||''].map(aiCsvField).join(','));
  });
  return lines.join('\r\n')+'\r\n';
}
function aiBuildMd(schedule){
  const courses=(schedule&&schedule.courses)||[];
  let md='# '+((schedule&&schedule.title)||'课程表')+'\n\n';
  md+='- 上课安排：'+courses.length+' 条\n';
  if(schedule&&schedule.termStartDate)md+='- 学期第 1 周周一：'+schedule.termStartDate+'\n';
  md+='- 生成时间：'+new Date().toLocaleString('zh-CN')+'\n\n';
  md+='| 星期 | 节次 | 时间 | 课程 | 教师 | 地点 | 周次 |\n| --- | --- | --- | --- | --- | --- | --- |\n';
  courses.forEach(c=>{
    const cells=[aiDayName(c.dayOfWeek),(Array.isArray(c.sections)&&c.sections.length?compressRanges(c.sections)+'节':''),((c.startTime||'')+'-'+(c.endTime||'')),c.name||'',c.teacher||'',c.location||'',c.weekText||''].map(x=>String(x).replace(/\|/g,'\\|').replace(/\r?\n/g,' '));
    md+='| '+cells.join(' | ')+' |\n';
  });
  const warns=(schedule&&schedule.warnings)||[];
  if(warns.length){md+='\n> 提示：\n';warns.forEach(w=>{md+='> - '+w+'\n'})}
  return md;
}
function aiBuildIcs(schedule,week1){
  function escIcs(t){return String(t==null?'':t).replace(/\\/g,'\\\\').replace(/;/g,'\\;').replace(/,/g,'\\,').replace(/\r?\n/g,'\\n')}
  function mondayOf(dateStr){
    let d=new Date((dateStr||today())+'T00:00:00');
    if(isNaN(d.getTime()))d=new Date(today()+'T00:00:00');
    const w=isoWeekday(d);d.setDate(d.getDate()-(w-1));return d;
  }
  const w1=mondayOf(week1||(schedule&&schedule.termStartDate)||today());
  const stamp=new Date().toISOString().replace(/[-:]/g,'').replace(/\.\d{3}Z$/,'Z');
  const lines=['BEGIN:VCALENDAR','VERSION:2.0','PRODID:-//Daily Task Reminder//Course Schedule//CN','CALSCALE:GREGORIAN','METHOD:PUBLISH','X-WR-CALNAME:'+escIcs((schedule&&schedule.title)||'课程表'),'X-WR-TIMEZONE:Asia/Shanghai','BEGIN:VTIMEZONE','TZID:Asia/Shanghai','BEGIN:STANDARD','DTSTART:19700101T000000','TZOFFSETFROM:+0800','TZOFFSETTO:+0800','TZNAME:CST','END:STANDARD','END:VTIMEZONE'];
  let count=0;
  ((schedule&&schedule.courses)||[]).forEach(c=>{
    const tm=/^(\d{2}):(\d{2})$/.exec(c.startTime||'');const te=/^(\d{2}):(\d{2})$/.exec(c.endTime||'');
    if(!tm||!te)return;
    const weeks=(Array.isArray(c.weeks)&&c.weeks.length)?c.weeks:[1];
    weeks.forEach(wk=>{
      if(count>=4000)return;
      if(wk<1||wk>30)return;
      const d=new Date(w1.getTime());d.setDate(d.getDate()+(wk-1)*7+(Number(c.dayOfWeek)-1));
      const ds=d.getFullYear()+p2(d.getMonth()+1)+p2(d.getDate());
      const desc=[];
      if(c.teacher)desc.push('教师：'+c.teacher);
      if(c.weekText)desc.push('周次：'+c.weekText);
      if(Array.isArray(c.sections)&&c.sections.length)desc.push('节次：'+compressRanges(c.sections)+'节');
      lines.push('BEGIN:VEVENT','UID:'+Math.random().toString(36).slice(2)+Date.now().toString(36)+'@daily-task-reminder','DTSTAMP:'+stamp,
        'DTSTART;TZID=Asia/Shanghai:'+ds+'T'+tm[1]+tm[2]+'00','DTEND;TZID=Asia/Shanghai:'+ds+'T'+te[1]+te[2]+'00','SUMMARY:'+escIcs(c.name));
      if(c.location)lines.push('LOCATION:'+escIcs(c.location));
      if(desc.length)lines.push('DESCRIPTION:'+escIcs(desc.join('\n')));
      lines.push('END:VEVENT');count++;
    });
  });
  lines.push('END:VCALENDAR');
  return lines.join('\r\n')+'\r\n';
}

function aiRenderResult(){
  const box=$('#aiResult');if(!box)return;
  const s=aiState.schedule;
  if(!s){
    box.innerHTML='<div class="hint" style="margin:14px 0 0;background:#FAFBFC;border:1px solid var(--line);border-radius:8px;padding:12px;min-height:54px">解析结果将显示在这里：课表网格、课程清单、导出文件与导入本周任务。</div>';
    return;
  }
  const courses=Array.isArray(s.courses)?s.courses:[];
  const warns=Array.isArray(s.warnings)?s.warnings:[];
  let html='<div class="result-box">';
  html+='<div class="result-head"><span class="result-title">'+esc(s.title||'课程表')+'</span><span class="badge">'+courses.length+' 条上课安排</span>'+(s.termStartDate?'<span class="badge all-day">第 1 周周一 '+esc(s.termStartDate)+'</span>':'')+(aiState.usedTextFallback?'<span class="badge all-day">模型先输出文字，已二次解析</span>':'')+'</div>';
  if(warns.length)html+='<div class="warn-box"><b>提示</b><ul>'+warns.map(w=>'<li>'+esc(w)+'</li>').join('')+'</ul></div>';
  html+=aiBuildTimetable(s);
  html+=aiBuildCourseTable(courses);
  html+='<div class="import-box"><div class="row"><label>导入到哪一周</label><input type="date" id="aiImportWeek" value="'+esc(aiState.importDate||aiThisWeekMonday())+'">'+
    '<button class="btn primary" id="aiImportBtn">导入该周任务</button><span class="hint" id="aiImportMsg" style="margin:0">按所选日期所在自然周（周一至周日）写入任务；同一课程已存在时自动跳过。</span></div></div>';
  html+='<div class="result-actions">'+
    '<button class="btn sm" id="aiDlJson">下载 JSON</button>'+
    '<button class="btn sm" id="aiDlCsv">下载 CSV</button>'+
    '<button class="btn sm" id="aiDlIcs">下载 ICS 日历</button>'+
    '<button class="btn sm" id="aiCopyMd">复制 Markdown</button>'+
    '</div>';
  if(aiState.saved){
    html+='<div class="saved-paths">已保存：'+esc(aiState.saved.json||'')+' · '+esc(aiState.saved.md||'')+' · '+esc(aiState.saved.ics||'')+'</div>';
  }
  html+='</div>';
  box.innerHTML=html;

  const weekInput=$('#aiImportWeek');
  if(weekInput)weekInput.onchange=()=>{aiState.importDate=weekInput.value};
  const importBtn=$('#aiImportBtn');
  if(importBtn)importBtn.onclick=async()=>{
    const weekStart=(weekInput&&weekInput.value)||aiThisWeekMonday();
    aiState.importDate=weekStart;
    const old=importBtn.textContent;importBtn.disabled=true;importBtn.textContent='导入中…';
    try{
      const res=await api('ai/schedule/import','POST',{schedule:s,weekStart});
      resetCache('tasks');
      const weekInfo=res.weekNo>0?('学期第 '+res.weekNo+' 周'):'未设置学期起始日，按全部周次导入';
      const msgEl=$('#aiImportMsg');
      if(msgEl)msgEl.innerHTML='<span class="msg-ok">已新增 '+res.created+' 条；已存在跳过 '+res.skippedExisting+' 条；周次不符过滤 '+res.filteredByWeek+' 条（'+esc(res.weekStart)+' 这一周，'+esc(weekInfo)+'）</span>';
      toast('已导入 '+res.created+' 条任务到 '+res.weekStart+' 这一周');
    }catch(err){
      const msgEl=$('#aiImportMsg');
      if(msgEl)msgEl.innerHTML='<span class="msg-err">导入失败：'+esc(err.message)+'</span>';
      toast('导入失败：'+err.message);
    }finally{importBtn.disabled=false;importBtn.textContent=old}
  };
  const base='课表-'+(s.termStartDate||today());
  const bJson=$('#aiDlJson');if(bJson)bJson.onclick=()=>{downloadText(base+'.json',JSON.stringify(s,null,2),'application/json;charset=utf-8');toast('已下载 JSON')};
  const bCsv=$('#aiDlCsv');if(bCsv)bCsv.onclick=()=>{downloadText(base+'.csv','\uFEFF'+aiBuildCsv(s),'text/csv;charset=utf-8');toast('已下载 CSV')};
  const bIcs=$('#aiDlIcs');if(bIcs)bIcs.onclick=()=>{const w1=(weekInput&&weekInput.value)||s.termStartDate||aiThisWeekMonday();downloadText(base+'.ics',aiBuildIcs(s,w1),'text/calendar;charset=utf-8');toast('已下载 ICS 日历')};
  const bMd=$('#aiCopyMd');if(bMd)bMd.onclick=()=>{copyText(aiBuildMd(s)).then(()=>toast('Markdown 已复制')).catch(err=>toast('复制失败：'+err.message))};
}

function aiBindConfig(){
  const saveBtn=$('#cfgSave');
  if(saveBtn)saveBtn.onclick=async()=>{
    const payload={
      vision:{baseUrl:$('#cfgBase').value.trim(),model:$('#cfgModel').value.trim(),apiKeyEnv:$('#cfgEnv').value.trim()},
      schedule:{termStartDate:$('#cfgTermStart').value}
    };
    const key=$('#cfgKey').value.trim();if(key)payload.vision.apiKey=key;
    const old=saveBtn.textContent;saveBtn.disabled=true;saveBtn.textContent='保存中…';
    try{
      const r=await api('ai/config','POST',payload);
      aiState.config=r.config;
      toast('配置已保存');
      await renderAi(new URLSearchParams('tab=schedule'));
    }catch(err){
      const box=$('#cfgTestResult');if(box)box.innerHTML='<span class="msg-err">保存失败：'+esc(err.message)+'</span>';
      toast('保存失败：'+err.message);
      saveBtn.disabled=false;saveBtn.textContent=old;
    }
  };
  const testBtn=$('#cfgTest');
  if(testBtn)testBtn.onclick=async()=>{
    const box=$('#cfgTestResult');
    const old=testBtn.textContent;testBtn.disabled=true;testBtn.textContent='测试中…';
    if(box)box.innerHTML='正在按当前表单内容测试识别模型（可能需要数秒）…';
    try{
      // 把当前表单值作为临时覆盖一起提交：未点「保存配置」也能测到正在填的地址/模型/Key
      const payload={vision:{baseUrl:$('#cfgBase').value.trim(),model:$('#cfgModel').value.trim(),apiKeyEnv:$('#cfgEnv').value.trim()}};
      const key=$('#cfgKey').value.trim();if(key)payload.vision.apiKey=key;
      const r=await api('ai/test','POST',payload);
      if(box)box.innerHTML='<div style="margin-top:8px;line-height:1.8"><div class="'+(r.ok?'msg-ok':'msg-err')+'">'+esc(r.message)+'</div>'+(r.ok?'<div class="cfg-tip">测试使用的是当前表单内容（尚未保存）。确认无误后请点「保存配置」，否则识别时仍会使用旧配置。</div>':'')+'</div>';
      toast(r.ok?'连接测试通过':'连接测试未通过');
    }catch(err){
      if(box)box.innerHTML='<span class="msg-err">测试失败：'+esc(err.message)+'</span>';
    }finally{testBtn.disabled=false;testBtn.textContent=old}
  };
}

function aiRenderSchedulePanel(){
  const cfg=aiState.config;
  const vision=(cfg&&cfg.vision)||{hasKey:false,isLocal:false,ready:false,model:''};
  const ready=vision.ready!==undefined?vision.ready:(vision.hasKey||vision.isLocal);
  const cls=ready?'ok':'warn';
  let st;
  if(vision.hasKey)st='已配置 Key'+(vision.keySource==='env'?'（环境变量 '+esc(vision.apiKeyEnv||'')+'）':'');
  else if(vision.isLocal)st='本地接口 · 无需 Key';
  else st='未配置 Key'+(vision.apiKeyEnv?'（可设环境变量 '+esc(vision.apiKeyEnv)+'）':'');
  $('#aiPanel').innerHTML=
    aiConfigBoxHtml(cfg)+
    '<div class="ai-status"><span class="chip '+cls+'">识别模型：'+esc(vision.model||'未设置模型')+' · '+st+'</span><span class="chip">单模型完成 OCR + 结构化解析</span><span class="chip">图片仅在本机与该 API 之间传输</span></div>'+
    '<p class="hint" style="margin-top:0">上传课表截图后，直接由识别模型（默认 DeepSeek V4.1 Flash）识别文字并解析为结构化课表，随后格式化输出；可下载 JSON / CSV / ICS / Markdown 或导入任务。</p>'+
    '<div class="dropzone" id="aiDrop" tabindex="0" role="button" aria-label="选择课表截图"></div>'+
    '<input type="file" id="aiFile" accept="image/*" hidden>'+
    '<div class="btn-row">'+
      '<button class="btn primary" id="aiRecognizeBtn">重新识别截图</button>'+
      '<button class="btn" id="aiClearBtn">清空</button>'+
    '</div>'+
    '<div id="aiStatus" class="status"></div>'+
    '<div id="aiResult"></div>';

  aiBindConfig();
  aiUpdatePreviewDom();
  const drop=$('#aiDrop'),fileInput=$('#aiFile');
  if(drop&&fileInput){
    drop.onclick=()=>{if(!aiState.busy)fileInput.click()};
    drop.onkeydown=e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();if(!aiState.busy)fileInput.click()}};
    fileInput.onchange=e=>{const f=e.target.files&&e.target.files[0];if(f)aiHandleFile(f);e.target.value=''};
    drop.ondragover=e=>{e.preventDefault();drop.classList.add('dragging')};
    drop.ondragleave=()=>drop.classList.remove('dragging');
    drop.ondrop=e=>{e.preventDefault();drop.classList.remove('dragging');const f=e.dataTransfer&&e.dataTransfer.files&&e.dataTransfer.files[0];if(f)aiHandleFile(f)};
  }
  const recBtn=$('#aiRecognizeBtn');if(recBtn)recBtn.onclick=()=>{if(!aiState.imageDataUrl){toast('还没有截图，请先选择图片');return}aiRunRecognize()};
  const clearBtn=$('#aiClearBtn');if(clearBtn)clearBtn.onclick=()=>{
    if(aiState.busy)return;
    aiState.imageDataUrl=null;aiState.fileName='';aiState.fileInfo='';aiState.schedule=null;aiState.formattedText='';aiState.saved=null;aiState.usedTextFallback=false;
    aiUpdatePreviewDom();
    aiRenderResult();
    aiSetStatus('');
  };
  aiRenderResult();
  if(aiState.busy)aiSetBusy(true);
}

// ---------- 文段解析（本地规则，保留原功能） ----------
function aiRenderTextPanel(){
  $('#aiPanel').innerHTML=
    '<p class="hint" style="margin-top:0">解析一段文字，自动提取摘要、关键词与时间信息并创建任务。命中配置关键词时按绑定重要度，未命中则为「一般」。</p>'+
    '<textarea id="aiText" rows="7" placeholder="例如：明天下午3点到4点开项目会议，准备汇报材料，周五前完成考试复习"></textarea>'+
    '<div class="form-line" style="margin-top:12px"><label>目标日期（识别不到时）</label><input type="date" id="aiDate" value="'+today()+'">'+
      '<button class="btn primary" id="aiParse">解析文段</button><button class="btn" id="aiCreate">创建任务</button></div>'+
    '<div id="aiPreview" class="hint" style="background:#FAFBFC;border:1px solid var(--line);border-radius:8px;padding:12px;min-height:90px">解析结果将显示在这里。</div>'+
    '<p class="hint">此模块使用本地规则解析、不联网；课表截图识别请切换到「课表截图识别」。</p>';
  let result=null,parsedText='',parsedDate='';
  async function aiRunParse(){
    const text=$('#aiText').value, date=$('#aiDate').value;
    result=await api('ai/parse','POST',{text,date});
    parsedText=text;parsedDate=date;
    $('#aiPreview').innerHTML='<b>摘要：</b>'+esc(result.summary)+'<br><b>关键词：</b>'+esc((result.keywords||[]).join('、')||'（未命中）')+
      '<br><b>时间：</b>'+esc(result.date||'—')+' '+esc(result.start||'')+' - '+esc(result.end||'')+
      '<br><b>重要度：</b>'+esc(result.importance)+(result.c===0.5?'　<span class="badge">默认「一般」</span>':'');
    return result;
  }
  $('#aiParse').onclick=async()=>{
    try{await aiRunParse()}catch(err){toast('解析失败：'+err.message)}
  };
  $('#aiCreate').onclick=async()=>{
    try{
      const text=$('#aiText').value;
      if(!text.trim()){toast('请先填写要解析的文字');return}
      // 文字或目标日期改动后重新解析，避免用上一次的过期结果创建任务
      if(!result||text!==parsedText||$('#aiDate').value!==parsedDate)await aiRunParse();
      const target=result.date||$('#aiDate').value||today();
      const content=result.summary||text.trim().slice(0,60);
      if(!content){toast('解析结果为空，无法创建任务');return}
      await loadTasks();
      const day=getDay(target);
      day.tasks.push({content,start:result.start||'',end:result.end||'',
        done:false,allDay:false,importance:result.importance,c:result.c,sourceType:'ai'});
      await saveTasks();resetCache('tasks');
      toast('已创建任务到 '+target);
    }catch(err){toast('创建失败：'+err.message)}
  };
}

// ---------- 关键词配置 ----------
function aiRenderKwPanel(){
  $('#aiPanel').innerHTML=
    '<fieldset style="margin-top:0"><legend>自定义关键词 → 重要度</legend>'+
      '<p class="hint" style="margin:0 0 10px">文段解析命中关键词时按绑定重要度；配置保存在 %USERPROFILE%\\taskreminder\\recurring.json，桌面版与 HTML 版共用。</p>'+
      '<div class="form-line"><input type="text" id="kwText" placeholder="关键词，如：考试"><select id="kwImportance">'+importanceOptions()+'</select>'+
        '<button class="btn sm" id="kwAdd">添加</button><button class="btn sm danger" id="kwDel">删除选中</button>'+
        '<button class="btn sm primary" id="kwSave">保存关键词</button></div>'+
      '<table id="kwTable"><thead><tr><th>关键词</th><th>重要度</th></tr></thead><tbody></tbody></table>'+
      '<p class="hint">点选表格行后可「删除选中」；修改后点「保存关键词」写入。</p></fieldset>';
  function renderKw(){
    const list=(state.recurring&&state.recurring.aiKeywords)||[];
    const tb=$('#kwTable tbody');
    tb.innerHTML=list.length?list.map((k,i)=>{
      return '<tr data-i="'+i+'"><td>'+esc(k.keyword)+'</td><td><span class="badge '+impBadgeClass(k.importance||'一般')+'">'+esc(k.importance||'一般')+'</span></td></tr>';
    }).join(''):'<tr><td colspan="2" class="empty">（暂无关键词）</td></tr>';
    $$('#kwTable tbody tr',tb).forEach(tr=>tr.onclick=()=>{
      $$('#kwTable tbody tr',tb).forEach(x=>x.classList.remove('sel-row'));tr.classList.add('sel-row');
    });
  }
  renderKw();
  $('#kwAdd').onclick=()=>{
    const kw=$('#kwText').value.trim();
    if(!kw){toast('请填写关键词');return}
    if(!state.recurring)state.recurring={schemaVersion:2,weekly:[],longTerm:[],aiKeywords:[],materialized:{weekly:[],longTerm:[]}};
    if(!Array.isArray(state.recurring.aiKeywords))state.recurring.aiKeywords=[];
    const importance=$('#kwImportance').value;
    state.recurring.aiKeywords.push({keyword:kw,importance,c:impCoef(importance)});
    $('#kwText').value='';renderKw();toast('已添加（保存后生效）');
  };
  $('#kwDel').onclick=()=>{
    const sel=$$('#kwTable tbody tr.sel-row');
    if(!sel.length){toast('请先点选关键词行');return}
    if(!state.recurring||!Array.isArray(state.recurring.aiKeywords))return;
    const all=$$('#kwTable tbody tr');
    sel.map(tr=>all.indexOf(tr)).sort((x,y)=>y-x).forEach(i=>state.recurring.aiKeywords.splice(i,1));
    renderKw();toast('已删除（保存后生效）');
  };
  $('#kwSave').onclick=async()=>{
    try{
      if(!state.recurring){toast('规则尚未加载，请稍后重试');return}
      await api('recurring','POST',state.recurring);
      // 保留内存中的规则，避免清空缓存后继续添加/保存把 recurring.json 覆盖为 null 或丢失其余规则
      toast('关键词已保存');
    }catch(err){toast('保存失败：'+err.message)}
  };
}

async function renderAi(p){
  const tab=(p&&p.get&&p.get('tab'))||aiState.subTab||'schedule';
  aiState.subTab=tab;
  await Promise.all([loadRecurring(),loadSettings()]);
  try{aiState.config=await api('ai/config')}catch(err){if(!aiState.config)aiState.config=null}
  const tabs=[['schedule','课表截图识别'],['text','文段解析'],['kw','关键词配置']];
  $('#view').innerHTML='<div class="card">'+
    '<div class="hd">AI 识别</div>'+
    '<div class="subtabs">'+tabs.map(t=>'<button class="subtab'+(t[0]===tab?' active':'')+'" data-ai-tab="'+t[0]+'">'+t[1]+'</button>').join('')+'</div>'+
    '<div class="bd" id="aiPanel"></div>'+
    '<div class="ft"><span class="nav-note">默认 DeepSeek API + DeepSeek V4.1 Flash（deepseek-flash）· 配置保存在 %USERPROFILE%\\taskreminder\\ai-config.json</span></div></div>';
  $$('.subtab').forEach(b=>b.onclick=()=>{
    if(aiState.busy){toast('识别进行中，请稍候');return}
    location.hash='#/ai?tab='+b.dataset.aiTab;
  });
  if(tab==='text')aiRenderTextPanel();
  else if(tab==='kw')aiRenderKwPanel();
  else aiRenderSchedulePanel();
}

// 粘贴截图：仅在课表识别面板存在时生效（全局只注册一次）
document.addEventListener('paste',function(e){
  if(!document.getElementById('aiDrop'))return;
  const items=(e.clipboardData&&e.clipboardData.items)||[];
  for(let i=0;i<items.length;i++){
    const it=items[i];
    if(it.type&&it.type.indexOf('image/')===0){
      const f=it.getAsFile();
      if(f){e.preventDefault();aiHandleFile(f);return}
    }
  }
});
