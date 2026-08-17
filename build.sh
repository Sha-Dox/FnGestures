#!/bin/bash
set -e
cd "$(dirname "$0")"
mkdir -p build
swiftc -O -swift-version 5 -o build/FnGestures Sources/FnGestures/*.swift
echo "built: build/FnGestures"
