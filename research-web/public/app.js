'use strict';
const $ = s => document.querySelector(s);
let csrf='', records=[], current=null, user=null;
function message(text) { $('#message').textContent=text; $('#message').hidden=!text; }
async function api(op, options={}) {
  const response=await fetch('/index.php?op='+op,{...options,headers:{...options.headers,'X-CSRF-Token':csrf}});
  const data=await response.json();
  if(!response.ok) throw new Error(data.error||'請求失敗');
  return data;
}
async function busy(form,work) { const buttons=form.querySelectorAll('button'); buttons.forEach(b=>b.disabled=true);try{await work();}catch(e){message(e.message);}finally{buttons.forEach(b=>b.disabled=false);} }
function options(select,values) { select.add(new Option('請選擇','')); Object.entries(values).forEach(([k,v])=>{if(select.name==='activity'&&['drinking','eating'].includes(k))return;select.add(new Option(v,k));}); }
function activityFields() {
  const f=$('#annotationForm').elements,other=f.activity.value==='other';
  $('#otherField').hidden=!other; f.activity_description.required=other;
  $('#countField').hidden=f.activity.value!=='simulated_straw';
  f.notes.required=f.quality.value==='nonconforming';
}
async function refresh() {
  records=(await api('list')).records; $('#total').textContent='('+records.length+')'; $('#records').replaceChildren();
  if(!records.length) $('#records').textContent='尚無已上傳的錄製。App 上傳成功後，重新整理即可查看。';
  for(const r of records) {
    const b=document.createElement('button'); b.type='button'; b.className='record'+(r.id===current?' active':'');
    const title=document.createElement('strong');title.textContent=(r.participant_id||r.annotation.participant_id||'待標注')+' · '+(window.activities[r.annotation.activity]||'未設定活動');
    const sub=document.createElement('small');sub.textContent=new Date(r.summary.start_unix_s*1000).toLocaleString()+' · '+r.summary.sample_count+' samples';
    b.append(title,sub);b.onclick=()=>openRecord(r.id).catch(e=>message(e.message));$('#records').append(b);
  }
}
async function openRecord(id) {
  current=id; const r=records.find(r=>r.id===id); $('#detail').hidden=false;$('#sessionId').textContent=id;
  $('#recordTitle').textContent=r.annotation.annotation_confirmed?'已確認的研究錄製':'待標注的錄製';
  $('#summary').replaceChildren();
  const s=r.summary; $('#researchTools').hidden=user?.role!=='admin'; $('#recordSource').textContent='来源：'+({user_report:'使用者自行記錄',simulation:'模擬',unknown:'待研究者確認'}[r.source]||'待研究者確認')+' · collection '+(r.collection_id||r.id); $('#linkForm').hidden=r.account_id!==null;
  for(const [label,value] of [['樣本數',s.sample_count],['實測取樣率',s.sampling_hz===null?'—':s.sampling_hz.toFixed(2)+' Hz'],['錄製時間',(s.end_unix_s-s.start_unix_s).toFixed(2)+' s'],['序號缺口',s.sequence_gaps]]) {
    const el=document.createElement('div');el.className='stat';const strong=document.createElement('strong');strong.textContent=value;el.append(strong,document.createTextNode(label));$('#summary').append(el);
  }
  const f=$('#annotationForm');f.reset();
  for(const [key,value] of Object.entries(r.annotation)) if(f.elements[key]) {
    if(key==='annotation_confirmed') f.elements[key].checked=value===true;else f.elements[key].value=value===null?'':value;
  }
  const owned=r.account_id!==null && r.account_id!==undefined;
  f.elements.participant_id.readOnly=owned;
  if(owned) f.elements.participant_id.value=r.participant_id||r.context?.participant_id||r.annotation.participant_id||'';
  for(const key of ['dominant_hand','wearing_wrist']) if(!f.elements[key].value && r.context?.[key]) f.elements[key].value=r.context[key];
  $('#rawDownload').href='/index.php?op=raw-csv&id='+id;
  $('#deleteRecord').hidden=user?.role!=='admin';
  $('#csvPreview').open=false;$('#csvPreview').dataset.loaded='';$('#csvHead').replaceChildren();$('#csvRows').replaceChildren();$('#csvPreviewStatus').textContent='';
  activityFields();$('#download').hidden=!r.annotation.annotation_confirmed;$('#download').href='/index.php?op=download&id='+id;
  document.querySelectorAll('.record').forEach((b,i)=>b.classList.toggle('active',records[i].id===id));
  draw($('#acc'),[],1);draw($('#gyr'),[],4);
  const data=await api('samples&id='+id);
  if(current!==id)return;
  window.chartData=data.points; const intervals=await api('intervals&id='+id); $('#intervals').replaceChildren(); for(const i of intervals.intervals){const p=document.createElement('p');p.textContent=i.start+' — '+i.end+' · '+(window.activities[i.activity]||i.activity)+' · '+i.source;$('#intervals').append(p);} const intForm=$('#intervalForm');intForm.elements.start.value=s.start_unix_s;intForm.elements.end.value=s.end_unix_s; draw($('#acc'),data.points,1);draw($('#gyr'),data.points,4);
}
function draw(canvas,points,start) {
  const ratio=window.devicePixelRatio||1,w=canvas.clientWidth,h=180; canvas.width=w*ratio;canvas.height=h*ratio;
  const ctx=canvas.getContext('2d');ctx.scale(ratio,ratio);ctx.clearRect(0,0,w,h);
  if(!points.length){ctx.fillStyle='#89766c';ctx.fillText('載入圖表中…',20,40);return;}
  let min=Infinity,max=-Infinity;for(const p of points)for(let j=start;j<start+3;j++){min=Math.min(min,p[j]);max=Math.max(max,p[j]);}
  if(max===min){min-=1;max+=1;}const pad=(max-min)*.08;min-=pad;max+=pad;
  const left=52,right=w-16,top=15,bottom=h-25,duration=points[points.length-1][0]||1;
  ctx.font='11px system-ui';for(let i=0;i<4;i++){const y=top+(bottom-top)*i/3;ctx.strokeStyle='#ece2db';ctx.beginPath();ctx.moveTo(left,y);ctx.lineTo(right,y);ctx.stroke();ctx.fillStyle='#766962';ctx.fillText((max-(max-min)*i/3).toFixed(1),4,y+4);}
  ['#db694d','#459887','#627fd2'].forEach((color,k)=>{ctx.strokeStyle=color;ctx.lineWidth=1.4;ctx.beginPath();points.forEach((p,i)=>{const x=left+p[0]/duration*(right-left),y=bottom-(p[start+k]-min)/(max-min)*(bottom-top);if(i)ctx.lineTo(x,y);else ctx.moveTo(x,y);});ctx.stroke();});
  ctx.fillStyle='#766962';ctx.fillText('0 s',left,h-6);ctx.fillText(duration.toFixed(1)+' s',Math.max(left,right-48),h-6);
}
$('#loginForm').onsubmit=e=>{e.preventDefault();busy(e.target,async()=>{const body=new FormData();body.append('password',$('#password').value);body.append('email',$('#email').value);await api('login',{method:'POST',body});$('#password').value='';await init();message('已登入');});};
$('#uploadForm').onsubmit=e=>{e.preventDefault();busy(e.target,async()=>{const file=$('#raw').files[0];if(!file||file.size>50*1024*1024)throw new Error('請選擇 50 MB 以內的 CSV');const body=new FormData();body.append('raw',file);body.append('context',JSON.stringify({dominant_hand:$('#dominant').value,wearing_wrist:$('#wrist').value,source:'unknown',mode:'manual'}));const result=await api('upload',{method:'POST',body});await refresh();await openRecord(result.id);message(result.duplicate?'此錄製已存在，保留原有標注。':'上傳成功，請完成標注。');e.target.reset();});};
$('#annotationForm').onsubmit=e=>{e.preventDefault();busy(e.target,async()=>{const f=e.target,values=Object.fromEntries(new FormData(f));values.annotation_confirmed=f.elements.annotation_confirmed.checked;values.simulated_count=values.simulated_count===''?null:values.simulated_count;const id=current;values.version=Number(records.find(r=>r.id===id).version||0);await api('save&id='+id,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(values)});await refresh();await openRecord(id);message('標注已儲存');});};
$('#annotationForm').onchange=activityFields;
$('#logout').onclick=()=>api('logout',{method:'POST'}).then(()=>location.reload()).catch(e=>message(e.message));
window.addEventListener('resize',()=>{if(window.chartData){draw($('#acc'),window.chartData,1);draw($('#gyr'),window.chartData,4);}});
async function init(){const s=await api('status');user=s.user;$('#accountInfo').textContent=user?(user.participant_id+' · '+user.email):'';csrf=s.csrf;window.activities=s.activities;$('#login').hidden=s.authenticated;$('#workspace').hidden=!s.authenticated;$('#logout').hidden=!s.authenticated;if(!$('#annotationForm').elements.activity.options.length){options($('#annotationForm').elements.activity,s.activities);options($('#annotationForm').elements.posture,s.postures);}if(!$('#intervalForm').elements.activity.options.length)options($('#intervalForm').elements.activity,s.activities);$('#accountManagement').hidden=user?.role!=='admin';if(s.authenticated){await refresh();if(user?.role==='admin')await loadAccounts();}}
init().catch(e=>message(e.message));

$('#intervalForm').onsubmit=e=>{e.preventDefault();busy(e.target,async()=>{const a=Object.fromEntries(new FormData(e.target));a.start=Number(a.start);a.end=Number(a.end);a.collection_id=records.find(r=>r.id===current).collection_id||current;await api('interval-save',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(a)});await openRecord(current);message('區間已保存');});};
$('#linkForm').onsubmit=e=>{e.preventDefault();busy(e.target,async()=>{await api('link&id='+current,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(Object.fromEntries(new FormData(e.target)))});await refresh();await openRecord(current);message('已關聯');});};

let accounts=[];
const roles={user:'一般使用者',admin:'管理員'};
function renderAccounts(){
 const query=$('#accountSearch').value.trim().toLowerCase();$('#accounts').replaceChildren();
 for(const a of accounts.filter(a=>[a.email,a.name,a.participant_id].some(v=>String(v||'').toLowerCase().includes(query)))){
  const row=document.createElement('div');row.className='account-row';
  const info=document.createElement('div');const title=document.createElement('strong');title.textContent=a.email;
  const details=document.createElement('p');details.className='muted';details.textContent=(a.name||'未填暱稱')+' · '+(a.participant_id||'待驗證')+' · '+(Number(a.verified)?'已驗證':'未驗證')+' · '+a.recording_count+' 筆錄製';info.append(title,details);
  const form=document.createElement('form');form.className='account-role-form';
  const label=document.createElement('label');label.textContent='角色';const select=document.createElement('select');select.setAttribute('aria-label','帳號角色');
  for(const [value,text] of Object.entries(roles)){const option=new Option(text,value);option.disabled=value!=='user'&&!Number(a.verified);select.add(option);}select.value=a.role;label.append(select);
  const button=document.createElement('button');button.textContent='儲存權限';button.type='submit';button.disabled=String(a.id)===String(user.id);form.append(label,button);
  form.onsubmit=e=>{e.preventDefault();const role=select.value;if(role===a.role)return;if(!confirm('將 '+a.email+' 的角色改為「'+roles[role]+'」？變更後需重新登入。'))return;busy(form,async()=>{await api('account-role',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({id:a.id,role,expected_role:a.role})});await loadAccounts();message('帳號權限已更新');});};
  row.append(info,form);$('#accounts').append(row);
 }
 if(!$('#accounts').children.length)$('#accounts').textContent='沒有符合的帳號';
}
async function loadAccounts(){accounts=(await api('accounts')).accounts;renderAccounts();}
$('#accountSearch').oninput=renderAccounts;
$('#reloadAccounts').onclick=()=>loadAccounts().catch(e=>message(e.message));

$('#csvPreview').ontoggle=async()=>{
 if(!$('#csvPreview').open||!current||$('#csvPreview').dataset.loaded===current)return;
 const id=current;$('#csvPreview').dataset.loaded=id;$('#csvPreviewStatus').textContent='載入中…';
 try {
  const data=await api('csv-preview&id='+id);if(current!==id)return;
  const header=document.createElement('tr');for(const name of data.columns){const cell=document.createElement('th');cell.scope='col';cell.textContent=name;header.append(cell);}$('#csvHead').replaceChildren(header);
  $('#csvRows').replaceChildren();for(const row of data.rows){const tr=document.createElement('tr');for(const value of row){const cell=document.createElement('td');cell.textContent=value;tr.append(cell);}$('#csvRows').append(tr);}
  $('#csvPreviewStatus').textContent='顯示前 '+data.rows.length+' 筆；下載 CSV 可檢查全部樣本。';
 }catch(e){if(current===id){$('#csvPreview').dataset.loaded='';$('#csvPreviewStatus').textContent=e.message;}}
};
$('#deleteRecord').onclick=async()=>{
 const id=current,r=records.find(r=>r.id===id);if(!r)return;
 const description=new Date(r.summary.start_unix_s*1000).toLocaleString()+'\n'+id;
 if(!confirm('刪除這筆錄製？\n'+description+'\n會從網站清單與下載移除；原始資料和標注保留供管理員復原。同一 collection 的其他檔案不受影響。'))return;
 const button=$('#deleteRecord');button.disabled=true;
 try {
  await api('delete&id='+id,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({version:Number(r.version||0)})});
  if(current===id){current=null;$('#detail').hidden=true;$('#csvPreview').open=false;window.chartData=null;}
  await refresh();if(user?.role==='admin')await loadAccounts();message('錄製已刪除；原始資料與標注已保留供復原。');
 }catch(e){message(e.message);}finally{button.disabled=false;}
};
