#!/bin/bash
set -euo pipefail

assets=${1:?provide a directory with install.sh, paymentsmanager.zip and the release binaries}
assets=$(cd "$assets" && pwd)
installer="$assets/install.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# shellcheck disable=SC2317
run_installer() (
  # shellcheck source=/dev/null
  source "$installer"
  defaults() {
    case $1 in
      read)
        [ -n "$plugins" ] || return 1
        printf '%s\n' "$plugins"
        ;;
      *)
        printf 'unexpected defaults %s\n' "$*" >&2
        return 1
        ;;
    esac
  }
  app_running() {
    [ "$(cat "$work/app-running" 2>/dev/null || echo 0)" = 1 ]
  }
  osascript() {
    case $* in
      *'to quit'*)
        printf 'quit\n' >>"$work/osascript.log"
        [ "${stubborn:-0}" = 1 ] || printf '0\n' >"$work/app-running"
        ;;
      *'display dialog'*)
        printf '%s\n' "$*" >>"$work/dialog.log"
        ;;
    esac
  }
  sleep() { :; }
  sw_vers() { printf '%s\n' "${os_version:-12.0}"; }
  launch_app() {
    [ "${fail_launch:-0}" = 0 ] || return 1
    printf 'launched\n' >>"$work/launch.log"
  }
  mv() {
    if [ "${fail_wrapper:-0}" = 1 ] && [[ ${2:-} == */.usdbrl-wrappers.* ]]; then
      return 1
    fi
    if [ "${fail_app:-0}" = 1 ] && [[ ${1:-} == */PaymentsManager.app ]] &&
      [[ ${2:-} == "$app_path" ]]; then
      return 1
    fi
    command mv "$@"
  }
  sysctl() {
    if [ "$target" = arm64 ]; then
      printf '1\n'
      return
    fi
    printf 'unknown oid\n' >&2
    return 1
  }
  curl() {
    local output='' url=''
    while [ "$#" -gt 0 ]; do
      case $1 in
        -o) output=$2; shift ;;
        https://*) url=$1 ;;
      esac
      shift
    done
    case $url in
      "https://github.com/fascari/payments-manager/releases/download/$release_version/paymentsmanager.zip") ;;
      *) return 1 ;;
    esac
    cp "$assets/${url##*/}" "$output"
    if [ "${corrupt:-0}" = 1 ]; then
      printf 'invalid\n' >>"$output"
    fi
  }
  if [ "${monthly_hooks:-0}" = 1 ]; then
    after_monthly_migration() {
      local binary=$1 reply
      if [ "${fail_after_migrate:-0}" = 1 ]; then
        return 1
      fi
      if [ "${check_blocked:-0}" != 1 ]; then
        return 0
      fi
      if [ ! -f "$3" ] || [ ! -f "$4" ]; then
        return 1
      fi
      reply=$(
        printf '%s\n' '{"version":2,"provider":"higlobe","action":"create-entry","month_token":"legacy-token","entry":{"id":"00000000-0000-0000-0000-000000000002","payment_id":1,"usd":1,"missing_brl":true}}' |
          USDBRL_CONFIG_DIR="$CONFIG_DIR" USDBRL_CACHE_DIR="$CACHE_DIR" "$binary" --paymentsmanager-json
      ) || return 1
      case $reply in
        *'"error":"install-in-progress"'*) ;;
        *)
          printf 'monthly write was not blocked: %s\n' "$reply" >&2
          return 1
          ;;
      esac
    }
    eval "$(declare -f verify_installed_app | sed '1s/verify_installed_app/real_verify_installed_app/')"
    verify_installed_app() {
      if [ "${fail_version:-0}" = 1 ]; then
        return 1
      fi
      real_verify_installed_app "$@"
    }
    eval "$(declare -f commit_monthly_install | sed '1s/commit_monthly_install/real_commit_monthly_install/')"
    commit_monthly_install() {
      if [ "${fail_commit:-0}" = 1 ]; then
        return 1
      fi
      real_commit_monthly_install "$@"
    }
    eval "$(declare -f write_agent | sed '1s/write_agent/real_write_agent/')"
    write_agent() {
      if [ "${fail_agent:-0}" = 1 ]; then
        return 1
      fi
      real_write_agent "$@"
    }
  fi
  main "$@"
)

reject_install() {
  local expected=$1
  shift
  if run_installer "$@" >"$work/rejected.log" 2>&1; then
    printf 'FAIL install succeeded, expected: %s\n' "$expected" >&2
    return 1
  fi
  grep -Fq -- "$expected" "$work/rejected.log" || {
    printf 'FAIL expected "%s" in:\n' "$expected" >&2
    cat "$work/rejected.log" >&2
    return 1
  }
}

verify_arch() {
  local target=$1 plugins config cache legacy_config legacy_cache app_path wrapper old release_version agent stranger
  local HOME="$work/$target/home"
  export HOME
  plugins="$HOME/SwiftBar Plugins"
  legacy_config="$HOME/Library/Application Support/usdbrl-swiftbar"
  legacy_cache="$HOME/Library/Caches/usdbrl-swiftbar"
  config="$HOME/Library/Application Support/PaymentsManager"
  cache="$HOME/Library/Caches/PaymentsManager"
  app_path="$HOME/Applications/PaymentsManager.app"
  wrapper="$plugins/usdbrl.5m.sh"
  agent="$HOME/Library/LaunchAgents/dev.felipeascari.usdbrl.paymentsmanager.plist"
  release_version=$("$assets/paymentsmanager-darwin-$target" --version)
  rm -f "$work/app-running" "$work/launch.log" "$work/osascript.log" "$work/dialog.log"

  mkdir -p "$plugins" "$legacy_config/bin" "$legacy_cache"
  for flag in --converter --plugin --interval; do
    if run_installer "$flag" x >"$work/removed-flag.log" 2>&1; then
      printf 'FAIL %s was accepted\n' "$flag" >&2
      return 1
    fi
    grep -q '^Usage:' "$work/removed-flag.log"
  done

  old='#!/bin/bash'
  printf '%s\n' "$old" >"$wrapper"
  printf 'previous binary\n' >"$legacy_config/bin/usdbrl"
  chmod 700 "$legacy_config/bin/usdbrl"
  stage_app "$legacy_config/PaymentsManager.app" "$assets/paymentsmanager-darwin-$target" previous
  printf 'en\n' >"$legacy_config/lang"
  printf 'above 5.80\n' >"$legacy_config/alerts"
  printf 'private\n' >"$legacy_config/total-visibility"
  printf 'yahoo\t5.75\t1\t5.80\t5.70\t1795704835\n' >"$legacy_cache/last.tsv"
  mkdir -p "$legacy_config/higlobe" "$legacy_cache/higlobe"
  printf '{"last_id":1,"entries":[{"id":1,"name":"SM","cents":1000000}]}\n' >"$legacy_config/higlobe/payments.json"
  printf '{"months":[{"schema":1,"month":"2026-11"}]}\n' >"$legacy_config/higlobe/monthly-history.json"
  printf '{"rate":"5.50","checked":"2026-12-04T12:00:00Z"}\n' >"$legacy_cache/higlobe/rate.json"
  stranger="$plugins/other-plugin.5m.sh"
  printf '#!/bin/bash\n' >"$stranger"
  snapshot_data "$legacy_config" "$legacy_cache" "$work/data-before"

  assert_untouched() {
    local label=$1
    [ "$(cat "$wrapper")" = "$old" ] || { printf 'FAIL %s: wrapper changed\n' "$label" >&2; return 1; }
    [ "$(cat "$legacy_config/bin/usdbrl")" = 'previous binary' ] || { printf 'FAIL %s: bin/usdbrl changed\n' "$label" >&2; return 1; }
    [ "$(cat "$legacy_config/PaymentsManager.app/Contents/Resources/generation")" = previous ] || { printf 'FAIL %s: previous app changed\n' "$label" >&2; return 1; }
    [ ! -e "$app_path" ] || { printf 'FAIL %s: app appeared\n' "$label" >&2; return 1; }
    [ ! -e "$config" ] || { printf 'FAIL %s: new config directory appeared\n' "$label" >&2; return 1; }
    [ ! -e "$cache" ] || { printf 'FAIL %s: new cache directory appeared\n' "$label" >&2; return 1; }
    [ ! -e "$legacy_config/interval" ] || { printf 'FAIL %s: interval appeared\n' "$label" >&2; return 1; }
    [ ! -e "$agent" ] || { printf 'FAIL %s: login agent appeared\n' "$label" >&2; return 1; }
    [ ! -e "$work/launch.log" ] || { printf 'FAIL %s: app was launched\n' "$label" >&2; return 1; }
    same_data "$legacy_config" "$legacy_cache" "$work/data-before" "$label"
  }

  os_version=11.7 reject_install 'macOS 12 or later is required'
  assert_untouched 'old macOS'
  corrupt=1 reject_install 'checksum mismatch'
  assert_untouched 'corrupt download'
  fail_wrapper=1 reject_install 'could not set aside the SwiftBar plugin'
  assert_untouched 'wrapper cannot be moved'
  printf 'ok   rejected installs change nothing, and a late failure gives the old directories back (%s)\n' "$target"

  mkdir -p "$config"
  reject_install 'both exist'
  [ -z "$(find "$config" -mindepth 1)" ] || { printf 'FAIL the new directory was written to\n' >&2; return 1; }
  rmdir "$config"
  mkdir -p "$cache"
  reject_install 'both exist'
  rmdir "$cache"
  assert_untouched 'both directories exist'
  printf 'ok   an old and a new directory side by side stop the install before any change (%s)\n' "$target"

  printf '1\n' >"$work/app-running"
  stubborn=1 reject_install 'close Payments Manager'
  assert_untouched 'app refuses to quit'
  printf 'ok   an app that does not quit blocks the install (%s)\n' "$target"

  printf '1\n' >"$work/app-running"
  run_installer
  grep -q '^quit$' "$work/osascript.log"
  codesign --verify --deep --strict "$app_path"
  codesign --verify --strict "$app_path/Contents/Helpers/paymentsmanager"
  [ "$("$app_path/Contents/Helpers/paymentsmanager" --version)" = "$release_version" ]
  [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_path/Contents/Info.plist")" = "$release_version" ]
  [ ! -e "$wrapper" ]
  [ -f "$stranger" ]
  [ ! -e "$legacy_config" ]
  [ ! -e "$legacy_cache" ]
  [ ! -e "$config/PaymentsManager.app" ]
  [ ! -e "$config/bin/usdbrl" ]
  [ "$(cat "$config/interval")" = 5m ]
  [ -f "$agent" ]
  [ "$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:2' "$agent")" = "$app_path" ]
  [ "$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:4' "$agent")" = --background ]
  [ "$(/usr/libexec/PlistBuddy -c 'Print :RunAtLoad' "$agent")" = true ]
  [ "$(cat "$work/launch.log")" = launched ]
  same_data "$config" "$cache" "$work/data-before" 'upgrade'
  [ -z "$(find "$plugins" -maxdepth 1 -name '.usdbrl-wrappers.*')" ]
  [ -z "$(find "$config" -maxdepth 1 -name '.paymentsmanager-install.*')" ]
  printf 'ok   upgrade from a SwiftBar install moves the data and keeps every file (%s)\n' "$target"

  mv "$app_path" "$config/USD-BRL Payments.app"
  rm -f "$work/launch.log"
  run_installer
  codesign --verify --deep --strict "$app_path"
  [ ! -e "$config/USD-BRL Payments.app" ]
  [ "$(cat "$config/interval")" = 5m ]
  [ -f "$agent" ]
  same_data "$config" "$cache" "$work/data-before" 'second install'
  printf 'ok   a second install is idempotent and replaces the legacy app name (%s)\n' "$target"

  /usr/bin/ditto "$app_path" "$config/USD-BRL Payments.app"
  /usr/bin/ditto "$app_path" "$config/PaymentsManager.app"
  run_installer
  [ ! -e "$config/USD-BRL Payments.app" ]
  [ ! -e "$config/PaymentsManager.app" ]
  codesign --verify --deep --strict "$app_path"
  printf 'ok   a stale copy next to the current app is removed (%s)\n' "$target"

  rm -f "$work/launch.log"
  run_installer --no-launch
  [ ! -e "$work/launch.log" ]
  printf 'ok   --no-launch does not open the app (%s)\n' "$target"

  printf '#!/bin/bash\n' >"$plugins/usdbrl.15m.sh"
  mkdir -p "$legacy_config" "$legacy_cache"
  run_installer --uninstall
  [ ! -e "$plugins/usdbrl.15m.sh" ]
  [ -f "$stranger" ]
  [ -d "$plugins" ]
  [ ! -e "$config" ]
  [ ! -e "$cache" ]
  [ ! -e "$legacy_config" ]
  [ ! -e "$legacy_cache" ]
  [ ! -e "$app_path" ]
  [ ! -e "$agent" ]
  printf 'ok   uninstall removes the app, data, login agent and leftovers, and keeps SwiftBar (%s)\n' "$target"

  run_installer
  [ ! -e "$agent" ]
  [ ! -e "$config/interval" ]
  run_installer --login-item
  [ -f "$agent" ]
  printf 'ok   a fresh install has no login agent unless asked (%s)\n' "$target"
  rm -f "$agent"
  rm -rf "$config" "$cache" "$app_path"
}

snapshot_data() {
  local config=$1 cache=$2 dest=$3 file
  rm -rf "$dest"
  mkdir -p "$dest/config" "$dest/cache"
  while read -r file; do
    mkdir -p "$dest/config/$(dirname "$file")"
    cp -p "$config/$file" "$dest/config/$file"
  done < <(cd "$config" && find . -type f ! -path './bin/*' ! -path './PaymentsManager.app/*')
  while read -r file; do
    mkdir -p "$dest/cache/$(dirname "$file")"
    cp -p "$cache/$file" "$dest/cache/$file"
  done < <(cd "$cache" && find . -type f)
}

# Fails when a data file changed, vanished or was added. The app, the engine copy,
# the interval file and the login agent are installer outputs and are not data.
same_data() {
  local config=$1 cache=$2 before=$3 label=$4 file
  while read -r file; do
    cmp -s "$before/config/$file" "$config/$file" || {
      printf 'FAIL %s: %s changed or vanished\n' "$label" "$file" >&2
      return 1
    }
  done < <(cd "$before/config" && find . -type f)
  while read -r file; do
    cmp -s "$before/cache/$file" "$cache/$file" || {
      printf 'FAIL %s: cache %s changed or vanished\n' "$label" "$file" >&2
      return 1
    }
  done < <(cd "$before/cache" && find . -type f)
}

stage_app() {
  local dest=$1 engine=$2 generation=$3
  rm -rf "$dest"
  mkdir -p "$dest/Contents/MacOS" "$dest/Contents/Helpers" "$dest/Contents/Resources"
  cp "$engine" "$dest/Contents/MacOS/PaymentsManager"
  cp "$engine" "$dest/Contents/Helpers/paymentsmanager"
  chmod 755 "$dest/Contents/MacOS/PaymentsManager" "$dest/Contents/Helpers/paymentsmanager"
  printf '%s\n' "$generation" >"$dest/Contents/Resources/generation"
  cat >"$dest/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>PaymentsManager</string>
  <key>CFBundleIdentifier</key><string>dev.felipeascari.usdbrl.paymentsmanager</string>
  <key>CFBundleName</key><string>Payments Manager</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLSchemes</key><array><string>usdbrl-paymentsmanager</string></array>
  </dict></array>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2.3.4</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
</dict></plist>
EOF
  codesign --force --sign - "$dest/Contents/Helpers/paymentsmanager"
  codesign --force --sign - "$dest"
}

write_legacy_tracker() {
  local dir=$1
  local month
  month=$(date +%Y-%m)
  mkdir -p "$dir"
  cat >"$dir/payments.json" <<'EOF'
{"last_id":1,"entries":[{"id":1,"revision":1,"name":"SM","cents":1000000}]}
EOF
  cat >"$dir/monthly-withdrawals.json" <<EOF
{"schema":1,"month":"$month","token":"legacy-token","withdrawals":{"1":{"usd":4000,"missing_brl":true}}}
EOF
}

verify_monthly() {
  local target=$1 plugins config cache legacy_config legacy_cache lprovider ltracker lmarker lbackup
  local tracker marker backup binary app previous_app app_path agent
  local month release_version
  local original="$work/original-tracker.json"
  local HOME="$work/monthly/home"
  export HOME
  local monthly_hooks=1
  local fail_after_migrate=0 fail_wrapper=0 fail_app=0 fail_version=0 fail_commit=0 fail_agent=0 fail_launch=0
  local check_blocked=0
  plugins="$HOME/SwiftBar Plugins"
  legacy_config="$HOME/Library/Application Support/usdbrl-swiftbar"
  legacy_cache="$HOME/Library/Caches/usdbrl-swiftbar"
  config="$HOME/Library/Application Support/PaymentsManager"
  cache="$HOME/Library/Caches/PaymentsManager"
  lprovider="$legacy_config/higlobe"
  ltracker="$lprovider/monthly-withdrawals.json"
  lmarker="$ltracker.installing"
  lbackup="$ltracker.backup"
  tracker="$config/higlobe/monthly-withdrawals.json"
  marker="$tracker.installing"
  backup="$tracker.backup"
  app_path="$HOME/Applications/PaymentsManager.app"
  agent="$HOME/Library/LaunchAgents/dev.felipeascari.usdbrl.paymentsmanager.plist"
  binary="$assets/paymentsmanager-darwin-$target"
  release_version=$("$binary" --version)
  app="$work/next-paymentsmanager.app"
  previous_app="$work/previous-paymentsmanager.app"
  stage_app "$previous_app" "$binary" previous
  stage_app "$app" "$binary" next
  rm -f "$work/app-running"

  reset_monthly_home() {
    rm -rf "$config" "$cache" "$legacy_config" "$legacy_cache" "$plugins" "$HOME/Library/LaunchAgents" "$HOME/Applications"
    mkdir -p "$plugins" "$legacy_config/bin" "$legacy_cache"
    printf 'previous binary\n' >"$legacy_config/bin/usdbrl"
    chmod 700 "$legacy_config/bin/usdbrl"
    printf '#!/bin/bash\n' >"$plugins/usdbrl.1m.sh"
    chmod 700 "$plugins/usdbrl.1m.sh"
    /usr/bin/ditto "$previous_app" "$legacy_config/PaymentsManager.app"
    rm -f "$work/launch.log" "$work/dialog.log"
    fail_after_migrate=0
    fail_wrapper=0
    fail_app=0
    fail_version=0
    fail_commit=0
    fail_agent=0
    fail_launch=0
    check_blocked=0
  }

  assert_previous_install() {
    local label=$1
    [ "$(cat "$legacy_config/bin/usdbrl")" = "previous binary" ] || {
      printf 'FAIL %s: bin/usdbrl was not kept\n' "$label" >&2
      return 1
    }
    [ "$(cat "$legacy_config/PaymentsManager.app/Contents/Resources/generation")" = previous ] || {
      printf 'FAIL %s: app was not restored\n' "$label" >&2
      return 1
    }
    [ "$(cat "$plugins/usdbrl.1m.sh")" = '#!/bin/bash' ] || {
      printf 'FAIL %s: wrapper was not restored\n' "$label" >&2
      return 1
    }
    [ ! -e "$config" ] || {
      printf 'FAIL %s: the new config directory remained\n' "$label" >&2
      return 1
    }
    [ ! -e "$cache" ] || {
      printf 'FAIL %s: the new cache directory remained\n' "$label" >&2
      return 1
    }
    [ ! -e "$app_path" ] || {
      printf 'FAIL %s: the new app remained\n' "$label" >&2
      return 1
    }
    [ ! -e "$legacy_config/interval" ] || {
      printf 'FAIL %s: interval file remained\n' "$label" >&2
      return 1
    }
    [ ! -e "$agent" ] || {
      printf 'FAIL %s: login agent remained\n' "$label" >&2
      return 1
    }
    [ ! -e "$lmarker" ] || {
      printf 'FAIL %s: install marker remained\n' "$label" >&2
      return 1
    }
    [ -z "$(find "$plugins" -maxdepth 1 -name '.usdbrl-wrappers.*')" ] || {
      printf 'FAIL %s: wrapper stage remained\n' "$label" >&2
      return 1
    }
    [ -z "$(find "$legacy_config" -maxdepth 1 -name '.paymentsmanager-install.*')" ] || {
      printf 'FAIL %s: install stage remained\n' "$label" >&2
      return 1
    }
  }

  expect_tracker_rollback() {
    local label=$1
    if run_installer --paymentsmanager "$app" >"$work/monthly.log" 2>&1; then
      printf 'FAIL %s: install succeeded\n' "$label" >&2
      cat "$work/monthly.log" >&2
      return 1
    fi
    cmp -s "$ltracker" "$original" || {
      printf 'FAIL %s: tracker was not restored\n' "$label" >&2
      cat "$work/monthly.log" >&2
      return 1
    }
    [ ! -e "$lbackup" ] || {
      printf 'FAIL %s: tracker backup remained\n' "$label" >&2
      return 1
    }
    assert_previous_install "$label"
  }

  reset_monthly_home
  write_legacy_tracker "$lprovider"
  cp "$ltracker" "$original"
  check_blocked=1
  run_installer --paymentsmanager "$app" >"$work/monthly.log" 2>&1 || {
    printf 'FAIL monthly install\n' >&2
    cat "$work/monthly.log" >&2
    return 1
  }
  grep -q '"schema":2' "$tracker"
  grep -q '"prior_balance":true' "$tracker"
  grep -q '"usd":4000' "$tracker"
  [ ! -e "$marker" ]
  [ ! -e "$backup" ]
  [ ! -e "$legacy_config" ]
  [ "$(cat "$app_path/Contents/Resources/generation")" = next ]
  [ ! -e "$config/bin/usdbrl" ]
  [ ! -e "$config/PaymentsManager.app" ]
  [ ! -e "$plugins/usdbrl.1m.sh" ]
  [ "$(cat "$config/interval")" = 1m ]
  codesign --verify --deep --strict "$app_path"
  printf 'ok   migrate an existing tracker before the app is current (%s)\n' "$target"

  reset_monthly_home
  mkdir -p "$lprovider"
  month=$(date +%Y-%m)
  cat >"$ltracker" <<EOF
{"schema":2,"month":"$month","token":"current-token","entries":[{"id":"prior-1","payment_id":1,"usd":100,"missing_brl":true,"prior_balance":true}]}
EOF
  printf '%s\n' '{"schema":1,"month":"2000-01","token":"stale-backup","withdrawals":{}}' >"$lbackup"
  cp "$ltracker" "$original"
  fail_version=1
  expect_tracker_rollback 'stale backup'
  printf 'ok   a leftover backup is not restored over the current tracker (%s)\n' "$target"

  reset_monthly_home
  run_installer --paymentsmanager "$app" >"$work/monthly.log" 2>&1 || {
    printf 'FAIL install without a tracker\n' >&2
    cat "$work/monthly.log" >&2
    return 1
  }
  [ ! -e "$tracker" ]
  [ ! -e "$marker" ]
  [ ! -e "$backup" ]
  [ "$(cat "$app_path/Contents/Resources/generation")" = next ]
  printf 'ok   install with no tracker leaves it absent (%s)\n' "$target"

  reset_monthly_home
  mkdir -p "$lprovider"
  printf '%s\n' '{"schema":1,"month":"not-a-month","token":"legacy","withdrawals":{}}' >"$ltracker"
  cp "$ltracker" "$original"
  expect_tracker_rollback 'invalid tracker'
  printf 'ok   invalid tracker aborts without replacing data (%s)\n' "$target"

  reset_monthly_home
  write_legacy_tracker "$lprovider"
  cp "$ltracker" "$original"
  fail_after_migrate=1
  expect_tracker_rollback 'migration rejected'
  reset_monthly_home
  mkdir -p "$lprovider"
  fail_after_migrate=1
  if run_installer --paymentsmanager "$app" >"$work/monthly.log" 2>&1; then
    printf 'FAIL absent tracker rollback succeeded\n' >&2
    return 1
  fi
  [ ! -e "$ltracker" ]
  [ ! -e "$lmarker" ]
  [ ! -e "$lbackup" ]
  assert_previous_install 'absent tracker rollback'
  printf 'ok   pre-commit migration failure restores the tracker (%s)\n' "$target"

  reset_monthly_home
  write_legacy_tracker "$lprovider"
  cp "$ltracker" "$original"
  fail_wrapper=1
  expect_tracker_rollback 'wrapper cannot be moved'
  reset_monthly_home
  write_legacy_tracker "$lprovider"
  cp "$ltracker" "$original"
  fail_app=1
  expect_tracker_rollback 'app replacement'
  reset_monthly_home
  write_legacy_tracker "$lprovider"
  cp "$ltracker" "$original"
  fail_version=1
  expect_tracker_rollback 'version verification'
  reset_monthly_home
  write_legacy_tracker "$lprovider"
  cp "$ltracker" "$original"
  fail_commit=1
  expect_tracker_rollback 'commit'
  [ ! -e "$work/launch.log" ] || {
    printf 'FAIL the app was launched by a failed install\n' >&2
    return 1
  }
  printf 'ok   each pre-commit failure restores directories, app, wrapper and tracker (%s)\n' "$target"

  reset_monthly_home
  write_legacy_tracker "$lprovider"
  fail_agent=1
  fail_launch=1
  if run_installer --paymentsmanager "$app" >"$work/monthly.log" 2>&1; then
    printf 'FAIL post-commit failure was reported as success\n' >&2
    return 1
  fi
  grep -q '"schema":2' "$tracker"
  grep -q '"usd":4000' "$tracker"
  [ ! -e "$marker" ]
  [ ! -e "$backup" ]
  [ "$(cat "$app_path/Contents/Resources/generation")" = next ]
  grep -Fq 'could not turn on launch at login' "$work/monthly.log"
  grep -Fq 'could not open Payments Manager' "$work/monthly.log"
  printf 'ok   post-commit failure does not roll back (%s)\n' "$target"

  reset_monthly_home
  write_legacy_tracker "$lprovider"
  cp "$ltracker" "$original"
  fail_app=1
  sleep 30 &
  local waited=$!
  if USDBRL_WAIT_ATTEMPTS=2 run_installer --paymentsmanager "$app" --wait-pid "$waited" >"$work/monthly.log" 2>&1; then
    kill "$waited" 2>/dev/null || true
    printf 'FAIL an app that never quits was waited for successfully\n' >&2
    return 1
  fi
  kill "$waited" 2>/dev/null || true
  grep -Fq 'did not quit, so nothing was changed' "$work/monthly.log"
  assert_previous_install 'app never quits'
  printf 'ok   a process that does not exit blocks the update (%s)\n' "$target"

  reset_monthly_home
  write_legacy_tracker "$lprovider"
  cp "$ltracker" "$original"
  fail_app=1
  sleep 0.1 &
  waited=$!
  wait "$waited"
  rm -f "$work/launch.log" "$work/dialog.log"
  if run_installer --paymentsmanager "$app" --wait-pid "$waited" >"$work/monthly.log" 2>&1; then
    printf 'FAIL update after the quit succeeded\n' >&2
    return 1
  fi
  cmp -s "$ltracker" "$original"
  assert_previous_install 'failure after the app quit'
  [ "$(cat "$work/launch.log")" = launched ] || {
    printf 'FAIL the previous app was not reopened\n' >&2
    return 1
  }
  grep -Fq 'could not be updated and the previous version was restored' "$work/dialog.log"
  printf 'ok   a failure after the app quit restores it, reopens it and says so (%s)\n' "$target"
}

if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ]; then
  verify_arch arm64
  verify_monthly arm64
else
  printf 'skip arm64: requires Apple Silicon\n'
fi
if grep -qx "readonly RELEASE_ARCH='arm64'" "$installer"; then
  target=amd64
  plugins=''
  release_version=''
  reject_install 'this release requires Apple Silicon'
  printf 'ok   Intel installation rejected\n'
elif arch -x86_64 /usr/bin/true 2>/dev/null; then
  verify_arch amd64
else
  printf 'skip amd64: requires Intel or Rosetta\n'
fi
