#!/usr/bin/env bash
# Run this once from the project root, after `flutter create` has already
# generated android/, and after you've copied this repo's files on top.
#
# Pins a specific llama.cpp tag so the C++ bridge keeps compiling against a
# known API surface. Bump LLAMA_CPP_TAG yourself when you want to update --
# check https://github.com/ggml-org/llama.cpp/releases for current tags,
# and re-check llama_bridge.cpp against examples/simple-chat/simple-chat.cpp
# in the new tag before bumping, since function names occasionally change.
set -euo pipefail

LLAMA_CPP_TAG="${1:-b6300}"
DEST="android/app/src/main/cpp/llama.cpp"

if [ -d "$DEST" ]; then
  echo "llama.cpp already present at $DEST -- remove it first if you want to re-clone."
  exit 0
fi

git clone --depth 1 --branch "$LLAMA_CPP_TAG" \
  https://github.com/ggml-org/llama.cpp.git "$DEST"

echo "Cloned llama.cpp @ $LLAMA_CPP_TAG into $DEST"
