# Third-party notices

## Bootstrap Icons

The settings, panel-tab, volume, copy, play and remove glyphs are from Bootstrap Icons 1.13.1.

Copyright 2019-2024 The Bootstrap Authors. Licensed under the MIT License.

Project: <https://icons.getbootstrap.com/>

## Keyring ecosystem

Qiliu uses `keyring-core` and the native Apple, Windows and Android credential-store providers to keep Bilibili login material outside the web frontend.

Copyright their respective contributors. Licensed under MIT OR Apache-2.0.

Projects:

- <https://github.com/open-source-cooperative/keyring-core>
- <https://github.com/open-source-cooperative/apple-native-keyring-store>
- <https://github.com/open-source-cooperative/windows-native-keyring-store>
- <https://github.com/open-source-cooperative/android-native-keyring-store>


## DouyinLiveRecorder

Douyu request signing and Douyin stream parsing follow the public implementation by Hmily. The Douyin a_bogus implementation is ported from `src/ab_sign.py`. No account cookies from the reference project are included.

Project: <https://github.com/ihmily/DouyinLiveRecorder>

MIT License

Copyright (c) 2025 Hmily

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.


## Boa and RustCrypto SM3

Boa provides an embedded JavaScript interpreter for Douyu signing, without host filesystem or network bindings. Licensed under MIT OR Unlicense.

Project: <https://github.com/boa-dev/boa>

RustCrypto SM3 provides the hash used by Douyin request signing. Licensed under MIT OR Apache-2.0.

Project: <https://github.com/RustCrypto/hashes>


## iptv-org channel directory

Qiliu downloads public channel, feed, logo and stream metadata from the
[iptv-org API](https://github.com/iptv-org/api). The channel database and stream
repository are distributed under the Unlicense:

- https://github.com/iptv-org/database
- https://github.com/iptv-org/iptv

Channel logos and video streams belong to their respective rights holders;
the repository license does not grant rights to those third-party media.


## Optional iOS compatibility engine: MobileVLCKit 3.7.5

- Upstream: https://code.videolan.org/videolan/VLCKit (official mirror https://github.com/videolan/vlckit)
- Corresponding VLCKit source tag: https://github.com/videolan/vlckit/tree/3.7.5
- Official packaged binary: https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-3.7.5-a213fd11-6de05adc.tar.xz
- Package manifest and checksum: https://github.com/CocoaPods/Specs/blob/master/Specs/b/f/7/MobileVLCKit/3.7.5/MobileVLCKit.podspec.json
- License: LGPL-2.1 or later according to VideoLAN; see the artifact's COPYING.txt. It contains LibVLC and associated dependencies with their respective notices. The local setup script preserves the provided COPYING.txt.
- The SDK is optional and not vendored. Before any public binary distribution with the compatibility engine enabled, include required notices and the corresponding source and relinking material as required by the applicable licenses. The application's compatibility adapter is independently implemented; no code from the compared TV applications is copied.
