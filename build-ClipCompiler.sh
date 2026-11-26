#!/usr/bin/env zsh

set -e
rm -rf ./ClipCompiler/build
mkdir ./ClipCompiler/build
xcodebuild archive \
  -project ./ClipCompiler/ClipCompiler.xcodeproj \
  -scheme ClipCompiler \
  -archivePath ./ClipCompiler/build/ClipCompiler.xcarchive

cp -R ./ClipCompiler/build/ClipCompiler.xcarchive/Products/Applications/ClipCompiler.app ./ClipCompiler/build/ClipCompiler.app