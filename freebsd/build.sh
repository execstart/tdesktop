#!/usr/bin/env bash
# One step of the build, in the order of the list at the end. Everything goes into $WORK,
# where sysroot.py has put "sysroot" and "deps" before the third step.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
: "${WORK:?the folder to work in}"
mkdir -p "$WORK"
cmake=/usr/bin/cmake # Ubuntu's, as GitHub's image has a newer one
local=$WORK/sysroot/usr/local
src=$WORK/tdesktop
pins=$src/Telegram/build/docker/centos_env/Dockerfile
export PATH="$WORK/bin:$PATH"

fail() { echo "::error::$*"; exit 1; }

# logged <name> <command...>: keeps the output in a file, and shows the errors when it fails.
# Reports the progress of ninja and the free space every five minutes.
logged() {
    local log=$WORK/$1.log next=$((SECONDS + 300)) begin=$SECONDS pid; shift
    "$@" > "$log" 2>&1 & pid=$!
    while sleep 2; kill -0 "$pid" 2>/dev/null; do
        if [ "$SECONDS" -ge "$next" ]; then
            next=$((SECONDS + 300))
            echo "$(((SECONDS - begin) / 60)) min: $(grep -aoE '^\[[0-9]+/[0-9]+\]' "$log" | tail -n 1)" \
                "$(df -h --output=avail "$WORK" | tail -n 1 | tr -d ' ') free," \
                "$(awk '/MemAvailable/ {printf "%.1f GB memory available", $2 / 1048576}' /proc/meminfo)"
        fi
    done
    if ! wait "$pid"; then
        tail -n 60 "$log" | cut -c1-600
        grep -aE 'error:|Error:|CMake Error|FAILED:|No space left|^error' -A2 "$log" | cut -c1-300 | head -n 200 || true
        { grep -aE 'error:|Error:|CMake Error|No space left|^error' "$log" || tail -n 3 "$log"; } \
            | cut -c1-400 | awk '!seen[$0]++' | head -n 8 | sed 's/^/::error::/'
        exit 1
    fi
    echo "$(basename "$log" .log): $(((SECONDS - begin) / 60)) min $(((SECONDS - begin) % 60)) s"
}

# The commit of a library that this Telegram is built with upstream.
pin() {
    local commit
    commit=$(awk -v url="https://github.com/$1.git" \
        '$0 == "git remote add origin " url {found = 1; next} found && /^git fetch / {print $NF; exit}' "$pins")
    [[ $commit =~ ^[0-9a-f]{40}$ ]] || fail "Telegram's Dockerfile no longer names a commit of $1"
    echo "$commit"
}

get() { # get <owner/name> <folder> [<only these folders>...]
    local commit; commit=$(pin "$1")
    git init -q "$2"
    git -C "$2" remote add origin "https://github.com/$1.git"
    [ $# -eq 2 ] || git -C "$2" sparse-checkout set --cone "${@:3}"
    git -C "$2" fetch -q --depth 1 --filter=blob:none origin "$commit"
    git -C "$2" checkout -q --detach FETCH_HEAD
    echo "$1 $commit"
}

source_() {
    : "${VERSION:?}" "${SOURCE_URL:?}" "${SOURCE_SHA256:?}"
    curl -sSfL --retry 5 -o "$WORK/source.tar.gz" "$SOURCE_URL"
    echo "$SOURCE_SHA256  $WORK/source.tar.gz" | sha256sum -c
    tar -xzf "$WORK/source.tar.gz" -C "$WORK"
    mv "$WORK/tdesktop-$VERSION-full" "$src"
    rm "$WORK/source.tar.gz"
    grep -qE "^AppVersionStrSmall +$VERSION$" "$src/Telegram/build/version" || fail "the source is not version $VERSION"
    grep -qE '^BetaChannel +0$' "$src/Telegram/build/version" || fail "$VERSION is a beta version"

    patch -d "$src" -p1 --no-backup-if-mismatch < "$here/tdesktop-freebsd.patch" \
        || fail "tdesktop-freebsd.patch doesn't fit Telegram $VERSION any more and needs an update"
    # FreeBSD's packages are used instead of these copies.
    local name
    for name in GSL QR TooManyCooks expected fcitx5-qt hime hunspell kcoreaddons kimageformats lz4 minizip range-v3 xxHash; do
        rm -rf "${src:?}/Telegram/ThirdParty/$name"
    done

    get desktop-app/tg_owt "$WORK/tg_owt"
    git -C "$WORK/tg_owt" submodule update -q --init --depth 1 src/third_party/libyuv src/third_party/sframe/src
    git -C "$WORK/tg_owt" apply "$here/tg_owt-freebsd.patch" \
        || fail "tg_owt-freebsd.patch doesn't fit the WebRTC of Telegram $VERSION any more and needs an update"

    local rust=$WORK/rust patches=$src/Telegram/ThirdParty/patches
    get dkaraush/tlottie "$rust/tlottie"
    get i582/wallet-engine "$rust/wallet-engine"
    get dkaraush/tinyasr "$rust/tinyasr" include src
    get dkaraush/tinylid "$rust/tinylid"
    get desktop-app/tmath "$rust/tmath"
    get desktop-app/tmarkdown "$rust/tmarkdown"
    git -C "$rust/wallet-engine" apply "$patches/wallet-engine.patch"
    mkdir -p "$rust/tdesktop_rust/src"
    cp "$patches"/tdesktop_rust/Cargo.* "$rust/tdesktop_rust/"
    printf 'pub use ::%s;\n' tlottie wallet_engine tinyasr tinylid tmath_c tmarkdown_c > "$rust/tdesktop_rust/src/lib.rs"
}

qt_version() { # of FreeBSD's package: the generators must come from the same version
    sed -nE 's/^  "qt6-base": .*version: "([0-9]+\.[0-9]+\.[0-9]+).*/\1/p' "$WORK/deps"
}

host_qt() {
    local version qt=$WORK/host-qt repo
    version=$(qt_version)
    [ -n "$version" ] || fail "no qt6-base in FreeBSD's package list"
    for repo in qtbase qtshadertools qtsvg; do
        mkdir -p "$WORK/qt/$repo"
        curl -sSfL --retry 5 "https://codeload.github.com/qt/$repo/tar.gz/refs/tags/v$version" | tar -xz -C "$WORK/qt/$repo" --strip 1
        local options=()
        if [ $repo = qtbase ]; then
            options=(-DQT_BUILD_EXAMPLES=OFF -DQT_BUILD_TESTS=OFF -DFEATURE_opengl=OFF -DINPUT_opengl=no -DFEATURE_xcb=OFF
                -DFEATURE_dbus=OFF -DFEATURE_sql=OFF -DFEATURE_widgets=OFF -DFEATURE_testlib=OFF -DFEATURE_printsupport=OFF
                -DFEATURE_vulkan=OFF -DFEATURE_icu=OFF)
        fi
        logged "configure-$repo" "$cmake" -S "$WORK/qt/$repo" -B "$WORK/qt/build-$repo" -GNinja -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_PREFIX_PATH="$qt" -DCMAKE_INSTALL_PREFIX="$qt" "${options[@]}"
        logged "$repo" ninja -C "$WORK/qt/build-$repo"
        logged "install-$repo" "$cmake" --install "$WORK/qt/build-$repo"
    done
    rm -rf "$WORK/qt"
}

host_tools() {
    logged configure-hosttools "$cmake" -S "$here/hosttools" -B "$WORK/build-hosttools" -GNinja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_PREFIX_PATH="$WORK/host-qt" -DTDESKTOP="$src"
    logged hosttools ninja -k 0 -C "$WORK/build-hosttools" codegen_lang codegen_style codegen_emoji zxcvbn_dictgen zxcvbn_translit cppgir

    # Qt's CMake files run these from the FreeBSD folder.
    local tool tools=$local/libexec/qt6
    for tool in moc rcc uic qtwaylandscanner cmake_automoc_parser qvkgen tracegen tracepointgen syncqt qlalr; do
        ln -sf "$WORK/host-qt/libexec/$tool" "$tools/$tool"
    done
    "$tools/moc" -v
}

rust() {
    local compiler out=target/x86_64-unknown-freebsd/release name
    mkdir -p "$WORK/bin"
    for compiler in clang clang++; do
        printf '#!/bin/sh\nexec %s-19 --target=x86_64-unknown-freebsd15.1 --sysroot=%s --ld-path=/usr/bin/ld.lld-19 "$@"\n' \
            "/usr/bin/$compiler" "$WORK/sysroot" > "$WORK/bin/fbsd-$compiler"
        chmod +x "$WORK/bin/fbsd-$compiler"
    done
    export CC_x86_64_unknown_freebsd=$WORK/bin/fbsd-clang CXX_x86_64_unknown_freebsd=$WORK/bin/fbsd-clang++
    export AR_x86_64_unknown_freebsd=/usr/bin/llvm-ar-19 CARGO_TARGET_X86_64_UNKNOWN_FREEBSD_LINKER=$WORK/bin/fbsd-clang

    cd "$WORK/rust/tdesktop_rust"
    logged rust cargo rustc --locked --lib --release --target x86_64-unknown-freebsd --crate-type staticlib --crate-type cdylib
    mkdir -p "$local/include"/{tlottie,wallet_engine,tinyasr,tinylid,tmath,tmarkdown}
    cp "$out/libtdesktop_rust.a" "$local/lib/"
    for name in tlottie tinyasr tinylid tmath tmarkdown; do cp "../$name/include/$name.h" "$local/include/$name/"; done
    cp -R ../tmath/replay/. "$local/include/tmath/"
    logged wallet-bindings cargo run --manifest-path ../wallet-engine/bindgen/cpp/bindgen/Cargo.toml --locked -- \
        --library --out-dir "$local/include/wallet_engine" "$PWD/$out/libtdesktop_rust.so"
    rm -rf target ../wallet-engine/bindgen/cpp/target
}

webrtc() {
    logged configure-webrtc "$cmake" -S "$WORK/tg_owt" -B "$WORK/build-webrtc" -GNinja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE="$here/toolchain.cmake" -DTG_OWT_PACKAGED_BUILD=ON -DCMAKE_INSTALL_PREFIX=/usr/local
    logged webrtc ninja -k 0 -C "$WORK/build-webrtc"
    DESTDIR=$WORK/sysroot logged install-webrtc "$cmake" --install "$WORK/build-webrtc"
    rm -rf "$WORK/build-webrtc"
}

telegram() {
    # Without an ID of its own, a build uses the one that FreeBSD's port publishes. That is for
    # trying the build only: the workflow does not release such a package.
    [ "${API_ID:+set}" = "${API_HASH:+set}" ] || fail "only one of the secrets TDESKTOP_API_ID and TDESKTOP_API_HASH is set"
    local id=${API_ID:-601761} hash=${API_HASH:-20a3432aab43f24bb4460fceac5ba38d}
    [[ $id =~ ^[0-9]+$ && $hash =~ ^[0-9a-f]{32}$ ]] || fail "TDESKTOP_API_ID must be a number and TDESKTOP_API_HASH 32 characters of 0-9 and a-f"
    unset API_ID API_HASH
    logged configure-telegram "$cmake" -S "$src" -B "$WORK/build-telegram" -GNinja -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE="$here/toolchain.cmake" -DCMAKE_INSTALL_PREFIX=/usr/local \
        -DTDESKTOP_API_ID="$id" -DTDESKTOP_API_HASH="$hash" -DQT_VERSION_MAJOR=6 -DLINUX=true \
        -DDESKTOP_APP_USE_PACKAGED=ON -DDESKTOP_APP_DISABLE_CRASH_REPORTS=ON -DDESKTOP_APP_DISABLE_QT_PLUGINS=ON \
        -DQSB_EXECUTABLE="$WORK/host-qt/bin/qsb" -DDESKTOP_APP_GIRSCANNER="$here/hosttools/g-ir-scanner"
    logged telegram ninja -k 30 -C "$WORK/build-telegram"
    du -sh "$WORK/build-telegram"
    DESTDIR=$WORK/stage logged install-telegram "$cmake" --install "$WORK/build-telegram" --strip
    rm -rf "$WORK/build-telegram"
}

case "${1:-}" in
    source) source_ ;;
    qt-version) qt_version; exit ;;
    host-qt) host_qt ;;
    host-tools) host_tools ;;
    rust) rust ;;
    webrtc) webrtc ;;
    telegram) telegram ;;
    *) echo "usage: build.sh source|qt-version|host-qt|host-tools|rust|webrtc|telegram" >&2; exit 2 ;;
esac
echo "$1: $((SECONDS / 60)) min, $(df -h --output=avail "$WORK" | tail -n 1 | tr -d ' ') free" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
