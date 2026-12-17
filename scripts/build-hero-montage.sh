#!/usr/bin/env bash
# Renders the home page hero montage: beat-cut wallpapers that melt into the
# brand rainbow. The last frame is the same gradient the hero settles on in CSS.
#
#   FFMPEG=/Applications/kdenlive.app/Contents/MacOS/ffmpeg scripts/build-hero-montage.sh
#
# Needs ffmpeg (with libx264) and Crystal on PATH.

set -euo pipefail

FFMPEG=${FFMPEG:-ffmpeg}
CRYSTAL=${CRYSTAL:-crystal}
WALLPAPERS=${WALLPAPERS:-"$HOME/OneDrive/Pictures/Wallpapers"}
OUT=${OUT:-"$(cd "$(dirname "$0")/.." && pwd)/public/hero"}

PICKS=(
	"Cities & Landmarks/consuegra-windmills-castle.jpg"
	"Cities & Landmarks/amsterdam-spiegelgracht-holiday-lights.jpg"
	"Forests, Fields & Deserts/shenandoah-autumn-forest-trail.jpg"
	"Cities & Landmarks/nobel-peace-center-oslo-ceiling.jpg"
	"Forests, Fields & Deserts/saranac-lake-adirondacks-autumn.jpg"
	"Space & Night Sky/lagoon-nebula-hubble.jpg"
	"Forests, Fields & Deserts/yellowstone-grand-prismatic-spring.jpg"
	"Coasts & Islands/es-vedra-pink-sunset.jpg"
	"Forests, Fields & Deserts/valensole-lavender-fields-sunset.jpg"
	"Cities & Landmarks/vernazza-cinque-terre-blue-hour.jpg"
	"Coasts & Islands/aerial-fishing-boats-turquoise-water.jpg"
	"Coasts & Islands/kalalau-beach-na-pali-kauai.jpg"
	"Cities & Landmarks/bath-circus-aerial-ring-street.jpg"
	"Cities & Landmarks/houten-rainbow-houses-reflection.jpg"
)

W=1200
H=800
FPS=30
BEAT=16
FINALE=20
PUSH=0.05
BANDS=12
RAINBOW=(fdb913 f36f21 c9234a 645faa 0089cf 0db14b)

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/picks" "$WORK/frames" "$WORK/melt" "$OUT"

ff() { "$FFMPEG" -nostdin -hide_banner -loglevel error -y "$@"; }

for i in "${!PICKS[@]}"; do
	cp "$WALLPAPERS/${PICKS[$i]}" "$WORK/picks/$(printf %02d $((i + 1))).jpg"
done
"$CRYSTAL" --height $((H * 110 / 100)) --sharpen 0.3 -f jpg -q 92 -o "$WORK/sized/" "$WORK/picks" >/dev/null

STOPS=""
for hex in "${RAINBOW[@]}"; do
	STOPS+="$((16#${hex:0:2})) $((16#${hex:2:2})) $((16#${hex:4:2})) "
done

# A one-pixel-tall strip of the CSS `linear-gradient(to right, ...)`, sampled
# the way the browser does: evenly spaced stops, straight sRGB interpolation.
write_strip() {
	local file=$1 count=$2
	printf 'P6\n%d 1\n255\n' "$count" >"$file"
	LC_ALL=C awk -v n="$count" -v stops="$STOPS" 'BEGIN {
		k = split(stops, s, " ") / 3
		for (x = 0; x < n; x++) {
			f = (x + 0.5) / n * (k - 1); i = int(f); if (i > k - 2) i = k - 2; t = f - i
			for (c = 1; c <= 3; c++) {
				a = s[i * 3 + c]; b = s[(i + 1) * 3 + c]
				printf "%c", int(a + (b - a) * t + 0.5)
			}
		}
	}' >>"$file"
}

frame=0
for i in "${!PICKS[@]}"; do
	n=$(printf %02d $((i + 1)))
	length=$BEAT
	((i == ${#PICKS[@]} - 1)) && length=$FINALE

	# Zoompan rounds its crop to whole input pixels, so it works on a 4x copy
	# to keep the push-in from shimmering.
	ff -i "$WORK/sized/${n}_upscaled.jpg" \
		-vf "crop=ih*3/2:ih,scale=$((W * 4)):$((H * 4)):flags=lanczos,zoompan=z='1+$PUSH*on/($length-1)':d=$length:x='iw/2-iw/zoom/2':y='ih/2-ih/zoom/2':s=${W}x${H}:fps=$FPS" \
		-start_number $frame "$WORK/frames/%05d.png"
	frame=$((frame + length))
done
last=$(printf "$WORK/frames/%05d.png" $((frame - 1)))

GRAIN=$((W / 48))
WIDE=$((W / BANDS))
write_strip "$WORK/melt/gradient.ppm" $W
write_strip "$WORK/melt/bands.ppm" $BANDS

# The row of houses and their reflection, not the sky, gives the melt its colours.
HOUSES="crop=iw:ih*0.24:0:ih*0.42,eq=saturation=1.6"
ff -i "$last" -vf "$HOUSES,scale=$W:$H:flags=bicubic" "$WORK/melt/1-streaks.png"
ff -i "$last" -vf "$HOUSES,scale=$W:1:flags=area,scale=$W:$H:flags=neighbor" "$WORK/melt/2-smear.png"
ff -i "$last" -vf "$HOUSES,scale=48:1:flags=area,scale=$W:$H:flags=neighbor" "$WORK/melt/3-grain.png"
ff -i "$last" -vf "$HOUSES,scale=$BANDS:1:flags=area,scale=$W:$H:flags=neighbor" "$WORK/melt/4-bands.png"
ff -i "$WORK/melt/bands.ppm" -vf "scale=$W:$H:flags=neighbor" "$WORK/melt/5-rainbow-bands.png"
ff -i "$WORK/melt/gradient.ppm" -vf "scale=$W:$H:flags=neighbor" "$WORK/melt/6-rainbow.png"

# xfade's P runs from 1 down to 0, so register 0 holds how far in we are. The
# registers are shared between threads, hence the single-threaded graph below.
DRIP="st(0,1-P);st(1,mod(abs(sin(floor(X/$GRAIN)*12.9898)*43758.5453),1));st(2,clip((H*(ld(0)*1.6-ld(1)*0.6)-Y)/40,0,1));A*(1-ld(2))+B*ld(2)"
STAGGER="st(0,1-P);st(1,clip(ld(0)*2-floor(X/$WIDE)/($BANDS-1),0,1));st(1,ld(1)*ld(1)*(3-2*ld(1)));A*(1-ld(1))+B*ld(1)"

# Each stage: still, frames it holds, frames of the transition into the next.
STILLS=("$last" 1-streaks 2-smear 3-grain 4-bands 5-rainbow-bands 6-rainbow)
HOLDS=(0 0 3 0 4 4 9)
INTO=(15 9 6 6 15 12)
EXPRS=("custom:expr=$DRIP" fade fade fade "custom:expr=$STAGGER" fade)

inputs=()
graph=""
offset=0
prev="0:v"
for s in "${!STILLS[@]}"; do
	still=${STILLS[$s]}
	[[ $still == /* ]] || still="$WORK/melt/$still.png"
	before=0
	((s > 0)) && before=${INTO[$((s - 1))]}
	after=${INTO[$s]:-0}
	inputs+=(-loop 1 -framerate $FPS -t "$(awk -v f=$((before + HOLDS[s] + after)) -v r=$FPS 'BEGIN { print f / r }')" -i "$still")
	if ((s > 0)); then
		kind=${EXPRS[$((s - 1))]}
		offset=$((offset + HOLDS[s - 1]))
		[[ $kind == custom:* ]] && transition="transition=custom:expr='${kind#custom:expr=}'" || transition="transition=$kind"
		graph+="[$prev][$s:v]xfade=$transition:duration=$(awk -v f=$before -v r=$FPS 'BEGIN { print f / r }'):offset=$(awk -v f=$offset -v r=$FPS 'BEGIN { print f / r }')[m$s];"
		prev="m$s"
		offset=$((offset + before))
	fi
done
ff "${inputs[@]}" -filter_complex_threads 1 -filter_complex "${graph%;}" -map "[$prev]" -pix_fmt rgb24 -start_number $frame "$WORK/frames/%05d.png"

TAGS=(-colorspace bt709 -color_primaries bt709 -color_trc bt709 -color_range tv)
TO_YUV="scale=out_color_matrix=bt709:out_range=tv,format=yuv420p"

ff -framerate $FPS -i "$WORK/frames/%05d.png" -vf "$TO_YUV" "${TAGS[@]}" \
	-c:v libx264 -preset slow -crf 32 -profile:v high -movflags +faststart -an "$OUT/montage.mp4"
ff -i "$WORK/frames/00000.png" -q:v 5 "$OUT/montage-poster.jpg"

echo "Wrote $(ls "$WORK/frames" | wc -l | tr -d ' ') frames to $OUT"
