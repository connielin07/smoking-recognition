<?php
umask(0007);
require dirname(__DIR__).'/storage.php';require dirname(__DIR__).'/accounts.php';
$dir=getenv('SMOKING_DATA_DIR')?:'/var/lib/smoking-research';
if(!is_file($dir.'/config.json')){http_response_code(503);exit('研究網站尚未完成設定');}
$config=json_decode(file_get_contents($dir.'/config.json'),true);
ini_set('session.use_strict_mode','1');session_set_cookie_params(['httponly'=>true,'secure'=>true,'samesite'=>'Strict']);session_start();
header('X-Content-Type-Options: nosniff');header('X-Frame-Options: DENY');header("Content-Security-Policy: default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'");header('Cache-Control: no-store');
if(!isset($_SESSION['csrf']))$_SESSION['csrf']=bin2hex(random_bytes(24));
function reply($data,$status=200){http_response_code($status);header('Content-Type: application/json; charset=utf-8');echo json_encode($data,JSON_UNESCAPED_UNICODE);exit;}
$op=$_GET['op']??'';
try {
 $db=database($dir);migrateAccounts($db);$u=actor($db);
 $appClient=($_SERVER['HTTP_X_APP_CLIENT']??'')==='ios';$apiClient=$appClient||isset($_SERVER['HTTP_AUTHORIZATION']);
 if(!$apiClient && $u && !isAdmin($u)){unset($_SESSION['user_id'],$_SESSION['token_hash']);$u=false;}
 if($_SERVER['REQUEST_METHOD']==='POST'&&!isset($_SERVER['HTTP_AUTHORIZATION'])&&($_SERVER['HTTP_X_APP_CLIENT']??'')!=='ios')if(!hash_equals($_SESSION['csrf'],$_SERVER['HTTP_X_CSRF_TOKEN']??''))reply(['error'=>'頁面已過期，請重新整理'],403);
 if($op==='status')reply(['authenticated'=>(bool)$u,'user'=>$u?publicUser($u):null,'csrf'=>$_SESSION['csrf'],'activities'=>ACTIVITIES,'postures'=>POSTURES,'background_enabled'=>false,'raw_formats'=>['csv','SMKRAW03']]);
 if(!$op){$html=file_get_contents(__DIR__.'/app.html');foreach(['app.js','style.css'] as $asset)$html=str_replace('/'.$asset.'"','/'.$asset.'?v='.substr(hash_file('sha256',__DIR__.'/'.$asset),0,12).'"',$html);echo $html;exit;}
 if(in_array($op,['register','resend','verify','login','forgot','reset'],true)&&$_SERVER['REQUEST_METHOD']==='POST') {
  if(!$appClient && $op!=='login')reply(['error'=>'請在 iPhone App 使用帳號功能'],403);
  rateLimit($db,'auth-ip:'.($_SERVER['REMOTE_ADDR']??''),40,3600);
  $a=strpos($_SERVER['CONTENT_TYPE']??'','application/json')!==false?json_decode(file_get_contents('php://input'),true):$_POST;
  if(!is_array($a))throw new RuntimeException('格式錯誤');
  $result=authOperation($db,$config,$op,$a,null,!$appClient);
  if($op==='login'&&($_SERVER['HTTP_X_APP_CLIENT']??'')!=='ios'){session_regenerate_id(true);$_SESSION['user_id']=$result['user']['id'];$_SESSION['token_hash']=hash('sha256',$result['token']);unset($result['token']);}
  reply($result);
 }
 if(!$u)reply(['error'=>'請登入或重新驗證帳號'],401);
 if($op==='logout'&&$_SERVER['REQUEST_METHOD']==='POST') {
  $hash=$_SESSION['token_hash']??hash('sha256',substr($_SERVER['HTTP_AUTHORIZATION']??'',7));$db->prepare('DELETE FROM tokens WHERE hash=?')->execute([$hash]);$_SESSION=[];session_destroy();reply(['ok'=>true]);
 }
 $researcher=isAdmin($u);
 if(in_array($op,['accounts','account-role'],true)){
  if($u['role']!=='admin')reply(['error'=>'需要管理員權限'],403);
  if($op==='accounts')reply(['accounts'=>adminAccounts($db,$u)]);
  if($_SERVER['REQUEST_METHOD']!=='POST')reply(['error'=>'請使用 POST'],405);
  $a=json_decode(file_get_contents('php://input'),true);if(!is_array($a))throw new RuntimeException('格式錯誤');
  reply(setAccountRole($db,$u,$a));
 }
 if($op==='list') {
  $q=$db->prepare('SELECT recordings.*, users.participant_id AS participant_id FROM recordings LEFT JOIN users ON users.id=recordings.account_id'.' WHERE recordings.deleted_at IS NULL'.($researcher?'':' AND recordings.account_id=?').' ORDER BY recordings.uploaded_at DESC');$q->execute($researcher?[]:[$u['id']]);$records=$q->fetchAll();
  foreach($records as &$r){foreach(['summary','annotation','context'] as $k)$r[$k]=json_decode($r[$k],true);}
  reply(['records'=>$records,'user'=>publicUser($u)]);
 }
 if($op==='upload'&&$_SERVER['REQUEST_METHOD']==='POST') {
  $f=$_FILES['raw']??null;if(!$f||$f['error']!==UPLOAD_ERR_OK||!is_uploaded_file($f['tmp_name'])||$f['size']>50*1024*1024)throw new RuntimeException('請上傳 50 MB 以內的原始 CSV 或 binary');
  $context=json_decode($_POST['context']??'{}',true);if(!is_array($context))throw new RuntimeException('錄製資訊無效');reply(saveUpload($db,$dir,$f['tmp_name'],$u,$context));
 }
 if($op==='interval-save'&&$_SERVER['REQUEST_METHOD']==='POST') { $a=json_decode(file_get_contents('php://input'),true);if(!is_array($a))throw new RuntimeException('格式錯誤');reply(saveInterval($db,$u,$a)); }
 $id=strtoupper($_GET['id']??'');if(!preg_match('/^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/',$id))throw new RuntimeException('錄製編號無效');
 $r=queryOne($db,'SELECT * FROM recordings WHERE id=? AND deleted_at IS NULL',[$id]);if(!$r||(!$researcher&&(int)$r['account_id']!==(int)$u['id']))reply(['error'=>'找不到錄製'],404);
 if($op==='csv-preview')reply(rawPreview(rawPath($dir,$id)));
 if($op==='raw-csv') {
  $tmp=tempnam($dir,'raw-csv-');
  try {
   $csv=rawCsv(rawPath($dir,$id),$tmp);
   header('Content-Type: text/csv; charset=utf-8');header('Content-Disposition: attachment; filename="'.$id.'.csv"');
   header('Content-Length: '.filesize($csv));readfile($csv);
  }finally{unlink($tmp);}exit;
 }
 if($op==='delete') {
  if(!$researcher)reply(['error'=>'需要管理員權限'],403);
  if($_SERVER['REQUEST_METHOD']!=='POST')reply(['error'=>'請使用 POST'],405);
  $a=json_decode(file_get_contents('php://input'),true);if(!is_array($a))throw new RuntimeException('格式錯誤');
  if(($a['version']??-1)!==(int)$r['version'])reply(['error'=>'版本衝突，請重新載入'],409);
  reply(deleteRecording($db,$u,$id,$a['version']));
 }
 if($op==='samples')reply(parseRaw(rawPath($dir,$id),true));
 if($op==='intervals'){ $q=$db->prepare('SELECT * FROM intervals WHERE collection_id=? ORDER BY start');$q->execute([$r['collection_id']?:$id]);reply(['intervals'=>$q->fetchAll()]); }
 if($op==='save'&&$_SERVER['REQUEST_METHOD']==='POST') {
  if(!$researcher)reply(['error'=>'需要管理員權限'],403);
  $a=json_decode(file_get_contents('php://input'),true);if(!is_array($a))throw new RuntimeException('格式錯誤');
  if(($a['version']??-1)!==(int)$r['version'])reply(['error'=>'版本衝突，請重新載入'],409);
  if(!in_array($a['annotation_source']??'', ['researcher_signal','external_observation','simulation'],true))throw new RuntimeException('請選標注來源');
  $source=$a['annotation_source'];if($r['account_id']!==null){$owner=queryOne($db,'SELECT * FROM users WHERE id=?',[$r['account_id']]);$a['participant_id']=$owner['participant_id'];}$a=annotation($a);$a['annotation_source']=$source;
  $db->beginTransaction();try{
   $q=$db->prepare('UPDATE recordings SET annotation=?,version=version+1 WHERE id=? AND version=?');$q->execute([json_encode($a,JSON_UNESCAPED_UNICODE),$id,$r['version']]);if(!$q->rowCount())throw new RuntimeException('版本衝突，請重新載入');
   $db->prepare('INSERT INTO annotation_versions (session_id,actor,data,at) VALUES (?,?,?,?)')->execute([$id,$u['id'],json_encode($a),time()]);$db->commit();
  }catch(Throwable $e){$db->rollBack();throw $e;}reply(['ok'=>true]);
 }
 if($op==='link'&&$_SERVER['REQUEST_METHOD']==='POST') {
  if(!$researcher)reply(['error'=>'需要管理員權限'],403);$a=json_decode(file_get_contents('php://input'),true);$owner=queryOne($db,'SELECT * FROM users WHERE participant_id=? AND verified=1',[$a['participant_id']??'']);if(!$owner||$r['account_id']!==null)throw new RuntimeException('只能關聯未歸屬的錄製與有效研究編號');
  $db->prepare('UPDATE recordings SET account_id=?,collection_id=COALESCE(collection_id,id) WHERE id=?')->execute([$owner['id'],$id]);reply(['ok'=>true]);
 }
 if($op==='download') {
  $files=exportFiles($r);$col=$r['collection_id']?:$id;$q=$db->prepare('SELECT * FROM intervals WHERE collection_id=? ORDER BY start');$q->execute([$col]);
  foreach($q->fetchAll() as $i){if($i['end']<=json_decode($r['summary'],true)['start_unix_s']||$i['start']>=json_decode($r['summary'],true)['end_unix_s'])continue;$files[$id.'_annotations.csv'].=intervalCsvRow($r,$i);}
  $tmp=tempnam($dir,'export-');$csv=tempnam($dir,'csv-');try{$z=new ZipArchive();if($z->open($tmp,ZipArchive::OVERWRITE)!==true)throw new RuntimeException('匯出失敗');$z->addFile(rawCsv(rawPath($dir,$id),$csv),$id.'.csv');foreach($files as $name=>$content)$z->addFromString($name,$content);$z->close();header('Content-Type: application/zip');header('Content-Disposition: attachment; filename="'.$id.'_research.zip"');readfile($tmp);}finally{unlink($tmp);unlink($csv);}exit;
 }
 reply(['error'=>'操作不存在'],404);
}catch(RuntimeException $e){reply(['error'=>$e->getMessage()],422);}catch(Throwable $e){error_log('Smoking research: '.$e->getMessage());reply(['error'=>'儲存或讀取失敗，原始資料保留，請重試'],500);}
