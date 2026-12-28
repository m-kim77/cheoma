#!/bin/sh
# Cheoma.app 만들기: 릴리스 빌드 → 앱 번들 구성 → 서명 (→ 공증)
#   scripts/build-app.sh             dist/Cheoma.app 생성
#   scripts/build-app.sh --install   ~/Applications/Cheoma.app 에 설치하고 dist/Cheoma.app은 지운다
#   scripts/build-app.sh --notarize  Developer ID로 서명하고 Apple 공증을 받아 배포용 dist/Cheoma.zip을 만든다.
#                                    Xcode › Settings › Apple Accounts에 로그인된 유료 개발자 계정을 쓴다.
#                                    zip만 남기고 dist/Cheoma.app은 남기지 않는다
# 환경 변수
#   JOBS            빌드 동시 작업 수 (기본 2: 팬이 덜 돈다)
#   SIGN_IDENTITY   서명 인증서 이름. 예: "Developer ID Application: 이름 (TEAMID)".
#                   없으면 키체인의 Developer ID → Apple Development 인증서 순으로 고르고, 둘 다 없으면 ad-hoc 서명.
#                   ad-hoc 서명은 빌드할 때마다 서명이 바뀌어서 손쉬운 사용 권한을 매번 다시 줘야 한다.
#                   Apple Development 인증서는 배포용이 아니므로 릴리스는 --notarize로 만든다
set -e
cd "$(dirname "$0")/.."

ZIP="dist/Cheoma.zip"
case "$*" in
    "" | --install) ;;
    # 중간에 실패했을 때 지난 버전의 zip을 새것으로 착각하지 않게 먼저 지운다
    --notarize) rm -f "$ZIP" ;;
    *) echo "쓸 수 있는 옵션은 --install 또는 --notarize 하나예요" >&2; exit 2 ;;
esac

JOBS="${JOBS:-2}"
find_identity() {
    security find-identity -v -p codesigning 2>/dev/null | grep "\"$1" | head -n 1 | awk '{print $2}'
}
IDENTITY="${SIGN_IDENTITY:-$(find_identity "Developer ID Application")}"
IDENTITY="${IDENTITY:-$(find_identity "Apple Development")}"
IDENTITY="${IDENTITY:--}"
nice -n 10 swift build -c release -j "$JOBS" --product Cheoma
nice -n 10 swift build -c release -j "$JOBS" --product CheomaFanHelper
BIN="$(swift build -c release --show-bin-path)"

APP="dist/Cheoma.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Cheoma" "$BIN/CheomaFanHelper" "$APP/Contents/MacOS/"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Support/AppIcon.icns "$APP/Contents/Resources/"

# 배포판과 같은 조건(hardened runtime)으로 서명해서 개발 중에도 같은 제약에서 돌려본다.
# 인증서로 서명할 때는 공증에 필요한 보안 타임스탬프도 넣는다
SIGN_FLAGS="--force --options runtime"
if [ "$IDENTITY" != "-" ]; then
    SIGN_FLAGS="$SIGN_FLAGS --timestamp"
fi
# 안쪽 실행 파일부터 서명한 뒤 번들 전체를 서명한다
codesign $SIGN_FLAGS --sign "$IDENTITY" "$APP/Contents/MacOS/CheomaFanHelper"
# 앱 본체에는 Terminal에 Apple Event를 보낼 수 있는 권한(entitlement)을 넣는다
codesign $SIGN_FLAGS --entitlements Support/Cheoma.entitlements --sign "$IDENTITY" "$APP"
echo "만들었어요: $APP (서명: $IDENTITY)"

# Developer ID 인증서는 Apple이 계정에 보관하고(Cloud Managed) Xcode가 빌려 쓴다. 그래서 키체인에 인증서가 없어도 되고
# 공증용 앱 암호도 필요 없다. xcodebuild는 아카이브만 받으므로 만든 앱을 아카이브 모양으로 감싸서 넘긴다
make_archive() {
    mkdir -p "$ARCHIVE/Products/Applications"
    mv "$APP" "$ARCHIVE/Products/Applications/"
    INFO="$ARCHIVE/Info.plist"
    plutil -create xml1 "$INFO"
    plutil -insert ArchiveVersion -integer 2 "$INFO"
    plutil -insert CreationDate -date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$INFO"
    plutil -insert Name -string Cheoma "$INFO"
    plutil -insert SchemeName -string Cheoma "$INFO"
    plutil -insert ApplicationProperties -dictionary "$INFO"
    plutil -insert ApplicationProperties.ApplicationPath -string Applications/Cheoma.app "$INFO"
    plutil -insert ApplicationProperties.Architectures -json '["arm64"]' "$INFO"
    plutil -insert ApplicationProperties.SigningIdentity -string "Apple Development" "$INFO"
    plutil -insert ApplicationProperties.Team -string "$TEAM" "$INFO"
    for KEY in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion; do
        plutil -insert "ApplicationProperties.$KEY" -string "$(plutil -extract "$KEY" raw Support/Info.plist)" "$INFO"
    done
}

notarize() {
    TEAM="$(codesign -dv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
    if [ -z "$TEAM" ] || [ "$TEAM" = "not set" ]; then
        echo "공증하려면 Xcode에 개발자 계정으로 로그인하고 그 계정의 인증서로 서명해야 해요" >&2
        exit 1
    fi
    WORK="$(mktemp -d)"
    trap 'rm -rf "$WORK"' EXIT
    ARCHIVE="$WORK/Cheoma.xcarchive"
    make_archive
    OPTIONS="$WORK/options.plist"
    plutil -create xml1 "$OPTIONS"
    plutil -insert method -string developer-id "$OPTIONS"
    plutil -insert destination -string upload "$OPTIONS"
    plutil -insert signingStyle -string automatic "$OPTIONS"
    plutil -insert teamID -string "$TEAM" "$OPTIONS"

    LOG="$WORK/xcodebuild.log"
    echo "Developer ID로 서명해서 Apple에 보내는 중이에요"
    if ! xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTIONS" \
        -exportPath "$WORK/uploaded" -allowProvisioningUpdates > "$LOG" 2>&1; then
        echo "보내지 못했어요" >&2
        tail -n 20 "$LOG" >&2
        exit 1
    fi
    # 결과가 나올 때까지 10초마다, 10분까지 묻는다 (보통 1분 안에 나온다)
    TRIES=0
    until xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$WORK/notarized" > "$LOG" 2>&1; do
        TRIES=$((TRIES + 1))
        if [ "$TRIES" -ge 60 ]; then
            echo "공증받은 앱을 받지 못했어요" >&2
            tail -n 20 "$LOG" >&2
            exit 1
        fi
        sleep 10
    done
    # 공증표가 앱에 붙었는지(인터넷 없이도 열린다), macOS가 받아들이는지 확인하고 묶는다
    xcrun stapler validate -q "$WORK/notarized/Cheoma.app"
    spctl --assess --type execute "$WORK/notarized/Cheoma.app"
    ditto -c -k --keepParent "$WORK/notarized/Cheoma.app" "$WORK/Cheoma.zip"
    mv "$WORK/Cheoma.zip" "$ZIP"
    echo "배포용: $ZIP"
    shasum -a 256 "$ZIP"
}

if [ "$1" = "--notarize" ]; then
    notarize
fi

if [ "$1" = "--install" ]; then
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/Cheoma.app"
    ditto "$APP" "$HOME/Applications/Cheoma.app"
    # 같은 앱이 두 군데 있으면 Spotlight · 앱 목록에 Cheoma가 둘로 나오고, 다른 쪽을 열면 하나 더 뜬다
    rm -rf "$APP"
    echo "설치했어요: $HOME/Applications/Cheoma.app"
fi
