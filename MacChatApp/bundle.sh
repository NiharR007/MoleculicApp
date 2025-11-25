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

# Paths to backend components
RUST_PROJECT_DIR="../RustIngester1"
MODELS_DIR="$RUST_PROJECT_DIR/models"
DATA_DIR="$RUST_PROJECT_DIR/Data"
DOCKER_SRC_DIR="$RUST_PROJECT_DIR/docker"

echo "🚀 Building $EXECUTABLE_NAME (Swift)..."
swift build -c debug

echo "🦀 Building Rust Backend..."
cd "$RUST_PROJECT_DIR"
cargo build --release
cd -

echo "📦 Creating App Bundle Structure..."
# Clean previous bundle
rm -rf "$APP_BUNDLE"

# Create directories
mkdir -p "$MACOS"
mkdir -p "$RESOURCES"
mkdir -p "$RESOURCES/binaries"
mkdir -p "$RESOURCES/docker"
mkdir -p "$RESOURCES/models"
mkdir -p "$RESOURCES/Data"

# Copy Swift executable (renamed to MacChatAppBin)
echo "📋 Copying Swift executable..."
cp "$BUILD_DIR/$EXECUTABLE_NAME" "$MACOS/${EXECUTABLE_NAME}Bin"

# Copy Launcher Script (as MacChatApp)
echo "📜 Copying Launcher Script..."
cp "launcher.sh" "$MACOS/$EXECUTABLE_NAME"
chmod +x "$MACOS/$EXECUTABLE_NAME"

# Copy Info.plist
echo "📋 Copying Info.plist..."
cp "Info.plist" "$CONTENTS/"

# Copy App Icon
echo "🎨 Copying App Icon..."
cp "AppIcon.icns" "$RESOURCES/"

# Copy Backend Binaries
echo "⚙️ Copying Backend Binaries..."
# The binary is named 'service' in Cargo.toml
cp "$RUST_PROJECT_DIR/target/release/service" "$RESOURCES/binaries/rustingester"
# Assuming llama-server is in path or we know where it is. 
# Using system llama-server for now as it's robust.
LLAMA_SERVER_PATH=$(which llama-server)
if [ -z "$LLAMA_SERVER_PATH" ]; then
    echo "❌ llama-server not found in PATH. Please install it (brew install llama.cpp)."
    exit 1
fi
cp "$LLAMA_SERVER_PATH" "$RESOURCES/binaries/"

# Copy dependent libraries (dylib)
echo "📚 Copying dependent libraries..."
mkdir -p "$RESOURCES/lib"
# Resolve symlink to find the real location
REAL_LLAMA_PATH=$(readlink -f "$LLAMA_SERVER_PATH" || echo "$LLAMA_SERVER_PATH")
LLAMA_BIN_DIR=$(dirname "$REAL_LLAMA_PATH")
LLAMA_LIB_DIR="$LLAMA_BIN_DIR/../lib"

if [ -d "$LLAMA_LIB_DIR" ]; then
    cp "$LLAMA_LIB_DIR"/*.dylib "$RESOURCES/lib/"
    # Fix permissions so xattr and codesign can work
    chmod +w "$RESOURCES/lib/"*.dylib
    
    # Fix install names and dependencies
    echo "   🔧 Fixing library paths..."
    for dylib in "$RESOURCES/lib/"*.dylib; do
        # Change the ID of the library to be @rpath/filename
        filename=$(basename "$dylib")
        install_name_tool -id "@rpath/$filename" "$dylib"
        
        # Change dependencies to use @rpath
        # We iterate over all copied dylibs to see if this dylib depends on them
        for dep in "$RESOURCES/lib/"*.dylib; do
            dep_name=$(basename "$dep")
            # If the dylib links against the absolute path of dep, change it to @rpath
            # We find the original path by looking at otool -L
            # But simpler: just try to change the absolute path if we can guess it, 
            # or use otool to find it.
            # A common pattern in homebrew is /opt/homebrew/opt/llama.cpp/lib/libfoo.dylib
            # or just libfoo.dylib if it has no path.
            
            # Let's just try to change the dependency if it matches the filename
            # We get the list of dependencies
            otool -L "$dylib" | grep "$dep_name" | awk '{print $1}' | while read -r dep_path; do
                if [[ "$dep_path" != "@rpath/$dep_name" ]]; then
                     install_name_tool -change "$dep_path" "@rpath/$dep_name" "$dylib"
                fi
            done
        done
    done
    
    echo "   ✅ Copied and fixed libraries from $LLAMA_LIB_DIR"
else
    echo "⚠️  Could not find lib directory at $LLAMA_LIB_DIR. llama-server might fail if libs are missing."
fi

# Explicitly sign binaries and libraries after modification
echo "🔐 Signing binaries and libraries..."
codesign --force --sign - "$RESOURCES/lib/"*.dylib
codesign --force --sign - "$RESOURCES/binaries/"*

# Copy Models and Data
echo "🧠 Copying Models (this may take a while)..."
cp -r "$MODELS_DIR/"* "$RESOURCES/models/"
echo "💾 Preparing Data directory..."
# User provides data via UI, so we just ensure the directory exists
# and create an empty placeholder if needed to prevent startup errors
echo "[]" > "$RESOURCES/Data/conversations.json"

# Copy Docker config
echo "🐳 Copying Docker configuration..."
# We only need the postgres part for the app bundle
# Copy the simplified docker-compose for the bundle
cp "docker-compose-bundle.yml" "$RESOURCES/docker/docker-compose.yml"

# Copy the Dockerfile and init script
# We need to find where they are. 
# In RustIngester1, Dockerfile is in pgvector/Dockerfile based on previous docker-compose.
# Let's check if DOCKER_SRC_DIR has them or if we need to look elsewhere.
# Based on previous ls, RustIngester1/pgvector/Dockerfile exists.
cp "$RUST_PROJECT_DIR/pgvector/Dockerfile" "$RESOURCES/docker/Dockerfile.postgres"
# init-db.sql was in RustIngester1/docker/init-db.sql
cp "$RUST_PROJECT_DIR/docker/init-db.sql" "$RESOURCES/docker/init-db.sql"


# Sign the bundle (ad-hoc)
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
