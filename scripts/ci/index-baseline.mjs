import {existsSync, readFileSync, writeFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
const root=fileURLToPath(new URL('../../',import.meta.url));
const read=p=>readFileSync(path.join(root,p),'utf8');
const file=path.join(root,'docs/movinkpad/ipados-baseline-index.json');
const recorded=existsSync(file)?JSON.parse(readFileSync(file,'utf8')).rows:[];
const evidence=new Map(recorded.map(row=>[row.id,row]));
if(evidence.size!==recorded.length)throw new Error('Duplicate baseline ID');
const rows=[];
const add=(id,source,line,documents,difference='')=>{
  const row={id,android:{source,line},documents,ipad:'未实现',golden:[],automatedTests:[],deviceResult:'未验证',status:'pending',difference};
  // 源码定位由生成器维护，阶段证据由实现 PR 维护，重建索引不得清空验收记录。
  const prior=evidence.get(id);
  if(prior)for(const key of ['ipad','golden','automatedTests','deviceResult','status','difference'])row[key]=prior[key];
  if(!['pending','in_progress','automated_passed','verified','excluded'].includes(row.status) || !Array.isArray(row.golden) || !Array.isArray(row.automatedTests))throw new Error(`Invalid evidence for ${id}`);
  rows.push(row);
};
const toolbar='app/src/main/java/com/xnotes/core/tools/ToolbarLayout.kt';
const scoped=read(toolbar).split('private val ToolbarItem.scope:')[1].split('private val pagedDocuments')[0];
const scopes={COMMON:['NOTE','PDF','CANVAS'],PAGED_TOOL:['NOTE','PDF'],PDF_TOOL:['PDF'],ALL_VIEW:['NOTE','PDF','CANVAS'],PAGED_VIEW:['NOTE','PDF'],CANVAS_VIEW:['CANVAS']};
for(const match of scoped.matchAll(/((?:\s*ToolbarItem\.\w+\s*,?)+)\s*-> ToolbarScope\.(\w+)/g)) {
  for(const item of match[1].matchAll(/ToolbarItem\.(\w+)/g)) {
    const line=read(toolbar).slice(0,read(toolbar).lastIndexOf(`ToolbarItem.${item[1]}`)).split('\n').length;
    add(`toolbar.${item[1].toLowerCase()}`,toolbar,line,scopes[match[2]]);
  }
}
const prefs='app/src/main/java/com/xnotes/settings/Preferences.kt';
const lines=read(prefs).split('\n');
for(let i=0;i<lines.length && !lines[i].includes('val defaultPageChoice');i++) {
  const m=lines[i].match(/^    val (\w+):/); if(!m)continue;
  const platform=/penButton|penShortcuts|penDoublePress|volumeKeys|disableFrontBuffering|hideWindowDecoration/.test(m[1]);
  add(`setting.${m[1]}`,prefs,i+1,['APP'],platform?'Android 平台项，按移植约定排除或以系统能力替代，不照搬原始按键/前缓冲设置':'对应 iPad 设置与平台差异逐项验收');
}
// 标签索引用于避免遗漏菜单子项；包含说明文字，不能把条目总数当成功能数量。
for(const file of ['Backstage','CanvasMenus','InsertMenu','PreferencesPane','LayersPanel','AskAi']) {
  const source=`app/src/main/java/com/xnotes/ui/${file}.kt`;
  const seen=new Set();
  read(source).split('\n').forEach((line,index)=>{
    for(const m of line.matchAll(/R\.string\.(\w+)/g)) {
      if(seen.has(m[1]))continue; seen.add(m[1]);
      add(`ui.${file}.${m[1]}`,source,index+1,['SEE_SOURCE'],'静态入口/标签索引，交互分类与平台映射按功能台账核对；非独立功能计数');
    }
  });
}
const result={schema:1,baseline:'ec05b26aca8be69fa0864651a844507685d69361',rows};
const expected=JSON.stringify(result,null,2)+'\n';
if(process.argv.includes('--write'))writeFileSync(file,expected);
else if(readFileSync(file,'utf8').replace(/\r\n/g,'\n')!==expected)throw new Error('Baseline source index changed; review and regenerate explicitly');
console.log(`Indexed ${rows.length} source entries (not a completed-feature count)`);
