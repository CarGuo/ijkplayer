#!/usr/bin/env bash
# Linux x86_64 Android build lane for FFmpeg 6. Existing FFmpeg 5 sources/config stay put.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd -P)
lane=${1:?usage: compile-ffmpeg6.sh arm64|armv7a|x86_64}
: "${ANDROID_NDK:?Point to the NDK for this ABI (see doc/FFMPEG6.md)}"
ndk=$(cd "$ANDROID_NDK" && pwd -P)
case "$lane" in
  arm64) abi=arm64-v8a target=aarch64-linux-android api=21 ssl_target=android-arm64 page=16384 ndk_rev=28.2.13676358;;
  armv7a) abi=armeabi-v7a target=armv7a-linux-androideabi api=16 ssl_target=android-arm page=4096 ndk_rev=22.1.7171670;;
  x86_64) abi=x86_64 target=x86_64-linux-android api=21 ssl_target=android-x86_64 page=16384 ndk_rev=28.2.13676358;;
  *) echo "Unsupported ABI: $lane" >&2; exit 2;;
esac
grep -Fxq "Pkg.Revision = $ndk_rev" "$ndk/source.properties"
bin="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
export PATH="$bin:$PATH" ANDROID_NDK_ROOT="$ndk"
export CC="${target}${api}-clang" revision=n6.1.7
command -v "$CC" >/dev/null
ff_src="$root/extra/ffmpeg6"
ssl_src="$root/extra/openssl-3.5.10"
"$root/init-android-ffmpeg6.sh"
build="$root/android/contrib/build/ffmpeg6-$lane"
work=$(mktemp -d "${TMPDIR:-/tmp}/ijk-ffmpeg6.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
out="$work/output"
ssl="$work/ssl"
jobs=${JOBS:-4}
[[ ! -e "$build/output" ]] || { echo "Move $build/output aside before rebuilding" >&2; exit 1; }
mkdir -p "$build" "$out" "$work/ssl-obj" "$work/ff-obj"
ssl_flags=()
if [[ "$lane" == armv7a ]]; then ssl_flags+=(-fno-unroll-loops); fi
(
  cd "$work/ssl-obj"
  perl "$ssl_src/Configure" "$ssl_target" "-D__ANDROID_API__=$api" "${ssl_flags[@]}" \
    no-shared no-tests --prefix="$ssl" --openssldir=/etc/ssl
  make -j"$jobs" build_libs
  make install_dev
)
cd "$work/ff-obj"
mapfile -t flags < "$root/android/contrib/ffmpeg6/$lane.flags"
pages=(-Wl,-z,max-page-size="$page" -Wl,-z,common-page-size="$page")
"$ff_src/configure" "${flags[@]}" --prefix="$out" --cc="$CC" --cxx="$CC++" --ld="$CC" \
  --ar=llvm-ar --nm=llvm-nm --ranlib=llvm-ranlib --strip=llvm-strip \
  --extra-cflags="-O2 -fPIC -DANDROID -I$ssl/include" \
  --extra-ldflags="-L$ssl/lib -L$ssl/lib64 ${pages[*]}"
for feature in H264_MP4TOANNEXB_BSF HEVC_MP4TOANNEXB_BSF IJKLIVEHOOK_DEMUXER IJKLAS_DEMUXER HTTPS_PROTOCOL MJPEG_PARSER MPJPEG_DEMUXER RTSP_DEMUXER; do
  grep -Fxq "#define CONFIG_$feature 1" config_components.h
done
make -j"$jobs"
make install
libs=(libavcodec/libavcodec.a libavfilter/libavfilter.a libavformat/libavformat.a
      libavutil/libavutil.a libswresample/libswresample.a libswscale/libswscale.a)
# The same Vulkan translation unit may be archived twice. Only deduplicate
# after canonicalizing its relative source spelling and comparing object bytes.
if [[ $(llvm-ar t "${libs[0]}" | grep -x vulkan.o) == vulkan.o &&
      $(llvm-ar t "${libs[3]}" | grep -x vulkan.o) == vulkan.o ]]; then
  cmd=$(make -n -B libavcodec/vulkan.o | grep -E 'clang.* -c .*libavcodec/vulkan.c' | tail -1)
  [[ -n "$cmd" ]]
  bash -c "$cmd -fmacro-prefix-map=./="
  cp libavcodec/vulkan.o "$work/codec.o"
  llvm-ar p "${libs[3]}" vulkan.o > "$work/util.o"
  llvm-strip --strip-debug "$work/"{codec,util}.o
  cmp "$work/"{codec,util}.o
  cp "${libs[0]}" "$work/codec.a"
  llvm-ar d "$work/codec.a" vulkan.o
  libs[0]="$work/codec.a"
fi
link=() system=(-lm -lz -ldl)
if [[ "$lane" == x86_64 ]]; then link+=(-Wl,-Bsymbolic); fi
if [[ "$lane" != x86_64 ]]; then
  printf '{local: ff_tx_tab_*;};\n' > "$work/internal.map"
  link+=("-Wl,--version-script=$work/internal.map")
  system=(-landroid "${system[@]}")
fi
"$CC" -shared -Wl,--no-undefined,-soname,libijkffmpeg.so "${pages[@]}" "${link[@]}" \
  -o "$out/libijkffmpeg.so" -Wl,--whole-archive "${libs[@]}" -Wl,--no-whole-archive \
  -L"$ssl/lib" -L"$ssl/lib64" -lssl -lcrypto "${system[@]}"
llvm-strip --strip-unneeded "$out/libijkffmpeg.so"
cp config.h config_components.h "$out/include/"
mkdir -p "$out/include/libffmpeg"
cp config.h "$out/include/libffmpeg/"
{
  echo "ffmpeg=$(git -C "$ff_src" rev-parse HEAD)"
  echo "openssl=$(git -C "$ssl_src" rev-parse HEAD)"
  echo "abi=$abi api=$api page=$page ndk=$ndk_rev"
  echo "ijk_source=$(git -C "$root" rev-parse HEAD)"
} > "$out/build-manifest.txt"

# Use the project makefiles without selecting or changing the legacy FFmpeg
# path. Keep obj and libs outputs separate from the existing IJK build too.
project="$root/android/ijkplayer/ijkplayer-$lane/src/main"
prof="$project/jni/android-ndk-prof"
profile_target=../../../../../../ijkprof/android-ndk-profiler-dummy/jni
if [[ ! -e "$prof" && ! -L "$prof" ]]; then
  ln -s "$profile_target" "$prof"
fi
[[ -L "$prof" && "$(readlink "$prof")" == "$profile_target" ]] ||
  { echo "Unexpected profiler selection: $prof" >&2; exit 1; }
"$ndk/ndk-build" -C "$project" -j"$jobs" "APP_PLATFORM=android-$api" \
  "MY_APP_FFMPEG_OUTPUT_PATH=$out" "MY_APP_FFMPEG_INCLUDE_PATH=$out/include" \
  "NDK_OUT=$work/ijk-obj" "NDK_LIBS_OUT=$work/ijk-libs" "APP_LDFLAGS=${pages[*]}" \
  'APP_CFLAGS+=-Wno-error=incompatible-function-pointer-types -Wno-error=int-conversion -Wno-error=implicit-function-declaration'
cp "$work/ijk-libs/$abi/"{libijkplayer,libijksdl}.so "$out/"
(cd "$out" && sha256sum libijkffmpeg.so libijkplayer.so libijksdl.so) >> "$out/build-manifest.txt"
# Publish to the opt-in lane only. The legacy output path is not changed.
mkdir "$build/output"
cp -a "$out/." "$build/output/"
