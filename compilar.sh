#!/bin/bash
# En macOS con Xcode: ./compilar.sh
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p salida
xcrun -sdk iphoneos clang -arch arm64 -miphoneos-version-min=13.0 -Os -fobjc-arc -Wall -Wno-deprecated-declarations \
  -dynamiclib -install_name @rpath/AZATelegramExtensiones.dylib \
  -framework Foundation -framework UIKit -framework Security Tweak.m -o salida/AZATelegramExtensiones.dylib
codesign -f -s - salida/AZATelegramExtensiones.dylib
echo "Listo: salida/AZATelegramExtensiones.dylib"
