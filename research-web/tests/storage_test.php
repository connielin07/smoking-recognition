<?php
require dirname(__DIR__).'/storage.php';
function check($v,$why) { if (!$v) throw new RuntimeException($why); }
$dir=sys_get_temp_dir().'/smoking-test-'.bin2hex(random_bytes(6));mkdir($dir);
$id='CA20FFC9-5758-4F62-BDF5-E4694C6C496E';
$header="session_id,sequence,timestamp_unix_s,watch_uptime_s,ax_m_s2,ay_m_s2,az_m_s2,gx_deg_s,gy_deg_s,gz_deg_s\n";
$raw=$header."$id,0,1000,10,1,2,3,4,5,6\n$id,2,1000.1,10.1,2,3,4,5,6,7\n";
try {
    file_put_contents($dir.'/raw.csv',$raw); $s=parseRaw($dir.'/raw.csv',true);
    check($s['sample_count']===2 && $s['sequence_gaps']===1 && abs($s['sampling_hz']-10)<0.0001,'summary');
    check(count($s['points'])===2,'chart');
    $binary='SMKRAW03'.$id;
    foreach([[0,1000,10,1,2,3,4,5,6],[2,1000.1,10.1,2,3,4,5,6,7]] as $v){$binary.=pack('V2',$v[0],0);foreach(array_slice($v,1) as $x)$binary.=pack('e',$x);}
    file_put_contents($dir.'/raw.bin',$binary);check(parseRaw($dir.'/raw.bin',true)===$s,'binary/CSV summary and charts differ');
    $converted=rawCsv($dir.'/raw.bin',$dir.'/export.csv');check(parseRaw($converted,true)===$s,'binary CSV export differs');
    $preview=rawPreview($dir.'/raw.bin');check(count($preview['rows'])===2&&count($preview['columns'])===10,'binary preview shape');
    check((float)$preview['rows'][1][4]===2.0,'binary preview axes');
    check(rawPreview($dir.'/raw.csv')['rows'][0][0]===$id,'legacy CSV preview');
    $long='SMKRAW03'.$id;
    for($i=0;$i<25;$i++){$long.=pack('V2',$i,0);foreach([1000+$i*.05,10+$i*.05,1,2,3,4,5,6] as $x)$long.=pack('e',$x);}
    file_put_contents($dir.'/long.bin',$long);check(count(rawPreview($dir.'/long.bin')['rows'])===20,'preview must stop at 20 rows');
    foreach([substr($binary,0,-1),'SMKRAW03'.$id,substr_replace($binary,pack('e',NAN),68,8),substr_replace($binary,pack('V2',0,0),116,8)] as $bad){
        file_put_contents($dir.'/bad.bin',$bad);$rejected=false;try{parseRaw($dir.'/bad.bin');}catch(RuntimeException $e){$rejected=true;}check($rejected,'invalid binary accepted');
    }
    if(getenv('BINARY_FIXTURE')){ $swift=parseRaw(getenv('BINARY_FIXTURE'));check($swift['sample_count']===5,'Swift binary incompatible'); }
    $a=annotation(['participant_id'=>'P001','activity'=>'simulated_straw','posture'=>'seated','dominant_hand'=>'right','wearing_wrist'=>'left','quality'=>'conforming','notes'=>"中文,\"備註\"\n第二行",'annotation_confirmed'=>true,'simulated_count'=>'']);
    check($a['simulated_count']===null,'unknown must stay null');
    $db=database($dir);$q=$db->prepare('INSERT INTO recordings VALUES (?,?,?,?)');$q->execute([$id,json_encode($s),json_encode($a),time()]);unset($db);$db=database($dir);$r=$db->query('SELECT * FROM recordings')->fetch();
    $files=exportFiles($r);check(count($files)===2,'companion files');$f=fopen('php://temp','r+');fwrite($f,$files[$id.'_annotations.csv']);rewind($f);$h=fgetcsv($f);$row=fgetcsv($f);fclose($f);check($row[11]==='' && $row[10]===$a['notes'],'RFC CSV and null');
    check(file_get_contents($dir.'/raw.csv')===$raw,'raw preserved');
    foreach ([$header,"$header$id,0,1000,10,NaN,2,3,4,5,6\n",str_replace(',2,1000.1',',0,1000.1',$raw)] as $bad) {file_put_contents($dir.'/bad.csv',$bad);$rejected=false;try{parseRaw($dir.'/bad.csv');}catch(RuntimeException $e){$rejected=true;}check($rejected,'invalid raw accepted');}
    $a['annotation_confirmed']=false;$r['annotation']=json_encode($a);$rejected=false;try{exportFiles($r);}catch(RuntimeException $e){$rejected=true;}check($rejected,'unconfirmed export');
    echo "Storage tests passed: summary, gaps, restart, unknown count, UTF-8 CSV, validation, export guard.\n";
} finally {unset($db);foreach(glob($dir.'/*') as $f)unlink($f);rmdir($dir);}
