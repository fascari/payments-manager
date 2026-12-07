#!/bin/bash

set -eu
umask 077
ENGINE=${1:-"$(cd "$(dirname "$0")/.." && pwd)/bin/usdbrl"}
ENGINE="$(cd "$(dirname "$ENGINE")" && pwd)/$(basename "$ENGINE")"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/usdbrl-smoke.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
export USDBRL_CONFIG_DIR="$TMP/config"

YAHOO='https://query1.finance.yahoo.com/v8/finance/chart/USDBRL=X?range=1d&interval=1d'
AWESOME='https://economia.awesomeapi.com.br/json/last/USD-BRL'
DOWN='https://host-that-does-not-exist.invalid/x'
fails=0

call() {
  RC=0
  OUT=$(printf '%s' "$4" | USDBRL_CACHE_DIR="$1" USDBRL_YAHOO_URL="$2" USDBRL_AWESOME_URL="$3" "$ENGINE" --app-json) || RC=$?
}

run() {
  call "$1" "$2" "$3" '{"version":1,"action":"refresh"}'
}

app() {
  call "$TMP/app" "$DOWN" "$DOWN" "$1"
}

check() {
  local desc=$1
  shift
  if "$@"; then
    printf 'ok   %s\n' "$desc"
  else
    printf 'FAIL %s\n' "$desc"
    fails=$((fails + 1))
  fi
}

title() {
  printf '%s' "$OUT" | sed -E 's/.*"title":\{"text":"([^"]*)".*/\1/'
}

bar_matches() {
  [[ $(title) =~ $1 ]]
}

out_has() {
  [[ $OUT == *"$1"* ]]
}

mode_is() {
  [ "$(stat -f %Lp "$1")" = "$2" ]
}

forge_cache() {
  mkdir -p "$1"
  printf 'yahoo\t%s\t%s\t6.0\t5.0\t%s\n' "$2" "$3" "$4" >"$1/last.tsv"
}

QUOTE_RE='^US\$ [0-9]+\.[0-9]{2} (▲|▼|•) [0-9]+\.[0-9]{2}%'
NOW=$(date +%s)

echo '# Yahoo as the primary source'
run "$TMP/live" "$YAHOO" "$AWESOME"
check 'exits with status 0' [ "$RC" -eq 0 ]
check 'menu bar text looks like US$ 0.00 <arrow> 0.00%' bar_matches "$QUOTE_RE\$"
check 'source is Yahoo Finance' out_has 'Source: Yahoo Finance'
check 'cache directory is mode 700' mode_is "$TMP/live" 700
check 'cache file is mode 600' mode_is "$TMP/live/last.tsv" 600

echo '# fallback to AwesomeAPI'
run "$TMP/fallback" "$DOWN" "$AWESOME"
check 'AwesomeAPI takes over' out_has 'Source: AwesomeAPI'
check 'menu explains the fallback' out_has 'Yahoo Finance unavailable'

echo '# Yahoo pause after a failure'
run "$TMP/fallback" "$YAHOO" "$AWESOME"
check 'pause warning keeps the failure reason' out_has 'recent failure (no connection or timeout)'

echo '# no source responds, valid cache'
cp -R "$TMP/live" "$TMP/warm"
run "$TMP/warm" "$DOWN" "$DOWN"
check 'keeps the quote with ⚠' bar_matches '⚠$'
check 'exits with status 0 when sources fail' [ "$RC" -eq 0 ]

echo '# no source responds, no valid quote'
run "$TMP/none" "$DOWN" "$DOWN"
check 'no cache: shows US$ --.-- and makes up no value' bar_matches '^US\$ --\.-- ⚠$'
check 'no cache: menu explains why' out_has '⚠ No quote available: no source responded'

echo '# language selector'
forge_cache "$TMP/app" 5.90 -1.5 "$((NOW - 30))"
call "$TMP/app" "$DOWN" "$DOWN" '{"version":1,"action":"do","command":"--set-lang","args":["pt"]}'
check 'language file is mode 600' mode_is "$USDBRL_CONFIG_DIR/lang" 600
run "$TMP/app" "$DOWN" "$DOWN"
check 'pt-BR uses a decimal comma' bar_matches '^US\$ 5,90 ▼ 1,50% ⚠$'
check 'pt-BR is checked in the selector' out_has '"args":["pt"],"checked":true'
app '{"version":1,"action":"do","command":"--set-lang","args":["en"]}'

echo '# alerts'
export USDBRL_NOTIFY_LOG="$TMP/notify.log"
forge_cache "$TMP/app" 5.70 -1.0 "$NOW"
for target in 5,80 'R$ 5.60' 5.8 abc -1; do
  app "{\"version\":1,\"action\":\"alert-add\",\"value\":\"$target\"}"
done
check 'targets above and below the rate get their direction' [ "$(cat "$USDBRL_CONFIG_DIR/alerts")" = $'above 5.8\nbelow 5.6' ]
check 'alerts file is mode 600' mode_is "$USDBRL_CONFIG_DIR/alerts" 600
printf 'below 99\nabove 99\n' >"$USDBRL_CONFIG_DIR/alerts"
run "$TMP/app" "$DOWN" "$DOWN"
check 'a cached rate after a fetch failure does not fire an alert' [ ! -e "$USDBRL_NOTIFY_LOG" ]
check 'an alert that would have fired stays active' out_has '"text":"≤ R$ 99.00"'
run "$TMP/live" "$YAHOO" "$AWESOME"
check 'a fresh rate fires the alert it reached' grep -qE 'reached R\$ 99\.00 \(now R\$ [0-9]+\.[0-9]{2}\)$' "$USDBRL_NOTIFY_LOG"
check 'the fired alert is removed and the other alert is kept' [ "$(cat "$USDBRL_CONFIG_DIR/alerts")" = 'above 99' ]
app '{"version":1,"action":"do","command":"--remove-alert","args":["above","99"]}'
check 'removing the last alert deletes the file' [ ! -e "$USDBRL_CONFIG_DIR/alerts" ]
unset USDBRL_NOTIFY_LOG

echo '# refresh interval selector'
app '{"version":1,"action":"view"}'
check 'the default interval is checked' out_has '"args":["1m"],"checked":true'
check 'the view reports the interval' out_has '"interval":"1m"'
app '{"version":1,"action":"do","command":"--set-interval","args":["5m"]}'
check 'choosing 5 min stores it' [ "$(cat "$USDBRL_CONFIG_DIR/interval")" = 5m ]
check 'choosing 5 min checks it' out_has '"args":["5m"],"checked":true'
app '{"version":1,"action":"do","command":"--set-interval","args":["7m"]}'
check 'an unsupported interval is ignored' [ "$(cat "$USDBRL_CONFIG_DIR/interval")" = 5m ]

echo '# app protocol'
forge_cache "$TMP/app" 5.90 -1.5 "$NOW"
app '{"version":1,"action":"view"}'
check 'view puts the cached quote in the title' out_has '"title":{"text":"US$ 5.90 ▼ 1.50%"'
check 'view carries the dialog texts' out_has '"alert_prompt":"Notify me when USD/BRL reaches'
check 'view ends with the app items' out_has '"action":"--launch-at-login"'
run "$TMP/app" "$DOWN" "$DOWN"
check 'refresh keeps the cached quote with ⚠ when no source answers' out_has '"text":"US$ 5.90 ▼ 1.50% ⚠"'
app '{"version":1,"action":"do","command":"--set-lang","args":["pt"]}'
check 'do switches the language' out_has '"about_close":"Fechar"'
check 'do stores the language' [ "$(cat "$USDBRL_CONFIG_DIR/lang")" = pt ]
app '{"version":1,"action":"do","command":"--set-lang","args":["en"]}'
app '{"version":1,"action":"do","command":"--about"}'
check 'do refuses a command that is not listed' out_has '"error":"invalid"'
app '{"version":1,"action":"alert-add","value":"6,10"}'
check 'alert-add stores the target' [ "$(cat "$USDBRL_CONFIG_DIR/alerts")" = 'above 6.1' ]
app '{"version":1,"action":"alert-add","value":"abc"}'
check 'alert-add reports an invalid target' out_has '"error":"invalid-target"'
app '{"version":2,"action":"view"}'
check 'a protocol version mismatch is reported' out_has '"error":"version"'
rm -f "$USDBRL_CONFIG_DIR/alerts"

echo
if [ "$fails" -ne 0 ]; then
  printf '%s failure(s)\n' "$fails"
  exit 1
fi
echo 'all tests passed'
