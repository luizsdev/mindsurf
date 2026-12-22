#!/bin/zsh
# Renders the product ad to build/ad/mindsurf.mp4. Needs ffmpeg, Python 3 and the recording build/ad/real.mov.
set -euo pipefail
cd "${0:A:h:h:h}"
mkdir -p build/ad
# The recording: up to the end of the question, then from the first stroke on.
if [[ ! -d build/ad/foot ]]; then
  mkdir -p build/ad/foot
  crop="crop=3024:1898:0:66,fps=60,scale=1950:-2:flags=lanczos"
  ffmpeg -loglevel error -ss 0.6 -t 4.9 -i build/ad/real.mov -vf "$crop" -q:v 2 build/ad/foot/a-%04d.jpg
  ffmpeg -loglevel error -ss 12.3 -t 10.6 -i build/ad/real.mov -vf "$crop" -q:v 2 build/ad/foot/b-%04d.jpg
fi
sdk="$(xcode-select -p)/SDKs/MacOSX26.sdk"
[[ -d "$sdk" ]] || sdk="$(xcrun --show-sdk-path)"
# DEBUG lets Porcelain read its pictures from the repository.
swiftc -O -DDEBUG -swift-version 5 -sdk "$sdk" -target arm64-apple-macosx14.0 -o build/ad/frames \
  Sources/Jarvis/UI/{SurfMark,Porcelain,MindsurfCloud,MindsurfMotion}.swift scripts/ad/{stub,paint,main}.swift
[[ -x build/ad/venv/bin/python ]] || { python3 -m venv build/ad/venv; build/ad/venv/bin/pip -q install numpy; }
build/ad/venv/bin/python scripts/ad/sound.py build/ad/sound.wav build/ad/lines/5-draw.wav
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
