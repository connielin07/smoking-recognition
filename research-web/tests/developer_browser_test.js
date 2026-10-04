const {chromium}=require('playwright');
const fs=require('fs'),assert=require('assert');
(async()=>{
 const fixture=JSON.parse(fs.readFileSync(process.env.QA_FIXTURE));
 const browser=await chromium.launch({headless:true,...(process.env.CHROME_PATH?{executablePath:process.env.CHROME_PATH}:{})});
 try {
  const page=await browser.newPage({viewport:{width:390,height:844}});
  const errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.goto('https://service.cocotoget.com/?account=reset');
  await page.locator('#login').waitFor({state:'visible'});
  assert.strictEqual(await page.locator('#accountForm').count(),0);
  const blocked=await page.evaluate(async()=>{
   const status=await(await fetch('/index.php?op=status')).json();
   const response=await fetch('/index.php?op=register',{method:'POST',headers:{'Content-Type':'application/json','X-CSRF-Token':status.csrf},body:JSON.stringify({email:'invalid'})});
   return response.status;
  });assert.strictEqual(blocked,403);
  await page.locator('#email').fill(fixture.users[0].email);
  await page.locator('#password').fill(fixture.users[0].password);
  await page.locator('#loginForm button').click();
  await page.getByText('此網站僅供管理員使用，請在 App 登入',{exact:true}).waitFor();
  assert(await page.locator('#workspace').isHidden());
  await page.locator('#email').fill(fixture.users[2].email);
  await page.locator('#password').fill(fixture.users[2].password);
  await page.locator('#loginForm button').click();
  await page.locator('#workspace').waitFor({state:'visible'});
  assert(await page.locator('.record').count()>0);
  assert.deepStrictEqual(errors,[]);
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  console.log('Live developer portal: registration blocked, ordinary browser login denied, researcher login succeeds, mobile layout passes.');
 }finally{await browser.close();}
})().catch(e=>{console.error(e.message);process.exit(1);});
