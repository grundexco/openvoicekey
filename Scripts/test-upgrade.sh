#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
prior=6920e4dfea83162131d0065d9a913aea76534de9
weights=.build/smoke/Models/ggml-base.en.bin
if ! git cat-file -e "$prior^{commit}" || [[ ! -f "$weights" ]]; then
  echo "SKIP · need public 0.4.0 commit and isolated Base English fixture"
  exit 77
fi
dir="$(mktemp -d "$PWD/.build/upgrade.XXXXXX")"
mkdir -p "$dir/legacy" "$dir/profile/Models"
git archive "$prior" Sources/Core Resources/models.json | tar -xf - -C "$dir/legacy"
cp -c "$weights" "$dir/profile/Models/"
swiftc -swift-version 5 -parse-as-library "$dir"/legacy/Sources/Core/*.swift Tests/UpgradeFixture.swift -o "$dir/old"
swiftc -swift-version 5 -parse-as-library -D CANDIDATE Sources/Core/*.swift Tests/UpgradeFixture.swift -o "$dir/new"
(cd "$dir/legacy" && "$dir/old" seed "$dir/profile")
printf '{' > "$dir/profile/settings.json.partial"
printf 'partial' > "$dir/profile/Models/download.partial"
"$dir/new" upgrade "$dir/profile"
(cd "$dir/legacy" && "$dir/old" rollback "$dir/profile")
"$dir/new" relaunch "$dir/profile"
