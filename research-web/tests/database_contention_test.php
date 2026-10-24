<?php
require dirname(__DIR__).'/storage.php';require dirname(__DIR__).'/accounts.php';
$dir=sys_get_temp_dir().'/contention-test-'.bin2hex(random_bytes(6));mkdir($dir);
try {
    $db=database($dir);migrateAccounts($db);
    $writer=database($dir);$writer->exec('BEGIN IMMEDIATE');
    $writer->exec("INSERT INTO limits VALUES ('fixture',0)");
    $db->exec('PRAGMA busy_timeout=100');
    // A fully migrated request can read while another request holds the writer.
    migrateAccounts($db);
    $writer->exec('ROLLBACK');
    $db->exec("INSERT INTO users (email,password_hash,role,created_at) VALUES ('legacy@example.test','fixture','researcher',0)");
    migrateAccounts($db);migrateAccounts($db);
    if($db->query("SELECT role FROM users WHERE email='legacy@example.test'")->fetchColumn()!=='admin')throw new RuntimeException('Legacy role migration lost');
    if((int)$db->query('SELECT COUNT(*) FROM account_role_audit')->fetchColumn()!==1)throw new RuntimeException('Role audit duplicated');
    echo "Database contention regression passed.\n";
} finally {
    if(isset($writer))try{$writer->exec('ROLLBACK');}catch(Throwable $e){}
    unset($writer,$db);foreach(glob($dir.'/*')as $file)unlink($file);rmdir($dir);
}
