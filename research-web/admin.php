<?php
if(PHP_SAPI!=='cli')exit;
require __DIR__.'/storage.php';require __DIR__.'/accounts.php';
$dir=getenv('SMOKING_DATA_DIR')?:'/var/lib/smoking-research';$db=database($dir);migrateAccounts($db);
if(($argv[1]??'')==='promote'){
 $email=emailAddress($argv[2]??'');$u=queryOne($db,'SELECT * FROM users WHERE email=? AND verified=1',[$email]);if(!$u)throw new RuntimeException('請先由 App 註冊並驗證此 email');$role=$argv[3]??'admin';if($role!=='admin')throw new RuntimeException('角色無效');$db->prepare('UPDATE users SET role=? WHERE id=?')->execute([$role,$u['id']]);$db->prepare('INSERT INTO account_role_audit (actor,target,old_role,new_role,at) VALUES (NULL,?,?,?,?)')->execute([$u['id'],$u['role'],$role,time()]);echo "Authorized role granted.\n";
}elseif(($argv[1]??'')==='configure-mail'){
 // Read the secret from stdin, never command-line arguments or logs.
 $c=json_decode(file_get_contents($dir.'/config.json'),true);$key=trim(stream_get_contents(STDIN));if(strpos($key,'re_')!==0)throw new RuntimeException('API key 格式錯誤');$c['resend_api_key']=$key;$c['resend_from']='抽菸紀錄 <noreply@service.cocotoget.com>';$tmp=$dir.'/config.new';file_put_contents($tmp,json_encode($c));chmod($tmp,0644);rename($tmp,$dir.'/config.json');echo "Mail config saved. Verify the sender domain in Resend before sending.\n";
}elseif(($argv[1]??'')==='use-verified-sender'){
 $c=json_decode(file_get_contents($dir.'/config.json'),true);$c['resend_from']='抽菸紀錄 <noreply@futuremail.cocotoget.com>';$tmp=$dir.'/config.new';file_put_contents($tmp,json_encode($c));chmod($tmp,0644);rename($tmp,$dir.'/config.json');echo "Verified sender configured.\n";
}elseif(($argv[1]??'')==='mail-status'){
 $c=json_decode(file_get_contents($dir.'/config.json'),true);$ch=curl_init('https://api.resend.com/domains');curl_setopt_array($ch,[CURLOPT_HTTPHEADER=>['Authorization: Bearer '.$c['resend_api_key']],CURLOPT_RETURNTRANSFER=>true,CURLOPT_TIMEOUT=>15]);$body=curl_exec($ch);$status=curl_getinfo($ch,CURLINFO_HTTP_CODE);curl_close($ch);echo 'Resend domain API status: '.$status."\n";if($status===200){foreach(json_decode($body,true)['data']??[] as $d)echo $d['name'].' '.$d['status']."\n";}
}else echo "Usage: php admin.php promote EMAIL | configure-mail (secret via stdin)\n";
