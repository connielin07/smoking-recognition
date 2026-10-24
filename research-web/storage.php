<?php
// PHP 7.4 compatible. No persistent workers or external database server.
const ACTIVITIES = ['smoking'=>'抽菸','simulated_straw'=>'抽吸管模擬','phone_call'=>'打電話','eating_with_hands'=>'徒手進食','drinking_from_mug'=>'用馬克杯喝水','eating_with_chopsticks'=>'用筷子進食','drinking_from_bottle'=>'用水瓶喝水','eating_with_spoon'=>'用湯匙進食','adjusting_glasses'=>'推眼鏡','drinking'=>'喝水','eating'=>'飲食','touching_face'=>'摸臉','yawning'=>'打哈欠','brushing_teeth'=>'刷牙','idle'=>'靜止','other'=>'其他'];
const POSTURES = ['seated'=>'坐著','standing'=>'站著','walking'=>'走路','other'=>'其他'];
function database($dir) {
    $db = new PDO('sqlite:'.$dir.'/research.sqlite');
    @chmod($dir.'/research.sqlite',0660);
    $db->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
    $db->setAttribute(PDO::ATTR_DEFAULT_FETCH_MODE, PDO::FETCH_ASSOC);
    $db->exec('PRAGMA busy_timeout=5000');
    $db->exec('CREATE TABLE IF NOT EXISTS recordings (id TEXT PRIMARY KEY, summary TEXT NOT NULL, annotation TEXT NOT NULL, uploaded_at INTEGER NOT NULL)');
    return $db;
}
function parseRaw($path, $chart=false) {
    if (isBinaryRaw($path)) return parseBinaryRaw($path,$chart);
    $f = fopen($path, 'rb');
    if (!$f) throw new RuntimeException('無法讀取 CSV');
    try {
        $header = fgetcsv($f);
        if (isset($header[0])) $header[0] = preg_replace('/^\xEF\xBB\xBF/', '', $header[0]);
        if ($header !== ['session_id','sequence','timestamp_unix_s','watch_uptime_s','ax_m_s2','ay_m_s2','az_m_s2','gx_deg_s','gy_deg_s','gz_deg_s']) throw new RuntimeException('CSV 欄位與 Apple Watch 六軸格式不符');
        $n=0; $gaps=0; $last=null; $id=null; $first=null; $points=[]; $stride=1;
        while (($r=fgetcsv($f)) !== false) {
            if (count($r)!==10 || !preg_match('/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i', $r[0]) || !ctype_digit($r[1])) throw new RuntimeException('CSV 第 '.($n+2).' 行格式錯誤');
            $rowId=strtoupper($r[0]);
            if ($id!==null && $id!==$rowId) throw new RuntimeException('CSV 包含多個 session ID');
            $id=$rowId; $v=[];
            foreach (array_slice($r,1) as $s) {
                if (!is_numeric($s) || !is_finite((float)$s)) throw new RuntimeException('CSV 包含無效數值');
                $v[]=(float)$s;
            }
            if ($v[0]>PHP_INT_MAX || $v[1]<=0 || $v[2]<0) throw new RuntimeException('序號或時間無效');
            if ($last && ($v[0]<=$last[0] || $v[1]<=$last[1] || $v[2]<=$last[2])) throw new RuntimeException('序號或時間重複、倒退');
            $gaps += $last ? (int)($v[0]-$last[0]-1) : (int)$v[0];
            if (!$first) $first=$v;
            if ($chart && $n%$stride===0) {
                $points[]=array_merge([$v[1]-$first[1]],array_slice($v,3));
                if (count($points)>2000) { $points=array_values(array_filter($points,function($k){return $k%2===0;},ARRAY_FILTER_USE_KEY)); $stride*=2; }
            }
            $last=$v; $n++;
        }
        if (!$n) throw new RuntimeException('CSV 沒有樣本');
        return ['id'=>$id,'start_unix_s'=>$first[1],'end_unix_s'=>$last[1],'sample_count'=>$n,'sampling_hz'=>$n>1?($n-1)/($last[2]-$first[2]):null,'sequence_gaps'=>$gaps,'points'=>$points];
    } finally { fclose($f); }
}
// Binary v3 is deliberately independent of filename (PHP uploads use temporary names).
function isBinaryRaw($path) {
    $f=fopen($path,'rb');if(!$f)throw new RuntimeException('無法讀取原始資料');
    try{return fread($f,8)==='SMKRAW03';}finally{fclose($f);}
}
function rawPath($dir,$id) {
    return is_file($dir.'/raw/'.$id.'.bin')?$dir.'/raw/'.$id.'.bin':$dir.'/raw/'.$id.'.csv';
}
function binaryRows($path,$consume,$limit=null) {
    $f=fopen($path,'rb');if(!$f)throw new RuntimeException('無法讀取原始資料');
    try {
        $h=fread($f,44);$id=substr($h,8);
        if(strlen($h)!==44||substr($h,0,8)!=='SMKRAW03'||!preg_match('/^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/D',$id))throw new RuntimeException('Binary header invalid');
        $last=null;$n=0;
        while(($limit===null||$n<$limit)&&($bytes=fread($f,72))!=='') {
            if(strlen($bytes)!==72)throw new RuntimeException('Incomplete binary sample');
            $seq=unpack('Vlow/Vhigh',substr($bytes,0,8));
            // Sensor sequences must fit signed 64-bit integers on both platforms.
            if($seq['high']>0x7fffffff)throw new RuntimeException('Invalid sequence');
            $seq=$seq['high']*4294967296+$seq['low'];
            $v=array_values(unpack('e8',substr($bytes,8)));array_unshift($v,$seq);
            foreach($v as $x)if(!is_finite((float)$x))throw new RuntimeException('Invalid binary value');
            if($v[1]<=0||$v[2]<0||($last&&($v[0]<=$last[0]||$v[1]<=$last[1]||$v[2]<=$last[2])))throw new RuntimeException('Invalid binary sequence or time');
            $consume($id,$v);$last=$v;$n++;
        }
        if(!$n)throw new RuntimeException('Binary has no samples');
    } finally {fclose($f);}
}
function parseBinaryRaw($path,$chart=false) {
    $n=0;$gaps=0;$last=null;$first=null;$id=null;$points=[];$stride=1;
    binaryRows($path,function($rowId,$v)use(&$n,&$gaps,&$last,&$first,&$id,&$points,&$stride,$chart){
        $id=$rowId;$gaps+=$last?$v[0]-$last[0]-1:$v[0];if($first===null)$first=$v;
        if($chart&&$n%$stride===0){$points[]=array_merge([$v[1]-$first[1]],array_slice($v,3));if(count($points)>2000){$points=array_values(array_filter($points,function($k){return $k%2===0;},ARRAY_FILTER_USE_KEY));$stride*=2;}}
        $last=$v;$n++;
    });
    return ['id'=>$id,'start_unix_s'=>$first[1],'end_unix_s'=>$last[1],'sample_count'=>$n,'sampling_hz'=>$n>1?($n-1)/($last[2]-$first[2]):null,'sequence_gaps'=>$gaps,'points'=>$points];
}
function rawPreview($path) {
    $columns=['session_id','sequence','timestamp_unix_s','watch_uptime_s','ax_m_s2','ay_m_s2','az_m_s2','gx_deg_s','gy_deg_s','gz_deg_s'];
    $rows=[];
    if(isBinaryRaw($path)) {
        binaryRows($path,function($id,$v)use(&$rows){
            $cells=[$id,(string)$v[0]];
            foreach(array_slice($v,1) as $x)$cells[]=str_replace(',', '.', sprintf('%.17g',$x));
            $rows[]=$cells;
        },20);
    } else {
        $f=fopen($path,'rb');if(!$f)throw new RuntimeException('無法讀取原始資料');
        try {
            $header=fgetcsv($f);if(isset($header[0]))$header[0]=preg_replace('/^\xEF\xBB\xBF/', '', $header[0]);
            if($header!==$columns)throw new RuntimeException('CSV 欄位不符');
            while(count($rows)<20&&($r=fgetcsv($f))!==false){if(count($r)!==10)throw new RuntimeException('CSV 資料列無效');$rows[]=$r;}
        }finally{fclose($f);}
    }
    return ['columns'=>$columns,'rows'=>$rows,'limit'=>20];
}
function rawCsv($raw,$destination) {
    if(!isBinaryRaw($raw))return $raw;
    $f=fopen($destination,'wb');if(!$f)throw new RuntimeException('Cannot export CSV');
    try {
        fwrite($f,"session_id,sequence,timestamp_unix_s,watch_uptime_s,ax_m_s2,ay_m_s2,az_m_s2,gx_deg_s,gy_deg_s,gz_deg_s\n");
        binaryRows($raw,function($id,$v)use($f){
            // 17 significant digits round-trip IEEE-754 doubles without precision loss.
            $cells=[$id,(string)$v[0]];foreach(array_slice($v,1) as $x)$cells[]=str_replace(',', '.', sprintf('%.17g',$x));
            if(fwrite($f,implode(',',$cells)."\n")===false)throw new RuntimeException('CSV write failed');
        });
    } finally {fclose($f);}
    return $destination;
}
function annotation($a) {
    $out=[];
    foreach (['participant_id','activity','activity_description','posture','dominant_hand','wearing_wrist','quality','notes'] as $key) {
        $value=$a[$key]??'';
        if (!is_string($value) || strlen($value)>4000 || !mb_check_encoding($value,'UTF-8')) throw new RuntimeException('標注文字格式錯誤');
        $out[$key]=trim($value);
    }
    if (!$out['participant_id'] || !isset(ACTIVITIES[$out['activity']]) || !isset(POSTURES[$out['posture']]) || !in_array($out['dominant_hand'],['left','right'],true) || !in_array($out['wearing_wrist'],['left','right'],true)) throw new RuntimeException('請完成編號、活動、姿勢及左右手');
    if ($out['activity']==='other' && !$out['activity_description']) throw new RuntimeException('其他活動必須填描述');
    if (!in_array($out['quality'],['pending','conforming','nonconforming'],true)) throw new RuntimeException('品質選項無效');
    if ($out['quality']==='nonconforming' && !$out['notes']) throw new RuntimeException('不符合流程時請填寫原因');
    $c=$a['simulated_count']??null;
    if ($c!==null && $c!=='' && (!is_scalar($c) || !preg_match('/^\d{1,7}$/',(string)$c))) throw new RuntimeException('模擬次數須為非負整數，未知請留空');
    $out['simulated_count']=$out['activity']==='simulated_straw' && $c!==null && $c!==''?(int)$c:null;
    $out['annotation_confirmed']=($a['annotation_confirmed']??false)===true;
    if ($out['annotation_confirmed'] && $out['quality']==='pending') throw new RuntimeException('確認標注前請選擇品質');
    return $out;
}
function csvText($headers,$values) {
    $f=fopen('php://temp','r+');
    foreach ([$headers,$values] as $row) {
        // Explicit RFC 4180 quoting preserves Chinese, quotes, commas and newlines.
        $cells=array_map(function($v){ $s=$v===null?'':(is_bool($v)?($v?'true':'false'):(string)$v); return preg_match('/[,"\r\n]/',$s)?'"'.str_replace('"','""',$s).'"':$s; },$row);
        fwrite($f,implode(',',$cells)."\r\n");
    }
    rewind($f); $s=stream_get_contents($f); fclose($f); return $s;
}
function exportFiles($r) {
    $s=json_decode($r['summary'],true); $a=json_decode($r['annotation'],true);
    if (empty($a['annotation_confirmed'])) throw new RuntimeException('請先完成並確認標注');
    $a=annotation($a); $id=$r['id'];
    return [
        $id.'_session.csv'=>csvText(['schema_version','session_id','participant_id','dominant_hand','wearing_wrist','start_unix_s','end_unix_s','sample_count','sampling_hz','sequence_gaps','sensor_source','acceleration_unit','angular_velocity_unit','collection_id','collection_mode','record_source'],[2,$id,$a['participant_id'],$a['dominant_hand'],$a['wearing_wrist'],$s['start_unix_s'],$s['end_unix_s'],$s['sample_count'],$s['sampling_hz'],$s['sequence_gaps'],'CMDeviceMotion','m/s^2','deg/s',$r['collection_id']??$id,$r['mode']??'manual',$r['source']??'unknown']),
        $id.'_annotations.csv'=>csvText(['schema_version','session_id','participant_id','start_unix_s','end_unix_s','activity','activity_description','posture','annotation_source','quality','notes','simulated_count','annotation_confirmed','interval_type','collection_id'],[2,$id,$a['participant_id'],$s['start_unix_s'],$s['end_unix_s'],$a['activity'],$a['activity_description'],$a['posture'],$a['annotation_source']??'manual_whole_recording',$a['quality'],$a['notes'],$a['simulated_count'],true,'recording',$r['collection_id']??$id])
    ];
}

function intervalCsvRow($r,$i) {
 $s=json_decode($r['summary'],true);$a=json_decode($r['annotation'],true);
 // Clip interval boundaries for each raw chunk; collection ID relates fragments.
 $text=csvText([], [2,$r['id'],$a['participant_id'],max($i['start'],$s['start_unix_s']),min($i['end'],$s['end_unix_s']),$i['activity'],'','',$i['source'],$a['quality'],$i['notes'],null,true,'event',$i['collection_id']]);
 return substr($text,2);
}
