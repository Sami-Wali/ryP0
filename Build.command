#!/bin/bash
set -euo pipefail
umask 077

cd -- "$(dirname -- "$0")"
ROOT="$PWD"
SCHEME="ryP0"
PROJECT="$SCHEME.xcodeproj"
EXPECTED_ID="com.ry0.ryP0"
EXPECTED_VARIANT="public"

MODE="${1:---ipa}"
case "$MODE" in
    --ipa) CONFIG=Release; SDK=iphoneos; DESTINATION="generic/platform=iOS" ;;
    --simulator) CONFIG=Debug; SDK=iphonesimulator; DESTINATION="generic/platform=iOS Simulator" ;;
    --help|-h) printf 'Usage: %s [--ipa|--simulator]
' "$0"; exit 0 ;;
    *) printf 'Unknown option: %s
' "$MODE" >&2; exit 2 ;;
esac
[[ $# -le 1 ]] || { echo "Too many arguments." >&2; exit 2; }

if [[ ! -d "$PROJECT" ]]; then
    echo "Project not found: $ROOT/$PROJECT" >&2
    exit 1
fi
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
/usr/bin/xcodebuild -version
mkdir -p "$ROOT/build"
RUN="$(mktemp -d "$ROOT/build/$SCHEME-$(date +%Y%m%d-%H%M%S)-XXXXXX")"
DERIVED="$RUN/DerivedData"

echo "Building $SCHEME ($MODE)..."
/usr/bin/xcodebuild -project "$PROJECT" -scheme "$SCHEME"     -configuration "$CONFIG" -sdk "$SDK" -destination "$DESTINATION"     -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO     build 2>&1 | /usr/bin/tee "$RUN/build.log"

APP="$DERIVED/Build/Products/$CONFIG-$SDK/$SCHEME.app"
INFO="$APP/Info.plist"
[[ -f "$INFO" ]] || { echo "Built app not found: $APP" >&2; exit 1; }
read_plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$INFO"; }
[[ "$(read_plist CFBundleIdentifier)" == "$EXPECTED_ID" ]] || { echo "Unexpected bundle identifier." >&2; exit 1; }
[[ "$(read_plist RyP0BuildVariant)" == "$EXPECTED_VARIANT" ]] || { echo "Unexpected build variant." >&2; exit 1; }
VERSION="$(read_plist CFBundleShortVersionString)"
BUILD="$(read_plist CFBundleVersion)"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)*$ && "$BUILD" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "Invalid bundle version." >&2; exit 1; }

if [[ "$MODE" == "--ipa" ]]; then
    mkdir "$RUN/Payload"
    /usr/bin/ditto --norsrc --noextattr --noacl "$APP" "$RUN/Payload/$SCHEME.app"
    IPA="$RUN/$SCHEME-$VERSION-$BUILD-unsigned.ipa"
    CANDIDATE="$RUN/package.tmp.zip"
    /usr/bin/ditto -c -k --keepParent --norsrc --noextattr --noacl "$RUN/Payload" "$CANDIDATE"
    /usr/bin/unzip -tq "$CANDIDATE"
    mv "$CANDIDATE" "$IPA"
    echo "Unsigned IPA: $IPA"
    echo "Sign with your installer before deploying to a device."
else
    echo "Simulator app: $APP"
fi
echo "Build log: $RUN/build.log"
