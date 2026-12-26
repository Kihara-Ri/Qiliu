#!/bin/bash
set -euo pipefail
# Official CocoaPods Specs MobileVLCKit 3.7.5 artifact, SHA-256 pinned.
cd "$(dirname "$0")"
url="https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-3.7.5-a213fd11-6de05adc.tar.xz"
sha="a76f7a6cfcde4209b56f943e6e18400659d8a7a93ff482f8b1d059468d11e6be"
root="$(pwd)/Dependencies"
mkdir -p "$root"
archive="${1:-$root/MobileVLCKit-3.7.5.tar.xz}"
if [[ ! -f "$archive" ]]; then
  curl -fL --retry 2 "$url" -o "$archive.tmp"
  mv "$archive.tmp" "$archive"
fi
printf '%s  %s\n' "$sha" "$archive" | shasum -a 256 -c -
stage=$(mktemp -d "$root/.vlc-stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
tar -xJf "$archive" -C "$stage" 'MobileVLCKit-binary/MobileVLCKit.xcframework' 'MobileVLCKit-binary/COPYING.txt'
bundle="$stage/MobileVLCKit-binary/MobileVLCKit.xcframework"
test -f "$bundle/Info.plist"
python3 - "$bundle" "$stage" <<'PY'
import sys,plistlib,pathlib,subprocess
p=pathlib.Path(sys.argv[1]); stage=pathlib.Path(sys.argv[2]); info=plistlib.loads((p/"Info.plist").read_bytes())
out=["// Official VideoLAN MobileVLCKit 3.7.5 (verified)."]
for lib in info["AvailableLibraries"]:
 if lib["SupportedPlatform"]!="ios": continue
 variant=lib.get("SupportedPlatformVariant","")
 sdk="iphonesimulator*" if variant=="simulator" else "iphoneos*"
 ident=lib["LibraryIdentifier"]
 fw=p/ident/lib["LibraryPath"]
 binary=fw/fw.stem
 desc=subprocess.check_output(["file","-b",str(binary)],text=True)
 if "dynamically linked shared library" not in desc.lower():
  raise SystemExit(f"Unsupported framework: {ident}: {desc}")
 out.append(f'QILIU_VLC_FRAMEWORK[sdk={sdk}] = $(SRCROOT)/Dependencies/MobileVLCKit.xcframework/{ident}/MobileVLCKit.framework')
 out.append(f'FRAMEWORK_SEARCH_PATHS[sdk={sdk}] = $(inherited) "$(SRCROOT)/Dependencies/MobileVLCKit.xcframework/{ident}"')
 if sdk=="iphonesimulator*" and "x86_64" not in lib.get("SupportedArchitectures",[]):
  out.append('EXCLUDED_ARCHS[sdk=iphonesimulator*] = $(inherited) x86_64')
out.append("LD_RUNPATH_SEARCH_PATHS = $(inherited) @executable_path/Frameworks")
out.append("OTHER_LDFLAGS = $(inherited) -ObjC -framework MobileVLCKit -framework QuartzCore -framework CoreText -framework AVFoundation -framework Security -framework CFNetwork -framework AudioToolbox -framework OpenGLES -framework CoreGraphics -framework VideoToolbox -framework CoreMedia -lc++ -lxml2 -lz -lbz2 -liconv")
(stage/"MobileVLCKit.generated.xcconfig").write_text("\n".join(out)+"\n")
PY
if [[ -d "$root/MobileVLCKit.xcframework" ]]; then
  # Only replace the generated third-party SDK in this project.
  rm -rf "$root/MobileVLCKit.xcframework"
fi
mv "$bundle" "$root/MobileVLCKit.xcframework"
mv "$stage/MobileVLCKit.generated.xcconfig" "$root/MobileVLCKit.generated.xcconfig"
cp "$stage/MobileVLCKit-binary/COPYING.txt" "$root/MobileVLCKit-COPYING.txt"
printf '%s\n' "Compatibility engine prepared: $root/MobileVLCKit.xcframework"
