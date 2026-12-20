#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
sdk="$(xcode-select -p)/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
if [[ ! -d "$sdk" ]]; then sdk="$(xcrun --sdk macosx --show-sdk-path)"; fi
export SDKROOT="$sdk"
common=(-sdk "$sdk" -module-cache-path "$PWD/build/Modules" -file-prefix-map "$PWD=.")
opts=("${common[@]}" -target "$(uname -m)-apple-macosx13.0")
compile_app() {
    swiftc "${common[@]}" -target "$1-apple-macosx13.0" -O -whole-module-optimization \
        -parse-as-library Sources/*.swift -o "$2"
}
case "${1:-app}" in
  app|universal)
    target="$PWD/build/标签页导出.app"
    executable="$target/Contents/MacOS/TabExport"
    mkdir -p "$target/Contents/MacOS" "$target/Contents/Resources"
    cp Info.plist "$target/Contents/Info.plist"
    cp Icon/AppIcon.icns "$target/Contents/Resources/AppIcon.icns"
    if [[ "${1:-app}" == universal ]]; then
      for arch in arm64 x86_64; do
        compile_app "$arch" "build/TabExport-$arch"
      done
      lipo -create build/TabExport-{arm64,x86_64} -output "$executable"
      lipo "$executable" -verify_arch arm64 x86_64
    else
      compile_app "$(uname -m)" "$executable"
    fi
    codesign --force --sign - --options runtime --entitlements TabExport.entitlements --timestamp=none "$target"
    codesign --verify --all-architectures --strict --verbose=2 "$target"
    lipo -archs "$executable"
    echo "$target"
    if [[ "${1:-app}" == universal ]]; then
      archive="build/MacTabExport-universal.zip"
      ditto -c -k --norsrc --keepParent "$target" "$archive"
      (cd build && shasum -a 256 MacTabExport-universal.zip > SHA256SUMS.txt)
      cat build/SHA256SUMS.txt
    fi
    ;;
  test)
    core=(Sources/{BrowserReader,BrowserEvents,ClosePlan,Export}.swift)
    swiftc "${opts[@]}" "${core[@]}" Tests/MockBrowser.swift -o build/MockBrowser
    build/MockBrowser
    swiftc "${opts[@]}" "${core[@]}" Sources/Model.swift Tests/ExportTests.swift -o build/ExportTests
    build/ExportTests
    swiftc "${opts[@]}" "${core[@]}" Tests/CloseTests.swift -o build/CloseTests
    build/CloseTests
    ;;
  icon)
    swiftc "${opts[@]}" Icon/DrawIcon.swift -o build/DrawIcon
    (cd build && ./DrawIcon && iconutil -c icns AppIcon.iconset -o ../Icon/AppIcon.icns)
    ;;
  *) echo "Usage: bash build.sh [app|universal|test|icon]"; exit 2 ;;
esac
