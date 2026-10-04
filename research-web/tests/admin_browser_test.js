const {chromium}=require('playwright');const fs=require('fs'),assert=require('assert');
(async()=>{const fixture=JSON.parse(fs.readFileSync(process.env.QA_FIXTURE));const b=await chromium.launch({headless:true,...(process.env.CHROME_PATH?{executablePath:process.env.CHROME_PATH}:{})});try{
 const p=await b.newPage({viewport:{width:390,height:844}});const errors=[];p.on('pageerror',e=>errors.push(e.message));p.on('dialog',d=>d.accept());
 async function login(page,u){await page.goto('https://service.cocotoget.com/');await page.locator('#login').waitFor({state:'visible'});await page.locator('#email').fill(u.email);await page.locator('#password').fill(u.password);await page.locator('#loginForm button').click();await page.locator('#workspace').waitFor({state:'visible'});}
 await login(p,fixture.users[3]);await p.locator('#accountManagement').waitFor({state:'visible'});await p.locator('.account-row').first().waitFor();assert(await p.locator('.account-row').count()>=4);
 await p.locator('#accountSearch').fill(fixture.users[0].email);assert.equal(await p.locator('.account-row').count(),1);
 await p.locator('.account-row select').selectOption('admin');await p.locator('.account-row button').click();await p.getByText('帳號權限已更新',{exact:true}).waitFor();assert.equal(await p.locator('.account-row select').inputValue(),'admin');
 const context=await b.newContext(),other=await context.newPage();await login(other,fixture.users[0]);await other.locator('#accountManagement').waitFor({state:'visible'});
 await p.locator('.account-row select').selectOption('user');await Promise.all([p.waitForResponse(r=>r.url().includes('op=account-role')&&r.request().method()==='POST'),p.locator('.account-row button').click()]);await p.waitForFunction(()=>document.querySelector('.account-row select')?.value==='user');
 const revoked=await other.evaluate(async()=>{const r=await fetch('/index.php?op=accounts');return r.status;});assert.equal(revoked,401);
 await p.locator('#accountSearch').fill(fixture.users[3].email);assert(await p.locator('.account-row button').isDisabled());
 assert.deepStrictEqual(await p.locator('.account-row select option').evaluateAll(options=>options.map(o=>o.value)),['user','admin']);
 assert.deepStrictEqual(errors,[]);assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));console.log('Live admin portal passed: all accounts, search, grant/revoke admin, token revocation, self protection, two roles only, mobile layout.');
}finally{await b.close();}})().catch(e=>{console.error(e.message);process.exit(1);});
