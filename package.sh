#!/bin/zsh
set -eu
cd "${0:A:h}"

if (( $# > 1 )) || [[ $# == 1 && "$1" != --release ]]; then
  print -u2 "Usage: ./package.sh [--release]"
  exit 2
fi

app=dist/Stillport.app
mkdir -p "$app/Contents/"{MacOS,Resources} .build/Stillport.iconset

if [[ ${1:-} == --release ]]; then
  binaries=()
  for arch in arm64 x86_64; do
    triple="$arch-apple-macosx14.0"
    scratch=".build/release-$arch"
    swift build -c release --triple "$triple" --scratch-path "$scratch"
    bin_dir=$(swift build -c release --triple "$triple" --scratch-path "$scratch" --show-bin-path)
    binaries+=("$bin_dir/Stillport")
  done
  lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/Stillport"
else
  swift build -c release
  bin_dir=$(swift build -c release --show-bin-path)
  cp "$bin_dir/Stillport" "$app/Contents/MacOS/"
fi

cp Info.plist "$app/Contents/"
cp LICENSE "$app/Contents/Resources/"
swift Diagnostics/Icon.swift
iconutil -c icns .build/Stillport.iconset -o "$app/Contents/Resources/Stillport.icns"
codesign --force --sign - "$app"
codesign --verify --strict "$app"

if [[ ${1:-} == --release ]]; then
  architectures=$(lipo -archs "$app/Contents/MacOS/Stillport")
  if [[ " $architectures " != *" arm64 "* || " $architectures " != *" x86_64 "* ]]; then
    print -u2 "The release requires both arm64 and x86_64 binaries."
    exit 1
  fi
  version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
  archive="Stillport-$version-macOS-universal.zip"
  (
    cd dist
    temporary=$(mktemp -d .archive.XXXXXXXX)
    trap 'rm -rf -- "$temporary"' EXIT
    ditto -c -k --norsrc --keepParent Stillport.app "$temporary/$archive"
    mv -f "$temporary/$archive" "$archive"
    shasum -a 256 "$archive" > "$archive.sha256"
    shasum -a 256 -c "$archive.sha256"
  )
fi
