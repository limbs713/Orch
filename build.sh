#!/bin/zsh
set -eu
cd "${0:A:h}"
swiftc -j 4 "${sources[@]}" "$@"
