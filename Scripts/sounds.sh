# Shared build and archive inventory. Explicit names keep design experiments
# and stale files out of the app, including on an incremental rebuild.
sound_files=(Resources/Sounds/CREDITS.md)
for pack in Luma Viola Vesper Aurora Parallax Prism Arc Daybreak; do
  for cue in Start Stop Processing Done Error Cancel; do
    sound_files+=("Resources/Sounds/$pack-$cue.flac")
  done
done

verify_sounds() {
  local contents="$1" asset
  [[ "$(find "$contents/Resources/Sounds" -type f | wc -l)" -eq 49 ]] || {
    echo "Unexpected sound inventory" >&2
    return 1
  }
  for asset in "${sound_files[@]}"; do
    cmp "$asset" "$contents/$asset"
  done
}
