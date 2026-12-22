#!/bin/zsh
# 빌드한 뒤 Orch.app에 반영합니다. Orch.app이 없으면 새로 만듭니다.
# 기본값은 임시(ad-hoc) 서명이라 다시 빌드하면 키체인이 접근 권한을 다시 물을 수 있습니다.
# "항상 허용"을 유지하려면 ORCH_SIGN_IDENTITY에 고정된 인증서를 지정합니다.
# 인증서 목록: security find-identity -v -p codesigning
set -eu
cd "${0:A:h}"
identity="${ORCH_SIGN_IDENTITY:--}"
bin=Orch.app/Contents/MacOS/Orch
mkdir -p Orch.app/Contents/MacOS Orch.app/Contents/Resources
if [[ ! -f Orch.app/Contents/Info.plist ]]; then
  # 번들 ID는 저장한 설정과 키체인 항목을 찾는 값이므로 바꾸지 않습니다.
  cat > Orch.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Orch</string>
<key>CFBundleIconFile</key><string>Orch.icns</string>
<key>CFBundleIdentifier</key><string>local.orch.vmodel.demo</string>
<key>CFBundleName</key><string>Orch</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>13</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
fi
[[ -f Orch.app/Contents/Resources/Orch.icns ]] || sips -z 512 512 -s format icns Orch.png --out Orch.app/Contents/Resources/Orch.icns >/dev/null
zsh build.sh -o "$bin.new"
mv "$bin.new" "$bin"   # 실행 중인 앱이 쓰는 파일을 덮어쓰지 않도록 교체합니다.
codesign --force -s "$identity" Orch.app
codesign --verify --strict Orch.app
echo "반영 완료. 앱을 다시 실행하면 적용됩니다."
