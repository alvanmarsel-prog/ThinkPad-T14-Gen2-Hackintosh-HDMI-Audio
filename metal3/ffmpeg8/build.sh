#!/bin/sh
set -eu
cd "$(dirname "$0")"
echo '05ee0b03119b45c0bdb4df654b96802e909e0a752f72e4fe3794f487229e5a41  ffmpeg-8.0.1.tar.xz' | shasum -a 256 -c -
t=$(mktemp -d "$PWD/build.XXXXXX")
tar xf ffmpeg-8.0.1.tar.xz -C "$t"
cd "$t/ffmpeg-8.0.1"
patch -p1 < ../../xegfx-8.patch
patch -p1 < ../../serie31.patch
./configure --disable-x86asm --disable-doc --disable-network --disable-ffplay --disable-everything --enable-ffmpeg --enable-ffprobe --enable-videotoolbox --enable-encoder=h264_videotoolbox,hevc_videotoolbox,wrapped_avframe,aac,rawvideo --enable-decoder=h264,hevc,av1,vp9,aac,wrapped_avframe,rawvideo --enable-hwaccel=h264_videotoolbox,hevc_videotoolbox,av1_videotoolbox,vp9_videotoolbox --enable-demuxer=h264,hevc,mov,rawvideo,ivf,matroska,obu,av1 --enable-parser=h264,hevc,aac,av1,vp9 --enable-muxer=mov,mp4,null,rawvideo,framemd5 --enable-protocol=file,pipe --enable-filter=scale,format,testsrc2,aresample,hwdownload,hwupload --enable-indev=lavfi --disable-debug
make -j6
