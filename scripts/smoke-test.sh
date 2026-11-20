#!/usr/bin/env bash
# Check that a deployed server answers the requests Stack's installers make.
#
# Usage: scripts/smoke-test.sh URL
set -euo pipefail

base=$1
release='https://github\.com/commercialhaskell/stack/releases/download/v[0-9.]+/stack-[0-9.]+'

# Each probe: method, path, expected status, regex for the Location header.
probes=(
    "GET / 302 ^https://raw\.githubusercontent\.com/commercialhaskell/stack/stable/etc/scripts/get-stack\.sh$"
    "GET /stable/linux-x86_64.tar.gz?x=1 302 ^$release-linux-x86_64\.tar\.gz\?x=1$"
    "HEAD /stable/windows-x86_64.zip 302 ^$release-windows-x86_64\.zip$"
    "GET /upgrade/linux-x86_64-static.tar.gz 302 ^$release-linux-x86_64\.tar\.gz$"
    "GET /upgrade/osx-aarch64.tar.gz 302 ^$release-osx-aarch64\.tar\.gz$"
    "GET /nothing 404 ^$"
)

failures=0
for probe in "${probes[@]}"; do
    read -r method path status location <<<"$probe"
    flags=(-s -o /dev/null -w '%{http_code} %{redirect_url}')
    if [[ $method == HEAD ]]; then flags+=(-I); fi
    read -r got_status got_location <<<"$(curl "${flags[@]}" "$base$path")" || true
    if [[ $got_status == "$status" && ${got_location:-} =~ $location ]]; then
        echo "ok   $method $path -> $got_status ${got_location:-}"
    else
        echo "FAIL $method $path: want $status matching '$location', got '$got_status ${got_location:-}'"
        failures=$((failures + 1))
    fi
done
exit $((failures > 0))
