const {chromium}=require('playwright');
const fs=require('fs'),path=require('path'),assert=require('assert');
(async()=>{
 const browser=await chromium.launch({headless:true,...(process.env.CHROME_PATH?{executablePath:process.env.CHROME_PATH}:{})});
 try {
  for(const owned of [false,true]) for(const width of [1280,390]) {
   const page=await browser.newPage({viewport:{width,height:844}});const errors=[];page.on('pageerror',e=>errors.push(e.message));
   let authenticated=false, saved=null, uploaded=false;
   const id='00000000-0000-0000-0000-000000000001';
   const record={id,account_id:owned?'1':null,participant_id:owned?'P000001':null,context:owned?{participant_id:'P000001',dominant_hand:'right',wearing_wrist:'left'}:{},summary:{start_unix_s:1000,end_unix_s:1001,sample_count:21,sampling_hz:20,sequence_gaps:0},annotation:{}};
   await page.route('https://research.test/**',async route=>{
    const url=new URL(route.request().url());
    if(url.searchParams.has('op')) {
     const op=url.searchParams.get('op');let data={};
     if(op==='status')data={authenticated,csrf:'test',user:authenticated?{id:1,role:'admin',participant_id:'P000001',email:'test@example.test'}:null,activities:{simulated_straw:'抽吸管模擬',drinking:'喝水',other:'其他'},postures:{seated:'坐著',standing:'站著'}};
     if(op==='login'){authenticated=true;data={ok:true};}
     if(op==='list')data={records:uploaded?[record]:[]};
     if(op==='upload'){uploaded=true;data={id,duplicate:false};}
     if(op==='accounts')data={accounts:[]};
     if(op==='intervals')data={intervals:[]};
     if(op==='samples')data={points:Array.from({length:21},(_,i)=>[i/20,Math.sin(i),2,9,3,4,5])};
     if(op==='save'){saved=JSON.parse(route.request().postData());record.annotation=saved;data={ok:true};}
     return route.fulfill({contentType:'application/json',body:JSON.stringify(data)});
    }
    const file=url.pathname==='/'?'app.html':url.pathname.slice(1);
    return route.fulfill({contentType:file.endsWith('.css')?'text/css':file.endsWith('.js')?'application/javascript':'text/html',body:fs.readFileSync(path.join(__dirname,'../public',file))});
   });
   await page.goto('https://research.test/');assert.strictEqual(await page.locator('#accountForm').count(),0);assert((await page.locator('#login').innerText()).includes('管理員登入'));await page.locator('#email').fill('test@example.test');await page.locator('#password').fill('test');await page.locator('#loginForm button').click();await page.locator('#workspace').waitFor({state:'visible'});
   assert((await page.locator('#records').innerText()).includes('尚無已上傳的錄製'));
   await page.locator('#raw').setInputFiles({name:'test.csv',mimeType:'text/csv',buffer:Buffer.from('synthetic fixture')});await page.locator('#uploadForm button').click();await page.locator('#detail').waitFor({state:'visible'});
   assert(await page.locator('#download').isHidden());
   if(owned){assert.strictEqual(await page.locator('#annotationForm [name=participant_id]').inputValue(),'P000001');assert(await page.locator('#annotationForm [name=participant_id]').evaluate(e=>e.readOnly));assert((await page.locator('#records').innerText()).includes('P000001'));}else{assert(!(await page.locator('#annotationForm [name=participant_id]').evaluate(e=>e.readOnly)));await page.locator('#annotationForm [name=participant_id]').fill('P001');}await page.locator('#annotationForm [name=activity]').selectOption('simulated_straw');await page.locator('#annotationForm [name=posture]').selectOption('seated');await page.locator('#annotationForm [name=dominant_hand]').selectOption('right');await page.locator('#annotationForm [name=wearing_wrist]').selectOption('left');await page.locator('#annotationForm [name=quality]').selectOption('conforming');await page.locator('#annotationForm [name=notes]').fill('中文,"備註"\n第二行');await page.locator('#annotationForm [name=annotation_confirmed]').check();await page.locator('#annotationForm button').click();await page.locator('#download').waitFor({state:'visible'});
   assert.strictEqual(saved.simulated_count,null);assert.strictEqual(saved.annotation_confirmed,true);
   assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'horizontal overflow');assert.deepStrictEqual(errors,[]);
   const out=path.resolve(__dirname,'../../tmp/ui');fs.mkdirSync(out,{recursive:true});await page.screenshot({path:path.join(out,'research-web-'+width+'.png'),fullPage:true});await page.close();
  }
  console.log('Browser tests passed: login, empty state, upload, annotation, unknown count, export, desktop/mobile layouts.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e);process.exit(1);});
