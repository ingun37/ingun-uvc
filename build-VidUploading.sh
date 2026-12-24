#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
xcodebuild -project VidUploading/VidUploading.xcodeproj -scheme VidUploading \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath /private/tmp/VidUploading-dd build
mkdir -p VidUploading/build
ditto /private/tmp/VidUploading-dd/Build/Products/Release/VidUploading.app VidUploading/build/VidUploading.app
