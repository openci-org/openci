#!/bin/bash
set -euo pipefail

# Use the same non-login environment as firebase/functions/executor/model.ts.
export FLUTTER_ROOT="$HOME/fvm/default"
export PATH="$FLUTTER_ROOT/bin:$HOME/.pub-cache/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
work=$(mktemp -d /tmp/openci-image-smoke.XXXXXX)
trap 'rm -rf "$work"' EXIT
cd "$work"
flutter create --platforms=android,ios,macos --project-name image_smoke flutter_app
cd flutter_app
flutter pub get
flutter analyze --fatal-infos
flutter test
flutter build apk --release
flutter build ios --release --no-codesign

if [[ ${OPENCI_SMOKE_MACOS:-0} == 1 ]]; then
  ios_plist=build/ios/iphoneos/Runner.app/Info.plist
  xcode_build=$(xcodebuild -version | awk '/^Build version / {print $3}')
  ios_sdk=$(xcrun --sdk iphoneos --show-sdk-version)
  [[ $(plutil -extract DTSDKName raw -o - "$ios_plist") == "iphoneos$ios_sdk" ]]
  [[ $(plutil -extract DTXcodeBuild raw -o - "$ios_plist") == "$xcode_build" ]]
  flutter build macos --release
  macos_plist=build/macos/Build/Products/Release/image_smoke.app/Contents/Info.plist
  macos_sdk=$(xcrun --sdk macosx --show-sdk-version)
  [[ $(plutil -extract DTSDKName raw -o - "$macos_plist") == "macosx$macos_sdk" ]]
  [[ $(plutil -extract DTXcodeBuild raw -o - "$macos_plist") == "$xcode_build" ]]
  printf 'Built with Xcode %s, iphoneos%s and macosx%s\n' "$xcode_build" "$ios_sdk" "$macos_sdk"
fi

mkdir "$work/go"
cd "$work/go"
go mod init example.com/openci/image-smoke
cat > main.go <<'GO'
package main

import "fmt"

func add(a, b int) int { return a + b }
func main() { fmt.Println(add(20, 22)) }
GO
cat > main_test.go <<'GO'
package main

import "testing"

func TestAdd(t *testing.T) {
	if add(20, 22) != 42 {
		t.Fatal("unexpected result")
	}
}
GO
gofmt -w main.go main_test.go
go vet ./...
go test ./...
go build -o image-smoke .
[[ $(./image-smoke) == 42 ]]
echo OPENCI_IMAGE_BUILD_VERIFIED
