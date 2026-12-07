#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

build() (
  local source=$1 output=$2 arch=$3
  cd "$source"
  GOOS=darwin GOARCH="$arch" GOARM64=v8.0 GOAMD64=v1 CGO_ENABLED=0 \
    GOTOOLCHAIN=local GOWORK=off GOFLAGS='' go build -trimpath -buildvcs=false \
    -ldflags "-s -w -X main.version=$version" -o "$output" ./cmd
)

checksum() {
  shasum -a 256 "$1" | awk '{ print $1 }'
}

version=${1:-}
[[ $version =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "usage: scripts/release.sh vX.Y.Z"
[ "$(git branch --show-current)" = main ] || die "release from main"
[ -z "$(git status --porcelain)" ] || die "working tree is not clean"
git rev-parse -q --verify "refs/tags/$version" >/dev/null && die "tag $version already exists"
toolchain=$(sed -n 's/^toolchain //p' go.mod)
[ "$(go env GOVERSION)" = "$toolchain" ] || die "build with $toolchain via mise"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/source"
git archive HEAD | tar -xf - -C "$work/source"
build_id=$(date -u +%Y%m%d.%H%M%S)
for arch in arm64 amd64; do
  binary="$work/paymentsmanager-darwin-$arch"
  build "$PWD" "$binary" "$arch"
  build "$work/source" "$work/rebuilt-$arch" "$arch"
  cmp -s "$binary" "$work/rebuilt-$arch" || die "clean rebuild differs for $arch"

  cpu=$arch
  [ "$arch" != amd64 ] || cpu=x86_64
  [ "$(file -b "$binary")" = "Mach-O 64-bit executable $cpu" ] ||
    die "unexpected binary format for $arch"
done

if [ "$(uname -m)" = arm64 ]; then
  [ "$("$work/paymentsmanager-darwin-arm64" --version)" = "$version" ] || die "arm64 version mismatch"
fi
if arch -x86_64 /usr/bin/true 2>/dev/null; then
  [ "$(arch -x86_64 "$work/paymentsmanager-darwin-amd64" --version)" = "$version" ] || die "amd64 version mismatch"
fi

arm_sum=$(checksum "$work/paymentsmanager-darwin-arm64")
# The app carries the engine. Signing the helper changes its bytes, so it is
# checked by version and signature. The standalone assets stay the unsigned build.
PM_VERSION=$version PM_BUILD=$build_id bash scripts/build-paymentsmanager.sh \
  "$work/PaymentsManager.app" arm64 "$work/paymentsmanager-darwin-arm64"
helper="$work/PaymentsManager.app/Contents/Helpers/paymentsmanager"
codesign --verify --strict "$helper" || die "invalid embedded engine signature"
codesign --verify --strict "$work/PaymentsManager.app" || die "invalid app signature"
if [ "$(uname -m)" = arm64 ]; then
  [ "$("$helper" --version)" = "$version" ] || die "embedded engine version mismatch"
fi
/usr/bin/ditto -c -k --keepParent "$work/PaymentsManager.app" "$work/paymentsmanager.zip"
paymentsmanager_sum=$(checksum "$work/paymentsmanager.zip")
cp "$work/paymentsmanager-darwin-arm64" "$work/usdbrl-darwin-arm64"
sed -E \
  -e "s|^readonly VERSION=.*|readonly VERSION='$version'|" \
  -e "s|^readonly PAYMENTSMANAGER_SHA256=.*|readonly PAYMENTSMANAGER_SHA256='$paymentsmanager_sum'|" install.sh > "$work/install.sh"
sed -i '' "s|^readonly RELEASE_ARCH=.*|readonly RELEASE_ARCH='arm64'|" "$work/install.sh"

mise run lint
mise run test
bash test/installer.sh "$work"

if [ -n "${DRY_RUN:-}" ]; then
  printf 'dry run: %s passed every check, nothing was committed, tagged or published\n' "$version"
  printf 'plugin %s\napp    %s\n' "$arm_sum" "$paymentsmanager_sum"
  exit 0
fi

cat "$work/install.sh" > install.sh
git commit -q -m "Release $version" -- install.sh
git tag -a "$version" -m "$version"
git push -q origin main "$version"
gh release create "$version" install.sh "$work/paymentsmanager-darwin-arm64" "$work/usdbrl-darwin-arm64" "$work/paymentsmanager.zip" --title "$version" --notes "$(
  cat <<EOF
Install or update:

\`\`\`bash
curl -fsSLO https://github.com/fascari/payments-manager/releases/download/$version/install.sh
bash install.sh
\`\`\`

Payments Manager now has its own menu bar item, so SwiftBar is no longer needed.
The update removes the SwiftBar plugin and keeps SwiftBar itself. Payments,
withdrawals, history, alerts and settings keep their contents. The data moves to
~/Library/Application Support/PaymentsManager and the app to ~/Applications.

This release supports Apple Silicon only. Intel support will be revisited.

SHA-256:

- Payments Manager app: \`$paymentsmanager_sum\`
- Engine (arm64, same build the app carries): \`$arm_sum\`
- \`usdbrl-darwin-arm64\` is the same engine under its old name, so earlier versions can find this update
EOF
)"
