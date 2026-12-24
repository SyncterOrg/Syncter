#!/usr/bin/env bash
# Rebuild the app screens and tutorial GIFs of the website.
#
# frontend/test/site_media_capture_test.dart draws the real app with sample
# data, so nothing personal can end up in a picture. Run this after a change to
# the app's look. Needs flutter, magick (ImageMagick) and ffmpeg.
set -euo pipefail

SITE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCREENS="${SITE_DIR}/public/screens"
TUTORIALS="${SITE_DIR}/public/tutorials"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT
mkdir -p "${SCREENS}" "${TUTORIALS}"

# The app shows local times. This zone makes it 09:53 now, whenever this runs.
minutes=$((10#$(date -u +%H) * 60 + 10#$(date -u +%M) - 593))
zone="$(printf 'SHOT%s%02d:%02d' "$([[ ${minutes} -lt 0 ]] && echo - || echo +)" \
  $((${minutes#-} / 60)) $((${minutes#-} % 60)))"

(cd "${SITE_DIR}/../frontend" && TZ="${zone}" flutter test \
  --dart-define=SITE_MEDIA_DIR="${WORK}" test/site_media_capture_test.dart)

screen() { # name width
  magick "${WORK}/screens/$1.png" -resize "$2" -quality 90 "${SCREENS}/$1.webp"
}

step() { # picture, screen, then x, y and width of the part to show, in app pixels
  magick "${WORK}/screens/desktop-$2-dark.png" \
    -crop "$(($5 * 2))x$(($5 * 2 * 196 / 358))+$(($3 * 2))+$(($4 * 2))" +repage \
    -resize '716x392!' -quality 90 "${SCREENS}/step-$1.webp"
}

tutorial() { # name
  local frames="${WORK}/frames/$1"
  ffmpeg -loglevel error -y -framerate 15 -i "${frames}/%04d.png" -filter_complex \
    '[0]split[a][b];[a]palettegen=max_colors=160:stats_mode=full[p];[b][p]paletteuse=dither=none:diff_mode=rectangle' \
    "${TUTORIALS}/$1.gif" </dev/null
  # Most browsers show this one; it is a quarter of the size of the GIF.
  SVT_LOG=1 ffmpeg -loglevel error -y -framerate 15 -i "${frames}/%04d.png" \
    -vf scale=out_color_matrix=bt709:out_range=tv,format=yuv420p \
    -colorspace bt709 -color_primaries bt709 -color_trc iec61966-2-1 \
    -c:v libsvtav1 -preset 4 -crf 28 -loop 0 "${TUTORIALS}/$1.avif" </dev/null
  # Shown instead of the GIF to people who ask for less motion.
  magick "$(ls "${frames}"/*.png | tail -1)" -quality 90 "${TUTORIALS}/$1.webp"
}

for theme in dark light; do
  screen "desktop-backup-${theme}" 1600 &
  screen "phone-running-${theme}" 640 &
done
wait

# The pictures beside the steps of the guides
step open-backup backup 0 50 700 &
step pick-place setup 0 44 760 &
step create create 0 60 1280 &
step tab-files files 0 44 760 &
step tab-backup backup 0 50 860 &
step tab-settings settings 0 44 860 &
step choose-backup backup 640 120 620 &
wait
step pick-version restore 846 150 430 &
step recover-into restore 90 150 720 &
step review restore 90 368 500 &
step versions versions 90 60 720 &
step compare compare 90 60 720 &
step pairs sync 90 60 720 &
step pair-form pair 90 60 720 &
step pair-mode pair 840 150 430 &
wait

for name in account-setup app-tour first-backup; do
  tutorial "${name}" &
done
wait
