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
if ! git -C "$root" diff --quiet HEAD --; then
  echo "Commit tracked IJK changes before building: the manifest pins the source commit" >&2
  exit 1
fi
ff_src="$root/extra/ffmpeg6"
ssl_src="$root/extra/openssl-3.5.10"
"$root/init-android-ffmpeg6.sh"
build="$root/android/contrib/build/ffmpeg6-$lane"
work=$(mktemp -d "${TMPDIR:-/tmp}/ijk-ffmpeg6.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
out="$work/output"
# Separate compiled-in Android paths from temporary host install paths.
ssl_prefix=/usr
ssl_dir=/etc/ssl
ssl_stage="$work/ssl-stage"
ssl="$ssl_stage$ssl_prefix"
jobs=${JOBS:-4}
[[ ! -e "$build/output" ]] || { echo "Move $build/output aside before rebuilding" >&2; exit 1; }
mkdir -p "$build" "$out" "$work/ssl-obj" "$work/ff-obj"
ssl_flags=()
if [[ "$lane" == armv7a ]]; then ssl_flags+=(-fno-unroll-loops); fi
(
  cd "$work/ssl-obj"
  perl "$ssl_src/Configure" "$ssl_target" "-D__ANDROID_API__=$api" "${ssl_flags[@]}" \
    no-shared no-module no-dso no-tests --prefix="$ssl_prefix" --openssldir="$ssl_dir" --libdir=lib
  make -j"$jobs" build_libs
  make DESTDIR="$ssl_stage" install_dev
)
cd "$work/ff-obj"
mapfile -t flags < "$root/android/contrib/ffmpeg6/$lane.flags"
pages=(-Wl,-z,max-page-size="$page" -Wl,-z,common-page-size="$page")
"$ff_src/configure" "${flags[@]}" --prefix=/usr --cc="$CC" --cxx="$CC++" --ld="$CC" \
  --ar=llvm-ar --nm=llvm-nm --ranlib=llvm-ranlib --strip=llvm-strip \
  --extra-cflags="-O2 -fPIC -DANDROID -I../ssl-stage$ssl_prefix/include" \
  --extra-ldflags="-L../ssl-stage$ssl_prefix/lib ${pages[*]}"
for feature in H264_MP4TOANNEXB_BSF HEVC_MP4TOANNEXB_BSF IJKLIVEHOOK_DEMUXER IJKLAS_DEMUXER HTTPS_PROTOCOL MJPEG_PARSER MPJPEG_DEMUXER RTSP_DEMUXER; do
  grep -Fxq "#define CONFIG_$feature 1" config_components.h
done
make -j"$jobs"
make DESTDIR="$out/stage" install
mv "$out/stage/usr/"* "$out/"
rmdir "$out/stage/usr" "$out/stage"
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
link=(-Wl,-Bsymbolic) system=(-lm -lz -ldl)
if [[ "$lane" != x86_64 ]]; then
  printf '{local: ff_tx_tab_*;};\n' > "$work/internal.map"
  link+=("-Wl,--version-script=$work/internal.map")
  system=(-landroid "${system[@]}")
fi
"$CC" -shared -Wl,--no-undefined,-soname,libijkffmpeg.so "${pages[@]}" "${link[@]}" \
  -o "$out/libijkffmpeg.so" -Wl,--whole-archive "${libs[@]}" -Wl,--no-whole-archive \
  -L"$ssl/lib" -L"$ssl/lib64" -lssl -lcrypto "${system[@]}"
llvm-strip --strip-unneeded "$out/libijkffmpeg.so"
# Compare the actual linked library, not just the flags passed to configure.
LC_ALL=C llvm-readelf -dW "$out/libijkffmpeg.so" > "$work/dynamic.txt"
awk '/\(FLAGS\)/ && /(^|[[:space:]])SYMBOLIC([[:space:]]|$)/ {found=1} END {exit !found}' "$work/dynamic.txt" ||
  { echo "libijkffmpeg.so is missing DF_SYMBOLIC" >&2; exit 1; }
LC_ALL=C strings "$out/libijkffmpeg.so" > "$work/strings.txt"
for entry in 'OPENSSLDIR: "/etc/ssl"' 'MODULESDIR: "/usr/lib/ossl-modules"' 'ENGINESDIR: "/usr/lib/engines-3"'; do
  grep -Fxq "$entry" "$work/strings.txt" ||
    { echo "Unexpected OpenSSL runtime directory: expected $entry" >&2; exit 1; }
done
if grep -E '^(OPENSSLDIR|MODULESDIR|ENGINESDIR):' "$work/strings.txt" | grep -q '/tmp/'; then
  echo "Host temporary path in OpenSSL runtime directories" >&2
  exit 1
fi
cp config.h config_components.h "$out/include/"
mkdir -p "$out/include/libffmpeg"
cp config.h "$out/include/libffmpeg/"
{
  echo "ffmpeg=$(git -C "$ff_src" rev-parse HEAD)"
  echo "openssl=$(git -C "$ssl_src" rev-parse HEAD)"
  echo "abi=$abi api=$api page=$page ndk=$ndk_rev"
  echo "ijk_source=$(git -C "$root" rev-parse HEAD)"
  echo "libyuv=$(git -C "$root/ijkmedia/ijkyuv" rev-parse HEAD)"
  echo "soundtouch=$(git -C "$root/ijkmedia/ijksoundtouch" rev-parse HEAD)"
  echo "soundtouch_patch_sha256=$(sha256sum "$root/patches/soundtouch/0001-signed-window-energy-delta.patch" | cut -d' ' -f1)"
  echo "ffmpeg_flags_sha256=$(sha256sum "$root/android/contrib/ffmpeg6/$lane.flags" | cut -d' ' -f1)"
  echo "openssl_options=no-shared no-module no-dso no-tests"
  echo "openssl_prefix=$ssl_prefix openssldir=$ssl_dir"
  echo "ffmpeg_link_flags=${pages[*]} -Wl,-Bsymbolic"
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
