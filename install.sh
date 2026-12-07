#!/bin/bash
set -euo pipefail
umask 077
# scripts/release.sh replaces these assignments when preparing the release installer.
readonly VERSION='v2.6.3'
readonly PAYMENTSMANAGER_SHA256='b27ee7c34cf82e2a898bed6fbc26b0d49bd647e0f6429bb90b8886da5dcd9c18'
readonly RELEASE_ARCH='arm64'

readonly REPO='fascari/payments-manager'
readonly APP_NAME='PaymentsManager.app'
readonly OLD_APP_NAME='USD-BRL Payments.app'
readonly BUNDLE_ID='dev.felipeascari.usdbrl.paymentsmanager'
readonly INTERVALS='30s 1m 5m 15m 30m'
# Only the migration and the uninstall of version 2 look at SwiftBar.
readonly SWIFTBAR_PREFS='com.ameba.SwiftBar'
readonly DEFAULT_PLUGIN_DIR="$HOME/Library/Application Support/SwiftBar/Plugins"
readonly CACHE_DIR="$HOME/Library/Caches/PaymentsManager"
readonly CONFIG_DIR="$HOME/Library/Application Support/PaymentsManager"
readonly APP_DIR="$HOME/Applications"
readonly APP_PATH="$APP_DIR/$APP_NAME"
# Version 2 kept its data here. An update renames these two directories to the two above.
readonly LEGACY_CACHE_DIR="$HOME/Library/Caches/usdbrl-swiftbar"
readonly LEGACY_CONFIG_DIR="$HOME/Library/Application Support/usdbrl-swiftbar"
readonly AGENT_DIR="$HOME/Library/LaunchAgents"
readonly AGENT="$AGENT_DIR/$BUNDLE_ID.plist"

LAST_ERROR=''

log() {
  printf '==> %s\n' "$*"
}

die() {
  LAST_ERROR=$*
  printf 'error: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Usage:
  install.sh [--login-item] [--paymentsmanager <app>] [--wait-pid <pid>] [--no-launch]
  install.sh --uninstall

  --login-item             also open Payments Manager at login
  --paymentsmanager <app>  install a locally built app instead of the release
  --wait-pid <pid>         wait for that process to exit first, as the app does when it updates itself
  --no-launch              do not open the app when the install ends
  --uninstall              remove the app, its data, cache and settings
EOF
}

require_supported_macos() {
  local version major
  version=$(sw_vers -productVersion)
  major=${version%%.*}
  if [[ ! $major =~ ^[0-9]+$ ]] || (( 10#$major < 12 )); then
    die "macOS 12 or later is required (found $version)"
  fi
}

hardware_arch() {
  if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = 1 ]; then
    printf '%s\n' arm64
  else
    printf '%s\n' amd64
  fi
}

valid_interval() {
  case " $INTERVALS " in
    *" $1 "*) return 0 ;;
    *) return 1 ;;
  esac
}

wait_for_pid() {
  local pid=$1
  for _ in $(seq 1 "${USDBRL_WAIT_ATTEMPTS:-120}"); do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.5
  done
  return 1
}

app_running() {
  pgrep -x PaymentsManager >/dev/null
}

# It never kills the app, which may hold unsaved edits behind its own confirmation.
quit_running_app() {
  app_running || return 0
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in $(seq 1 "${USDBRL_QUIT_ATTEMPTS:-40}"); do
    app_running || return 0
    sleep 0.5
  done
  return 1
}

plugin_dir() {
  local dir
  dir=$(defaults read "$SWIFTBAR_PREFS" PluginDirectory 2>/dev/null || true)
  printf '%s\n' "${dir:-$DEFAULT_PLUGIN_DIR}"
}

# Earlier versions kept the app in the data directory.
existing_app_path() {
  local candidate
  for candidate in "$APP_PATH" "$CONFIG_DIR/$APP_NAME" "$CONFIG_DIR/$OLD_APP_NAME" \
    "$LEGACY_CONFIG_DIR/$APP_NAME" "$LEGACY_CONFIG_DIR/$OLD_APP_NAME"; do
    if [ -e "$candidate" ] || [ -L "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
}

# Runs before the first rename, so refusing changes nothing.
check_data_directories() {
  local old new pair
  for pair in "$LEGACY_CONFIG_DIR|$CONFIG_DIR" "$LEGACY_CACHE_DIR|$CACHE_DIR"; do
    old=${pair%'|'*}
    new=${pair#*'|'}
    if [ -d "$old" ] && [ -e "$new" ]; then
      die "$old and $new both exist; move one of them aside and run the installer again"
    fi
  done
}

restore_data_directories() {
  local config_moved=$1 cache_moved=$2
  if [ "$config_moved" = 1 ] && [ -d "$CONFIG_DIR" ]; then
    mv "$CONFIG_DIR" "$LEGACY_CONFIG_DIR" || printf 'error: could not move %s back to %s\n' "$CONFIG_DIR" "$LEGACY_CONFIG_DIR" >&2
  fi
  if [ "$cache_moved" = 1 ] && [ -d "$CACHE_DIR" ]; then
    mv "$CACHE_DIR" "$LEGACY_CACHE_DIR" || printf 'error: could not move %s back to %s\n' "$CACHE_DIR" "$LEGACY_CACHE_DIR" >&2
  fi
}

verify_staged_app() {
  local app=$1 local_app=$2 engine="$1/Contents/Helpers/paymentsmanager" plist="$1/Contents/Info.plist"
  local executable identifier scheme version
  [ -x "$engine" ] || return 1
  codesign --verify --strict "$engine" || return 1
  codesign --verify --deep --strict "$app" || return 1
  executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist") || return 1
  identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist") || return 1
  scheme=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleURLTypes:0:CFBundleURLSchemes:0' "$plist") || return 1
  [ "$executable" = PaymentsManager ] || return 1
  [ "$identifier" = "$BUNDLE_ID" ] || return 1
  [ "$scheme" = usdbrl-paymentsmanager ] || return 1
  [ -x "$app/Contents/MacOS/PaymentsManager" ] || return 1
  version=$("$engine" --version) || return 1
  [[ $version = "$VERSION" || ( -n "$local_app" && $version = dev ) ]]
}

prepare_app() {
  local work=$1 local_app=$2 sum
  if [ -n "$local_app" ]; then
    [ -d "$local_app" ] || die "app not found: $local_app"
    /usr/bin/ditto "$local_app" "$work/$APP_NAME"
  else
    [ "$PAYMENTSMANAGER_SHA256" != unreleased ] || die "this copy of install.sh is not a release; use --paymentsmanager <app>"
    log "Downloading Payments Manager $VERSION"
    curl -q -fsSL --proto '=https' --proto-redir '=https' --tlsv1.2 --max-time 60 \
      -o "$work/paymentsmanager.zip" "https://github.com/$REPO/releases/download/$VERSION/paymentsmanager.zip" ||
      die "download failed"
    sum=$(shasum -a 256 "$work/paymentsmanager.zip" | awk '{ print $1 }')
    [ "$sum" = "$PAYMENTSMANAGER_SHA256" ] || die "checksum mismatch: expected $PAYMENTSMANAGER_SHA256, got $sum"
    log "Checksum OK"
    /usr/bin/ditto -x -k "$work/paymentsmanager.zip" "$work"
  fi
  [ -d "$work/$APP_NAME" ] || die "the download has no $APP_NAME"
  verify_staged_app "$work/$APP_NAME" "$local_app" || die "the app failed its checks: engine, signature, identity or version"
}

# Higlobe keeps the monthly tracker in its provider directory, not the config root.
readonly MONTHLY_DIR='higlobe'
readonly MONTHLY_TRACKER='monthly-withdrawals.json'
readonly MONTHLY_BACKUP='monthly-withdrawals.json.backup'
readonly MONTHLY_MARKER='monthly-withdrawals.json.installing'

paymentsmanager_action() {
  local binary=$1 action=$2 reply
  reply=$(
    printf '%s\n' "{\"version\":2,\"provider\":\"higlobe\",\"action\":\"${action}\"}" |
      USDBRL_CONFIG_DIR="$CONFIG_DIR" \
      USDBRL_CACHE_DIR="$CACHE_DIR" \
      "$binary" --paymentsmanager-json
  ) || return 1
  [ -n "$reply" ] || return 1
  case $reply in
    *'"error":'*) return 1 ;;
  esac
}

migrate_monthly_tracker() {
  local binary=$1 monthly_file=$2 record=$3
  if [ -f "$monthly_file" ]; then
    printf '1\n' >"$record"
  else
    printf '0\n' >"$record"
  fi
  paymentsmanager_action "$binary" migrate
}

commit_monthly_install() {
  paymentsmanager_action "$1" commit-install
}

after_monthly_migration() {
  return 0
}

rollback_monthly_tracker() {
  local monthly_file=$1 monthly_backup=$2 monthly_marker=$3 record=$4 restore=$5 existed
  [ "${install_committed:-0}" = 1 ] && return 0
  [ -n "$record" ] && [ -f "$record" ] || return 0
  existed=$(cat "$record")
  if [ "$existed" = 1 ]; then
    if [ "$restore" = 1 ] && [ -f "$monthly_backup" ]; then
      mv -f "$monthly_backup" "$monthly_file" || return 1
    fi
  else
    rm -f "$monthly_file" "$monthly_backup"
  fi
  rm -f "$monthly_marker"
}

verify_installed_app() {
  local app=$1 local_app=$2 expected=$3 got
  verify_staged_app "$app" "$local_app" || return 1
  got=$("$app/Contents/Helpers/paymentsmanager" --version) || return 1
  [ "$got" = "$expected" ]
}

save_component_snapshots() {
  local snapshot=$1
  mkdir -p "$snapshot"
  local app
  rm -rf "$snapshot/app" "$snapshot/app-path" "$snapshot/agent"
  app=$(existing_app_path)
  if [ -n "$app" ]; then
    /usr/bin/ditto "$app" "$snapshot/app"
    printf '%s\n' "$app" >"$snapshot/app-path"
  fi
  if [ -f "$AGENT" ]; then
    cp -p "$AGENT" "$snapshot/agent"
  fi
}

restore_component_snapshots() {
  local snapshot=$1 app_path=''
  [ -d "$snapshot" ] || return 0
  rm -rf "${APP_PATH:?}" "${CONFIG_DIR:?}/$APP_NAME" "${CONFIG_DIR:?}/$OLD_APP_NAME"
  if [ -d "$snapshot/app" ] && [ -f "$snapshot/app-path" ]; then
    app_path=$(cat "$snapshot/app-path")
    mkdir -p "${app_path%/*}"
    /usr/bin/ditto "$snapshot/app" "$app_path"
  fi
  if [ -f "$snapshot/agent" ]; then
    mkdir -p "$AGENT_DIR"
    cp -p "$snapshot/agent" "$AGENT"
  else
    rm -f "$AGENT"
  fi
}

restore_wrappers() {
  local stage=$1 plugin_dir=$2 previous
  [ -n "$stage" ] || return 0
  for previous in "$stage"/usdbrl.*.sh; do
    [ -e "$previous" ] || [ -L "$previous" ] || continue
    mv "$previous" "$plugin_dir/${previous##*/}" || return 1
  done
  rmdir "$stage"
}

cleanup_app_stage() {
  local stage=$1
  [ -n "$stage" ] || return 0
  if [ -e "$stage/previous" ] || [ -L "$stage/previous" ]; then
    log "Previous app preserved at $stage/previous"
    return 0
  fi
  rm -rf "$stage"
}

replace_app() {
  local stage=$1
  local backup="$stage/previous" previous
  previous=$(existing_app_path)
  mkdir -p "$APP_DIR" || die "could not create $APP_DIR"
  if [ -n "$previous" ]; then
    mv "$previous" "$backup" || die "could not back up the app"
  fi
  if mv "$stage/$APP_NAME" "$APP_PATH"; then
    rm -rf "$backup" "${CONFIG_DIR:?}/$APP_NAME" "${CONFIG_DIR:?}/$OLD_APP_NAME"
    return 0
  fi
  if [ -e "$backup" ] || [ -L "$backup" ]; then
    mv "$backup" "$previous" || die "could not restore the app from $backup"
  fi
  die "could not install the app"
}

write_agent() {
  local app=$APP_PATH temp="$AGENT.tmp"
  mkdir -p "$AGENT_DIR"
  rm -f "$temp"
  /usr/libexec/PlistBuddy \
    -c "Add :Label string $BUNDLE_ID" \
    -c 'Add :RunAtLoad bool true' \
    -c 'Add :ProgramArguments array' \
    -c 'Add :ProgramArguments:0 string /usr/bin/open' \
    -c 'Add :ProgramArguments:1 string -a' \
    -c "Add :ProgramArguments:2 string \"$app\"" \
    -c 'Add :ProgramArguments:3 string --args' \
    -c 'Add :ProgramArguments:4 string --background' \
    "$temp" >/dev/null || return 1
  plutil -lint "$temp" >/dev/null || return 1
  mv -f "$temp" "$AGENT"
}

launch_app() {
  open "$(existing_app_path)"
}

# A failed update after the quit puts the previous app back, so the menu bar item does not vanish.
report_failure() {
  local message=$1
  if [ -n "$(existing_app_path)" ]; then
    launch_app || true
  fi
  osascript -e "display dialog \"Payments Manager could not be updated and the previous version was restored. $message\" buttons {\"OK\"} default button 1 with icon caution" >/dev/null 2>&1 || true
}

install_late_failure() {
  printf 'error: %s\n' "$1" >&2
  if [ "${install_committed:-0}" = 1 ]; then
    late_failure=1
    return 0
  fi
  die "$1"
}

install_app() (
  local login_item=$1 local_app=$2 wait_pid=$3 launch=$4
  local work_dir app_stage='' wrapper_stage='' plugin_dir_path='' wrapper existing
  local install_committed=0 components_replaced=0 late_failure=0 app_quit=0
  local monthly_file monthly_backup monthly_marker tracker_record component_snapshot
  local monthly_restore_backup=0 interval_created=0 had_wrapper=0 expected_version staged_engine
  local interval='' name config_moved=0 cache_moved=0
  require_supported_macos

  work_dir=$(mktemp -d)
  monthly_file="$CONFIG_DIR/$MONTHLY_DIR/$MONTHLY_TRACKER"
  monthly_backup="$CONFIG_DIR/$MONTHLY_DIR/$MONTHLY_BACKUP"
  monthly_marker="$CONFIG_DIR/$MONTHLY_DIR/$MONTHLY_MARKER"
  tracker_record="$work_dir/tracker-existed"
  component_snapshot="$work_dir/component-snapshot"
  # Invoked by the EXIT trap, including after die.
  # shellcheck disable=SC2317
  install_cleanup() {
    local status=$?
    if [ "$install_committed" != 1 ]; then
      rollback_monthly_tracker "$monthly_file" "$monthly_backup" "$monthly_marker" "$tracker_record" \
        "$monthly_restore_backup"
      if [ "$components_replaced" = 1 ]; then
        restore_component_snapshots "$component_snapshot"
      fi
      if [ "$interval_created" = 1 ]; then
        rm -f "$CONFIG_DIR/interval"
      fi
      if [ -n "$wrapper_stage" ]; then
        restore_wrappers "$wrapper_stage" "$plugin_dir_path"
        wrapper_stage=''
      fi
    fi
    cleanup_app_stage "$app_stage"
    rm -rf "$work_dir"
    if [ "$install_committed" != 1 ]; then
      restore_data_directories "$config_moved" "$cache_moved"
    fi
    if [ "$status" != 0 ] && [ "$install_committed" != 1 ] && [ "$app_quit" = 1 ]; then
      report_failure "$LAST_ERROR"
    fi
    return "$status"
  }
  trap install_cleanup EXIT

  if [ -n "$wait_pid" ]; then
    wait_for_pid "$wait_pid" || die "Payments Manager did not quit, so nothing was changed"
    app_quit=1
  fi
  prepare_app "$work_dir" "$local_app"
  if app_running; then
    quit_running_app || die "close Payments Manager and run the installer again"
    app_quit=1
  fi

  plugin_dir_path=$(plugin_dir)
  if [ -d "$plugin_dir_path" ]; then
    for wrapper in "$plugin_dir_path"/usdbrl.*.sh; do
      [ -e "$wrapper" ] || [ -L "$wrapper" ] || continue
      had_wrapper=1
      name=${wrapper##*/usdbrl.}
      name=${name%.sh}
      if [ -z "$interval" ] && valid_interval "$name"; then
        interval=$name
      fi
    done
  fi

  check_data_directories
  mkdir -p "${CONFIG_DIR%/*}" "${CACHE_DIR%/*}"
  if [ -d "$LEGACY_CONFIG_DIR" ]; then
    mv "$LEGACY_CONFIG_DIR" "$CONFIG_DIR" || die "could not move $LEGACY_CONFIG_DIR to $CONFIG_DIR"
    config_moved=1
  fi
  if [ -d "$LEGACY_CACHE_DIR" ]; then
    mv "$LEGACY_CACHE_DIR" "$CACHE_DIR" || die "could not move $LEGACY_CACHE_DIR to $CACHE_DIR"
    cache_moved=1
  fi

  mkdir -p "$CONFIG_DIR"
  app_stage=$(mktemp -d "$CONFIG_DIR/.paymentsmanager-install.XXXXXX")
  /usr/bin/ditto "$work_dir/$APP_NAME" "$app_stage/$APP_NAME"
  staged_engine="$app_stage/$APP_NAME/Contents/Helpers/paymentsmanager"
  verify_staged_app "$app_stage/$APP_NAME" "$local_app" || die "could not verify the staged app"
  expected_version=$("$staged_engine" --version) || die "could not run the staged engine"

  save_component_snapshots "$component_snapshot"
  # A backup left after commit is an older pre-image. Drop it unless an install is still open.
  if [ -f "$monthly_marker" ]; then
    monthly_restore_backup=1
  else
    rm -f "$monthly_backup" || die "could not remove the monthly tracker backup"
  fi
  if ! migrate_monthly_tracker "$staged_engine" "$monthly_file" "$tracker_record"; then
    if [ -f "$monthly_backup" ]; then
      monthly_restore_backup=1
    fi
    die "could not migrate monthly withdrawals"
  fi
  if [ -f "$monthly_backup" ]; then
    monthly_restore_backup=1
  fi
  after_monthly_migration "$staged_engine" "$monthly_file" "$monthly_marker" "$monthly_backup" ||
    die "monthly migration was rejected"

  if [ "$had_wrapper" = 1 ]; then
    wrapper_stage=$(mktemp -d "$plugin_dir_path/.usdbrl-wrappers.XXXXXX")
    for wrapper in "$plugin_dir_path"/usdbrl.*.sh; do
      [ -e "$wrapper" ] || [ -L "$wrapper" ] || continue
      mv "$wrapper" "$wrapper_stage/${wrapper##*/}" || die "could not set aside the SwiftBar plugin"
    done
  fi
  if [ -n "$interval" ] && [ ! -e "$CONFIG_DIR/interval" ]; then
    printf '%s\n' "$interval" >"$CONFIG_DIR/interval"
    interval_created=1
  fi

  replace_app "$app_stage"
  components_replaced=1
  verify_installed_app "$APP_PATH" "$local_app" "$expected_version" ||
    die "installed component version mismatch"
  if commit_monthly_install "$APP_PATH/Contents/Helpers/paymentsmanager"; then
    install_committed=1
  else
    die "could not commit the monthly tracker"
  fi
  rm -f "$monthly_backup" || printf 'error: could not remove the monthly tracker backup\n' >&2
  log "Installed $APP_PATH"

  if [ -n "$wrapper_stage" ]; then
    existing=$wrapper_stage
    wrapper_stage=''
    rm -rf "$existing"
    log "Removed the SwiftBar plugin from $plugin_dir_path. SwiftBar itself was kept."
  fi
  if [ -e "$CONFIG_DIR/bin/usdbrl" ]; then
    rm -f "$CONFIG_DIR/bin/usdbrl"
    rmdir "$CONFIG_DIR/bin" 2>/dev/null || true
  fi
  if [ "$login_item" = 1 ] || [ "$had_wrapper" = 1 ] || [ -f "$AGENT" ]; then
    write_agent || install_late_failure "could not turn on launch at login; use the menu item instead"
  fi
  if [ "$launch" = 1 ]; then
    launch_app || install_late_failure "could not open Payments Manager"
  fi
  if [ "$late_failure" = 1 ]; then
    exit 1
  fi
  log "Done. Payments Manager is in the menu bar."
)

uninstall_app() {
  local dir wrapper
  quit_running_app || die "close Payments Manager and run the uninstall again"
  dir=$(plugin_dir)
  if [ -d "$dir" ]; then
    for wrapper in "$dir"/usdbrl.*.sh; do
      [ -e "$wrapper" ] || [ -L "$wrapper" ] || continue
      rm -f "$wrapper"
      log "Removed the SwiftBar plugin $wrapper"
    done
  fi
  rm -f "$AGENT"
  rm -rf "${APP_PATH:?}" "${CACHE_DIR:?}" "${CONFIG_DIR:?}" "${LEGACY_CACHE_DIR:?}" "${LEGACY_CONFIG_DIR:?}"
  log "Removed $APP_PATH, $CACHE_DIR and $CONFIG_DIR"
}

main() {
  export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin
  local login_item=0 local_app='' wait_pid='' launch=1 mode=install
  while [ $# -gt 0 ]; do
    case $1 in
      --login-item) login_item=1 ;;
      --paymentsmanager)
        local_app=${2:?--paymentsmanager needs an app}
        shift
        ;;
      --wait-pid)
        wait_pid=${2:?--wait-pid needs a process id}
        shift
        ;;
      --no-launch) launch=0 ;;
      --uninstall) mode=uninstall ;;
      -h | --help) usage; return ;;
      *) usage >&2; return 1 ;;
    esac
    shift
  done
  if [ -n "$wait_pid" ] && [[ ! $wait_pid =~ ^[0-9]+$ ]]; then
    die "invalid process id: $wait_pid"
  fi

  [ "$(uname -s)" = Darwin ] || die "macOS only"
  if [ "$mode" = install ] && [ "$RELEASE_ARCH" = arm64 ] && [ "$(hardware_arch)" != arm64 ]; then
    die "this release requires Apple Silicon"
  fi
  case $mode in
    install) install_app "$login_item" "$local_app" "$wait_pid" "$launch" ;;
    uninstall) uninstall_app ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
