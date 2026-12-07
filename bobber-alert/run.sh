#!/usr/bin/env bash
# Builds bobber-alert (release) if needed, then runs it, passing all arguments through.
set -euo pipefail

cd "$(dirname "$0")"
BIN=".build/release/bobber-alert"

needs_build=0
if [[ ! -x "$BIN" ]]; then
    needs_build=1
elif [[ -n "$(find Package.swift Sources -newer "$BIN" -print -quit)" ]]; then
    needs_build=1
fi

if [[ $needs_build -eq 1 ]]; then
    echo "Building bobber-alert (release)…" >&2
    swift build -c release >&2
fi

exec "$BIN" "$@"
