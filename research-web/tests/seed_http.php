<?php
if(PHP_SAPI!=='cli')exit;
require dirname(__DIR__).'/storage.php';require dirname(__DIR__).'/accounts.php';
$dir='/var/lib/smoking-research';$db=database($dir);migrateAccounts($db);umask(0077);
$fixturePath=$argv[1];
if(($argv[2]??'')==='clean'){
 $fixture=json_decode(file_get_contents($fixturePath),true);
 foreach($fixture['users'] as $u){$row=queryOne($db,'SELECT * FROM users WHERE email=?',[$u['email']]);if(!$row||strpos($row['email'],'qa-')!==0)continue;$q=$db->prepare('SELECT * FROM recordings WHERE account_id=?');$q->execute([$row['id']]);foreach($q->fetchAll() as $r){$db->prepare('DELETE FROM annotation_versions WHERE session_id=?')->execute([$r['id']]);$db->prepare('DELETE FROM intervals WHERE collection_id=?')->execute([$r['collection_id']]);foreach(['csv','bin'] as $ext){$raw=$dir.'/raw/'.$r['id'].'.'.$ext;if(is_file($raw))unlink($raw);}}$db->prepare('DELETE FROM recordings WHERE account_id=?')->execute([$row['id']]);$db->prepare('DELETE FROM tokens WHERE user_id=?')->execute([$row['id']]);$db->prepare('DELETE FROM account_role_audit WHERE target=? OR actor=?')->execute([$row['id'],$row['id']]);$db->prepare('DELETE FROM users WHERE id=?')->execute([$row['id']]);}
 unlink($fixturePath);echo "Synthetic HTTP fixtures removed.\n";exit;
}
$fixture=['users'=>[]];foreach(['user','user','admin','admin'] as $role){$email='qa-'.bin2hex(random_bytes(6)).'@example.invalid';$pass=bin2hex(random_bytes(16));$db->prepare('INSERT INTO users (email,password_hash,name,role,verified,created_at) VALUES (?,?,?,?,1,?)')->execute([$email,passwordHash($pass),'QA synthetic',$role,time()]);$id=$db->lastInsertId();$pid='P'.str_pad($id,6,'0',STR_PAD_LEFT);$db->prepare('UPDATE users SET participant_id=? WHERE id=?')->execute([$pid,$id]);$fixture['users'][]=['email'=>$email,'password'=>$pass,'participant_id'=>$pid];}
file_put_contents($fixturePath,json_encode($fixture));chmod($fixturePath,0600);echo "Synthetic test accounts created; credentials saved privately.\n";
