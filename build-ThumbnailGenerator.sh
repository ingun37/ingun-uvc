#!/usr/bin/env zsh

set -e
rm -rf ./ThumbnailGenerator/build
mkdir ./ThumbnailGenerator/build
xcodebuild archive \
  -project ./ThumbnailGenerator/ThumbnailGenerator.xcodeproj \
  -scheme ThumbnailGenerator \
  -derivedDataPath /private/tmp/ThumbnailGeneratorDerivedData \
  -archivePath ./ThumbnailGenerator/build/ThumbnailGenerator.xcarchive

cp -R ./ThumbnailGenerator/build/ThumbnailGenerator.xcarchive/Products/Applications/ThumbnailGenerator.app ./ThumbnailGenerator/build/ThumbnailGenerator.app
