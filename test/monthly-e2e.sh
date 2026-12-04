#!/bin/bash
# Isolated protocol checks for monthly withdrawals. Does not read or write the installed tracker.
set -euo pipefail

binary=${1:?binary}
root=$(mktemp -d "${TMPDIR:-/tmp}/usdbrl-monthly-e2e.XXXXXX")
trap 'rm -rf "$root"' EXIT

fail() {
  printf 'FAIL %s\n' "$*" >&2
  exit 1
}

month=$(date +%Y-%m)
today=$(date +%Y-%m-%d)
previous=$(python3 - <<'PY'
import datetime
today = datetime.date.today().replace(day=1) - datetime.timedelta(days=1)
print(today.strftime("%Y-%m"))
PY
)

new_home() {
  local name=$1
  local home=$root/$name
  mkdir -p "$home/config/higlobe" "$home/cache/higlobe"
  printf 'en\n' >"$home/config/lang"
  python3 - "$home/cache/higlobe/rate.json" <<'PY'
import datetime, json, sys
now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump({"rate": "5.5", "checked": now}, handle)
PY
  printf '%s\n' "$home"
}

call() {
  local home=$1
  local payload=$2
  USDBRL_CONFIG_DIR="$home/config" USDBRL_CACHE_DIR="$home/cache" "$binary" --paymentsmanager-json <<<"$payload"
}

assert_json() {
  local reply=$1
  local program=$2
  printf '%s' "$reply" | python3 -c "$program" || fail "$program"
}

entry_id=00000000-0000-0000-0000-000000000002
other_id=00000000-0000-0000-0000-000000000003
export ENTRY_ID=$entry_id TODAY=$today MONTH=$month

home=$(new_home limits)
added=$(call "$home" '{"version":2,"provider":"higlobe","action":"add","name":"SM","amount":"10","request_id":"limit-payment"}')
assert_json "$added" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
assert body["version"]==2
assert body["monthly"]["estimate"]==5500
payment=body["payments"][0]
assert payment["cents"]==1000
print("ok add")
'
payment_id=$(printf '%s' "$added" | python3 -c 'import json,sys; print(json.load(sys.stdin)["payment_id"])')
token=$(printf '%s' "$added" | python3 -c 'import json,sys; print(json.load(sys.stdin)["monthly"]["token"])')

receipt=$(call "$home" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"set-receipt\",\"month_token\":\"$token\",\"payment\":{\"id\":$payment_id},\"date\":\"$today\"}")
assert_json "$receipt" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
print("ok receipt date")
'
token=$(printf '%s' "$receipt" | python3 -c 'import json,sys; print(json.load(sys.stdin)["monthly"]["token"])')

create=$(call "$home" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"create-entry\",\"month_token\":\"$token\",\"entry\":{\"id\":\"$entry_id\",\"payment_id\":$payment_id,\"usd\":900,\"missing_brl\":true}}")
assert_json "$create" '
import json,sys,os
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
rows=body["monthly"]["entries"]
assert len(rows)==1
assert rows[0]["id"]==os.environ["ENTRY_ID"]
assert rows[0]["date"]==os.environ["TODAY"]
assert rows[0]["usd"]==900
assert body["monthly"]["estimate"]==550
assert rows[0]["usd"]!=body["monthly"]["estimate"]
print("ok create")
'
retry=$(call "$home" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"create-entry\",\"month_token\":\"$token\",\"entry\":{\"id\":\"$entry_id\",\"payment_id\":$payment_id,\"usd\":900,\"missing_brl\":true}}")
assert_json "$retry" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
assert len(body["monthly"]["entries"])==1
print("ok retry")
'
token=$(printf '%s' "$retry" | python3 -c 'import json,sys; print(json.load(sys.stdin)["monthly"]["token"])')

conflict=$(call "$home" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"create-entry\",\"month_token\":\"$token\",\"entry\":{\"id\":\"$entry_id\",\"payment_id\":$payment_id,\"usd\":800,\"missing_brl\":true}}")
assert_json "$conflict" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error")=="entry-conflict", body
print("ok conflict")
'

limit=$(call "$home" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"create-entry\",\"month_token\":\"$token\",\"entry\":{\"id\":\"$other_id\",\"payment_id\":$payment_id,\"usd\":101,\"missing_brl\":true}}")
assert_json "$limit" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error")=="withdrawal-limit", body
print("ok limit")
'

edited=$(call "$home" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"edit-entry\",\"month_token\":\"$token\",\"entry\":{\"id\":\"$entry_id\",\"payment_id\":$payment_id,\"date\":\"$today\",\"usd\":400,\"brl\":2000}}")
assert_json "$edited" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
assert body["monthly"]["entries"][0]["usd"]==400
assert body["monthly"]["entries"][0]["brl"]==2000
assert body["monthly"]["estimate"]==3300
print("ok edit")
'
token=$(printf '%s' "$edited" | python3 -c 'import json,sys; print(json.load(sys.stdin)["monthly"]["token"])')

bad_date=$(call "$home" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"edit-entry\",\"month_token\":\"$token\",\"entry\":{\"id\":\"$entry_id\",\"payment_id\":$payment_id,\"date\":\"${month}-32\",\"usd\":400,\"brl\":2000}}")
assert_json "$bad_date" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error")=="invalid-withdrawal", body
print("ok invalid date")
'

outside=$(call "$home" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"edit-entry\",\"month_token\":\"$token\",\"entry\":{\"id\":\"$entry_id\",\"payment_id\":$payment_id,\"date\":\"${previous}-15\",\"usd\":400,\"brl\":2000}}")
assert_json "$outside" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error")=="invalid-withdrawal", body
print("ok outside month")
'

export PAYMENT=$payment_id
settled=$(call "$home" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"settle-month\",\"month_token\":\"$token\",\"payment\":{\"id\":$payment_id},\"settled\":true}")
assert_json "$settled" '
import json,sys,os
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
assert body["monthly"]["settled"][os.environ["PAYMENT"]] is True
print("ok settle")
'
token=$(printf '%s' "$settled" | python3 -c 'import json,sys; print(json.load(sys.stdin)["monthly"]["token"])')

blocked=$(call "$home" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"create-entry\",\"month_token\":\"$token\",\"entry\":{\"id\":\"$other_id\",\"payment_id\":$payment_id,\"usd\":100,\"missing_brl\":true}}")
assert_json "$blocked" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error")=="withdrawal-settled", body
print("ok settled blocks create")
'

removed=$(call "$home" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"remove-entry\",\"month_token\":\"$token\",\"entry\":{\"id\":\"$entry_id\",\"payment_id\":$payment_id,\"usd\":1,\"missing_brl\":true}}")
assert_json "$removed" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
assert not body["monthly"].get("entries")
print("ok remove")
'
token=$(printf '%s' "$removed" | python3 -c 'import json,sys; print(json.load(sys.stdin)["monthly"]["token"])')

reset=$(call "$home" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"reset-month\",\"month_token\":\"$token\"}")
assert_json "$reset" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
assert not body["monthly"].get("entries")
assert not body["monthly"].get("settled")
print("ok reset")
'

mismatch=$(call "$home" '{"version":1,"provider":"higlobe","action":"read"}')
assert_json "$mismatch" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error")=="version", body
assert body["version"]==2
print("ok version mismatch")
'

# Month rollover through the real binary clock: a stored previous month becomes an empty current month.
token=$(printf '%s' "$reset" | python3 -c 'import json,sys; print(json.load(sys.stdin)["monthly"]["token"])')
python3 - "$home/config/higlobe/monthly-withdrawals.json" "$previous" "$token" "$payment_id" <<'PY'
import json, sys
path, previous, token, payment = sys.argv[1:]
with open(path, encoding="utf-8") as handle:
    month = json.load(handle)
month["month"] = previous
month["token"] = token
month["entries"] = [{
    "id": "00000000-0000-0000-0000-000000000002",
    "payment_id": int(payment),
    "date": previous + "-15",
    "usd": 100,
    "missing_brl": True,
}]
month.pop("withdrawals", None)
with open(path, "w", encoding="utf-8") as handle:
    json.dump(month, handle)
PY
rolled=$(call "$home" '{"version":2,"provider":"higlobe","action":"read"}')
assert_json "$rolled" '
import json,sys,os
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
assert body["monthly"]["month"]==os.environ["MONTH"]
assert not body["monthly"].get("entries")
print("ok rollover")
'

# Legacy migration, blocked writes, and the known December split when this month is 2026-12.
legacy=$(new_home legacy)
added=$(call "$legacy" '{"version":2,"provider":"higlobe","action":"add","name":"SM","amount":"10000","request_id":"legacy-payment"}')
payment_id=$(printf '%s' "$added" | python3 -c 'import json,sys; print(json.load(sys.stdin)["payment_id"])')
python3 - "$legacy/config/higlobe/monthly-withdrawals.json" "$month" "$payment_id" <<'PY'
import json, sys
path, month, payment = sys.argv[1:]
document = {
    "schema": 1,
    "month": month,
    "token": "legacy-token",
    "withdrawals": {
        payment: {"usd": 1310833, "brl": 7302334, "missing_brl": True, "settled": False},
    },
}
with open(path, "w", encoding="utf-8") as handle:
    json.dump(document, handle)
PY
migrated=$(call "$legacy" '{"version":2,"provider":"higlobe","action":"migrate"}')
assert_json "$migrated" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
rows=body["monthly"]["entries"]
assert len(rows)==1 and rows[0].get("prior_balance") is True and rows[0].get("date") in (None,"")
assert rows[0]["usd"]==1310833 and rows[0]["brl"]==7302334
print("ok migrate")
'
[ -f "$legacy/config/higlobe/monthly-withdrawals.json.installing" ] || fail "missing install marker"
blocked=$(call "$legacy" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"create-entry\",\"month_token\":\"legacy-token\",\"entry\":{\"id\":\"$other_id\",\"payment_id\":$payment_id,\"usd\":1,\"missing_brl\":true}}")
assert_json "$blocked" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error")=="install-in-progress", body
print("ok blocked during install")
'
committed=$(call "$legacy" '{"version":2,"provider":"higlobe","action":"commit-install"}')
assert_json "$committed" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
print("ok commit")
'
[ ! -e "$legacy/config/higlobe/monthly-withdrawals.json.installing" ] || fail "marker remained"
token=$(printf '%s' "$committed" | python3 -c 'import json,sys; print(json.load(sys.stdin)["monthly"]["token"])')
prior_id=$(printf '%s' "$committed" | python3 -c 'import json,sys; print(json.load(sys.stdin)["monthly"]["entries"][0]["id"])')

if [ "$month" = "2026-12" ]; then
  split_date=2026-12-02
else
  split_date=$month-02
fi
export PRIOR=$prior_id ENTRY=$entry_id SPLIT_DATE=$split_date
split=$(call "$legacy" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"split-prior\",\"month_token\":\"$token\",\"prior_id\":\"$prior_id\",\"entry\":{\"id\":\"$entry_id\",\"payment_id\":$payment_id,\"date\":\"$split_date\",\"usd\":1000000,\"brl\":5573121}}")
assert_json "$split" '
import json,sys,os
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
rows={row["id"]: row for row in body["monthly"]["entries"]}
assert len(rows)==2
prior=rows[os.environ["PRIOR"]]
dated=rows[os.environ["ENTRY"]]
assert prior.get("prior_balance") is True and prior.get("date") in (None,"")
assert prior["usd"]==310833 and prior["brl"]==1729213
assert dated.get("prior_balance") in (None, False)
assert dated["date"]==os.environ["SPLIT_DATE"]
assert dated["usd"]==1000000 and dated["brl"]==5573121
assert prior["usd"]+dated["usd"]==1310833
assert prior["brl"]+dated["brl"]==7302334
assert body["monthly"]["estimate"]==0
print("ok split")
'
again=$(call "$legacy" "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"split-prior\",\"month_token\":\"$token\",\"prior_id\":\"$prior_id\",\"entry\":{\"id\":\"$entry_id\",\"payment_id\":$payment_id,\"date\":\"$split_date\",\"usd\":1000000,\"brl\":5573121}}")
assert_json "$again" '
import json,sys
body=json.load(sys.stdin)
assert body.get("error") in (None,""), body
assert len(body["monthly"]["entries"])==2
print("ok split retry")
'

printf 'ok isolated monthly protocol\n'
