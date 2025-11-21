#!/bin/bash

# Exit on error
set -e

EXECUTABLE_NAME="MacChatApp"
APP_NAME="Moleculic"
BUILD_DIR=".build/debug"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

echo "🚀 Building $EXECUTABLE_NAME..."
swift build -c debug

echo "📦 Creating App Bundle Structure..."
# Clean previous bundle
rm -rf "$APP_BUNDLE"

# Create directories
mkdir -p "$MACOS"
mkdir -p "$RESOURCES"

# Copy executable
echo "📋 Copying executable..."
cp "$BUILD_DIR/$EXECUTABLE_NAME" "$MACOS/"

# Copy Info.plist
echo "📋 Copying Info.plist..."
cp "Info.plist" "$CONTENTS/"

# Copy App Icon
echo "🎨 Copying App Icon..."
cp "AppIcon.icns" "$RESOURCES/"

# Sign the bundle (ad-hoc) to ensure it runs properly
# Clean extended attributes (fixes "resource fork, Finder information, or similar detritus not allowed")
echo "🧹 Cleaning extended attributes..."
xattr -cr "$APP_BUNDLE"

echo "🔐 Signing bundle..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "✅ App Bundle created at: $APP_BUNDLE"
echo "🚀 Launching App..."

# Close existing instances
killall "$APP_NAME" 2>/dev/null || true

# Open the app bundle
open "$APP_BUNDLE"

echo "🎉 Done! The app should now have proper keyboard focus."
