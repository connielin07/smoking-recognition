<?php
require dirname(__DIR__).'/storage.php';require dirname(__DIR__).'/accounts.php';
function check($v,$why){if(!$v)throw new RuntimeException($why);}
function rejects($fn,$why){try{$fn();}catch(RuntimeException $e){return;}throw new RuntimeException($why);}
$dir=sys_get_temp_dir().'/account-tests-'.bin2hex(random_bytes(6));mkdir($dir);mkdir($dir.'/raw');$db=database($dir);migrateAccounts($db);migrateAccounts($db);$sent=[];
$sender=function($email,$code,$purpose)use(&$sent){$sent[$email.':'.$purpose]=$code;};$config=[];$pass='A-test-password-123';
try{
 authOperation($db,$config,'register',['email'=>'ONE@example.test','password'=>$pass],$sender);
 $u=queryOne($db,'SELECT * FROM users WHERE email=?',['one@example.test']);check(!$u['verified'],'unverified state');
 rejects(function()use($db,$config,$pass){authOperation($db,$config,'login',['email'=>'one@example.test','password'=>$pass]);},'unverified login');
 rejects(function()use($db,$config,$pass,$sender){authOperation($db,$config,'register',['email'=>'one@example.test','password'=>$pass],$sender);},'duplicate register');
 rejects(function()use($db,$config,$sender){authOperation($db,$config,'resend',['email'=>'one@example.test'],$sender);},'resend cooldown');
 rejects(function()use($db){consumeCode($db,'one@example.test','verify','000000');},'bad code');
 authOperation($db,$config,'verify',['email'=>'one@example.test','code'=>$sent['one@example.test:verify']]);
 $login=authOperation($db,$config,'login',['email'=>'one@example.test','password'=>$pass]);check(strlen($login['token'])===64,'token');check($login['user']['participant_id']==='P000001','participant number');
 check(queryOne($db,'SELECT * FROM tokens WHERE hash=?',[hash('sha256',$login['token'])])!==false,'hashed token storage');
 rejects(function()use($db){consumeCode($db,'one@example.test','verify','000000');},'code reuse');
 authOperation($db,$config,'forgot',['email'=>'one@example.test'],$sender);authOperation($db,$config,'reset',['email'=>'one@example.test','code'=>$sent['one@example.test:reset'],'password'=>'New-test-password-456']);
 check(!$db->query('SELECT * FROM tokens')->fetch(),'reset revokes tokens');check(queryOne($db,'SELECT * FROM users WHERE id=?',[1])['participant_id']==='P000001','reset preserves ID');
 rejects(function()use($db,$config,$pass){authOperation($db,$config,'login',['email'=>'one@example.test','password'=>$pass]);},'old password');
 rejects(function()use($db,$config){authOperation($db,$config,'login',['email'=>'one@example.test','password'=>'New-test-password-456'],null,true);},'ordinary user cannot log into admin website');
 $db->exec("UPDATE users SET role='admin' WHERE id=1");check(isset(authOperation($db,$config,'login',['email'=>'one@example.test','password'=>'New-test-password-456'],null,true)['token']),'admin website login');$db->exec("UPDATE users SET role='user' WHERE id=1");
 $badSender=function(){throw new RuntimeException('test send failed');};rejects(function()use($db,$config,$badSender){authOperation($db,$config,'register',['email'=>'bad@example.test','password'=>'Failure-test-password'],$badSender);},'mail failure surfaced');
 check(!queryOne($db,'SELECT * FROM codes WHERE email=?',['bad@example.test']),'failed send code deleted');
 authOperation($db,$config,'resend',['email'=>'bad@example.test'],$sender);$db->exec('UPDATE codes SET expires=0 WHERE email="bad@example.test"');rejects(function()use($db){consumeCode($db,'bad@example.test','verify','123456');},'expired code');
 $db->exec('UPDATE codes SET expires=9999999999,attempts=5 WHERE email="bad@example.test"');rejects(function()use($db){consumeCode($db,'bad@example.test','verify','123456');},'attempt cap');
 $id='00000000-0000-0000-0000-000000000001';$raw="session_id,sequence,timestamp_unix_s,watch_uptime_s,ax_m_s2,ay_m_s2,az_m_s2,gx_deg_s,gy_deg_s,gz_deg_s\n$id,0,1000,10,1,2,3,4,5,6\n$id,1,1001,11,2,3,4,5,6,7\n";file_put_contents($dir.'/input.csv',$raw);$u=queryOne($db,'SELECT * FROM users WHERE id=?',[1]);$ctx=['participant_id'=>'P-forged','dominant_hand'=>'right','wearing_wrist'=>'left','source'=>'user_report'];
 check(saveUpload($db,$dir,$dir.'/input.csv',$u,$ctx)['duplicate']===false,'first upload');check(saveUpload($db,$dir,$dir.'/input.csv',$u,$ctx)['duplicate']===true,'duplicate');
 $stored=queryOne($db,'SELECT annotation,context FROM recordings WHERE id=?',[$id]);check(json_decode($stored['annotation'],true)['participant_id']==='P000001','assigned research ID prefilled');check(json_decode($stored['context'],true)['participant_id']==='P000001','client research ID cannot override account');
 $other=$u;$other['id']=123;rejects(function()use($db,$dir,$other,$ctx){saveUpload($db,$dir,$dir.'/input.csv',$other,$ctx);},'cross-account upload');
 file_put_contents($dir.'/input.csv',str_replace(',1,2,3,4,5,6',',9,2,3,4,5,6',$raw));rejects(function()use($db,$dir,$u,$ctx){saveUpload($db,$dir,$dir.'/input.csv',$u,$ctx);},'different raw rejected');check(file_get_contents($dir.'/raw/'.$id.'.csv')===$raw,'RAW preserved');
 $binaryID='00000000-0000-0000-0000-000000000003';$binary='SMKRAW03'.$binaryID;
 foreach([[0,1000,10,1,2,3,4,5,6],[1,1001,11,2,3,4,5,6,7]] as $v){$binary.=pack('V2',$v[0],0);foreach(array_slice($v,1) as $x)$binary.=pack('e',$x);}
 file_put_contents($dir.'/input.bin',$binary);
 check(saveUpload($db,$dir,$dir.'/input.bin',$u,$ctx)['duplicate']===false,'binary upload');
 check(saveUpload($db,$dir,$dir.'/input.bin',$u,$ctx)['duplicate']===true,'binary duplicate');
 check(rawPath($dir,$binaryID)===$dir.'/raw/'.$binaryID.'.bin'&&file_get_contents(rawPath($dir,$binaryID))===$binary,'binary stored unchanged');
 rejects(function()use($db,$dir,$other,$ctx){saveUpload($db,$dir,$dir.'/input.bin',$other,$ctx);},'binary cross-account upload');
 $changed=$binary;$changed[68]=chr(ord($changed[68])^1);file_put_contents($dir.'/input.bin',$changed);
 rejects(function()use($db,$dir,$u,$ctx){saveUpload($db,$dir,$dir.'/input.bin',$u,$ctx);},'binary conflicting bytes');
 check(file_get_contents(rawPath($dir,$binaryID))===$binary,'binary conflict preserved original');
 $simID='00000000-0000-0000-0000-000000000002';file_put_contents($dir.'/input.csv',str_replace($id,$simID,$raw));
 $simContext=array_merge($ctx,['source'=>'simulation']);
 check(saveUpload($db,$dir,$dir.'/input.csv',$u,$simContext)['duplicate']===false,'real sensor RAW from simulated activity uploads');
 $sim=queryOne($db,'SELECT account_id,source FROM recordings WHERE id=?',[$simID]);
 check((string)$sim['account_id']===(string)$u['id'] && $sim['source']==='simulation','simulated source and owner retained');
 $interval=['collection_id'=>$id,'start'=>1000.1,'end'=>1000.9,'activity'=>'smoking','source'=>'researcher_signal','notes'=>'中文'];rejects(function()use($db,$u,$interval){saveInterval($db,$u,$interval);},'researcher role');$u['role']='admin';$r=saveInterval($db,$u,$interval);check($r['version']===1,'interval saved');
 foreach(['phone_call','eating_with_hands','drinking_from_mug','eating_with_chopsticks','drinking_from_bottle','eating_with_spoon','adjusting_glasses'] as $activity){
  $saved=saveInterval($db,$u,array_merge($interval,['activity'=>$activity]));
  check(queryOne($db,'SELECT activity FROM intervals WHERE id=?',[$saved['id']])['activity']===$activity,'protocol interval activity persisted');
 }
 rejects(function()use($db,$u,$interval){saveInterval($db,$u,array_merge($interval,['start'=>999]));},'outside interval');rejects(function()use($db,$u,$interval,$r){saveInterval($db,$u,array_merge($interval,['id'=>$r['id'],'version'=>0]));},'version conflict');
 $u['role']='user';
 rejects(function()use($db,$u){adminAccounts($db,$u);},'ordinary user cannot list accounts');
 rejects(function()use($db,$u){setAccountRole($db,$u,['id'=>2,'role'=>'admin','expected_role'=>'user']);},'ordinary user cannot grant admin');
 $db->exec("UPDATE users SET role='admin' WHERE id=1");$admin=queryOne($db,'SELECT * FROM users WHERE id=?',[1]);
 $rows=adminAccounts($db,$admin);check(count($rows)>=2,'all accounts visible');check(!isset($rows[0]['password_hash'])&&!isset($rows[0]['token']),'no secrets in accounts');
 rejects(function()use($db,$admin){setAccountRole($db,$admin,['id'=>2,'role'=>'admin','expected_role'=>'user']);},'unverified promotion denied');
 rejects(function()use($db,$admin){setAccountRole($db,$admin,['id'=>2,'role'=>'researcher','expected_role'=>'user']);},'removed role rejected');
 $db->exec('UPDATE users SET verified=1 WHERE id=2');$db->prepare('INSERT INTO tokens VALUES (?,?,?)')->execute([hash('sha256','test-role-token'),2,time()+1000]);
 setAccountRole($db,$admin,['id'=>2,'role'=>'admin','expected_role'=>'user']);
 check(queryOne($db,'SELECT * FROM users WHERE id=?',[2])['role']==='admin','admin granted');check(!$db->query('SELECT * FROM tokens WHERE user_id=2')->fetch(),'role change revokes logins');
 check((int)$db->query('SELECT COUNT(*) FROM account_role_audit')->fetchColumn()===1,'audit written');
 rejects(function()use($db,$admin){setAccountRole($db,$admin,['id'=>2,'role'=>'user','expected_role'=>'user']);},'stale role rejected');
 rejects(function()use($db,$admin){setAccountRole($db,$admin,['id'=>1,'role'=>'user','expected_role'=>'admin']);},'self demotion blocked');
 setAccountRole($db,$admin,['id'=>2,'role'=>'user','expected_role'=>'admin']);check(queryOne($db,'SELECT * FROM users WHERE id=?',[2])['role']==='user','admin revoked');
 check(isset(authOperation($db,$config,'login',['email'=>'one@example.test','password'=>'New-test-password-456'],null,true)['token']),'admin portal login');
 $before=queryOne($db,'SELECT * FROM recordings WHERE id=?',[$binaryID]);$hash=hash_file('sha256',rawPath($dir,$binaryID));
 rejects(function()use($db,$u,$binaryID){deleteRecording($db,$u,$binaryID,0);},'ordinary user cannot delete');
 rejects(function()use($db,$admin,$binaryID){deleteRecording($db,$admin,$binaryID,99);},'stale delete rejected');
 check(deleteRecording($db,$admin,$binaryID,(int)$before['version'])['ok']===true,'admin delete');
 $deleted=queryOne($db,'SELECT * FROM recordings WHERE id=?',[$binaryID]);
 check($deleted['deleted_at']!==null&&(int)$deleted['deleted_by']===(int)$admin['id'],'delete actor and time retained');
 check($deleted['summary']===$before['summary']&&$deleted['annotation']===$before['annotation']&&$deleted['context']===$before['context'],'delete preserves metadata');
 check(hash_file('sha256',rawPath($dir,$binaryID))===$hash,'delete preserves RAW');
 check(!queryOne($db,'SELECT * FROM recordings WHERE id=? AND deleted_at IS NULL',[$binaryID]),'deleted record hidden');
 file_put_contents($dir.'/input.bin',$binary);
 rejects(function()use($db,$dir,$u,$ctx){saveUpload($db,$dir,$dir.'/input.bin',$u,$ctx);},'reupload cannot undo deletion');
 echo "Account tests passed: verification, reset, token revocation, email failure, rate limits, ownership, deduplication, interval roles and conflicts.\n";
}finally{unset($db);foreach(glob($dir.'/raw/*')as $f)unlink($f);rmdir($dir.'/raw');foreach(glob($dir.'/*')as $f)unlink($f);rmdir($dir);}
