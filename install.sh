#!/bin/bash
set -euo pipefail
umask 077
# scripts/release.sh replaces these assignments when preparing the release installer.
readonly VERSION='v2.6.2'
readonly PLUGIN_BUILD='20261204.192928'
readonly PLUGIN_ASSET_PREFIX='paymentsmanager-darwin'
readonly PLUGIN_SHA256_ARM64='a3094316fa05f1261aee37cc0459b2e24fa379495db3bbd2840f64c07efac690'
readonly PLUGIN_SHA256_AMD64='b72648fbd734a75449003aace80f1f6adee76bfddd987948bb601ec46b933e82'
readonly PAYMENTSMANAGER_SHA256='bfa3c1ff012024f556d06a7f973c19a1d3c099b5d13f606425f15acb0a4cf018'
readonly RELEASE_ARCH='arm64'

readonly REPO='fascari/payments-manager'
readonly APP='/Applications/SwiftBar.app'
readonly SWIFTBAR_TEAM_ID='X93LWC49WV'
readonly PREFS='com.ameba.SwiftBar'
readonly DEFAULT_PLUGIN_DIR="$HOME/Library/Application Support/SwiftBar/Plugins"
readonly CACHE_DIR="$HOME/Library/Caches/usdbrl-swiftbar"
readonly CONFIG_PATH='Library/Application Support/usdbrl-swiftbar'
readonly CONFIG_DIR="$HOME/$CONFIG_PATH"

log() {
  printf '==> %s\n' "$*"
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Usage:
  install.sh [--login-item] [--interval <n>] [--plugin <file>] [--paymentsmanager <app>]
  install.sh --uninstall

  --login-item     also start SwiftBar at login (macOS may ask for Automation permission)
  --interval <n>   refresh interval (30s, 1m, 5m, 1h...); keeps the installed one, or 1m
  --plugin <file>  install a local Go binary instead of downloading the release asset
  --paymentsmanager <app>  install a local paymentsmanager app alongside a local plugin
  --uninstall      remove the plugin and its cache and settings, keeping SwiftBar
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

ensure_swiftbar() {
  if [ -d "$APP" ]; then
    log "SwiftBar already installed"
    return
  fi
  command -v brew >/dev/null || die "Homebrew is required to install SwiftBar: https://brew.sh"
  log "Installing SwiftBar from the official Homebrew cask"
  brew install --cask swiftbar
  [ -d "$APP" ] || die "SwiftBar not found at $APP after installation"
}

verify_swiftbar() {
  local team
  log "Verifying SwiftBar signature and notarization"
  codesign --verify --deep --strict "$APP" 2>/dev/null || die "SwiftBar code signature is invalid"
  team=$(codesign -dv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')
  [ "$team" = "$SWIFTBAR_TEAM_ID" ] || die "SwiftBar is signed by an unexpected team: ${team:-none}"
  spctl --assess --type execute -vv "$APP" 2>&1 | grep -q 'source=Notarized Developer ID' ||
    die "Gatekeeper does not accept SwiftBar as a notarized app"
}

configured_plugin_dir() {
  defaults read "$PREFS" PluginDirectory 2>/dev/null || true
}

download_plugin() {
  local dest=$1 arch=$2 expected=$3 sum
  [ "$expected" != unreleased ] || die "this copy of install.sh is not a release; use --plugin <file>"
  log "Downloading the plugin $VERSION for $arch"
  curl -q -fsSL --proto '=https' --proto-redir '=https' --tlsv1.2 --max-time 60 \
    -o "$dest" "https://github.com/$REPO/releases/download/$VERSION/$PLUGIN_ASSET_PREFIX-$arch" ||
    die "download failed"
  sum=$(shasum -a 256 "$dest" | awk '{ print $1 }')
  [ "$sum" = "$expected" ] || die "checksum mismatch: expected $expected, got $sum"
  log "Checksum OK"
}

prepare_binary() {
  local dest=$1 local_plugin=$2 arch expected cpu format version
  arch=$(hardware_arch)
  case $arch in
    arm64)
      expected=$PLUGIN_SHA256_ARM64
      cpu=arm64
      ;;
    amd64)
      expected=$PLUGIN_SHA256_AMD64
      cpu=x86_64
      ;;
  esac

  if [ -n "$local_plugin" ]; then
    [ -f "$local_plugin" ] || die "plugin file not found: $local_plugin"
    cp -- "$local_plugin" "$dest"
  else
    download_plugin "$dest" "$arch" "$expected"
  fi
  format=$(file -b "$dest")
  [ "$format" = "Mach-O 64-bit executable $cpu" ] || die "expected a macOS $arch binary, got: $format"
  chmod 700 "$dest"
  version=$("$dest" --version) || die "could not run the plugin on this Mac"
  if [[ $version = "$VERSION" || ( -n "$local_plugin" && $version = dev ) ]]; then
    return
  fi
  die "plugin version mismatch: expected $VERSION, got $version"
}

render_wrapper() {
  local display_version=$1
  cat <<EOF
#!/bin/bash
# <xbar.title>USD/BRL</xbar.title>
# <xbar.version>$display_version</xbar.version>
# <xbar.desc>USD/BRL exchange rate in the menu bar, with source fallback and a local cache.</xbar.desc>
# <xbar.author>Felipe Ascari</xbar.author>
# <xbar.about>https://github.com/$REPO</xbar.about>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideLastUpdated>true</swiftbar.hideLastUpdated>
# <swiftbar.hideAbout>true</swiftbar.hideAbout>

export USDBRL_DISPLAY_VERSION="$display_version"
binary="\$HOME/$CONFIG_PATH/bin/usdbrl"
EOF
  cat <<'EOF'
if [ ! -x "$binary" ]; then
  printf '%s\n' 'US$ --.-- ⚠' '---' 'USD/BRL binary missing. Run the installer again.'
  exit 0
fi
export USDBRL_PLUGIN_PATH="$0"
exec "$binary" "$@"
EOF
}

cleanup_install() {
  local work_dir=$1 staged_binary=$2 staged_wrapper=$3
  [ -z "$staged_wrapper" ] || rm -f "$staged_wrapper"
  [ -z "$staged_binary" ] || rm -f "$staged_binary"
  rm -f "$work_dir/plugin"
  rm -rf "$work_dir/PaymentsManager.app" "$work_dir/paymentsmanager.zip"
  rmdir "$work_dir"
}

prepare_paymentsmanager() {
  local work=$1 local_app=$2 local_plugin=$3 sum
  if [ -n "$local_app" ]; then
    [ -n "$local_plugin" ] || die "--paymentsmanager requires --plugin"
    /usr/bin/ditto "$local_app" "$work/PaymentsManager.app"
  elif [ -z "$local_plugin" ] && [ "$PAYMENTSMANAGER_SHA256" != unreleased ]; then
    curl -q -fsSL --proto '=https' --proto-redir '=https' --tlsv1.2 --max-time 60 \
      -o "$work/paymentsmanager.zip" "https://github.com/$REPO/releases/download/$VERSION/paymentsmanager.zip" ||
      die "paymentsmanager download failed"
    sum=$(shasum -a 256 "$work/paymentsmanager.zip" | awk '{ print $1 }')
    [ "$sum" = "$PAYMENTSMANAGER_SHA256" ] || die "paymentsmanager checksum mismatch"
    /usr/bin/ditto -x -k "$work/paymentsmanager.zip" "$work"
  else
    return 0
  fi
  [ -x "$work/PaymentsManager.app/Contents/MacOS/PaymentsManager" ] || die "paymentsmanager executable missing"
  codesign --verify --deep --strict "$work/PaymentsManager.app" || die "invalid paymentsmanager signature"
}

cleanup_paymentsmanager_stage() {
  local stage=$1
  [ -n "$stage" ] || return 0
  if [ -e "$stage/previous" ] || [ -L "$stage/previous" ]; then
    log "Previous paymentsmanager preserved at $stage/previous"
    return 0
  fi
  rm -rf "$stage"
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

replace_with_paymentsmanager() {
  local staged=$1 staged_wrapper=$2 wrapper=$3
  local app="$CONFIG_DIR/PaymentsManager.app"
  local old_app="$CONFIG_DIR/USD-BRL Payments.app"
  local backup="$PAYMENTSMANAGER_STAGE/previous"
  local previous=''
  if [ -e "$app" ] || [ -L "$app" ]; then
    previous=$app
  elif [ -e "$old_app" ] || [ -L "$old_app" ]; then
    previous=$old_app
  fi
  if [ -n "$previous" ]; then
    mv "$previous" "$backup" || die "could not back up the paymentsmanager"
  fi
  if mv "$PAYMENTSMANAGER_STAGE/PaymentsManager.app" "$app"; then
    if (replace_plugin "$staged" "$staged_wrapper" "$wrapper"); then
      rm -rf "$backup" "$old_app"
      return
    fi
    mv "$app" "$PAYMENTSMANAGER_STAGE/PaymentsManager.app" || die "could not move the new paymentsmanager out of the way"
  fi
  if [ -e "$backup" ] || [ -L "$backup" ]; then
    mv "$backup" "$previous" || die "could not restore the paymentsmanager from $backup"
  fi
  die "could not install paymentsmanager and plugin"
}

add_login_item() {
  log "Adding SwiftBar to the login items (macOS may ask to let this terminal control System Events)"
  osascript -e 'tell application "System Events" to if not (exists login item "SwiftBar") then make login item at end with properties {path:"/Applications/SwiftBar.app", hidden:false}' >/dev/null ||
    return 1
}

start_swiftbar() {
  local previous_dir=$1
  if [ -n "${USDBRL_PLUGIN_PATH:-}" ]; then
    # SwiftBar refreshes the menu after this plugin action exits.
    return 0
  fi
  if ! pgrep -xq SwiftBar; then
    log "Opening SwiftBar"
    open -a "$APP"
    return
  fi
  if [ -n "$previous_dir" ]; then
    open -g 'swiftbar://refreshallplugins'
    return
  fi
  log "Restarting SwiftBar to load the new plugin directory"
  pkill -x SwiftBar
  sleep 1
  open -a "$APP"
}

installed_interval() {
  local plugin_dir=$1 wrapper
  for wrapper in "$plugin_dir"/usdbrl.*.sh; do
    [ -e "$wrapper" ] || break
    wrapper=${wrapper##*/usdbrl.}
    printf '%s\n' "${wrapper%.sh}"
    return
  done
  printf '%s\n' 1m
}

replace_plugin() {
  local staged_binary=$1 staged_wrapper=$2 wrapper=$3
  local binary="$CONFIG_DIR/bin/usdbrl" backup="$1.previous"
  [ ! -d "$binary" ] || die "binary path is a directory: $binary"
  [ ! -d "$wrapper" ] || die "wrapper path is a directory: $wrapper"
  if [ -e "$binary" ] || [ -L "$binary" ]; then
    ln -P -- "$binary" "$backup" || die "could not back up the previous binary"
  fi

  if ! mv -f "$staged_binary" "$binary"; then
    rm -f "$backup"
    die "could not install plugin binary: $binary"
  fi
  if mv -f "$staged_wrapper" "$wrapper"; then
    rm -f "$backup"
    return
  fi

  if [ -e "$backup" ] || [ -L "$backup" ]; then
    mv -f "$backup" "$binary" ||
      die "could not install plugin wrapper or restore the binary; previous binary is at $backup"
  else
    rm -f "$binary" ||
      die "could not install plugin wrapper or remove the new binary at $binary"
  fi
  die "could not install plugin wrapper: $wrapper"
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

verify_staged_components() {
  local binary=$1 wrapper=$2 app=$3 executable identifier scheme
  "$binary" --version >/dev/null || return 1
  bash -n "$wrapper" || return 1
  [ -n "$app" ] || return 0
  codesign --verify --deep --strict "$app" || return 1
  executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist") || return 1
  identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist") || return 1
  scheme=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleURLTypes:0:CFBundleURLSchemes:0' "$app/Contents/Info.plist") || return 1
  [ "$executable" = PaymentsManager ] || return 1
  [ "$identifier" = dev.felipeascari.usdbrl.paymentsmanager ] || return 1
  [ "$scheme" = usdbrl-paymentsmanager ] || return 1
  [ -x "$app/Contents/MacOS/PaymentsManager" ]
}

verify_installed_components() {
  local binary=$1 wrapper=$2 display_version=$3 app=$4 expected=$5 got
  got=$("$binary" --version) || return 1
  [ "$got" = "$expected" ] || return 1
  grep -qxF "# <xbar.version>$display_version</xbar.version>" "$wrapper" || return 1
  verify_staged_components "$binary" "$wrapper" "$app"
}

save_component_snapshots() {
  local snapshot=$1 binary=$2 wrapper=$3
  mkdir -p "$snapshot"
  rm -f "$snapshot/binary" "$snapshot/wrapper" "$snapshot/app-path"
  rm -rf "$snapshot/app"
  if [ -e "$binary" ]; then
    cp -p "$binary" "$snapshot/binary"
  fi
  if [ -e "$wrapper" ]; then
    cp -p "$wrapper" "$snapshot/wrapper"
  fi
  if [ -e "$CONFIG_DIR/PaymentsManager.app" ]; then
    /usr/bin/ditto "$CONFIG_DIR/PaymentsManager.app" "$snapshot/app"
    printf '%s\n' "$CONFIG_DIR/PaymentsManager.app" >"$snapshot/app-path"
  elif [ -e "$CONFIG_DIR/USD-BRL Payments.app" ]; then
    /usr/bin/ditto "$CONFIG_DIR/USD-BRL Payments.app" "$snapshot/app"
    printf '%s\n' "$CONFIG_DIR/USD-BRL Payments.app" >"$snapshot/app-path"
  fi
}

restore_component_snapshots() {
  local snapshot=$1 binary=$2 wrapper=$3 app_path=''
  [ -d "$snapshot" ] || return 0
  if [ -f "$snapshot/binary" ]; then
    cp -p "$snapshot/binary" "$binary"
    chmod 700 "$binary"
  else
    rm -f "$binary"
  fi
  if [ -f "$snapshot/wrapper" ]; then
    cp -p "$snapshot/wrapper" "$wrapper"
    chmod 700 "$wrapper"
  else
    rm -f "$wrapper"
  fi
  rm -rf "$CONFIG_DIR/PaymentsManager.app" "$CONFIG_DIR/USD-BRL Payments.app"
  if [ -d "$snapshot/app" ] && [ -f "$snapshot/app-path" ]; then
    app_path=$(cat "$snapshot/app-path")
    /usr/bin/ditto "$snapshot/app" "$app_path"
  fi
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

install_late_failure() {
  printf 'error: %s\n' "$1" >&2
  if [ "${install_committed:-0}" = 1 ]; then
    late_failure=1
    return 0
  fi
  die "$1"
}

install_plugin() (
  local interval=$1 local_plugin=$2 login_item=$3
  local work_dir staged_binary='' staged_wrapper=''
  local previous_dir plugin_dir wrapper existing
  local build=$PLUGIN_BUILD
  local install_committed=0 components_replaced=0 late_failure=0
  local monthly_file='' monthly_backup='' monthly_marker='' tracker_record=''
  local monthly_restore_backup=0
  local component_snapshot='' display_version='' expected_binary_version=''
  if [ -n "$interval" ]; then
    [[ $interval =~ ^[0-9]+[smhd]$ ]] || die "invalid interval: $interval (examples: 30s, 1m, 5m, 1h)"
  fi
  require_supported_macos

  work_dir=$(mktemp -d)
  local PAYMENTSMANAGER_STAGE=''
  local wrapper_stage=''
  monthly_file="$CONFIG_DIR/$MONTHLY_DIR/$MONTHLY_TRACKER"
  monthly_backup="$CONFIG_DIR/$MONTHLY_DIR/$MONTHLY_BACKUP"
  monthly_marker="$CONFIG_DIR/$MONTHLY_DIR/$MONTHLY_MARKER"
  tracker_record="$work_dir/tracker-existed"
  component_snapshot="$work_dir/component-snapshot"
  # Invoked by the EXIT trap, including after die.
  # shellcheck disable=SC2317
  install_cleanup() {
    if [ "$install_committed" != 1 ]; then
      rollback_monthly_tracker "$monthly_file" "$monthly_backup" "$monthly_marker" "$tracker_record" \
        "$monthly_restore_backup"
      if [ "$components_replaced" = 1 ]; then
        restore_component_snapshots "$component_snapshot" "$CONFIG_DIR/bin/usdbrl" "$wrapper"
      fi
    fi
    rm -f "$tracker_record"
    rm -rf "$component_snapshot"
    restore_wrappers "$wrapper_stage" "${plugin_dir:-}"
    cleanup_install "$work_dir" "$staged_binary" "$staged_wrapper"
    cleanup_paymentsmanager_stage "$PAYMENTSMANAGER_STAGE"
  }
  trap install_cleanup EXIT
  prepare_binary "$work_dir/plugin" "$local_plugin"
  prepare_paymentsmanager "$work_dir" "${local_paymentsmanager:-}" "$local_plugin"
  if [ -n "$local_plugin" ]; then
    build=$(stat -f '%Sm' -t '%Y%m%d.%H%M%S' -- "$local_plugin")
  elif [ -z "$build" ]; then
    build=$(shasum -a 256 "$work_dir/plugin" | awk '{ print substr($1, 1, 12) }')
  fi
  ensure_swiftbar
  verify_swiftbar

  previous_dir=$(configured_plugin_dir)
  plugin_dir=${previous_dir:-$DEFAULT_PLUGIN_DIR}
  if [ -n "$previous_dir" ]; then
    log "Using the SwiftBar plugin directory already set: $plugin_dir"
  else
    log "Setting the SwiftBar plugin directory to $plugin_dir"
    defaults write "$PREFS" PluginDirectory -string "$plugin_dir"
  fi
  mkdir -p "$plugin_dir"
  if [ -z "$interval" ]; then
    interval=$(installed_interval "$plugin_dir")
  fi

  wrapper="$plugin_dir/usdbrl.$interval.sh"
  mkdir -p "$CONFIG_DIR/bin"
  staged_binary=$(mktemp "$CONFIG_DIR/bin/.usdbrl.XXXXXX")
  staged_wrapper=$(mktemp "$plugin_dir/.usdbrl.XXXXXX")
  install -m 700 "$work_dir/plugin" "$staged_binary"
  display_version="$VERSION (build $build)"
  render_wrapper "$display_version" >"$staged_wrapper"
  bash -n "$staged_wrapper"
  chmod 700 "$staged_wrapper"

  wrapper_stage=$(mktemp -d "$plugin_dir/.usdbrl-wrappers.XXXXXX")
  for existing in "$plugin_dir"/usdbrl.*.sh; do
    [ -e "$existing" ] || [ -L "$existing" ] || continue
    [ "$existing" = "$wrapper" ] && continue
    mv "$existing" "$wrapper_stage/${existing##*/}" || die "could not stage previous wrapper"
  done
  if [ -d "$work_dir/PaymentsManager.app" ]; then
    PAYMENTSMANAGER_STAGE=$(mktemp -d "$CONFIG_DIR/.paymentsmanager-install.XXXXXX")
    /usr/bin/ditto "$work_dir/PaymentsManager.app" "$PAYMENTSMANAGER_STAGE/PaymentsManager.app"
    # Verify the staged pair before migration, and keep the previous components until commit.
    verify_staged_components "$staged_binary" "$staged_wrapper" "$PAYMENTSMANAGER_STAGE/PaymentsManager.app" ||
      die "could not verify the staged plugin and paymentsmanager"
    expected_binary_version=$("$staged_binary" --version) || die "could not run the staged plugin"
    save_component_snapshots "$component_snapshot" "$CONFIG_DIR/bin/usdbrl" "$wrapper"
    # A backup left after commit is an older pre-image. Drop it unless an install is still open.
    if [ -f "$monthly_marker" ]; then
      monthly_restore_backup=1
    else
      rm -f "$monthly_backup" || die "could not remove the monthly tracker backup"
    fi
    if ! migrate_monthly_tracker "$staged_binary" "$monthly_file" "$tracker_record"; then
      if [ -f "$monthly_backup" ]; then
        monthly_restore_backup=1
      fi
      die "could not migrate monthly withdrawals"
    fi
    if [ -f "$monthly_backup" ]; then
      monthly_restore_backup=1
    fi
    after_monthly_migration "$staged_binary" "$monthly_file" "$monthly_marker" "$monthly_backup" ||
      die "monthly migration was rejected"
    replace_with_paymentsmanager "$staged_binary" "$staged_wrapper" "$wrapper"
    components_replaced=1
    verify_installed_components \
      "$CONFIG_DIR/bin/usdbrl" "$wrapper" "$display_version" \
      "$CONFIG_DIR/PaymentsManager.app" "$expected_binary_version" ||
      die "installed component version mismatch"
    if commit_monthly_install "$CONFIG_DIR/bin/usdbrl"; then
      install_committed=1
    else
      die "could not commit the monthly tracker"
    fi
    rm -f "$monthly_backup" || printf 'error: could not remove the monthly tracker backup\n' >&2
  else
    replace_plugin "$staged_binary" "$staged_wrapper" "$wrapper"
  fi
  existing=$wrapper_stage
  wrapper_stage=''
  rm -rf "$existing"
  log "Installed $wrapper"

  if [ "$login_item" = 1 ]; then
    add_login_item ||
      install_late_failure "could not add the login item; turn on launch at login in the SwiftBar preferences instead"
  fi
  start_swiftbar "$previous_dir" || install_late_failure "could not refresh SwiftBar"
  if [ "$late_failure" = 1 ]; then
    exit 1
  fi
  log "Done. The rate shows up in the menu bar within a few seconds."
)

uninstall_plugin() {
  local dir
  dir=$(configured_plugin_dir)
  dir=${dir:-$DEFAULT_PLUGIN_DIR}
  if [ -d "$dir" ]; then
    rm -f "$dir"/usdbrl.*.sh
    log "Removed the plugin from $dir"
  fi
  rm -rf "$CACHE_DIR" "$CONFIG_DIR"
  log "Removed $CACHE_DIR and $CONFIG_DIR"
  if pgrep -xq SwiftBar; then
    open -g 'swiftbar://refreshallplugins'
  fi
  cat <<EOF
==> SwiftBar itself was kept. To remove it too:
    osascript -e 'tell application "System Events" to delete login item "SwiftBar"'
    defaults delete $PREFS
    brew uninstall --zap --cask swiftbar
EOF
}

main() {
  export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin
  local login_item=0 interval='' local_plugin='' mode=install
  while [ $# -gt 0 ]; do
    case $1 in
      --login-item) login_item=1 ;;
      --interval)
        interval=${2:?--interval needs a value}
        shift
        ;;
      --plugin)
        local_plugin=${2:?--plugin needs a file}
        shift
        ;;
      --paymentsmanager)
        local_paymentsmanager=${2:?--paymentsmanager needs an app}
        shift
        ;;
      --uninstall) mode=uninstall ;;
      -h | --help) usage; return ;;
      *) usage >&2; return 1 ;;
    esac
    shift
  done

  [ "$(uname -s)" = Darwin ] || die "macOS only"
  if [ "$mode" = install ] && [ "$RELEASE_ARCH" = arm64 ] && [ "$(hardware_arch)" != arm64 ]; then
    die "this release requires Apple Silicon"
  fi
  case $mode in
    install) install_plugin "$interval" "$local_plugin" "$login_item" ;;
    uninstall) uninstall_plugin ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi
