// Read-only regression check using an admin fixture. Exercises the real PHP identity,
// including migrated files created by the deployment account rather than PHP uploads.
const fs=require('fs'),assert=require('assert');
(async()=>{
 const fixture=JSON.parse(fs.readFileSync(process.env.QA_FIXTURE));
 const endpoint=process.env.QA_ENDPOINT||'https://service.cocotoget.com/index.php';
 async function api(op,token,body){return fetch(endpoint+'?op='+op,{method:body?'POST':'GET',headers:{'X-App-Client':'ios',...(token?{Authorization:'Bearer '+token}:{}),...(body?{'Content-Type':'application/json'}:{})},body:body?JSON.stringify(body):undefined});}
 const login=await api('login',null,fixture.users[3]);assert.equal(login.status,200);
 const session=await login.json();assert.equal(session.user.role,'admin');
 try {
  const response=await api('list',session.token);assert.equal(response.status,200);
  const records=(await response.json()).records;assert(records.length>0,'No recordings available to verify');
  for(const record of records){
   const previewResponse=await api('csv-preview&id='+record.id,session.token);
   assert.equal(previewResponse.status,200,'Preview HTTP status for stored recording');
   const preview=await previewResponse.json();assert.equal(preview.columns.length,10);
   assert.equal(preview.rows.length,Math.min(20,record.summary.sample_count));
   for(const row of preview.rows){assert.equal(row.length,10);assert.equal(row[0],record.id);assert(row.slice(1).every(x=>Number.isFinite(Number(x))));}
  }
  const largest=records.reduce((a,b)=>a.summary.sample_count>b.summary.sample_count?a:b);
  const csv=await api('raw-csv&id='+largest.id,session.token);assert.equal(csv.status,200,'Original CSV HTTP status');
  assert((csv.headers.get('content-type')||'').startsWith('text/csv'));
  const text=await csv.text(),lines=text.trim().split('\n');
  assert.equal(lines[0].trim(),'session_id,sequence,timestamp_unix_s,watch_uptime_s,ax_m_s2,ay_m_s2,az_m_s2,gx_deg_s,gy_deg_s,gz_deg_s');
  assert.equal(lines.length-1,largest.summary.sample_count);assert(lines[1].startsWith(largest.id+','));
  console.log(JSON.stringify({live_previews_checked:records.length,largest_csv_samples:lines.length-1,largest_csv_bytes:Buffer.byteLength(text)}));
 } finally {await api('logout',session.token,{});}
})().catch(e=>{console.error(e.message);process.exit(1);});
