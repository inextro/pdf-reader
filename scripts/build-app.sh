#!/usr/bin/env bash
# Quillo.app 번들(Apple Silicon + Intel 유니버설)을 build/에 만든다. PDF 리더(예전 PaperMark)도 그 안에 있다.
# Info.plist와 아이콘은 Resources/PaperLibrary/에 있다. SwiftPM 제품 이름은 예전 이름 PaperLibrary 그대로다.
# Chrome 확장(Extension/Chrome)을 앱의 Contents/Resources/ChromeExtension에 넣는다. 앱이 켤 때 Application Support로 복사해 둔다.
#   --install  ~/Applications 에 설치한다.
#   --library  예전 옵션(PaperMark와 나눠 빌드하던 때). 받아도 무시한다.
#   --zip      배포용 build/<앱>-<버전>.zip 을 만든다(GitHub Releases에 올리는 파일).
#   --dev      확인용: arm64만, debug로 빌드한다(빠르고 CPU를 덜 쓴다). 배포에는 쓰지 않는다.
#   --test     시험 모드 앱 build/Quillo Test.app(bundle ID .test, 데이터는 Application Support/PaperLibrary-Test,
#              설정도 따로). 실제 서재를 건드리지 않고 처음부터 끝까지 시험할 때 쓴다. 설치하지 않는다.
set -euo pipefail
cd "$(dirname "$0")/.."

NAME=Quillo
PRODUCT=PaperLibrary
RES=Resources/PaperLibrary
CONFIG=release
ARCHS=(--arch arm64 --arch x86_64)
TEST=0
for arg in "$@"; do
  if [ "$arg" = --dev ]; then CONFIG=debug; ARCHS=(--arch arm64); fi
  if [ "$arg" = --test ]; then TEST=1; CONFIG=debug; ARCHS=(--arch arm64); fi
done

swift build -c "$CONFIG" --product "$PRODUCT" "${ARCHS[@]}"
BIN="$(swift build -c "$CONFIG" "${ARCHS[@]}" --show-bin-path)/$PRODUCT"
APP="build/$NAME.app"
if [ "$TEST" = 1 ]; then APP="build/$NAME Test.app"; fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$NAME"
# SwiftPM은 링크한 SDK 버전을 최소 버전(14.0)으로 적어 넣는다. 그러면 새 macOS가 앱을 옛 SDK용으로 보고
# 호환 모양(평평한 신호등, 옛 제목 표시줄과 툴바)으로 그리므로, 실제로 빌드한 SDK 버전으로 고쳐 쓴다.
MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$RES/Info.plist")"
vtool -set-build-version macos "$MIN_OS" "$(xcrun --sdk macosx --show-sdk-version)" -replace \
  -output "$APP/Contents/MacOS/$NAME" "$APP/Contents/MacOS/$NAME" 2>/dev/null
cp "$RES/Info.plist" "$APP/Contents/Info.plist"
if [ "$TEST" = 1 ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$RES/Info.plist").test" \
    -c "Set :CFBundleName $NAME Test" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $NAME Test" "$APP/Contents/Info.plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string $NAME Test" "$APP/Contents/Info.plist"
  # 시험 앱이 paperlibrary:// 링크(크롬 확장이 Quillo를 켤 때 씀)와 PDF 열기를 가로채지 않게 뺀다.
  /usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$APP/Contents/Info.plist" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Delete :CFBundleDocumentTypes" "$APP/Contents/Info.plist" 2>/dev/null || true
fi
cp "$RES/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp -R Extension/Chrome "$APP/Contents/Resources/ChromeExtension"
# 확장 파일 내용의 지문을 version_name에 넣는다. 설치된 확장이 디스크의 manifest와 자기 version_name을 비교해
# 다르면(앱이 새 파일로 바꿨으면) 스스로 다시 불러온다(background.js의 reloadIfUpdated).
EXT="$APP/Contents/Resources/ChromeExtension"
EXT_HASH=$(cd "$EXT" && find . -type f ! -name manifest.json ! -name '.*' | LC_ALL=C sort | xargs shasum | shasum | cut -c1-12)
plutil -replace version_name -string "$(plutil -extract version raw "$EXT/manifest.json")+$EXT_HASH" "$EXT/manifest.json"
# 리더 Claude 패널의 대화 화면(marked + KaTeX). 네트워크 없이 앱 안에서 그린다.
cp -R Resources/ClaudeWeb "$APP/Contents/Resources/ClaudeWeb"
codesign --force --sign - "$APP"
echo "built: $APP ($(lipo -archs "$APP/Contents/MacOS/$NAME"))"

for arg in "$@"; do
  case "$arg" in
    --install)
      mkdir -p "$HOME/Applications"
      rm -rf "$HOME/Applications/$NAME.app"
      # 이름을 바꾸기 전에 설치한 같은 앱(bundle ID가 같다)을 치운다.
      rm -rf "$HOME/Applications/PaperLibrary.app"
      cp -R "$APP" "$HOME/Applications/"
      /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
        -f "$HOME/Applications/$NAME.app"
      echo "installed: $HOME/Applications/$NAME.app"
      ;;
    --zip)
      VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$RES/Info.plist")"
      ZIP="build/$NAME-$VERSION.zip"
      rm -f "$ZIP"
      # ditto는 서명과 확장 속성을 보존한 채 Finder 압축과 같은 형식으로 묶는다.
      ditto -c -k --keepParent "$APP" "$ZIP"
      echo "zipped: $ZIP"
      # 1.0.4까지의 PaperLibrary는 PaperLibrary-<버전>.zip 안의 PaperLibrary.app만 받는다. 같은 앱을 그 이름으로도 묶는다.
      # 받은 앱은 처음 켤 때 스스로 Quillo.app으로 이름을 바꾼다(UpdateController.adoptCurrentName).
      LEGACY="build/legacy/PaperLibrary.app"
      rm -rf build/legacy
      mkdir -p build/legacy
      cp -R "$APP" "$LEGACY"
      LEGACY_ZIP="build/PaperLibrary-$VERSION.zip"
      rm -f "$LEGACY_ZIP"
      ditto -c -k --keepParent "$LEGACY" "$LEGACY_ZIP"
      echo "zipped: $LEGACY_ZIP"
      ;;
  esac
done
