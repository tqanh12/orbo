#!/bin/bash
# A drawn film for the tests, 46.6 s, with two sound and two subtitle tracks: test/film.sh out.mkv
set -e; T=$(mktemp -d)
for l in en de; do for i in $(seq 0 11); do printf '%d\n00:00:%02d,500 --> 00:00:%02d,000\n%s caption %d\n\n' $((i+1)) $((i*4)) $((i*4+3)) $l $i; done > "$T/$l.srt"; done
ffmpeg -hide_banner -loglevel error -y -f lavfi -i testsrc2=s=1280x720:r=24 -f lavfi -i sine=440 -f lavfi -i sine=880 -i "$T/en.srt" -i "$T/de.srt" -t 46.58 -map 0 -map 1 -map 2 -map 3 -map 4 -c:v libx264 -preset veryfast -pix_fmt yuv420p -g 48 -c:a aac -c:s srt \
  -metadata:s:a:0 language=eng -metadata:s:a:1 language=ger -metadata:s:a:1 title=Commentary -metadata:s:s:0 language=eng -metadata:s:s:1 language=ger "$1"
rm -r "$T"
