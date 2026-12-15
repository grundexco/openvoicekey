# Shared build and archive inventory. Explicit names keep design experiments
# and stale files out of the app, including on an incremental rebuild.
sound_files=(Resources/Sounds/CREDITS.md)
for pack in Luma Undertow Kite Honey Viola Vesper Aurora Parallax Prism Arc Daybreak Glass Ceramic; do
  case "$pack" in
    Glass|Ceramic) ext=wav ;;
    *) ext=flac ;;
  esac
  for cue in Start Stop Processing Done Error Cancel; do
    sound_files+=("Resources/Sounds/$pack-$cue.$ext")
  done
done

verify_sounds() {
  local contents="$1" asset
  [[ "$(find "$contents/Resources/Sounds" -type f | wc -l)" -eq 79 ]] || {
    echo "Unexpected sound inventory" >&2
    return 1
  }
  for asset in "${sound_files[@]}"; do
    cmp "$asset" "$contents/$asset"
  done
}
