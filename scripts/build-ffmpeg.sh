#!/bin/zsh
# Builds a small, static, audio-only FFmpeg (LGPL) outside the project folder.
#   scripts/build-ffmpeg.sh [macos|iphoneos|iphonesimulator]
# It decodes every format locally, so playback never depends on what a browser or the server supports.
set -euo pipefail

VERSION="9.1"
SHA256="1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433"
CACHE="${VIEBTUNE_BUILD_CACHE:-$HOME/Library/Caches/viebTune-build}"
PLATFORM="${1:-macos}"
case "$PLATFORM" in
  macos) OUT="$CACHE/ffmpeg"; FLAGS="-mmacosx-version-min=26.0"; CROSS=(--cc=clang); export MACOSX_DEPLOYMENT_TARGET=26.0 ;;
  iphoneos) OUT="$CACHE/ffmpeg-$PLATFORM"; FLAGS="-miphoneos-version-min=26.0" ;;
  iphonesimulator) OUT="$CACHE/ffmpeg-$PLATFORM"; FLAGS="-mios-simulator-version-min=26.0" ;;
  *) echo "Unknown platform $PLATFORM"; exit 1 ;;
esac
if [[ "$PLATFORM" != macos ]]; then
  FLAGS="-arch arm64 -isysroot $(xcrun --sdk "$PLATFORM" --show-sdk-path) $FLAGS"
  CROSS=(--enable-cross-compile --target-os=darwin --cc="$(xcrun --sdk "$PLATFORM" -f clang)")
fi
STAMP="$OUT/.built-$VERSION-1"
[[ -f "$STAMP" ]] && exit 0

SRC="$CACHE/ffmpeg-src/$PLATFORM"
mkdir -p "$SRC"
cd "$CACHE/ffmpeg-src"
TARBALL="ffmpeg-$VERSION.tar.xz"
if ! echo "$SHA256  $TARBALL" | shasum -a 256 -c - >/dev/null 2>&1; then
  echo "› Downloading FFmpeg $VERSION"
  curl -fsSL -o "$TARBALL" "https://ffmpeg.org/releases/$TARBALL"
  echo "$SHA256  $TARBALL" | shasum -a 256 -c - >/dev/null || { echo "✗ FFmpeg checksum mismatch"; exit 1; }
fi
rm -rf "$SRC" "$OUT"
mkdir -p "$SRC"
tar xf "$TARBALL" -C "$SRC" --strip-components 1
cd "$SRC"

DEMUXERS=(aac ac3 aiff amr ape asf asf_o au avi caf concat dsf dts dtshd eac3 flac iff matroska mlp mov mp3 mpc mpc8 mpegts ogg oma rm sbc sox tak tta truehd voc w64 wav wsd wv xwma)
DECODERS=(aac aac_latm ac3 eac3 alac amrnb amrwb ape atrac1 atrac3 atrac3al atrac3p atrac3pal cook dca
  dsd_lsbf dsd_lsbf_planar dsd_msbf dsd_msbf_planar flac mace3 mace6 mlp mp1float mp2float mp3float mp3adufloat mp3on4float
  mpc7 mpc8 opus qdm2 ra_144 ra_288 ralf sbc shorten sipr tak truehd tta vorbis wavpack wmalossless wmapro wmav1 wmav2 wmavoice 'pcm_*' 'adpcm_*')
PARSERS=(aac aac_latm ac3 cook dca flac mlp mpegaudio opus sbc tak vorbis)

echo "› Building FFmpeg for $PLATFORM (audio decoders only)"
./configure --prefix="$OUT" "${CROSS[@]}" --arch=arm64 --extra-cflags="$FLAGS" --extra-ldflags="$FLAGS" \
  --disable-everything --disable-autodetect --disable-programs --disable-doc --disable-network \
  --disable-avdevice --disable-avfilter --disable-swscale --enable-static --disable-shared --enable-pic --disable-debug \
  --enable-demuxer="${(j:,:)DEMUXERS}" --enable-decoder="${(j:,:)DECODERS}" --enable-parser="${(j:,:)PARSERS}" \
  > "$CACHE/ffmpeg-configure-$PLATFORM.log" 2>&1 || { tail -20 "$CACHE/ffmpeg-configure-$PLATFORM.log"; exit 1; }
make -j"$(sysctl -n hw.ncpu)" install > "$CACHE/ffmpeg-make-$PLATFORM.log" 2>&1 || { tail -30 "$CACHE/ffmpeg-make-$PLATFORM.log"; exit 1; }
cd .. && rm -rf "$SRC"
touch "$STAMP"
echo "✓ FFmpeg $VERSION ($PLATFORM)"
