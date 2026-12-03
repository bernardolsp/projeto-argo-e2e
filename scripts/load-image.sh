#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
name=${1:-end-to-end-argo}
engine=${KIND_EXPERIMENTAL_PROVIDER:-docker}
image="localhost/end-to-end-argo-demo:${2:-${DEMO_IMAGE_TAG:-lab-v1}}"
"$engine" build -t "$image" app
archive=$(mktemp)
trap 'rm -f "$archive"' EXIT
"$engine" save -o "$archive" "$image"
kind load image-archive "$archive" --name "$name"
