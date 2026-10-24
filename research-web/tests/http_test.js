const fs=require('fs'),assert=require('assert'),crypto=require('crypto');
(async()=>{
 const fixture=JSON.parse(fs.readFileSync(process.env.QA_FIXTURE));const endpoint=process.env.QA_ENDPOINT||'https://service.cocotoget.com/index.php';
 async function api(op,token,body){const response=await fetch(endpoint+'?op='+op,{method:body?'POST':'GET',headers:{'X-App-Client':'ios',...(token?{Authorization:'Bearer '+token}:{}),...(body&&!(body instanceof FormData)?{'Content-Type':'application/json'}:{})},body:body?(body instanceof FormData?body:JSON.stringify(body)):undefined});return {status:response.status,data:await response.json()};}
 const sessions=[];for(const u of fixture.users){const r=await api('login',null,u);assert.equal(r.status,200);sessions.push(r.data);}
 const id=crypto.randomUUID().toUpperCase(),header='session_id,sequence,timestamp_unix_s,watch_uptime_s,ax_m_s2,ay_m_s2,az_m_s2,gx_deg_s,gy_deg_s,gz_deg_s\n';
 const raw=header+[0,1,2].map(i=>`${id},${i},${1000+i*.05},${10+i*.05},1,2,3,4,5,6\n`).join('');
 function upload(text){const f=new FormData();f.append('raw',new Blob([text],{type:'text/csv'}),id+'.csv');f.append('context',JSON.stringify({dominant_hand:'right',wearing_wrist:'left',source:'user_report',mode:'manual'}));return f;}
 let r=await api('upload',sessions[0].token,upload(raw));assert.equal(r.status,200);assert.equal(r.data.duplicate,false);
 r=await api('upload',sessions[0].token,upload(raw));assert.equal(r.data.duplicate,true);
 r=await api('upload',sessions[1].token,upload(raw));assert.equal(r.status,422);
 r=await api('upload',sessions[0].token,upload(raw.replace(',1,2,3,4,5,6',',9,2,3,4,5,6')));assert.equal(r.status,422);
 r=await api('samples&id='+id,sessions[1].token);assert.equal(r.status,404);
 r=await api('list',sessions[0].token);assert(r.data.records.some(x=>x.id===id));r=await api('list',sessions[1].token);assert(!r.data.records.some(x=>x.id===id));
 let preview=await api('csv-preview&id='+id,sessions[0].token);assert.equal(preview.status,200);assert.equal(preview.data.rows.length,3);assert.equal(preview.data.columns.length,10);
 preview=await api('csv-preview&id='+id,sessions[1].token);assert.equal(preview.status,404);
 let rawResponse=await fetch(endpoint+'?op=raw-csv&id='+id,{headers:{Authorization:'Bearer '+sessions[0].token}});assert.equal(rawResponse.status,200);assert.equal(await rawResponse.text(),raw,'unannotated raw CSV download');
 rawResponse=await fetch(endpoint+'?op=raw-csv&id='+id,{headers:{Authorization:'Bearer '+sessions[1].token}});assert.equal(rawResponse.status,404);
 const annotation={participant_id:fixture.users[0].participant_id,activity:'smoking',activity_description:'',posture:'seated',dominant_hand:'right',wearing_wrist:'left',quality:'conforming',notes:'中文,"備註"\n第二行',annotation_source:'researcher_signal',annotation_confirmed:true,simulated_count:null,version:0};
 r=await api('save&id='+id,sessions[0].token,annotation);assert.equal(r.status,403);
 r=await api('save&id='+id,sessions[2].token,annotation);assert.equal(r.status,200);r=await api('save&id='+id,sessions[2].token,annotation);assert.equal(r.status,409);
 r=await api('interval-save',sessions[2].token,{collection_id:id,start:1000.02,end:1000.08,activity:'smoking',source:'researcher_signal',notes:'QA'});assert.equal(r.status,200);
 const zip=await fetch(endpoint+'?op=download&id='+id,{headers:{Authorization:'Bearer '+sessions[0].token}});assert.equal(zip.status,200);assert.equal(zip.headers.get('content-type'),'application/zip');const buffer=Buffer.from(await zip.arrayBuffer());assert.equal(buffer.subarray(0,2).toString(),'PK');fs.writeFileSync(process.env.QA_ZIP,buffer);
 r=await api('delete&id='+id,sessions[0].token,{version:1});assert.equal(r.status,403);
 r=await api('delete&id='+id,sessions[2].token);assert.equal(r.status,405);
 r=await api('delete&id='+id,sessions[2].token,{version:0});assert.equal(r.status,409);
 r=await api('delete&id='+id,sessions[2].token,{version:1});assert.equal(r.status,200);
 for(const op of ['samples','csv-preview','raw-csv','download']){const gone=await fetch(endpoint+'?op='+op+'&id='+id,{headers:{Authorization:'Bearer '+sessions[2].token}});assert.equal(gone.status,404);}
 r=await api('list',sessions[0].token);assert(!r.data.records.some(x=>x.id===id));
 r=await api('upload',sessions[0].token,upload(raw));assert.equal(r.status,422,'background retry cannot restore deleted record');
 // Binary download and preview must work before annotation too.
 const binaryID=crypto.randomUUID().toUpperCase(),binary=Buffer.alloc(44+3*72);binary.write('SMKRAW03'+binaryID,0,'ascii');
 for(let i=0;i<3;i++){const start=44+i*72;binary.writeBigUInt64LE(BigInt(i),start);[1000+i*.05,10+i*.05,1,2,3,4,5,6].forEach((v,k)=>binary.writeDoubleLE(v,start+8+k*8));}
 const binaryForm=new FormData();binaryForm.append('raw',new Blob([binary]),binaryID+'.bin');binaryForm.append('context',JSON.stringify({dominant_hand:'right',wearing_wrist:'left',source:'simulation',mode:'manual'}));
 r=await api('upload',sessions[0].token,binaryForm);assert.equal(r.status,200);
 preview=await api('csv-preview&id='+binaryID,sessions[0].token);assert.equal(preview.status,200);assert.equal(preview.data.rows.length,3);assert.equal(Number(preview.data.rows[0][4]),1);
 rawResponse=await fetch(endpoint+'?op=raw-csv&id='+binaryID,{headers:{Authorization:'Bearer '+sessions[0].token}});assert.equal(rawResponse.status,200);const exported=(await rawResponse.text()).trim().split('\n');assert.equal(exported.length,4);assert(exported[1].startsWith(binaryID+',0,'));
 r=await api('delete&id='+binaryID,sessions[2].token,{version:0});assert.equal(r.status,200);
 await api('logout',sessions[0].token,{});r=await api('list',sessions[0].token);assert.equal(r.status,401);
 console.log('Live HTTPS API tests passed (CSV preview/download, binary conversion, deletion and deleted-access checks included): login, ownership, RAW deduplication/conflict, role checks, annotation versions, intervals, ZIP, logout.');
})().catch(e=>{console.error(e.message);process.exit(1);});
