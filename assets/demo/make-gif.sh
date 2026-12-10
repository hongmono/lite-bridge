#!/usr/bin/env bash
# Turns a Mac screen recording and a phone screen recording into one side-by-side demo GIF.
# Masks are solid boxes drawn on the source pixels before scaling, so nothing under them survives.
#
#   assets/demo/make-gif.sh --mac mac.mov --phone phone.mp4 --out assets/demo-otp.gif \
#     [--mac-start 3.2] [--phone-start 1.0] [--duration 9] \
#     [--mask-mac x:y:w:h[:rrggbb]]... [--mask-phone x:y:w:h[:rrggbb]]... \
#     [--height 540] [--fps 12] [--max-seconds 10] [--max-mb 8]
#
# Either side may be left out for a single-screen GIF. Uses gifski when installed
# (brew install gifski), otherwise ffmpeg's palettegen/paletteuse.
set -euo pipefail

mac="" phone="" out="" mac_start=0 phone_start=0 duration=8 height=540 fps=12 max_seconds=10 max_mb=8
mac_masks=() phone_masks=()

die() { echo "make-gif: $*" >&2; exit 1; }

while (($#)); do
  case "$1" in
    --mac) mac=$2 ;;
    --phone) phone=$2 ;;
    --out) out=$2 ;;
    --mac-start) mac_start=$2 ;;
    --phone-start) phone_start=$2 ;;
    --duration) duration=$2 ;;
    --mask-mac) mac_masks+=("$2") ;;
    --mask-phone) phone_masks+=("$2") ;;
    --height) height=$2 ;;
    --fps) fps=$2 ;;
    --max-seconds) max_seconds=$2 ;;
    --max-mb) max_mb=$2 ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) die "unknown option $1" ;;
  esac
  shift 2
done

[[ -n $out ]] || die "--out is required"
[[ -n $mac || -n $phone ]] || die "give --mac, --phone, or both"
for f in "$mac" "$phone"; do [[ -z $f || -f $f ]] || die "no such file: $f"; done
command -v ffmpeg >/dev/null || die "ffmpeg is required (brew install ffmpeg)"
awk -v d="$duration" -v m="$max_seconds" 'BEGIN { exit !(d <= m) }' || die "--duration $duration is over --max-seconds $max_seconds"

# x:y:w:h[:rrggbb] -> drawbox filters, one per mask (black unless a color is given).
boxes() {
  local chain="" m x y w h color
  for m in "$@"; do
    IFS=: read -r x y w h color <<<"$m"
    [[ $x =~ ^[0-9]+$ && $y =~ ^[0-9]+$ && $w =~ ^[0-9]+$ && $h =~ ^[0-9]+$ ]] || die "mask must be x:y:w:h[:color] in source pixels, got $m"
    [[ -z $color || $color =~ ^[0-9A-Fa-f]{6}$ ]] || die "mask color must be 6 hex digits, got $color"
    chain+="drawbox=x=$x:y=$y:w=$w:h=$h:color=${color:+0x}${color:-black}:t=fill,"
  done
  printf %s "$chain"
}

inputs=() graph="" labels=() n=0
add_side() { # file start masks...
  local file=$1 start=$2; shift 2
  inputs+=(-ss "$start" -t "$duration" -i "$file")
  graph+="[$n:v]$(boxes "$@")fps=$fps,scale=-2:$height:flags=lanczos,setsar=1[v$n];"
  labels+=("[v$n]")
  n=$((n + 1))
}
[[ -n $mac ]] && add_side "$mac" "$mac_start" ${mac_masks[@]+"${mac_masks[@]}"}
[[ -n $phone ]] && add_side "$phone" "$phone_start" ${phone_masks[@]+"${phone_masks[@]}"}

if ((n == 2)); then
  # A light gutter between the two screens.
  graph+="${labels[0]}pad=iw+16:ih:0:0:color=white[l];[l]${labels[1]}hstack=inputs=2[out]"
else
  graph+="${labels[0]}null[out]"
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/litebridge-gif.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$(dirname "$out")"

if command -v gifski >/dev/null; then
  # PNG frames: every gifski build accepts them, video input depends on how it was built.
  ffmpeg -loglevel error -y "${inputs[@]}" -filter_complex "$graph" -map "[out]" "$work/f%05d.png"
  gifski --quiet --fps "$fps" --quality 80 -o "$out" "$work"/f*.png
else
  echo "make-gif: gifski not found, using ffmpeg palettes (brew install gifski for smaller files)" >&2
  ffmpeg -loglevel error -y "${inputs[@]}" -filter_complex "$graph;[out]split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" "$out"
fi

seconds=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$out")
bytes=$(wc -c <"$out" | tr -d ' ')
printf 'make-gif: %s  %.1f s  %.2f MB\n' "$out" "$seconds" "$(awk -v b="$bytes" 'BEGIN { print b / 1000000 }')"
awk -v b="$bytes" -v m="$max_mb" 'BEGIN { exit !(b < m * 1000000) }' \
  || die "$out is over $max_mb MB: lower --fps, --height or --duration"
