#!/bin/bash
set -euo pipefail

assets=${1:?provide a directory with install.sh and both release binaries}
assets=$(cd "$assets" && pwd)
installer="$assets/install.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# shellcheck disable=SC2317
verify_swiftbar_refresh() (
  # shellcheck source=/dev/null
  source "$installer"
  pgrep() { [ "${SWIFTBAR_RUNNING:-1}" = 1 ]; }
  open() { printf '%s\n' "$*"; }
  pkill() { printf 'pkill %s\n' "$*"; }
  sleep() { :; }

  unset USDBRL_PLUGIN_PATH SWIFTBAR_PLUGIN_PATH
  [ "$(start_swiftbar /configured)" = '-g swiftbar://refreshallplugins' ]
  [ -z "$(USDBRL_PLUGIN_PATH=/configured/usdbrl.1m.sh start_swiftbar '')" ]
  [ -z "$(SWIFTBAR_RUNNING=0 USDBRL_PLUGIN_PATH=/configured/usdbrl.1m.sh start_swiftbar '')" ]

  local home="$work/refresh-home"
  mkdir -p "$home/$CONFIG_PATH/bin"
  render_wrapper "$VERSION" > "$home/usdbrl.1m.sh"
  cat > "$home/$CONFIG_PATH/bin/usdbrl" <<'EOF'
#!/bin/bash
set -euo pipefail
source "$installer"
pgrep() { return 0; }
open() { printf 'unexpected SwiftBar open: %s\n' "$*"; }
start_swiftbar /configured
EOF
  chmod 700 "$home/$CONFIG_PATH/bin/usdbrl"
  local output
  output=$(HOME="$home" installer="$installer" bash "$home/usdbrl.1m.sh" --about)
  [ -z "$output" ]
)

# shellcheck disable=SC2317
run_installer() (
  # shellcheck source=/dev/null
  source "$installer"
  ensure_swiftbar() { return 0; }
  verify_swiftbar() { return 0; }
  start_swiftbar() { return 0; }
  defaults() {
    case $1 in
      read)
        [ -n "$plugins" ] || return 1
        printf '%s\n' "$plugins"
        ;;
      write)
        [ "$5" = "$HOME/Library/Application Support/SwiftBar/Plugins" ]
        ;;
    esac
  }
  pgrep() { return 1; }
  sw_vers() { printf '%s\n' "${os_version:-12.0}"; }
  mv() {
    if [ "${fail_wrapper:-0}" = 1 ] && [[ ${3:-} == "$plugins"/usdbrl.*.sh ]]; then
      return 1
    fi
    # Fail only the install move. The restore move uses the .previous backup.
    if [ "${fail_binary:-0}" = 1 ] && [[ ${2:-} == *"/.usdbrl."* ]] && [[ ${2:-} != *.previous ]] &&
      [ "${3:-}" = "$config/bin/usdbrl" ]; then
      return 1
    fi
    if [ "${fail_paymentsmanager:-0}" = 1 ] && [[ ${1:-} == */PaymentsManager.app ]] &&
      [[ ${2:-} == "$config/PaymentsManager.app" ]]; then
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
      "https://github.com/fascari/payments-manager/releases/download/$expected_version/paymentsmanager-darwin-$target" | \
      "https://github.com/fascari/payments-manager/releases/download/$expected_version/paymentsmanager.zip") ;;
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
    eval "$(declare -f verify_installed_components | sed '1s/verify_installed_components/real_verify_installed_components/')"
    verify_installed_components() {
      if [ "${fail_version:-0}" = 1 ]; then
        return 1
      fi
      real_verify_installed_components "$@"
    }
    eval "$(declare -f commit_monthly_install | sed '1s/commit_monthly_install/real_commit_monthly_install/')"
    commit_monthly_install() {
      if [ "${fail_commit:-0}" = 1 ]; then
        return 1
      fi
      real_commit_monthly_install "$@"
    }
    add_login_item() {
      if [ "${fail_login:-0}" = 1 ]; then
        return 1
      fi
      return 0
    }
    start_swiftbar() {
      if [ -f "$CONFIG_DIR/$MONTHLY_DIR/$MONTHLY_MARKER" ]; then
        printf 'SwiftBar started before the monthly install committed\n' >&2
        return 1
      fi
      if [ "${fail_refresh:-0}" = 1 ]; then
        return 1
      fi
      return 0
    }
  fi
  main "$@"
)

reject_install() {
  local expected=$1
  if run_installer >"$work/rejected.log" 2>&1; then
    printf 'FAIL install succeeded, expected: %s\n' "$expected" >&2
    return 1
  fi
  grep -Fq -- "$expected" "$work/rejected.log"
}

verify_arch() {
  local target=$1 plugins config cache provider wrapper old expected_version build previous_binary
  local HOME="$work/$target/home"
  export HOME
  plugins="$HOME/SwiftBar Plugins"
  config="$HOME/Library/Application Support/usdbrl-swiftbar"
  cache="$HOME/Library/Caches/usdbrl-swiftbar"
  provider="$config/higlobe"
  wrapper="$plugins/usdbrl.5m.sh"
  expected_version=$("$assets/paymentsmanager-darwin-$target" --version)

  mkdir -p "$plugins" "$config" "$cache"
  if run_installer --converter "$work/Converter.app" >"$work/removed-alias.log" 2>&1; then
    printf 'FAIL --converter was accepted\n' >&2
    return 1
  fi
  grep -q '^Usage:' "$work/removed-alias.log"
  fail_wrapper=1 reject_install 'could not install plugin wrapper'
  [ ! -e "$config/bin/usdbrl" ]
  [ ! -e "$plugins/usdbrl.1m.sh" ]

  old='#!/bin/bash'
  printf '%s\n' "$old" >"$wrapper"
  printf 'en\n' >"$config/lang"
  printf 'above 5.80\n' >"$config/alerts"
  printf 'yahoo\t5.75\t1\t5.80\t5.70\t1795704835\n' >"$cache/last.tsv"
  mkdir -p "$provider" "$cache/higlobe"
  printf '{"last_id":1,"entries":[{"id":1,"name":"SM","cents":1000000}]}\n' >"$provider/payments.json"
  printf '{"months":[{"schema":1,"month":"2026-11"}]}\n' >"$provider/monthly-history.json"
  printf '{"rate":"5.50","checked":"2026-12-04T12:00:00Z"}\n' >"$cache/higlobe/rate.json"
  cp "$provider/payments.json" "$work/payments.json"
  cp "$provider/monthly-history.json" "$work/monthly-history.json"
  cp "$cache/higlobe/rate.json" "$work/provider-rate.json"

  os_version=11.7 reject_install 'macOS 12 or later is required'
  corrupt=1 reject_install 'checksum mismatch'
  [ "$(cat "$wrapper")" = "$old" ]
  [ ! -e "$config/bin/usdbrl" ]

  previous_binary="$config/bin/usdbrl"
  mkdir -p "$config/bin"
  printf '%s\n' 'previous binary' >"$previous_binary"
  chmod 700 "$previous_binary"
  fail_wrapper=1 reject_install 'could not install plugin wrapper'
  [ "$(cat "$previous_binary")" = 'previous binary' ]
  [ "$(stat -f %Lp "$previous_binary")" = 700 ]
  [ "$(cat "$wrapper")" = "$old" ]

  run_installer
  cmp "$config/bin/usdbrl" "$assets/paymentsmanager-darwin-$target"
  if [ -f "$assets/paymentsmanager.zip" ]; then
    local paymentsmanager="$config/PaymentsManager.app" legacy="$config/USD-BRL Payments.app"
    codesign --verify --deep --strict "$paymentsmanager"
    mv "$paymentsmanager" "$legacy"
    fail_wrapper=1 reject_install 'could not install plugin wrapper'
    codesign --verify --deep --strict "$legacy"
    [ ! -e "$paymentsmanager" ]
    run_installer
    codesign --verify --deep --strict "$paymentsmanager"
    [ ! -e "$legacy" ]
  fi
  [ "$(stat -f %Lp "$wrapper")" = 700 ]
  [ "$(stat -f %Lp "$config/bin/usdbrl")" = 700 ]
  [ "$(cat "$config/lang")" = en ]
  [ "$(cat "$config/alerts")" = 'above 5.80' ]
  [ "$(cut -f2 "$cache/last.tsv")" = 5.75 ]
  cmp "$provider/payments.json" "$work/payments.json"
  cmp "$provider/monthly-history.json" "$work/monthly-history.json"
  cmp "$cache/higlobe/rate.json" "$work/provider-rate.json"
  [ -x "$wrapper" ]
  [ -f "$config/USD-BRL Payments.app/Contents/Info.plist" ] && {
    printf 'FAIL legacy app bundle path remained after install\n' >&2
    return 1
  }
  [ -x "$config/PaymentsManager.app/Contents/MacOS/PaymentsManager" ]
  if plutil -p "$config/PaymentsManager.app/Contents/Info.plist" | grep -q 'usdbrl-converter'; then
    printf 'FAIL old URL scheme remains registered\n' >&2
    return 1
  fi
  grep -qxF '# <xbar.about>https://github.com/fascari/payments-manager</xbar.about>' "$wrapper"
  build=$(sed -n "s/^readonly PLUGIN_BUILD='\(.*\)'$/\1/p" "$installer")
  if [ -z "$build" ]; then
    build=$(shasum -a 256 "$assets/paymentsmanager-darwin-$target" | awk '{ print substr($1, 1, 12) }')
  fi
  grep -qxF "# <xbar.version>$expected_version (build $build)</xbar.version>" "$wrapper"
  grep -qxF '# <swiftbar.hideAbout>true</swiftbar.hideAbout>' "$wrapper"
  grep -qxF "export USDBRL_DISPLAY_VERSION=\"$expected_version (build $build)\"" "$wrapper"
  "$wrapper" --set-lang pt
  [ "$(cat "$config/lang")" = pt ]
  "$wrapper" --set-interval 15m
  [ -f "$plugins/usdbrl.15m.sh" ]
  [ ! -e "$wrapper" ]
  run_installer --uninstall
  [ ! -e "$plugins/usdbrl.15m.sh" ]
  [ ! -e "$config" ]
  [ ! -e "$cache" ]
  printf 'ok   install, upgrade, actions and uninstall (%s)\n' "$target"

  plugins='' run_installer --plugin "$assets/paymentsmanager-darwin-$target" --interval 30s
  cmp "$config/bin/usdbrl" "$assets/paymentsmanager-darwin-$target"
  wrapper="$HOME/Library/Application Support/SwiftBar/Plugins/usdbrl.30s.sh"
  build=$(stat -f '%Sm' -t '%Y%m%d.%H%M%S' "$assets/paymentsmanager-darwin-$target")
  grep -qxF "# <xbar.version>$expected_version (build $build)</xbar.version>" "$wrapper"
  [ "$("$wrapper" --version)" = "$expected_version" ]
  printf 'ok   local binary and default plugin directory (%s)\n' "$target"
}

stage_paymentsmanager() {
  local dest=$1 binary=$2 generation=$3
  rm -rf "$dest"
  mkdir -p "$dest/Contents/MacOS" "$dest/Contents/Resources"
  cp "$binary" "$dest/Contents/MacOS/PaymentsManager"
  chmod 755 "$dest/Contents/MacOS/PaymentsManager"
  printf '%s\n' "$generation" >"$dest/Contents/Resources/generation"
  cat >"$dest/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>PaymentsManager</string>
  <key>CFBundleIdentifier</key><string>dev.felipeascari.usdbrl.paymentsmanager</string>
  <key>CFBundleName</key><string>PaymentsManager</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLSchemes</key><array><string>usdbrl-paymentsmanager</string></array>
  </dict></array>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>2.3.4</string>
  <key>LSMinimumSystemVersion</key><string>12.0</string>
</dict></plist>
EOF
  codesign --force --sign - --deep "$dest"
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
  local target=$1 plugins config cache provider tracker marker backup binary app previous_app paymentsmanager
  local month
  local original="$work/original-tracker.json"
  local HOME="$work/monthly/home"
  export HOME
  local monthly_hooks=1
  local fail_after_migrate=0 fail_binary=0 fail_wrapper=0 fail_paymentsmanager=0
  local fail_version=0 fail_commit=0 fail_login=0 fail_refresh=0 check_blocked=0
  plugins="$HOME/SwiftBar Plugins"
  config="$HOME/Library/Application Support/usdbrl-swiftbar"
  cache="$HOME/Library/Caches/usdbrl-swiftbar"
  provider="$config/higlobe"
  tracker="$provider/monthly-withdrawals.json"
  marker="$provider/monthly-withdrawals.json.installing"
  backup="$provider/monthly-withdrawals.json.backup"
  paymentsmanager="$config/PaymentsManager.app"
  binary="$assets/paymentsmanager-darwin-$target"
  app="$work/next-paymentsmanager.app"
  previous_app="$work/previous-paymentsmanager.app"
  stage_paymentsmanager "$previous_app" "$binary" previous
  stage_paymentsmanager "$app" "$binary" next

  reset_monthly_home() {
    rm -rf "$config" "$plugins" "$cache"
    mkdir -p "$plugins" "$config/bin" "$cache"
    printf 'previous binary\n' >"$config/bin/usdbrl"
    chmod 700 "$config/bin/usdbrl"
    printf '#!/bin/bash\n' >"$plugins/usdbrl.1m.sh"
    chmod 700 "$plugins/usdbrl.1m.sh"
    /usr/bin/ditto "$previous_app" "$paymentsmanager"
    fail_after_migrate=0
    fail_binary=0
    fail_wrapper=0
    fail_paymentsmanager=0
    fail_version=0
    fail_commit=0
    fail_login=0
    fail_refresh=0
    check_blocked=0
  }

  assert_previous_install() {
    local label=$1
    [ "$(cat "$config/bin/usdbrl")" = "previous binary" ] || {
      printf 'FAIL %s: binary was not restored\n' "$label" >&2
      return 1
    }
    [ "$(cat "$paymentsmanager/Contents/Resources/generation")" = previous ] || {
      printf 'FAIL %s: paymentsmanager was not restored\n' "$label" >&2
      return 1
    }
    [ "$(cat "$plugins/usdbrl.1m.sh")" = '#!/bin/bash' ] || {
      printf 'FAIL %s: wrapper was not restored\n' "$label" >&2
      return 1
    }
    [ ! -e "$marker" ] || {
      printf 'FAIL %s: install marker remained\n' "$label" >&2
      return 1
    }
  }

  expect_tracker_rollback() {
    local label=$1
    if run_installer --plugin "$binary" --paymentsmanager "$app" --interval 1m >"$work/monthly.log" 2>&1; then
      printf 'FAIL %s: install succeeded\n' "$label" >&2
      cat "$work/monthly.log" >&2
      return 1
    fi
    cmp -s "$tracker" "$original" || {
      printf 'FAIL %s: tracker was not restored\n' "$label" >&2
      cat "$work/monthly.log" >&2
      return 1
    }
    [ ! -e "$backup" ] || {
      printf 'FAIL %s: tracker backup remained\n' "$label" >&2
      return 1
    }
    assert_previous_install "$label"
  }

  reset_monthly_home
  write_legacy_tracker "$provider"
  cp "$tracker" "$original"
  check_blocked=1
  run_installer --plugin "$binary" --paymentsmanager "$app" --interval 1m >"$work/monthly.log" 2>&1 || {
    printf 'FAIL monthly install\n' >&2
    cat "$work/monthly.log" >&2
    return 1
  }
  grep -q '"schema":2' "$tracker"
  grep -q '"prior_balance":true' "$tracker"
  grep -q '"usd":4000' "$tracker"
  [ ! -e "$marker" ]
  [ ! -e "$backup" ]
  cmp -s "$config/bin/usdbrl" "$binary"
  [ "$(cat "$paymentsmanager/Contents/Resources/generation")" = next ]
  codesign --verify --deep --strict "$paymentsmanager"
  printf 'ok   migrate an existing tracker before the paymentsmanager is current (%s)\n' "$target"

  reset_monthly_home
  mkdir -p "$provider"
  month=$(date +%Y-%m)
  cat >"$tracker" <<EOF
{"schema":2,"month":"$month","token":"current-token","entries":[{"id":"prior-1","payment_id":1,"usd":100,"missing_brl":true,"prior_balance":true}]}
EOF
  printf '%s\n' '{"schema":1,"month":"2000-01","token":"stale-backup","withdrawals":{}}' >"$backup"
  cp "$tracker" "$original"
  fail_version=1
  expect_tracker_rollback 'stale backup'
  printf 'ok   a leftover backup is not restored over the current tracker (%s)\n' "$target"

  reset_monthly_home
  check_blocked=0
  run_installer --plugin "$binary" --paymentsmanager "$app" --interval 1m >"$work/monthly.log" 2>&1 || {
    printf 'FAIL install without a tracker\n' >&2
    cat "$work/monthly.log" >&2
    return 1
  }
  [ ! -e "$tracker" ]
  [ ! -e "$marker" ]
  [ ! -e "$backup" ]
  cmp -s "$config/bin/usdbrl" "$binary"
  printf 'ok   install with no tracker leaves it absent (%s)\n' "$target"

  reset_monthly_home
  mkdir -p "$provider"
  printf '%s\n' '{"schema":1,"month":"not-a-month","token":"legacy","withdrawals":{}}' >"$tracker"
  cp "$tracker" "$original"
  expect_tracker_rollback 'invalid tracker'
  printf 'ok   invalid tracker aborts without replacing data (%s)\n' "$target"

  reset_monthly_home
  write_legacy_tracker "$provider"
  cp "$tracker" "$original"
  fail_after_migrate=1
  expect_tracker_rollback 'migration rejected'
  reset_monthly_home
  mkdir -p "$provider"
  fail_after_migrate=1
  if run_installer --plugin "$binary" --paymentsmanager "$app" --interval 1m >"$work/monthly.log" 2>&1; then
    printf 'FAIL absent tracker rollback succeeded\n' >&2
    return 1
  fi
  [ ! -e "$tracker" ]
  [ ! -e "$marker" ]
  [ ! -e "$backup" ]
  assert_previous_install 'absent tracker rollback'
  printf 'ok   pre-commit migration failure restores the tracker (%s)\n' "$target"

  reset_monthly_home
  write_legacy_tracker "$provider"
  cp "$tracker" "$original"
  fail_binary=1
  expect_tracker_rollback 'binary replacement'
  reset_monthly_home
  write_legacy_tracker "$provider"
  cp "$tracker" "$original"
  fail_wrapper=1
  expect_tracker_rollback 'wrapper replacement'
  reset_monthly_home
  write_legacy_tracker "$provider"
  cp "$tracker" "$original"
  fail_paymentsmanager=1
  expect_tracker_rollback 'paymentsmanager replacement'
  reset_monthly_home
  write_legacy_tracker "$provider"
  cp "$tracker" "$original"
  fail_version=1
  expect_tracker_rollback 'version verification'
  reset_monthly_home
  write_legacy_tracker "$provider"
  cp "$tracker" "$original"
  fail_commit=1
  expect_tracker_rollback 'commit'
  printf 'ok   each pre-commit failure restores components and tracker (%s)\n' "$target"

  reset_monthly_home
  write_legacy_tracker "$provider"
  fail_login=1
  fail_refresh=1
  if run_installer --plugin "$binary" --paymentsmanager "$app" --interval 1m --login-item >"$work/monthly.log" 2>&1; then
    printf 'FAIL post-commit refresh was reported as success\n' >&2
    return 1
  fi
  grep -q '"schema":2' "$tracker"
  grep -q '"usd":4000' "$tracker"
  [ ! -e "$marker" ]
  [ ! -e "$backup" ]
  cmp -s "$config/bin/usdbrl" "$binary"
  [ "$(cat "$paymentsmanager/Contents/Resources/generation")" = next ]
  grep -Fq 'could not add the login item' "$work/monthly.log"
  grep -Fq 'could not refresh SwiftBar' "$work/monthly.log"
  printf 'ok   post-commit refresh failure does not roll back (%s)\n' "$target"
}

verify_swiftbar_refresh
if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ]; then
  verify_arch arm64
  verify_monthly arm64
else
  printf 'skip arm64: requires Apple Silicon\n'
fi
if grep -qx "readonly RELEASE_ARCH='arm64'" "$installer"; then
  target=amd64
  plugins=''
  expected_version=''
  reject_install 'this release requires Apple Silicon'
  printf 'ok   Intel installation rejected\n'
elif arch -x86_64 /usr/bin/true 2>/dev/null; then
  verify_arch amd64
else
  printf 'skip amd64: requires Intel or Rosetta\n'
fi
