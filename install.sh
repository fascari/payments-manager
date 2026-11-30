#!/bin/bash
set -euo pipefail
umask 077
# scripts/release.sh replaces these assignments when preparing the release installer.
readonly VERSION='v2.3.2'
readonly PLUGIN_BUILD='20261130.150620'
readonly PLUGIN_SHA256_ARM64='293070ae362d9c057ea45c504864728fa6d33b150c95c785fd6943af08fee273'
readonly PLUGIN_SHA256_AMD64='5ac65100c14baa9b711a1508be836c8533f7a5ca3a330af075f072d2ccb56c52'
readonly CONVERTER_SHA256='f26778f5cde2371875d1bd5f21b2e022eca8432531b8f89422c52fca407a92b4'
readonly RELEASE_ARCH='arm64'

readonly REPO='fascari/swiftbar-usdbrl'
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
  install.sh [--login-item] [--interval <n>] [--plugin <file>] [--converter <app>]
  install.sh --uninstall

  --login-item     also start SwiftBar at login (macOS may ask for Automation permission)
  --interval <n>   refresh interval (30s, 1m, 5m, 1h...); keeps the installed one, or 1m
  --plugin <file>  install a local Go binary instead of downloading the release asset
  --converter <app>  install a local converter app alongside a local plugin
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
    -o "$dest" "https://github.com/$REPO/releases/download/$VERSION/usdbrl-darwin-$arch" ||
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
  rm -rf "$work_dir/Converter.app" "$work_dir/converter.zip"
  rmdir "$work_dir"
}

prepare_converter() {
  local work=$1 local_app=$2 local_plugin=$3 sum
  if [ -n "$local_app" ]; then
    [ -n "$local_plugin" ] || die "--converter requires --plugin"
    /usr/bin/ditto "$local_app" "$work/Converter.app"
  elif [ -z "$local_plugin" ] && [ "$CONVERTER_SHA256" != unreleased ]; then
    curl -q -fsSL --proto '=https' --proto-redir '=https' --tlsv1.2 --max-time 60 \
      -o "$work/converter.zip" "https://github.com/$REPO/releases/download/$VERSION/converter.zip" ||
      die "converter download failed"
    sum=$(shasum -a 256 "$work/converter.zip" | awk '{ print $1 }')
    [ "$sum" = "$CONVERTER_SHA256" ] || die "converter checksum mismatch"
    /usr/bin/ditto -x -k "$work/converter.zip" "$work"
  else
    return 0
  fi
  [ -x "$work/Converter.app/Contents/MacOS/Converter" ] || die "converter executable missing"
  codesign --verify --deep --strict "$work/Converter.app" || die "invalid converter signature"
}

cleanup_converter_stage() {
  local stage=$1
  [ -n "$stage" ] || return 0
  if [ -e "$stage/previous" ] || [ -L "$stage/previous" ]; then
    log "Previous converter preserved at $stage/previous"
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

replace_with_converter() {
  local staged=$1 staged_wrapper=$2 wrapper=$3
  local app="$CONFIG_DIR/USD-BRL Payments.app" backup="$CONVERTER_STAGE/previous"
  local previous="$app"
  if [ ! -e "$app" ] && [ ! -L "$app" ]; then
    previous="$CONFIG_DIR/Converter.app"
  fi
  if [ -e "$previous" ] || [ -L "$previous" ]; then
    mv "$previous" "$backup" || die "could not back up the converter"
  fi
  if mv "$CONVERTER_STAGE/Converter.app" "$app"; then
    if (replace_plugin "$staged" "$staged_wrapper" "$wrapper"); then
      rm -rf "$backup"
      return
    fi
    mv "$app" "$CONVERTER_STAGE/Converter.app" || die "could not move the new converter out of the way"
  fi
  if [ -e "$backup" ] || [ -L "$backup" ]; then
    mv "$backup" "$previous" || die "could not restore the converter from $backup"
  fi
  die "could not install converter and plugin"
}

add_login_item() {
  log "Adding SwiftBar to the login items (macOS may ask to let this terminal control System Events)"
  osascript -e 'tell application "System Events" to if not (exists login item "SwiftBar") then make login item at end with properties {path:"/Applications/SwiftBar.app", hidden:false}' >/dev/null ||
    die "could not add the login item; turn on launch at login in the SwiftBar preferences instead"
}

start_swiftbar() {
  local previous_dir=$1
  if [ -n "${USDBRL_PLUGIN_PATH:-}" ] && pgrep -xq SwiftBar; then
    # Updates launched from a plugin menu are followed by SwiftBar's own refresh.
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

install_plugin() (
  local interval=$1 local_plugin=$2 login_item=$3
  local work_dir staged_binary='' staged_wrapper=''
  local previous_dir plugin_dir wrapper existing
  local build=$PLUGIN_BUILD
  if [ -n "$interval" ]; then
    [[ $interval =~ ^[0-9]+[smhd]$ ]] || die "invalid interval: $interval (examples: 30s, 1m, 5m, 1h)"
  fi
  require_supported_macos

  work_dir=$(mktemp -d)
  local CONVERTER_STAGE=''
  local wrapper_stage=''
  trap 'restore_wrappers "$wrapper_stage" "${plugin_dir:-}"; cleanup_install "$work_dir" "$staged_binary" "$staged_wrapper"; cleanup_converter_stage "$CONVERTER_STAGE"' EXIT
  prepare_binary "$work_dir/plugin" "$local_plugin"
  prepare_converter "$work_dir" "${local_converter:-}" "$local_plugin"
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
  render_wrapper "$VERSION (build $build)" >"$staged_wrapper"
  bash -n "$staged_wrapper"
  chmod 700 "$staged_wrapper"

  wrapper_stage=$(mktemp -d "$plugin_dir/.usdbrl-wrappers.XXXXXX")
  for existing in "$plugin_dir"/usdbrl.*.sh; do
    [ -e "$existing" ] || [ -L "$existing" ] || continue
    [ "$existing" = "$wrapper" ] && continue
    mv "$existing" "$wrapper_stage/${existing##*/}" || die "could not stage previous wrapper"
  done
  if [ -d "$work_dir/Converter.app" ]; then
    CONVERTER_STAGE=$(mktemp -d "$CONFIG_DIR/.converter-install.XXXXXX")
    /usr/bin/ditto "$work_dir/Converter.app" "$CONVERTER_STAGE/Converter.app"
    replace_with_converter "$staged_binary" "$staged_wrapper" "$wrapper"
  else
    replace_plugin "$staged_binary" "$staged_wrapper" "$wrapper"
  fi
  existing=$wrapper_stage
  wrapper_stage=''
  rm -rf "$existing"
  log "Installed $wrapper"

  if [ "$login_item" = 1 ]; then
    add_login_item
  fi
  start_swiftbar "$previous_dir"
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
      --converter)
        local_converter=${2:?--converter needs an app}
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
