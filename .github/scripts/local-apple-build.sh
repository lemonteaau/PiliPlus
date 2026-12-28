#!/usr/bin/env bash
# Build the unsigned iOS IPA and/or macOS DMG of a fork release on this Mac,
# the way the iOS and macOS jobs of sync-upstream-build.yml do, for when those
# jobs got no GitHub runner. With --upload the files are added to the release
# and the end of its notes says which packages were built on this Mac.
#
#   .github/scripts/local-apple-build.sh <tag> [ios|macos|both] [--upload] [--keep]
#
# Everything is built in a separate work dir (WORK_DIR, default
# $TMPDIR/piliplus-apple-<tag>): a git worktree at the tag, a Flutter SDK clone
# of the version pubspec.yaml names, and its own pub cache, because the project
# patches both the SDK and the material_ui/cupertino_ui packages. ~/flutter and
# ~/.pub-cache are never touched. The work dir is deleted when the script
# succeeds (unless --keep) and kept when it fails, so a rerun picks it up.
# Needs: git, gh, pwsh (PowerShell, for the project's build scripts), CocoaPods,
# Xcode; about 12 GB free.
set -euo pipefail

usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

TAG=""; WHICH=both; UPLOAD=0; KEEP=0
for arg in "$@"; do
  case "$arg" in
    ios|macos|both) WHICH=$arg ;;
    --upload) UPLOAD=1 ;;
    --keep) KEEP=1 ;;
    -h|--help) usage ;;
    -*) echo "unknown option $arg" >&2; usage ;;
    *) TAG=$arg ;;
  esac
done
[ -n "$TAG" ] || usage

REPO_SLUG=lemonteaau/PiliPlus
REPO=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
WORK=${WORK_DIR:-${TMPDIR:-/tmp}/piliplus-apple-$TAG}
WORK=${WORK%/}
SRC=$WORK/src
OUT=$WORK/out

for tool in git gh pwsh pod xcodebuild hdiutil; do
  command -v "$tool" >/dev/null || { echo "missing: $tool" >&2; exit 1; }
done

free_gb=$(df -g "$(dirname "$WORK")" | awk 'NR==2 {print $4}')
if [ ! -d "$WORK" ] && [ "$free_gb" -lt 12 ]; then
  echo "only ${free_gb} GB free; the build needs about 12 GB" >&2
  exit 1
fi

cleanup() {
  local status=$?
  if [ "$KEEP" = 1 ] || [ "$status" != 0 ]; then
    echo "kept $WORK (delete it when done: it holds a Flutter SDK and a build)"
    return
  fi
  git -C "$REPO" worktree remove --force "$SRC" 2>/dev/null || true
  rm -rf "$WORK"
  git -C "$REPO" worktree prune
}
trap cleanup EXIT

git -C "$REPO" fetch -q origin "refs/tags/$TAG:refs/tags/$TAG"
if [ "$(git -C "$REPO" rev-parse --is-shallow-repository)" = true ]; then
  # build.ps1 numbers the build by counting commits: it needs all of them.
  git -C "$REPO" fetch -q --unshallow origin
fi
mkdir -p "$WORK" "$OUT" "$WORK/home"
[ -d "$SRC" ] || git -C "$REPO" worktree add -q --detach "$SRC" "$TAG"

flutter_version=$(awk '/^environment:/ {env=1; next} env && /^[^ ]/ {env=0} env && $1 == "flutter:" {print $2; exit}' "$SRC/pubspec.yaml")
[ -n "$flutter_version" ] || { echo "no Flutter version in pubspec.yaml" >&2; exit 1; }
if [ ! -d "$WORK/flutter" ]; then
  echo "Cloning Flutter $flutter_version"
  git clone -q --depth 1 -b "$flutter_version" https://github.com/flutter/flutter.git "$WORK/flutter"
fi

export FLUTTER_ROOT=$WORK/flutter
export PATH=$FLUTTER_ROOT/bin:$PATH
export PUB_CACHE=$WORK/home/.pub-cache
export GITHUB_WORKSPACE=$SRC
export GITHUB_ENV=$WORK/github_env
export CI=true
: > "$GITHUB_ENV"
flutter --version

# patch.ps1 patches the packages in "~/.pub-cache": give it a home whose pub
# cache is this build's, so the real ~/.pub-cache is left alone.
run_ps() { HOME=$WORK/home pwsh -NoProfile -NonInteractive -File "$@"; }

# Each platform takes its own set of patches: start each from a clean checkout.
prepare() {
  git -C "$SRC" reset -q --hard "$TAG"
  git -C "$SRC" clean -qfdx
  (cd "$SRC" && run_ps lib/scripts/build.ps1 && run_ps lib/scripts/patch.ps1 "$1")
}

# The builds must not carry a signing identity from this Mac's keychain.
check_adhoc() {
  local info
  info=$(codesign -dvv "$1" 2>&1 || true)
  if grep -q '^Authority=' <<<"$info"; then
    echo "$1 is signed with a certificate, not ad hoc:" >&2
    grep '^Authority=' <<<"$info" >&2
    exit 1
  fi
}

built=()

if [ "$WHICH" = ios ] || [ "$WHICH" = both ]; then
  prepare iOS
  (
    cd "$SRC"
    flutter build ios --release --no-codesign --dart-define-from-file=pili_release.json
    ln -sf ./build/ios/iphoneos Payload
    find Payload/Runner.app/Frameworks -type d -name "*.framework" -exec codesign --force --sign - --preserve-metadata=identifier,entitlements {} \;
    check_adhoc Payload/Runner.app
    zip -qr9 "$OUT/PiliPlus-custom-ios-unsigned.ipa" Payload/Runner.app
  )
  built+=("未签名 iOS IPA")
fi

if [ "$WHICH" = macos ] || [ "$WHICH" = both ]; then
  prepare macOS
  (
    cd "$SRC"
    flutter build macos --release --dart-define-from-file=pili_release.json --no-pub
    app=build/macos/Build/Products/Release/PiliPlus.app
    check_adhoc "$app"
    # CI uses create-dmg (a node tool whose native modules don't load on every
    # node); hdiutil makes the same drag-to-Applications image, without the
    # background picture, and signs nothing.
    rm -rf "$WORK/dmg"
    mkdir -p "$WORK/dmg"
    ditto "$app" "$WORK/dmg/PiliPlus.app"
    ln -s /Applications "$WORK/dmg/Applications"
    hdiutil create -quiet -volname PiliPlus -srcfolder "$WORK/dmg" -fs HFS+ \
      -format UDZO -ov "$OUT/PiliPlus-custom-macos.dmg"
    rm -rf "$WORK/dmg"
  )
  built+=("macOS")
fi

ls -lh "$OUT"

if [ "$UPLOAD" = 1 ]; then
  gh release upload "$TAG" "$OUT"/* --repo "$REPO_SLUG" --clobber
  notes=$WORK/notes.md
  gh release view "$TAG" --repo "$REPO_SLUG" --json body --jq .body > "$notes"
  # List what was built here as built, and say at the end of the notes that it
  # was built on this Mac (one line, merged with an earlier one).
  python3 -I - "$notes" "${built[@]}" <<'PY'
import re, sys
path, built = sys.argv[1], sys.argv[2:]
text = open(path, encoding='utf-8').read().rstrip('\n')
local_line = re.compile(r'^其中 ?(.+?) ?是在本机打包后上传的。$', re.M)
earlier = local_line.search(text)
local = earlier.group(1).split('、') if earlier else []
text = local_line.sub('', text).rstrip('\n')
lines = text.split('\n')
for i, line in enumerate(lines):
    if not line.startswith('本次构建：'):
        continue
    passed, _, missing = line[len('本次构建：'):].partition('；构建失败、未包含：')
    passed = [p for p in passed.split('、') if p]
    missing = [m for m in missing.split('、') if m and m not in built]
    passed += [b for b in built if b not in passed]
    lines[i] = '本次构建：' + '、'.join(passed)
    if missing:
        lines[i] += '；构建失败、未包含：' + '、'.join(missing)
    break
else:
    sys.exit('no build line in the release notes')
local += [b for b in built if b not in local]
names = '、'.join(local)
pad = lambda ch: ' ' if ch.isascii() else ''
lines += ['', f'其中{pad(names[0])}{names}{pad(names[-1])}是在本机打包后上传的。']
open(path, 'w', encoding='utf-8').write('\n'.join(lines) + '\n')
PY
  gh release edit "$TAG" --repo "$REPO_SLUG" --notes-file "$notes"
  gh release view "$TAG" --repo "$REPO_SLUG" --json assets --jq '.assets[].name'
fi
