#!/bin/bash
# meta-write must not blank a value from an empty file, and --json must not flatten nested objects.
set -u
CWP="$(cd "$(dirname "$0")" && pwd)/../scripts/cwp"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"
printf '#!/bin/bash\nexec sh -c "${*: -1}"\n' > "$T/bin/ssh"
printf '#!/bin/sh\nexec php "$FAKE_PHP" "$@"\n' > "$T/bin/wp"
chmod +x "$T/bin/ssh" "$T/bin/wp"
cat > "$T/wp.php" <<'PHP'
<?php
class WP_CLI { static function error($m){ fwrite(STDERR, "Error: $m\n"); exit(1); } }
function get_post_meta($i,$k,$s){ return unserialize(file_get_contents(getenv('FAKE_META')))[$k] ?? ''; }
function wp_slash($v){ return is_array($v) ? array_map('wp_slash',$v) : (is_string($v) ? addslashes($v) : $v); }
function un($v){ return is_array($v) ? array_map('un',$v) : (is_string($v) ? stripslashes($v) : $v); }
function update_post_meta($i,$k,$v){ $m=unserialize(file_get_contents(getenv('FAKE_META'))); $m[$k]=un($v); file_put_contents(getenv('FAKE_META'),serialize($m)); return true; }
if($argv[1]==='eval'){ eval($argv[2]); exit; }
echo json_encode(get_post_meta(1,$argv[5],true)),"\n";
PHP
export FAKE_META="$T/meta" FAKE_PHP="$T/wp.php" PATH="$T/bin:$PATH" CKLPH_WP_HOST=fake
cd "$T" || exit 1
php -r '$o=new stdClass; $o->c="red"; file_put_contents(getenv("FAKE_META"),serialize(["page"=>"[live]","arr"=>["o"=>$o]]));'
before=$(cat "$FAKE_META"); fail=0
: > empty
bash "$CWP" meta-write 12 page empty >/dev/null 2>&1
[ "$(cat "$FAKE_META")" = "$before" ] || { echo "FAIL  an empty file blanked the live value"; fail=1; }
printf '%s' "$before" > "$FAKE_META"
bash "$CWP" meta-read --json 12 arr arr.json >/dev/null 2>&1 && bash "$CWP" meta-write --json 12 arr arr.json >/dev/null 2>&1
[ "$(cat "$FAKE_META")" = "$before" ] || { echo "FAIL  --json changed a nested object into an array"; fail=1; }
exit "$fail"
