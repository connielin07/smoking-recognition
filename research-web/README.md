# 抽菸紀錄與研究標注網站

PHP 7.4 + SQLite，共用 nginx / PHP-FPM；不啟動額外 PHP HTTP server 或資料庫服務。

## 使用者與管理員

網站僅供已授權管理員登入；一般使用者在 iPhone App 註冊、驗證、登入與重設密碼，取得固定流水研究編號。瀏覽器的使用者帳號入口已移除，非管理員不得建立網站登入 session。App API 保留帳號與自動上傳功能。email 不進研究 CSV。API token 保存雜湊，有效 30 天；重設密碼撤銷所有 token。密碼採 Argon2id。驗證碼 10 分鐘有效、五次嘗試、重寄間隔 60 秒、每個 email 每小時五次；寄信失敗撤銷碼與該次寄送計數。

研究者在 SSH 上由管理員授權：

```bash
php /var/www/service.cocotoget.com/admin.php promote VERIFIED_EMAIL admin
```

已驗證 email 才能授權。管理員登入後可在「帳號管理」查看所有帳號並切換 user／admin。一般使用者不能登入後台或管理帳號；變更撤銷該帳號既有登入並記錄 audit，不允許撤銷自己的管理權限。App 再登入或同步歷史會更新角色；網站重新整理即可。舊共用密碼不再作為正式研究者身分。

研究者可檢視資料、補整段標注、建立跨 collection 區間及關聯未歸屬的舊紀錄。修改保存 actor、時間及版本；使用者回報另存 context，不被研究者標注覆寫。來源包含 user_report、unknown、simulation 及研究者／外部觀察來源。判讀不能自動稱為 Ground Truth。

## Server paths and deployment

- Public: `/var/www/service.cocotoget.com/public/`
- PHP helpers: site root `storage.php`, `accounts.php`, CLI-only `admin.php`
- SQLite / RAW / secret config: `/var/lib/smoking-research/`

Private data parent must stay `2770`, owned by www-data, group connie. Config and migrated RAW files owned by connie use 0644 inside this inaccessible-to-other-users directory so PHP-FPM can read them; never move it into public. Sharing the PHP-FPM OS identity assumes all sites are administered by a trusted team.

Fresh nginx setup uses `deploy/install.sh` with interactive sudo. Existing site updates can deploy PHP/assets as connie without nginx reload. Back up SQLite consistently with SQLite backup API and copy RAW before migration. Dynamic HTML includes content hashes in JS/CSS URLs to avoid Cloudflare stale scripts.

Resend key is read from private config. CLI `configure-mail` reads the key from stdin, not command-line arguments. `mail-status` only prints domain statuses. Current verified sender is `noreply@futuremail.cocotoget.com`; `service.cocotoget.com` needs separate Resend verification before switching. No code, password, token or API key should be logged.

## API and export

`index.php?op=` supports register/resend/verify/login/forgot/reset/status/logout/list/upload/samples/csv-preview/raw-csv/delete/save/intervals/interval-save/link/download. Browser writes use CSRF; App uses opaque Bearer tokens and X-App-Client=ios for native auth requests. All data reads and uploads require login. Researcher mutations require server-side role checks.

Multipart upload: raw CSV or SMKRAW03 binary + JSON context (16 KB maximum). Server derives participant identity from token, validates RAW and rejects cross-account/changed-content same-ID uploads. Manual mode only until background validation passes. Upload limit 50 MB. RAW is retained if a later DB write fails; retrying the same file repairs its missing record.

Exports are ZIPs containing three UTF-8 CSVs: RAW CSV (generated on demand for binary recordings) plus schema-v2 session and annotations. Existing companion columns remain; context/source/mode and interval type are appended. Interval rows use RAW Unix time and are clipped per chunk. Unknown counts stay empty. Event rows are not automatically verified puff counts.

## Verification

```bash
php tests/storage_test.php
php tests/accounts_test.php
php -l accounts.php
php -l public/index.php
node --check public/app.js
node tests/browser_test.js
```

Browser fixture tests need Playwright; CHROME_PATH can point to installed Chrome. `tests/http_test.js` validates live HTTPS against private synthetic credentials prepared with `tests/seed_http.php`; always clean fixtures afterwards. Tests never contain real credentials. Real inbox delivery and physical Watch/phone uploads require human acceptance.

Binary format, CSV backup, conversion and rollout details: [binary recordings](../docs/binary-recordings.md). SQLite holds metadata; RAW is stored in files.


## CSV inspection and deletion

Select a recording to use **下載原始資料 CSV** or **預覽 CSV（前 20 筆）** before completing annotations. Raw CSV downloads contain every sample; previews read at most 20 rows. Both CSV and binary RAW are supported. The research ZIP retains its annotation-confirmation requirement. Existing authentication and recording ownership checks apply to all preview/download endpoints.

Admins can use **刪除這筆錄製** after confirming its timestamp and ID. `POST op=delete&id=...` requires an admin, CSRF for browser requests and the current recording version. Deletion records `deleted_at` and `deleted_by`, increments the version and removes the recording from lists, counts, preview/download/annotation endpoints. RAW, annotation history and context remain recoverable; background duplicate uploads cannot restore it. Other chunks in the collection and the original phone copy remain intact. This operation does not free RAW disk space.

An administrator with server access can restore a selected recording in a SQLite transaction by clearing `deleted_at` and `deleted_by` and incrementing its version. Verify the intended recording ID first; no restore operation is exposed publicly.

The 2026-10-20 deployment backup is `/var/lib/smoking-research/backups/before-csv-controls-20261019T173702Z/` (UTC timestamp). It includes a consistent SQLite backup and all six replaced website files. PHP 7.4 storage/account tests, mobile/desktop browser tests and live HTTPS tests passed, including pre-annotation CSV/binary previews/downloads, delete cancellation, roles, stale versions, deleted-access denial and reupload protection. Live tests used synthetic accounts/recordings which were removed afterwards; all 44 original recording rows were verified unchanged.


### Migrated-file access regression

Converted binary files were initially owned by `connie:connie` with mode `0660`, while PHP-FPM runs as `www-data:www-data` without membership in connie. This prevented previews, charts and CSV export of existing recordings, even though CLI validation as connie and fresh synthetic uploads passed. The 44 converted files now use `0644` inside the existing private `2770` parent directories; their SHA-256 values are unchanged. Ordinary PHP-created uploads retain their existing owner/mode. Keep parent directories private when publishing deployment-owned files.

After a conversion, test migrated files through the authenticated HTTP endpoints as well as new uploads. `QA_FIXTURE=/private/admin-fixture.json node tests/raw_preview_http_test.js` checks every visible recording's 20-row preview and downloads the largest recording as CSV. It performs no recording mutations. Test credentials must remain private and be removed after use.


## Protocol activity labels

Time-interval activity choices are loaded from the same server `ACTIVITIES` dictionary as whole-recording annotations, keeping validation, display and CSV export identifiers consistent. Existing identifiers remain valid. Additional protocol labels are `phone_call` (打電話), `eating_with_hands` (徒手進食), `drinking_from_mug` (用馬克杯喝水), `eating_with_chopsticks` (用筷子進食), `drinking_from_bottle` (用水瓶喝水), `eating_with_spoon` (用湯匙進食) and `adjusting_glasses` (推眼鏡). Smoking and simulated straw use remain distinct activities. Repeated protocol actions can be annotated as separate time intervals with the same activity; no puff count or event timing is inferred automatically.

The generic 喝水 (`drinking`) and 飲食 (`eating`) choices are hidden from both new-annotation menus. Their server identifiers/display names remain supported so existing annotations and CSV exports retain their original meanings. Specific mug/bottle and hand/chopstick/spoon choices remain selectable.
