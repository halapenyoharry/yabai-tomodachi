#!/bin/bash

# dev-mode.sh
# Emulates "npm run dev" for Yabai-Tomodachi
# Compiles and runs the app directly, showing logs in the terminal.

set -e

APP_NAME="Yabai-Tomodachi"
BUILD_DIR="dev_build"

echo "⚡ Compiling ${APP_NAME}..."

# Create dev build directory
mkdir -p "$BUILD_DIR"

# Compile with debug info (-g)
swiftc YabaiTomodachi.swift -g -o "$BUILD_DIR/$APP_NAME"

# Check if compilation succeeded
if [ -f "$BUILD_DIR/$APP_NAME" ]; then
    echo "✅ Build successful. Starting app..."
    echo "📝 Logs will appear below. Press Ctrl+C to stop."
    echo "---------------------------------------------------"
    
    # Run the app directly
    # formatting output to look like a dev server
    "$BUILD_DIR/$APP_NAME"
else
    echo "❌ Build failed."
    exit 1
fi
