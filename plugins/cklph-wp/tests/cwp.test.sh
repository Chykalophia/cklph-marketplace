#!/bin/bash
# Local checks for scripts/cwp. No network: a fake `ssh` on PATH logs its arguments instead of
# connecting. Run from anywhere:
#   bash plugins/cklph-wp/tests/cwp.test.sh
# Exit 0 = all pass.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
CWP="$HERE/../scripts/cwp"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/proj"
LOG="$TMP/ssh.log"
# Fake ssh: log one line per call; `-O check` says "no master" so MUX mode opens one; else succeed.
# It also plays the remote end of `put`: `base64 -d > PATH` decodes stdin into $FAKE_REMOTE, and
# `wc -c < PATH` prints its size. FAKE_DROP=1 mimics the Flywheel gateway losing the payload
# (reads stdin, writes nothing, still exits 0). With FAKE_META set, meta commands go through a real
# shell to a fake `wp`, which runs the PHP that cwp sent against stubs of the WordPress functions.
cat > "$TMP/bin/ssh" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE_SSH_LOG"
for a in "$@"; do [ "$a" = check ] && exit 1; done
cmd="${*: -1}"
case "$cmd" in
    "base64 -d > "*)
        if [ "${FAKE_DROP:-0}" = 1 ]; then cat > /dev/null; else base64 -d > "$FAKE_REMOTE"; fi ;;
    "wc -c < "*) wc -c < "$FAKE_REMOTE"; exit $? ;;
    "wp eval "*|"wp post meta get "*)
        [ -n "${FAKE_META:-}" ] || exit 0
        if [ "${FAKE_DROP:-0}" = 1 ]; then cat > /dev/null; sh -c "$cmd" < /dev/null
        elif [ "${FAKE_DROP:-0}" = half ]; then head -c 8 | sh -c "$cmd"
        elif [ "${FAKE_DROP:-0}" = silent ]; then cat > /dev/null
        else sh -c "$cmd"; fi
        exit $? ;;
esac
exit 0
SH
cat > "$TMP/bin/wp" <<'SH'
#!/bin/sh
exec php "$FAKE_WP_PHP" "$@"
SH
cat > "$TMP/wp.php" <<'PHP'
<?php
class WP_CLI { static function error($m){ fwrite(STDERR, "Error: $m\n"); exit(1); } }
function meta_all(){ return unserialize(file_get_contents(getenv('FAKE_META'))); }
function get_post_meta($id,$key,$single){ return meta_all()[$id][$key] ?? ''; }
function wp_slash($v){ return is_array($v) ? array_map('wp_slash',$v) : (is_string($v) ? addslashes($v) : $v); }
function wp_unslash($v){ return is_array($v) ? array_map('wp_unslash',$v) : (is_string($v) ? stripslashes($v) : $v); }
function update_post_meta($id,$key,$v){
    if(getenv('FAKE_REJECT')) return false;
    $m=meta_all(); $m[$id][$key]=wp_unslash($v); file_put_contents(getenv('FAKE_META'),serialize($m)); return true;
}
if($argv[1]==='eval'){ eval($argv[2]); exit(0); }
$v=get_post_meta($argv[4],$argv[5],true);
if($v==='') exit(1);
if(in_array('--format=json',$argv,true)) echo json_encode($v),"\n";
else echo is_string($v) ? $v : var_export($v,true),"\n";
PHP
chmod +x "$TMP/bin/ssh" "$TMP/bin/wp"
pass=0; fail=0
want() {
    if [ "$2" = "$3" ]; then pass=$((pass + 1)); printf 'PASS  %s\n' "$1"
    else fail=$((fail + 1)); printf 'FAIL  %s (got %s, want %s)\n' "$1" "$2" "$3"; fi
}
# run_cwp <MUX value or "unset"> <args...>: runs cwp in an empty project dir with the fake ssh.
# PERSIST/MAXLIFE are pinned to known-valid values so a value inherited from the caller's shell
# cannot fail the MUX checks before they test what they mean to; tests that need another value
# pass it through EXTRA_ENV (e.g. EXTRA_ENV="CKLPH_WP_PERSIST=0").
run_cwp() {
    local mux="$1"; shift
    local muxenv=(CKLPH_WP_MUX="$mux")
    [ "$mux" = unset ] && muxenv=()
    : > "$LOG"
    # shellcheck disable=SC2086  # EXTRA_ENV is a deliberate list of VAR=value words
    (cd "$TMP/proj" && env -u CKLPH_WP_MUX -u CKLPH_WP_PERSIST -u CKLPH_WP_MAXLIFE \
        PATH="$TMP/bin:$PATH" FAKE_SSH_LOG="$LOG" FAKE_WP_PHP="$TMP/wp.php" ${muxenv[@]+"${muxenv[@]}"} \
        CKLPH_WP_HOST=fake-host CKLPH_WP_CM="$TMP/cm" CKLPH_WP_PERSIST=60 CKLPH_WP_MAXLIFE=1 \
        ${EXTRA_ENV:-} bash "$CWP" "$@")
}
cm_mode() { grep -o 'ControlMaster=[a-z]*' "$LOG" | sort -u | tr '\n' ' ' | sed 's/ $//'; }

echo "== CKLPH_WP_MUX: only exactly 1 enables multiplexing"
for v in unset "" 0 no true yes 01; do
    run_cwp "$v" wp option get siteurl >/dev/null 2>"$TMP/err"
    want "MUX=${v:-<empty>} -> per-command connection" "$(cm_mode)" "ControlMaster=no"
done
run_cwp 0 status >"$TMP/out" 2>&1
want "MUX=0 status reports no-mux" "$(grep -c 'no-mux (default)' "$TMP/out")" 1
run_cwp yes status >/dev/null 2>"$TMP/err"
want "MUX=yes warns it stays off" "$(grep -c 'multiplexing stays OFF' "$TMP/err")" 1
run_cwp 0 status >/dev/null 2>"$TMP/err"
want "MUX=0 does not warn" "$(grep -c 'stays OFF' "$TMP/err")" 0
run_cwp 1 wp option get siteurl >/dev/null 2>&1
want "MUX=1 -> bounded master" "$(cm_mode)" "ControlMaster=auto"
want "MUX=1 opened the master (-fN)" "$(grep -c -- '-fN fake-host' "$LOG")" 1
run_cwp 1 down >/dev/null 2>&1
run_cwp 1 status >/dev/null 2>&1 || true
for bad in "CKLPH_WP_MAXLIFE=5;id" CKLPH_WP_MAXLIFE=0 CKLPH_WP_PERSIST=0 CKLPH_WP_PERSIST=00 CKLPH_WP_PERSIST=-5; do
    EXTRA_ENV="$bad" run_cwp 1 up >/dev/null 2>&1
    want "$bad rejected (exit 2)" "$?" 2
    want "$bad never reached ssh" "$(wc -l < "$LOG" | tr -d ' ')" 0
done
EXTRA_ENV="CKLPH_WP_PERSIST=45" run_cwp 1 up >/dev/null 2>&1
want "PERSIST=45 accepted" "$?" 0
want "PERSIST=45 passed to ssh as ControlPersist=45" "$(grep -o 'ControlPersist=[0-9]*' "$LOG" | sort -u)" "ControlPersist=45"
run_cwp 1 down >/dev/null 2>&1

# The watchdog closes the master by itself, so its socket path must reach it as data.
EXTRA_ENV="CKLPH_WP_MAXLIFE=1 CKLPH_WP_CM=cm';touch\${IFS}RAN;'" run_cwp 1 up >/dev/null 2>&1
sleep 2
want "a quote in the socket path is not run by the watchdog" "$([ -e "$TMP/proj/RAN" ] && echo ran || echo none)" none

echo "== meta keys"
for k in _elementor_data my.key ns:key a-b; do
    run_cwp unset meta-read 12 "$k" >/dev/null 2>&1
    want "key '$k' accepted" "$?" 0
    want "key '$k' reached ssh quoted" "$(grep -cF "wp post meta get 12 '$k'" "$LOG")" 1
done
for k in --debug -x 'x;touch y' 'a b'; do
    run_cwp unset meta-read 12 "$k" >/dev/null 2>&1
    want "key '$k' rejected (exit 2)" "$?" 2
    want "key '$k' never reached ssh" "$(wc -l < "$LOG" | tr -d ' ')" 0
done
if run_cwp unset meta-read 12 '' >/dev/null 2>&1; then r=accepted; else r=rejected; fi
want "empty key rejected (usage error)" "$r" rejected
want "empty key never reached ssh" "$(wc -l < "$LOG" | tr -d ' ')" 0

echo "== put: binary survives the wire, a dropped payload fails loudly"
# Binary with NUL bytes and every byte value: the shape a gateway drops when sent raw.
head -c 300000 /dev/urandom > "$TMP/blob.bin"
printf '\000\001\377' >> "$TMP/blob.bin"
REMOTE_PATH="/www/wp-content/uploads/it's a file.bin"
rm -f "$TMP/remote.bin"
EXTRA_ENV="FAKE_REMOTE=$TMP/remote.bin" run_cwp unset put "$TMP/blob.bin" "$REMOTE_PATH" >/dev/null 2>"$TMP/err"
want "put exits 0 on a verified upload" "$?" 0
if cmp -s "$TMP/blob.bin" "$TMP/remote.bin"; then r=identical; else r=different; fi
want "put delivers the exact bytes" "$r" identical
want "put sends base64, never raw cat" "$(grep -c 'base64 -d > ' "$LOG")" 1
want "put remote path is single-quoted" "$(grep -cF "base64 -d > '/www/wp-content/uploads/it'\\''s a file.bin'" "$LOG")" 1
want "put reports the byte count" "$(grep -c "(300003 bytes)" "$TMP/err")" 1
rm -f "$TMP/remote.bin"
EXTRA_ENV="FAKE_REMOTE=$TMP/remote.bin FAKE_DROP=1" run_cwp unset put "$TMP/blob.bin" /www/x.bin >/dev/null 2>"$TMP/err"
want "put exits 2 when the gateway drops the payload" "$?" 2
want "put says the upload is incomplete" "$(grep -c 'upload incomplete' "$TMP/err")" 1
want "put does not claim success on a drop" "$(grep -c 'uploaded ->' "$TMP/err")" 0

EXTRA_ENV="FAKE_REMOTE=$TMP/no-such.bin FAKE_DROP=1" run_cwp unset put "$TMP/blob.bin" /www/x.bin >/dev/null 2>"$TMP/err"
want "put names a file that is missing on the server" "$(grep -c 'is missing bytes' "$TMP/err")" 1

echo "== ./.cklph-wp is read as data, never run"
CFG="$TMP/proj/.cklph-wp"
NOHOST="CKLPH_WP_HOST="   # the harness exports a host, and a different one in the file is an error
cfg_host() { grep -o 'cfg-[a-z]*' "$LOG" | sort -u; }
for line in 'CKLPH_WP_HOST=cfg-host' 'export CKLPH_WP_HOST="cfg-host"' "CKLPH_WP_HOST='cfg-host'  # staging" 'CKLPH_WP_HOST=cfg-host # staging' $'CKLPH_WP_HOST=cfg-host\r'; do
    printf '# connection\n\n%s' "$line" > "$CFG"
    EXTRA_ENV="$NOHOST" run_cwp unset wp option get siteurl >/dev/null 2>&1
    want "config accepted: ${line%$'\r'}" "$(cfg_host)" cfg-host
done
printf 'CKLPH_WP_HOST=cfg-host\nCKLPH_WP_MUX=1\nCKLPH_WP_PERSIST=45\n' > "$CFG"
EXTRA_ENV="$NOHOST" run_cwp unset up >/dev/null 2>&1
want "config sets MUX and PERSIST" "$(grep -o 'ControlPersist=[0-9]*' "$LOG" | sort -u)" "ControlPersist=45"
EXTRA_ENV="$NOHOST" run_cwp unset down >/dev/null 2>&1
run_cwp unset wp option get siteurl >/dev/null 2>"$TMP/err"
want "a host that differs from the exported one exits 2" "$?" 2
want "and names both hosts" "$(grep -c "cfg-host.*fake-host" "$TMP/err")" 1
want "and never reaches ssh" "$(wc -l < "$LOG" | tr -d ' ')" 0
printf 'CKLPH_WP_HOST=fake-host\nCKLPH_WP_MUX=1\n' > "$CFG"
run_cwp unset wp option get siteurl >/dev/null 2>&1
want "the same host in both places is fine" "$?" 0
run_cwp 0 wp option get siteurl >/dev/null 2>&1
want "an exported MUX=0 beats the file" "$(cm_mode)" "ControlMaster=no"
run_cwp "" wp option get siteurl >/dev/null 2>&1
want "an exported empty MUX beats the file" "$(cm_mode)" "ControlMaster=no"
printf 'CKLPH_WP_MUX=1\nCKLPH_WP_PERSIST=999999999\nCKLPH_WP_MAXLIFE=999999999\n' > "$CFG"
EXTRA_ENV="CKLPH_WP_PERSIST= CKLPH_WP_MAXLIFE=" run_cwp unset up >/dev/null 2>"$TMP/err"
want "the file cannot raise the default limits" "$(grep -c 'idle-close 90s, hard cap 600s' "$TMP/err")" 1
want "and cwp says so for each one" "$(grep -c 'can only lower it' "$TMP/err")" 2
EXTRA_ENV="CKLPH_WP_PERSIST= CKLPH_WP_MAXLIFE=" run_cwp unset down >/dev/null 2>&1
for line in 'touch PWNED' 'CKLPH_WP_HOST=x; touch PWNED' 'CKLPH_WP_HOST=$(touch PWNED)' 'CKLPH_WP_HOST="$(touch PWNED)"' 'CKLPH_WP_HOST=x touch PWNED' \
            'CKLPH_WP_MAXLIFE=99999999999999999999' 'CKLPH_WP_PERSIST=0' 'PATH=.' 'CKLPH_WP_CM=/etc/passwd' 'CKLPH_WP_HOST=-oProxyCommand=x' "CKLPH_WP_HOST=a'b"; do
    printf '%s\n' "$line" > "$CFG"
    run_cwp unset wp option get siteurl >/dev/null 2>&1
    want "config rejected (exit 2): $line" "$?" 2
    want "config never reached ssh: $line" "$(wc -l < "$LOG" | tr -d ' ')" 0
done
run_cwp unset help >/dev/null 2>&1
want "help works with a bad config" "$?" 0
want "no config line was executed" "$([ -e "$TMP/proj/PWNED" ] && echo ran || echo none)" none
rm -f "$CFG"

echo "== meta-write is verified; arrays need --json"
if command -v php >/dev/null 2>&1; then
    export FAKE_META="$TMP/meta.ser"
    # shellcheck disable=SC2016  # PHP variables
    php -r '$m=[12=>["_elementor_data"=>"[old]","settings"=>["a"=>"it\u{27}s \\ x","n"=>[1,true]],"obj"=>new ArrayObject([1])]]; file_put_contents(getenv("FAKE_META"),serialize($m));'
    stored() { php -r '$m=unserialize(file_get_contents(getenv("FAKE_META"))); echo json_encode($m[12][$argv[1]]);' "$1"; }
    printf '[{"t":"it'"'"'s \\"q\\" \\u00e9 $x `id` %%s"}]' > "$TMP/new.json"
    run_cwp unset meta-write 12 _elementor_data "$TMP/new.json" >"$TMP/out" 2>"$TMP/err"
    want "meta-write exits 0 on a verified write" "$?" 0
    want "meta-write reports the byte count" "$(grep -c "stored $(wc -c < "$TMP/new.json" | tr -d ' ') bytes" "$TMP/out")" 1
    run_cwp unset meta-read 12 _elementor_data "$TMP/back.json" >/dev/null 2>&1
    if cmp -s "$TMP/new.json" "$TMP/back.json"; then r=identical; else r=different; fi
    want "meta-write then meta-read gives the same bytes" "$r" identical
    before=$(stored _elementor_data)
    for drop in 1 half silent; do
        EXTRA_ENV="FAKE_DROP=$drop" run_cwp unset meta-write 12 _elementor_data "$TMP/blob.bin" >/dev/null 2>&1
        want "meta-write exits 2 when the payload is lost ($drop)" "$?" 2
        want "the live value survives a lost payload ($drop)" "$(stored _elementor_data)" "$before"
    done
    printf 'other' > "$TMP/other.txt"
    EXTRA_ENV="FAKE_REJECT=1" run_cwp unset meta-write 12 _elementor_data "$TMP/other.txt" >/dev/null 2>&1
    want "meta-write exits 2 when WordPress keeps the old value" "$?" 2

    run_cwp unset meta-read 12 settings "$TMP/dump.txt" >/dev/null 2>"$TMP/err"
    want "plain meta-read of an array exits 2" "$?" 2
    want "and names --json" "$(grep -c 'meta-read --json 12 settings' "$TMP/err")" 1
    before=$(stored settings)
    run_cwp unset meta-write 12 settings "$TMP/other.txt" >/dev/null 2>&1
    want "a string over an array is refused" "$?" 2
    want "the array is untouched" "$(stored settings)" "$before"
    run_cwp unset meta-read --json 12 settings "$TMP/arr.json" >/dev/null 2>&1
    want "meta-read --json exits 0" "$?" 0
    run_cwp unset meta-write --json 12 settings "$TMP/arr.json" >/dev/null 2>&1
    want "meta-write --json exits 0" "$?" 0
    want "an array round-trips unchanged" "$(stored settings)" "$before"
    run_cwp unset meta-write --json 12 _elementor_data "$TMP/arr.json" >/dev/null 2>&1
    want "--json over a string value is refused" "$?" 2
    printf ' \n' > "$TMP/blank"
    before=$(stored _elementor_data)
    run_cwp unset meta-write 12 _elementor_data "$TMP/blank" >/dev/null 2>"$TMP/err"
    want "a whitespace-only file is refused" "$?" 2
    want "and the message names --allow-empty" "$(grep -c -- '--allow-empty' "$TMP/err")" 1
    want "the live value survives a blank file" "$(stored _elementor_data)" "$before"
    : > "$TMP/empty"
    run_cwp unset meta-write --allow-empty 12 _elementor_data "$TMP/empty" >/dev/null 2>&1
    want "--allow-empty blanks the value" "$?:$(stored _elementor_data)" '0:""'
    # shellcheck disable=SC2016  # PHP variables
    php -r '$m=unserialize(file_get_contents(getenv("FAKE_META"))); $m[12]["settings"]=["a"=>"\xff"]; file_put_contents(getenv("FAKE_META"),serialize($m));'
    rm -f "$TMP/bad.json"
    run_cwp unset meta-read --json 12 settings "$TMP/bad.json" >/dev/null 2>&1
    want "meta-read --json exits 2 on a value that JSON cannot hold" "$?:$([ -e "$TMP/bad.json" ] && echo file || echo none)" 2:none
    unset FAKE_META
    bash "$HERE/meta-write-loss.test.sh"
    want "meta-write-loss.test.sh" "$?" 0
else
    fail=$((fail + 1)); echo "FAIL  php not found: the meta-write checks need it"
fi

echo "passed=$pass failed=$fail"
[ "$fail" = 0 ]
