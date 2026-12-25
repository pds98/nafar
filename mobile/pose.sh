#!/bin/sh
set -eu
mkdir -p build/web/pose/wasm
cd build/web/pose
base=https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@0.10.22-rc.20250304
for f in vision_bundle.mjs wasm/vision_wasm_internal.js wasm/vision_wasm_internal.wasm wasm/vision_wasm_nosimd_internal.js wasm/vision_wasm_nosimd_internal.wasm; do
  curl --retry 3 -fsSL "$base/$f" -o "$f"
done
curl --retry 3 -fsSL "https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_lite/float16/1/pose_landmarker_lite.task" -o pose.task
sha256sum -c ../../../pose.sha256
