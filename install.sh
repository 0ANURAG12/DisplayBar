#!/usr/bin/env bash
set -e

echo "Checking for m1ddc..."
if ! command -v m1ddc >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then
    echo "Installing m1ddc via Homebrew..."
    brew install m1ddc
  else
    echo "Error: Homebrew not found. Install Homebrew (https://brew.sh) or m1ddc first."
    exit 1
  fi
fi

echo "Compiling DisplayBar..."
swiftc -parse-as-library MonitorBar.swift -o DisplayBar -framework SwiftUI -framework AppKit

echo "Installing to /Applications/DisplayBar.app..."
mkdir -p "/Applications/DisplayBar.app/Contents/MacOS"
cp DisplayBar "/Applications/DisplayBar.app/Contents/MacOS/DisplayBar"
cp Info.plist "/Applications/DisplayBar.app/Contents/Info.plist"

pkill -f DisplayBar || true
open -a DisplayBar
echo "Done! DisplayBar is now running in your menu bar."
