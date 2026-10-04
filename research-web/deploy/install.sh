#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
release_dir=$PWD
[ "$(id -un)" = connie ] || { echo 'Run as connie.' >&2; exit 1; }
php tests/storage_test.php
for file in storage.php accounts.php admin.php public/index.php; do php -l "$file"; done
sudo -v
sudo test -S /run/php/php7.4-fpm.sock
sudo nginx -t
config=/etc/nginx/sites-available/service.cocotoget.com
backup="${config}.before-php-$(date +%Y%m%d%H%M%S)"
sudo cp -p "$config" "$backup"
mkdir -p /var/www/service.cocotoget.com/public
for file in storage.php accounts.php admin.php; do install -m 644 "$file" /var/www/service.cocotoget.com/; done
for file in public/*; do install -m 644 "$file" /var/www/service.cocotoget.com/public/; done
sudo install -d -o www-data -g connie -m 2770 /var/lib/smoking-research /var/lib/smoking-research/raw
if ! sudo test -f /var/lib/smoking-research/config.json; then
    umask 077
    php -r '$p=bin2hex(random_bytes(16));file_put_contents($argv[1],$p."\n");file_put_contents($argv[2],json_encode(["password_hash"=>password_hash($p,PASSWORD_DEFAULT)]));' "$release_dir/initial-password.txt" "$release_dir/config.json"
    sudo install -o www-data -g connie -m 640 config.json /var/lib/smoking-research/config.json
    rm config.json
fi
# Modify only this host; existing HTTPS certificate and redirect remain in place.
sudo python3 - "$config" <<'PY'
import sys
from pathlib import Path
p=Path(sys.argv[1]); s=p.read_text()
s=s.replace('root /var/www/service.cocotoget.com;', 'root /var/www/service.cocotoget.com/public;').replace('index index.html;', 'index index.php;')
if 'fastcgi_pass unix:/run/php/php7.4-fpm.sock;' not in s:
    anchor='    location / {'
    if anchor not in s: raise SystemExit('Unexpected nginx config. No changes written.')
    s=s.replace(anchor,'''    client_max_body_size 50m;
    location = /index.php {
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME $document_root/index.php;
        fastcgi_param PHP_VALUE "upload_max_filesize=50M\\npost_max_size=52M\\nmemory_limit=128M";
        fastcgi_pass unix:/run/php/php7.4-fpm.sock;
    }
    location ~ \\.php$ { return 404; }
    location ~ /\\. { deny all; }
''' + anchor,1)
p.write_text(s)
PY
if ! sudo nginx -t; then
    sudo cp -p "$backup" "$config"
    echo 'Validation failed; nginx config restored. No reload performed.' >&2
    exit 1
fi
sudo systemctl reload nginx
curl --fail --silent --show-error --resolve service.cocotoget.com:443:127.0.0.1 'https://service.cocotoget.com/index.php?op=status'
printf '\nWebsite enabled. Initial password (if newly created): %s/initial-password.txt\n' "$release_dir"
