#!/bin/zsh
# Renders the product ad to build/ad/mindsurf.mp4 around a real recording, build/ad/talk.mov.
# Needs ffmpeg and Python 3.
set -euo pipefail
cd "${0:A:h:h:h}"
mkdir -p build/ad
# The parts used, in seconds of the recording: name, start, length, width in pixels. The same list is in main.swift.
clips=(a 2.85 2.10 1800  b 6.40 2.00 1800  c 11.20 1.15 1800  d 12.40 1.15 1800  e 16.20 2.00 1800  f 62.25 3.05 3024  g 79.75 3.35 3024)
if [[ ! -d build/ad/cuts ]]; then
  mkdir -p build/ad/cuts
  for name from long wide in $clips; do
    # Strangers' posts and an ad were on the page while clip b was spoken over it.
    soft=""; [[ $name == b ]] && soft="split[page][copy];[copy]crop=iw:ih-190:0:190,boxblur=34:3[soft];[page][soft]overlay=0:190,"
    ffmpeg -loglevel error -ss $from -t $long -i build/ad/talk.mov -an -filter_complex "crop=3024:1898:0:66,fps=60,${soft}scale=$wide:-2:flags=lanczos" -q:v 2 build/ad/cuts/$name-%04d.jpg &
  done
  wait
fi
sdk="$(xcode-select -p)/SDKs/MacOSX26.sdk"
[[ -d "$sdk" ]] || sdk="$(xcrun --show-sdk-path)"
# DEBUG lets Porcelain read its pictures from the repository.
swiftc -O -DDEBUG -swift-version 5 -sdk "$sdk" -target arm64-apple-macosx14.0 -o build/ad/frames \
  Sources/Jarvis/UI/{SurfMark,Porcelain,MindsurfCloud,MindsurfMotion}.swift scripts/ad/{stub,paint,main}.swift
[[ -x build/ad/venv/bin/python ]] || { python3 -m venv build/ad/venv; build/ad/venv/bin/pip -q install numpy; }
build/ad/venv/bin/python scripts/ad/sound.py build/ad/sound.wav
# Four parts at once, joined without encoding again.
jobs=()
for part in 0 1 2 3; do
  build/ad/frames --part $part 4 | ffmpeg -loglevel error -y -f rawvideo -pix_fmt bgra -s 1920x1080 -r 60 -i - \
    -vf "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p" -c:v libx264 -preset medium -crf 17 -threads 3 \
    -colorspace bt709 -color_primaries bt709 -color_trc bt709 build/ad/part$part.mp4 &
  jobs+=($!)
done
for job in $jobs; do wait $job; done
printf "file 'part%d.mp4'\n" 0 1 2 3 > build/ad/parts.txt
ffmpeg -loglevel error -y -f concat -i build/ad/parts.txt -i build/ad/sound.wav -c:v copy -c:a aac -b:a 192k -movflags +faststart build/ad/mindsurf.mp4
rm build/ad/part[0-3].mp4 build/ad/parts.txt
echo "build/ad/mindsurf.mp4"
