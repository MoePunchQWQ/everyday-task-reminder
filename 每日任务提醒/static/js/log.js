// ---------- 页面四：任务日志 ----------
async function renderLog(){
  await loadLog();
  const entries=state.log.entries||[];
  const rows=entries.length?entries.slice().reverse().map(e=>'<tr><td>'+esc(e.originalDate)+'</td><td>'+esc(e.content)+'</td><td>'+esc(e.start)+'</td><td>'+esc(e.end)+'</td><td>'+esc(e.archivedAt)+'</td></tr>').join(''):'<tr><td colspan="5" class="empty">（暂无归档任务）</td></tr>';
  $('#view').innerHTML='<div class="card"><div class="hd">任务日志（已清空的任务）</div><div class="bd">'+
    '<table><thead><tr><th>原日期</th><th>内容</th><th>开始时间</th><th>结束时间</th><th>归档时间</th></tr></thead><tbody>'+rows+'</tbody></table>'+
    '</div><div class="ft"><a class="btn" href="#/tasks">返回任务</a><a class="btn" href="#/settings">设置</a><a class="btn" href="#/reminder">返回提醒</a></div></div>';
}
