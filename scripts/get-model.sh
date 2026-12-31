#!/bin/bash
# Downloads the two models (both Apache-2.0) from Apple's pages on Hugging Face:
# depth, behind Auto focus (50 MB), and areas, behind Sky and Water (43 MB).
set -euo pipefail
cd "$(dirname "$0")/.."

folder=$(mktemp -d)
trap 'rm -rf "$folder"' EXIT

# Repository and version, then the model. The checksums come from standard input.
get() {
    local from=https://huggingface.co/apple/$1 model=$2 file
    [ ! -e "Photopus/Models/$model" ] || { echo "Already there: Photopus/Models/$model"; return; }
    for file in Manifest.json Data/com.apple.CoreML/model.mlmodel Data/com.apple.CoreML/weights/weight.bin; do
        curl --fail --location --silent --show-error --create-dirs --output "$folder/$model/$file" "$from/$model/$file"
    done
    (cd "$folder/$model" && shasum -a 256 --check --quiet)
    mkdir -p Photopus/Models
    mv "$folder/$model" Photopus/Models/
    echo "Photopus/Models/$model"
}

get coreml-depth-anything-v2-small/resolve/cfef6f6f2a70783dedc0bfae40cecbc2052285d3 DepthAnythingV2SmallF16.mlpackage <<'SUMS'
2883ae290c48fe916dc5ececac03a7d847fa277165a49ef5652fa1d2b9cb55f7  Manifest.json
44ac97a3efcfd52113183fb2862ff59cd0368e9ec2e30a90a54980dd11407042  Data/com.apple.CoreML/model.mlmodel
fa60d9b6a155734f59029ebb882fd54e549bfaee3539c1a9cbd2cbbab64a0fed  Data/com.apple.CoreML/weights/weight.bin
SUMS
get coreml-detr-semantic-segmentation/resolve/7c771f8867a479d1441ac5fb0a8de31feea76bb6 DETRResnet50SemanticSegmentationF16P8.mlpackage <<'SUMS'
e7154240ddfd55b776642ae4f6b47d42bf8ad1b9425d97151d4d7b7875d0bf95  Manifest.json
3d3666837fe990d3948308e417949864b5c2ab0dd9f21091c755c8effa005c40  Data/com.apple.CoreML/model.mlmodel
8e0a22ecc1921f81611864434714ae1989f3e992ec04994ed22a8ead6deccce7  Data/com.apple.CoreML/weights/weight.bin
SUMS
