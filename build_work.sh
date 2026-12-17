#!/bin/bash
set -euo pipefail

# Optional target selection: avx, avx512, or all (omit to use Makefile's OS default)
if [[ $# -eq 0 ]]; then
  make
  exit 0
fi

case "$1" in
  avx|avx512|all)
    make "$1"
    ;;
  -h|--help|help)
    make help
    ;;
  *)
    echo "Error: unknown target '$1'" >&2
    make help >&2
    exit 1
    ;;
esac
