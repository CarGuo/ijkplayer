# Android IJK with FFmpeg 6.1.7 and OpenSSL 3.5.10

This opt-in lane leaves the FFmpeg 5 build, iOS and legacy Android ABIs alone.
The configured codecs/protocols are recorded in the three
[ABI flag files](../android/contrib/ffmpeg6). The versioned FFmpeg fork
includes the IJK, MJPEG, HEVC, TLS, RTSP and HLS integration patches. OpenSSL
is statically linked; native HTTPS verification options retain their prior
defaults. Use `tls_verify=1` and a trusted `ca_file` when server
authentication is required.

The initializer pins [FFmpeg 7b4aad19e204](https://github.com/CarGuo/FFmpeg/commit/7b4aad19e204f16200e23756e6a3fa9d1b3097d4), OpenSSL
`938b2b47eb2a7c2d12fd0f23aa14b560249883ca`, libyuv and SoundTouch. The Android build disables dynamic OpenSSL
modules/DSO support and uses the stable OpenSSL configuration directory
`/etc/ssl`. This does not disable normal OpenSSL configuration loading.
The linker binds the library's internal symbols locally on all three ABIs.
The
OpenSSL [license](third-party/openssl-3.5.10-LICENSE.txt) is included.

Build on Linux x86_64 in a fresh checkout (Bash, Git, Perl, make and the
NDK's LLVM tools):

| Argument | Android ABI | NDK | API | ELF page size |
|---|---|---|---|---|
| `arm64` | `arm64-v8a` | r28c | 21 | 16 KiB |
| `armv7a` | `armeabi-v7a` | r22b | 16 | 4 KiB |
| `x86_64` | `x86_64` | r28c | 21 | 16 KiB |

```sh
export ANDROID_NDK=/path/to/ndk/28.2.13676358
android/contrib/compile-ffmpeg6.sh arm64
```

Promote `libijkffmpeg.so`, `libijkplayer.so`, and `libijksdl.so` together
from `android/contrib/build/ffmpeg6-<argument>/output/`. The accompanying
manifest records sources, selected build options and SHA-256; do not mix files
from different builds. Build from committed IJK sources to make the source pin meaningful.
A local rebuild is not guaranteed to be byte-identical to a published build.
The consuming APK/AAB still needs 16 KiB ZIP alignment for uncompressed native
libraries.

### SoundTouch software-speed regression

The initializer applies `patches/soundtouch/0001-signed-window-energy-delta.patch`
to the pinned SoundTouch dependency; the build manifest includes the patch hash.
An already patched checkout is accepted only when its complete diff matches the
patch. Other dependency edits are rejected rather than overwritten.

Run the host regression with the initializer's patched dependency:

```sh
python3 tests/ffmpeg5/audio-compatibility/run.py --check-window-energy \
  --soundtouch-root ijkmedia/ijksoundtouch --out /tmp/ijk-soundtouch-test
```

The mono/stereo loud → silence → loud fixture compares rolling energy and the
normalized correlation to a fresh calculation at each offset. The fixture
uses samples exactly representable after the normalization shift. Host tests
use the portable integer implementation, not ARM device playback or x86 MMX.
