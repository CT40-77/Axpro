#!/usr/bin/env bash
set -euo pipefail

source_dir="$(cd "$(dirname "$0")" && pwd)"
target_os="${GOOS:-linux}"
target_arch="${GOARCH:-$(go env GOARCH)}"

if [[ "$target_os" != "linux" ]]; then
    echo "BTUN server requires Linux (TUN and PAM)" >&2
    exit 2
fi
if [[ "$target_arch" != "amd64" && "$target_arch" != "arm64" ]]; then
    echo "unsupported target architecture: $target_arch (supported: amd64, arm64)" >&2
    exit 2
fi
if ! command -v go >/dev/null 2>&1; then
    echo "Go 1.21+ is required" >&2
    exit 2
fi
if [[ ! -f /usr/include/security/pam_appl.h ]] && ! pkg-config --exists pam 2>/dev/null; then
    echo "PAM development headers are required. On Debian/Ubuntu: apt-get install build-essential libpam0g-dev" >&2
    exit 2
fi
if [[ "$(go env CGO_ENABLED)" != "1" ]]; then
    echo "CGO must be enabled to build PAM authentication" >&2
    exit 2
fi

output_dir="$source_dir/build"
mkdir -p "$output_dir"
cd "$source_dir"

CGO_ENABLED=1 GOOS="$target_os" GOARCH="$target_arch" \
    go build -trimpath -ldflags "-s -w -X main.version=1.0.0" \
    -o "$output_dir/btun-server-linux-$target_arch" ./cmd/btun-server

CGO_ENABLED=0 GOOS="$target_os" GOARCH="$target_arch" \
    go build -trimpath -ldflags "-s -w" \
    -o "$output_dir/bilola-server-linux-$target_arch" ./cmd/bilola-server

CGO_ENABLED=0 GOOS="$target_os" GOARCH="$target_arch" \
    go build -trimpath -ldflags "-s -w" \
    -o "$output_dir/bilola-xhttp-server-linux-$target_arch" ./cmd/xhttp-server

printf 'BTUN stack built for linux/%s in %s\n' "$target_arch" "$output_dir"
