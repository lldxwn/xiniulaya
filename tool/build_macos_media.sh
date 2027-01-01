#!/usr/bin/env bash
# Builds the minimal FFmpeg / FFprobe executables for the host macOS architecture.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build/macos-media"
MANIFEST="$ROOT/tool/media_sources.json"

[[ "$(uname -s)" == Darwin ]] || { echo 'macOS host required' >&2; exit 1; }
MACHINE="$(uname -m)"
case "$MACHINE" in
    arm64) FF_ARCH=aarch64 ;;
    x86_64) FF_ARCH=x86_64 ;;
    *) echo "Unsupported macOS architecture: $MACHINE" >&2; exit 2 ;;
esac
for command in jq make tar clang shasum; do
    command -v "$command" >/dev/null || { echo "Missing command: $command" >&2; exit 1; }
done

mkdir -p "$BUILD/sources"
for component in ffmpeg lame; do
    entry="$(jq -ce --arg name "$component" '[.components[] | select(.name == $name)] | if length == 1 then .[0] else error("Missing/duplicate source") end' "$MANIFEST")"
    archive="$ROOT/$(jq -r '.file' <<< "$entry")"
    digest="$(jq -r '.sha256' <<< "$entry")"
    version="$(jq -r '.version' <<< "$entry")"
    printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 --check --status
    destination="$BUILD/sources/$component-$version"
    rm -rf "$destination"
    mkdir -p "$destination"
    tar -xf "$archive" -C "$destination" --strip-components=1 --exclude='[Rr][Ee][Aa][Dd][Mm][Ee]*'
done

FFMPEG_SOURCE="$BUILD/sources/ffmpeg-$(jq -r '.components[] | select(.name == "ffmpeg") | .version' "$MANIFEST")"
LAME_SOURCE="$BUILD/sources/lame-$(jq -r '.components[] | select(.name == "lame") | .version' "$MANIFEST")"
WORK="$BUILD/$MACHINE"
rm -rf "$WORK"
mkdir -p "$WORK/lame" "$WORK/ffmpeg"
PREFIX="$WORK/prefix"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

export CC=clang
export CXX=clang++
export CFLAGS='-O2 -fPIC'
export PKG_CONFIG_LIBDIR=/nonexistent
export PKG_CONFIG_PATH=

(
    cd "$WORK/lame"
    "$LAME_SOURCE/configure" --prefix="$PREFIX" --disable-shared --enable-static \
        --with-pic --disable-frontend --disable-decoder --disable-nasm
    make -j"$JOBS"
    make install
)

(
    cd "$WORK/ffmpeg"
    # Mirrors MediaProcessor: audio transcode/remux/hash, cover decode and
    # null-output validation. Keep this list aligned with build_android_media.sh.
    "$FFMPEG_SOURCE/configure" --prefix="$PREFIX" --target-os=darwin --arch="$FF_ARCH" \
        --cc=clang --cxx=clang++ --disable-everything --disable-autodetect --disable-network \
        --enable-static --disable-shared --enable-pic --enable-libmp3lame --enable-zlib \
        --enable-ffmpeg --enable-ffprobe --enable-protocol=file,pipe \
        --enable-demuxer=aac,mp3,mov,flac,ogg,wav,ffmetadata,image2,image2pipe,image_png_pipe,image_jpeg_pipe \
        --enable-muxer=mp3,mov,mp4,ipod,flac,ogg,wav,null,hash \
        --enable-decoder=aac,alac,mp3,mp3float,flac,vorbis,opus,png,mjpeg \
        --enable-decoder=pcm_alaw,pcm_mulaw,pcm_s8,pcm_u8,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s24be,pcm_s32le,pcm_s32be,pcm_s64le,pcm_s64be,pcm_u16le,pcm_u16be,pcm_u24le,pcm_u24be,pcm_u32le,pcm_u32be,pcm_f16le,pcm_f24le,pcm_f32le,pcm_f32be,pcm_f64le,pcm_f64be \
        --enable-encoder=libmp3lame,aac,flac,pcm_s16le,wrapped_avframe,mjpeg \
        --enable-parser=aac,flac,mpegaudio,opus,vorbis,png,mjpeg \
        --enable-bsf=aac_adtstoasc --enable-filter=anull,aresample,aformat,format,scale \
        --disable-avdevice --disable-indevs --disable-outdevs --disable-ffplay --disable-doc --disable-debug \
        --disable-asm \
        --extra-cflags="-O2 -I$PREFIX/include" \
        --extra-ldflags="-L$PREFIX/lib" \
        --extra-libs='-lm'
    make -j"$JOBS" ffmpeg ffprobe
)

OUTPUT="$BUILD/tools/ffmpeg"
mkdir -p "$OUTPUT"
for tool_name in ffmpeg ffprobe; do
    cp "$WORK/ffmpeg/$tool_name" "$OUTPUT/$tool_name"
    chmod 755 "$OUTPUT/$tool_name"
    strip -x "$OUTPUT/$tool_name" 2>/dev/null || true
    file "$OUTPUT/$tool_name"
done
printf 'Built macOS %s media tools in %s\n' "$MACHINE" "$OUTPUT"
