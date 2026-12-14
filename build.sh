#!/usr/bin/env bash
set -euo pipefail

[[ "$(uname -sm)" == "Linux aarch64" && "$(getconf GNU_LIBC_VERSION)" == "glibc 2.34" && "$(node -p 'process.versions.modules')" == "137" ]] || { echo "Expected Linux ARM64, glibc 2.34 and Node ABI 137" >&2; exit 1; }
output="$(pwd)/uws_linux_arm64_137.node"
distribution=b1092c70692ddbcc87464a77da44848614f6342a
source_revision="$(curl -fsSL "https://raw.githubusercontent.com/uNetworking/uWebSockets.js/$distribution/source_commit")"
[[ "$source_revision" =~ ^[0-9a-f]{40}$ ]] || exit 1
build_dir="$(mktemp -d)"
trap 'rm -rf -- "$build_dir"' EXIT
cd "$build_dir"
git init --quiet
git fetch --quiet --depth=1 https://github.com/uNetworking/uWebSockets.js.git "$source_revision"
git checkout --quiet --detach FETCH_HEAD
git submodule update --init --depth=1 uWebSockets
git -C uWebSockets submodule update --init --recursive --depth=1 uSockets
curl -fsSLO https://nodejs.org/dist/v24.0.0/node-v24.0.0-headers.tar.gz
echo "4605ee37eef345568f43de8c1843f3f7a243865654c1e942c50584de6bd59bb5  node-v24.0.0-headers.tar.gz" | sha256sum --check
tar xf node-v24.0.0-headers.tar.gz
node_headers="$build_dir/node-v24.0.0/include/node"
curl -fsSL https://raw.githubusercontent.com/nodejs/node/v24.0.0/deps/v8/include/v8-fast-api-calls.h -o "$node_headers/v8-fast-api-calls.h"
echo "c6c8b22ebf8014ef5b1cb04bec2af7549754cede52b745474aae1762e060b842  $node_headers/v8-fast-api-calls.h" | sha256sum --check
sockets="$build_dir/uWebSockets/uSockets"
boringssl="$sockets/boringssl"
lsquic="$sockets/lsquic"
export CC=gcc14-gcc CXX=gcc14-g++
cmake_flags=(-DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCMAKE_BUILD_TYPE=Release)
cmake -S "$boringssl" -B boringssl-build "${cmake_flags[@]}" -DBUILD_TESTING=OFF
cmake --build boringssl-build --parallel "$(nproc)" --target ssl crypto
cmake -S "$lsquic" -B lsquic-build "${cmake_flags[@]}" -DBORINGSSL_DIR="$boringssl" -DBORINGSSL_LIB="$build_dir/boringssl-build" -DLSQUIC_BIN=OFF -DLSQUIC_TESTS=OFF
cmake --build lsquic-build --parallel "$(nproc)" --target lsquic
flags=(-DLIBUS_USE_LIBUV -DLIBUS_USE_QUIC -DLIBUS_USE_OPENSSL -pthread -O3 -fPIC -I "$boringssl/include" -I "$sockets/src" -I "$node_headers")
"$CC" "${flags[@]}" -I "$lsquic/include" -c "$sockets"/src/*.c "$sockets"/src/eventing/*.c "$sockets"/src/crypto/*.c
"$CXX" "${flags[@]}" -DUWS_WITH_PROXY -DUWS_REMOTE_ADDRESS_USERSPACE -std=c++20 -I uWebSockets/src -c src/addon.cpp "$sockets/src/crypto/sni_tree.cpp"
"$CXX" -pthread -shared -static-libstdc++ -static-libgcc -s ./*.o -Wl,--start-group boringssl-build/libssl.a boringssl-build/libcrypto.a lsquic-build/src/liblsquic/liblsquic.a -Wl,--end-group -o "$output"
node -e 'require(process.argv[1]).App().close()' "$output"
echo "Built and verified $output"
