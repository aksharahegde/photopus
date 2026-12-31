#!/bin/bash
# Downloads the depth model behind Auto focus (50 MB, Apache-2.0) from Apple's page on Hugging Face.
set -euo pipefail
cd "$(dirname "$0")/.."

model=DepthAnythingV2SmallF16.mlpackage
from=https://huggingface.co/apple/coreml-depth-anything-v2-small/resolve/cfef6f6f2a70783dedc0bfae40cecbc2052285d3/$model
[ ! -e "Photopus/Models/$model" ] || { echo "Already there: Photopus/Models/$model"; exit 0; }

folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT
for file in Manifest.json Data/com.apple.CoreML/model.mlmodel Data/com.apple.CoreML/weights/weight.bin; do
    curl --fail --location --silent --show-error --create-dirs --output "$folder/$model/$file" "$from/$file"
done
(cd "$folder/$model" && shasum -a 256 --check --quiet) <<'SUMS'
2883ae290c48fe916dc5ececac03a7d847fa277165a49ef5652fa1d2b9cb55f7  Manifest.json
44ac97a3efcfd52113183fb2862ff59cd0368e9ec2e30a90a54980dd11407042  Data/com.apple.CoreML/model.mlmodel
fa60d9b6a155734f59029ebb882fd54e549bfaee3539c1a9cbd2cbbab64a0fed  Data/com.apple.CoreML/weights/weight.bin
SUMS
mkdir -p Photopus/Models
mv "$folder/$model" Photopus/Models/
echo "Photopus/Models/$model"
