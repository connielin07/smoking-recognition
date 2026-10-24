<?php
function migrateAccounts($db) {
    $db->exec('CREATE TABLE IF NOT EXISTS users (id INTEGER PRIMARY KEY AUTOINCREMENT, email TEXT NOT NULL UNIQUE, password_hash TEXT NOT NULL, name TEXT NOT NULL DEFAULT "", role TEXT NOT NULL DEFAULT "user", verified INTEGER NOT NULL DEFAULT 0, participant_id TEXT UNIQUE, created_at INTEGER NOT NULL)');
    $db->exec('CREATE TABLE IF NOT EXISTS tokens (hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL, expires INTEGER NOT NULL)');
    $db->exec('CREATE TABLE IF NOT EXISTS codes (email TEXT NOT NULL, purpose TEXT NOT NULL, hash TEXT NOT NULL, expires INTEGER NOT NULL, attempts INTEGER NOT NULL DEFAULT 0, sent_at INTEGER NOT NULL, PRIMARY KEY(email,purpose))');
    $db->exec('CREATE TABLE IF NOT EXISTS limits (key TEXT NOT NULL, at INTEGER NOT NULL)');
    $db->exec('CREATE TABLE IF NOT EXISTS annotation_versions (id INTEGER PRIMARY KEY, session_id TEXT NOT NULL, actor INTEGER NOT NULL, data TEXT NOT NULL, at INTEGER NOT NULL)');
    $db->exec('CREATE TABLE IF NOT EXISTS intervals (id TEXT PRIMARY KEY, collection_id TEXT NOT NULL, start REAL NOT NULL, end REAL NOT NULL, activity TEXT NOT NULL, source TEXT NOT NULL, notes TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1, actor INTEGER NOT NULL, updated_at INTEGER NOT NULL)');
    $db->exec('CREATE TABLE IF NOT EXISTS account_role_audit (id INTEGER PRIMARY KEY, actor INTEGER, target INTEGER NOT NULL, old_role TEXT NOT NULL, new_role TEXT NOT NULL, at INTEGER NOT NULL)');
    // After migration, ordinary requests must not acquire a writer lock.
    $legacy=$db->query("SELECT 1 FROM users WHERE role='researcher' LIMIT 1");
    $needsRoleMigration=(bool)$legacy->fetchColumn();$legacy->closeCursor();
    if($needsRoleMigration) {
        $db->exec('BEGIN IMMEDIATE');
        try{$db->exec("INSERT INTO account_role_audit (actor,target,old_role,new_role,at) SELECT NULL,id,role,'admin',strftime('%s','now') FROM users WHERE role='researcher'");$db->exec("UPDATE users SET role='admin' WHERE role='researcher'");$db->exec('COMMIT');}catch(Throwable $e){$db->exec('ROLLBACK');throw $e;}
    }
    $cols=array_column($db->query('PRAGMA table_info(recordings)')->fetchAll(),'name');
    foreach (['account_id'=>'INTEGER','collection_id'=>'TEXT','mode'=>'TEXT DEFAULT "manual"','source'=>'TEXT DEFAULT "unknown"','context'=>'TEXT DEFAULT "{}"','version'=>'INTEGER DEFAULT 0','deleted_at'=>'INTEGER','deleted_by'=>'INTEGER'] as $name=>$type) if (!in_array($name,$cols,true)) $db->exec('ALTER TABLE recordings ADD COLUMN '.$name.' '.$type);
}
function queryOne($db,$sql,$args) { $q=$db->prepare($sql);$q->execute($args);return $q->fetch(); }
function publicUser($u) { return array_intersect_key($u,array_flip(['id','email','name','role','participant_id'])); }
function isAdmin($u) { return $u && $u['role']==='admin'; }
function adminAccounts($db,$actor) {
    if(!$actor || $actor['role']!=='admin')throw new RuntimeException('需要管理員權限');
    return $db->query('SELECT u.id,u.email,u.name,u.role,u.verified,u.participant_id,u.created_at,COUNT(r.id) AS recording_count FROM users u LEFT JOIN recordings r ON r.account_id=u.id AND r.deleted_at IS NULL GROUP BY u.id ORDER BY u.created_at DESC,u.id DESC')->fetchAll();
}
function setAccountRole($db,$actor,$a) {
    if(!$actor || $actor['role']!=='admin')throw new RuntimeException('需要管理員權限');
    $id=$a['id']??null;$role=$a['role']??'';
    if(!is_numeric($id) || (int)$id<=0 || !in_array($role,['user','admin'],true))throw new RuntimeException('帳號或角色無效');
    $db->exec('BEGIN IMMEDIATE');
    try {
        $current=queryOne($db,'SELECT role FROM users WHERE id=?',[$actor['id']]);
        if(!$current || $current['role']!=='admin')throw new RuntimeException('管理權限已變更，請重新登入');
        $target=queryOne($db,'SELECT id,role,verified FROM users WHERE id=?',[(int)$id]);
        if(!$target)throw new RuntimeException('找不到帳號');
        if($target['role']!==($a['expected_role']??''))throw new RuntimeException('帳號角色已變更，請重新整理');
        if($role!=='user' && !$target['verified'])throw new RuntimeException('請先完成 email 驗證再授權');
        if((int)$target['id']===(int)$actor['id'] && $role!=='admin')throw new RuntimeException('不能撤銷自己的管理權限');
        if($target['role']==='admin' && $role!=='admin' && (int)$db->query("SELECT COUNT(*) FROM users WHERE role='admin'")->fetchColumn()<=1)throw new RuntimeException('必須保留至少一位管理員');
        if($target['role']!==$role){
            $db->prepare('UPDATE users SET role=? WHERE id=?')->execute([$role,$target['id']]);
            $db->prepare('INSERT INTO account_role_audit (actor,target,old_role,new_role,at) VALUES (?,?,?,?,?)')->execute([$actor['id'],$target['id'],$target['role'],$role,time()]);
            $db->prepare('DELETE FROM tokens WHERE user_id=?')->execute([$target['id']]);
        }
        $db->exec('COMMIT');return ['ok'=>true];
    } catch(Throwable $e){$db->exec('ROLLBACK');throw $e;}
}
function emailAddress($v) { if(!is_string($v))throw new RuntimeException('email 格式錯誤');$v=strtolower(trim($v));if(strlen($v)>254||!filter_var($v,FILTER_VALIDATE_EMAIL))throw new RuntimeException('email 格式錯誤');return $v; }
function passwordHash($p) { if(!is_string($p)||mb_strlen($p)<12||strlen($p)>128)throw new RuntimeException('密碼須至少 12 個字元、最多 128 bytes');return password_hash($p,PASSWORD_ARGON2ID,['memory_cost'=>16384,'time_cost'=>3,'threads'=>1]); }
function rateLimit($db,$key,$max,$seconds) { $db->exec('DELETE FROM limits WHERE at < '.(time()-86400));$q=$db->prepare('SELECT count(*) FROM limits WHERE key=? AND at>?');$q->execute([$key,time()-$seconds]);if($q->fetchColumn()>=$max)throw new RuntimeException('嘗試過多，請稍後重試');$q=$db->prepare('INSERT INTO limits VALUES (?,?)');$q->execute([$key,time()]); return $db->lastInsertId(); }
function sendCode($db,$config,$email,$purpose,$sender=null) {
    $last=queryOne($db,'SELECT * FROM codes WHERE email=? AND purpose=?',[$email,$purpose]);
    if($last && time()-$last['sent_at']<60)throw new RuntimeException('請等待 60 秒後再寄送');
    $ticket=rateLimit($db,'mail:'.$email,5,3600);
    $code=(string)random_int(100000,999999);
    $q=$db->prepare('INSERT OR REPLACE INTO codes VALUES (?,?,?,?,0,?)');
    $q->execute([$email,$purpose,password_hash($code,PASSWORD_DEFAULT),time()+600,time()]);
    try {
        if ($sender) $sender($email,$code,$purpose);
        else {
            if(empty($config['resend_api_key'])||empty($config['resend_from']))throw new RuntimeException('寄信服務尚未設定，請聯絡管理員');
            $payload=['from'=>$config['resend_from'],'to'=>[$email],'subject'=>$purpose==='verify'?'驗證你的抽菸紀錄帳號':'重設抽菸紀錄密碼','text'=>"驗證碼：$code\n有效時間 10 分鐘。若不是你本人操作，請忽略此信。"];
            $ch=curl_init('https://api.resend.com/emails');curl_setopt_array($ch,[CURLOPT_POST=>true,CURLOPT_HTTPHEADER=>['Authorization: Bearer '.$config['resend_api_key'],'Content-Type: application/json'],CURLOPT_POSTFIELDS=>json_encode($payload),CURLOPT_RETURNTRANSFER=>true,CURLOPT_TIMEOUT=>15]);
            $result=curl_exec($ch);$status=curl_getinfo($ch,CURLINFO_HTTP_CODE);curl_close($ch);
            if($status<200||$status>=300||!isset(json_decode($result?:'',true)['id']))throw new RuntimeException('驗證信寄送失敗，請稍後重試');
        }
    } catch(Throwable $e) { $db->prepare('DELETE FROM codes WHERE email=? AND purpose=?')->execute([$email,$purpose]);$db->prepare('DELETE FROM limits WHERE rowid=? AND key=?')->execute([$ticket,'mail:'.$email]);throw $e; }
}
function consumeCode($db,$email,$purpose,$value) {
    $r=queryOne($db,'SELECT * FROM codes WHERE email=? AND purpose=?',[$email,$purpose]);
    if(!$r||$r['expires']<time()||$r['attempts']>=5)throw new RuntimeException('驗證碼無效或已過期');
    $db->prepare('UPDATE codes SET attempts=attempts+1 WHERE email=? AND purpose=?')->execute([$email,$purpose]);
    if(!is_string($value)||!preg_match('/^\d{6}$/',$value)||!password_verify($value,$r['hash']))throw new RuntimeException('驗證碼錯誤');
    $db->prepare('DELETE FROM codes WHERE email=? AND purpose=?')->execute([$email,$purpose]);
}
function actor($db) {
    $h=$_SERVER['HTTP_AUTHORIZATION']??'';
    if(preg_match('/^Bearer ([a-f0-9]{64})$/',$h,$m))return queryOne($db,'SELECT u.* FROM users u JOIN tokens t ON u.id=t.user_id WHERE t.hash=? AND t.expires>? AND u.verified=1',[hash('sha256',$m[1]),time()]);
    return isset($_SESSION['user_id'],$_SESSION['token_hash'])?queryOne($db,'SELECT u.* FROM users u JOIN tokens t ON u.id=t.user_id WHERE u.id=? AND t.hash=? AND t.expires>? AND u.verified=1',[$_SESSION['user_id'],$_SESSION['token_hash'],time()]):false;
}
function authOperation($db,$config,$op,$a,$sender=null,$researchOnly=false) {
    $email=emailAddress($a['email']??'');$u=queryOne($db,'SELECT * FROM users WHERE email=?',[$email]);
    if($op==='register') {
        $hash=passwordHash($a['password']??'');$name=trim($a['name']??'');if(strlen($name)>100)throw new RuntimeException('名稱過長');
        if($u && $u['verified'])throw new RuntimeException('此 email 已註冊，請登入或重設密碼');
        if($u)throw new RuntimeException('此 email 待驗證，請重寄驗證碼或重設密碼');
        $db->prepare('INSERT INTO users (email,password_hash,name,created_at) VALUES (?,?,?,?)')->execute([$email,$hash,$name,time()]);
        sendCode($db,$config,$email,'verify',$sender);return ['ok'=>true];
    }
    if($op==='resend') { if($u&&!$u['verified'])sendCode($db,$config,$email,'verify',$sender);return ['ok'=>true]; }
    if($op==='verify') {
        if(!$u||$u['verified'])throw new RuntimeException('帳號不存在或已驗證');
        consumeCode($db,$email,'verify',$a['code']??'');
        $db->beginTransaction();try{$db->prepare('UPDATE users SET verified=1,participant_id=? WHERE id=?')->execute(['P'.str_pad((string)$u['id'],6,'0',STR_PAD_LEFT),$u['id']]);$db->commit();}catch(Throwable $e){$db->rollBack();throw $e;}return ['ok'=>true];
    }
    if($op==='forgot') { if($u)sendCode($db,$config,$email,'reset',$sender);return ['ok'=>true,'message'=>'若此 email 有帳號，將收到重設驗證碼']; }
    if($op==='reset') {
        $hash=passwordHash($a['password']??'');if(!$u)throw new RuntimeException('驗證碼無效或已過期');consumeCode($db,$email,'reset',$a['code']??'');
        $db->beginTransaction();try{$db->prepare('UPDATE users SET password_hash=?,verified=1,participant_id=COALESCE(participant_id,?) WHERE id=?')->execute([$hash,'P'.str_pad((string)$u['id'],6,'0',STR_PAD_LEFT),$u['id']]);$db->prepare('DELETE FROM tokens WHERE user_id=?')->execute([$u['id']]);$db->commit();}catch(Throwable $e){$db->rollBack();throw $e;}return ['ok'=>true];
    }
    if($op==='login') {
        rateLimit($db,'login:'.$email.':'.($_SERVER['REMOTE_ADDR']??'cli'),10,900);
        if(!$u||!password_verify($a['password']??'',$u['password_hash']))throw new RuntimeException('email 或密碼錯誤');
        if(!$u['verified'])throw new RuntimeException('請先驗證 email');
        if($researchOnly && !isAdmin($u))throw new RuntimeException('此網站僅供管理員使用，請在 App 登入');
        $token=bin2hex(random_bytes(32));$db->prepare('INSERT INTO tokens VALUES (?,?,?)')->execute([hash('sha256',$token),$u['id'],time()+30*86400]);
        return ['user'=>publicUser($u),'token'=>$token];
    }
    throw new RuntimeException('未知帳號操作');
}
function saveUpload($db,$dir,$tmp,$u,$a) {
    $s=parseRaw($tmp);$id=$s['id'];$target=$dir.'/raw/'.$id.(isBinaryRaw($tmp)?'.bin':'.csv');$old=queryOne($db,'SELECT * FROM recordings WHERE id=?',[$id]);
    if($old) {
        if((int)$old['account_id']!==(int)$u['id'])throw new RuntimeException('此錄製屬於其他帳號或待研究者關聯');
        if($old['deleted_at']!==null)throw new RuntimeException('此錄製已由管理員刪除，未重新建立');
        if(!is_file($target)||hash_file('sha256',$target)!==hash_file('sha256',$tmp))throw new RuntimeException('相同 ID 已有不同內容');
        return ['id'=>$id,'duplicate'=>true];
    }
    $mode=$a['mode']??'manual';if($mode!=='manual')throw new RuntimeException('背景模式尚未通過驗證');
    $source=$a['source']??'unknown';if(!in_array($source,['user_report','unknown','simulation'],true))throw new RuntimeException('來源無效');
    $col=strtoupper($a['collection_id']??$id);if(!preg_match('/^[0-9A-F-]{36}$/',$col))throw new RuntimeException('collection ID 無效');
    if(strlen(json_encode($a))>16384)throw new RuntimeException('錄製資訊過大');
    $a['participant_id']=$u['participant_id'];unset($a['account_id']);
    foreach(['dominant_hand','wearing_wrist'] as $key)if(!in_array($a[$key]??'', ['left','right'],true))throw new RuntimeException('請先設定左右手');
    $existing=rawPath($dir,$id);if(is_file($existing)&&$existing!==$target)throw new RuntimeException('原始檔格式衝突');
    if(is_file($target)&&hash_file('sha256',$target)!==hash_file('sha256',$tmp))throw new RuntimeException('原始檔內容衝突');
    if(!is_file($target)) { if(!copy($tmp,$target))throw new RuntimeException('儲存失敗');chmod($target,0660); }
    $initial=['participant_id'=>$u['participant_id'],'dominant_hand'=>$a['dominant_hand'],'wearing_wrist'=>$a['wearing_wrist']];
    $db->prepare('INSERT INTO recordings (id,summary,annotation,uploaded_at,account_id,collection_id,mode,source,context) VALUES (?,?,?, ?,?,?,?,?,?)')->execute([$id,json_encode($s),json_encode($initial),time(),$u['id'],$col,$mode,$source,json_encode($a,JSON_UNESCAPED_UNICODE)]);
    return ['id'=>$id,'duplicate'=>false];
}
function deleteRecording($db,$u,$id,$version) {
    if(!isAdmin($u))throw new RuntimeException('需要管理員權限');
    if(!is_int($version)||$version<0)throw new RuntimeException('錄製版本無效');
    $q=$db->prepare('UPDATE recordings SET deleted_at=?,deleted_by=?,version=version+1 WHERE id=? AND version=? AND deleted_at IS NULL');
    $q->execute([time(),$u['id'],$id,$version]);
    if(!$q->rowCount())throw new RuntimeException('錄製已變更或已刪除，請重新整理');
    return ['ok'=>true];
}
function saveInterval($db,$u,$a) {
    if(!isAdmin($u))throw new RuntimeException('需要管理員權限');
    $col=$a['collection_id']??'';$q=$db->prepare('SELECT summary FROM recordings WHERE deleted_at IS NULL AND (collection_id=? OR (collection_id IS NULL AND id=?))');$q->execute([$col,$col]);$rows=$q->fetchAll();if(!$rows)throw new RuntimeException('找不到收集資料');
    $start=INF;$end=-INF;foreach($rows as $r){$s=json_decode($r['summary'],true);$start=min($start,$s['start_unix_s']);$end=max($end,$s['end_unix_s']);}
    $x=$a['start']??null;$y=$a['end']??null;
    if(!is_numeric($x)||!is_numeric($y)||!is_finite((float)$x)||!is_finite((float)$y)||$x>=$y||$x<$start||$y>$end)throw new RuntimeException('區間起訖必須位於收集時間範圍內');
    if(!isset(ACTIVITIES[$a['activity']??''])||!in_array($a['source']??'', ['researcher_signal','external_observation','simulation'],true)||!is_string($a['notes']??'')||strlen($a['notes'])>4000)throw new RuntimeException('區間標注無效');
    $id=$a['id']??bin2hex(random_bytes(16));$old=queryOne($db,'SELECT * FROM intervals WHERE id=?',[$id]);$version=$old?(int)$old['version']:0;
    if($old&&($old['collection_id']!==$col||$version!==($a['version']??-1)))throw new RuntimeException('標注版本衝突，請重新載入');
    $db->beginTransaction();try{$db->prepare('INSERT OR REPLACE INTO intervals VALUES (?,?,?,?,?,?,?,?,?,?)')->execute([$id,$col,$x,$y,$a['activity'],$a['source'],$a['notes'],$version+1,$u['id'],time()]);$db->prepare('INSERT INTO annotation_versions (session_id,actor,data,at) VALUES (?,?,?,?)')->execute([$col,$u['id'],json_encode($a),time()]);$db->commit();}catch(Throwable $e){$db->rollBack();throw $e;}
    return ['id'=>$id,'version'=>$version+1];
}
