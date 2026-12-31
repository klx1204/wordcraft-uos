#!/usr/bin/env bash
# Runs inside debian:10 as root, called by uos20/ci-build.sh.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# Debian 10 (buster) is archived; its glibc 2.28 matches UOS 20.
cat > /etc/apt/sources.list <<'SOURCES'
deb http://archive.debian.org/debian buster main
deb http://archive.debian.org/debian-security buster/updates main
SOURCES
apt-get -o Acquire::Check-Valid-Until=false update
apt-get install -y --no-install-recommends \
    binutils ca-certificates curl file g++ gcc git gzip libfontconfig1-dev \
    libfreetype6-dev libgtk-3-dev libwayland-dev libx11-dev libx11-xcb-dev \
    libxcb1-dev libxcursor-dev libxi-dev libxkbcommon-dev libxkbcommon-x11-dev \
    libxrandr-dev libvulkan-dev make patch pkg-config tar xz-utils \
    libegl1 libgtk-3-0 libvulkan1 libwayland-client0 libx11-6 libxkbcommon0 \
    libxkbcommon-x11-0 libxcursor1 libxi6 libxrandr2

# Rust 1.101.0, the stable toolchain that built the lockfile (Cargo.toml MSRV is 1.95).
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs |
    sh -s -- -y --profile minimal --default-toolchain none
export PATH="/root/.cargo/bin:$PATH"
rustup toolchain install 1.101.0 --profile minimal
export RUSTUP_TOOLCHAIN=1.101.0

# nFPM 2.49.1, the version and hash the upstream Linux build uses.
curl -fsSL -o /tmp/nfpm.tar.gz \
    https://github.com/goreleaser/nfpm/releases/download/v2.49.1/nfpm_2.49.1_Linux_arm64.tar.gz
echo "c28f963b7fca909f4cd26d2b3b0103bd091dcf528850e82bda9beb6ffd610a6d  /tmp/nfpm.tar.gz" |
    sha256sum -c -
tar -xzf /tmp/nfpm.tar.gz -C /usr/local/bin nfpm

: "${TAG:?set TAG to an upstream tag, for example v0.22.0}"
case "$TAG" in
    v[0-9]*.[0-9]*.[0-9]*) ;;
    *) echo "invalid TAG '$TAG'" >&2; exit 1 ;;
esac
version="${TAG#v}+${UOS_REV:-uos20.1}"

cd /work
# Keep /work/out host-owned so ci-build.sh can write SHA256SUMS there after the container exits.
rm -rf src target
mkdir -p out
git clone --depth 1 --branch "$TAG" https://github.com/storytold/wordcraft.git src
cd src

# UOS 20 patches: Debian 10 dependency names, our postinstall, Mali GL-only Wayland rendering
# and DDE system scaling (KWin 5.27 reports scale 1.0).
git apply /work/uos20/nfpm-uos20.patch
git apply /work/uos20/wordcraft-uos20.patch
cp /work/uos20/wordcraft-postinstall.sh packaging/linux/postinst.sh
chmod 755 packaging/linux/postinst.sh

# wgpu-hal 30.0.1: libmali reports EGL 1.4 with tier-1 configs and needs
# eglGetPlatformDisplayEXT; unpack the crate and patch it as a path dependency.
cargo fetch --locked
crate=$(find /root/.cargo/registry/cache -name 'wgpu-hal-30.0.1.crate' | head -n 1)
[ -n "$crate" ]
mkdir -p third_party/wgpu-hal
tar -xzf "$crate" -C third_party/wgpu-hal --strip-components=1
patch -p1 -d third_party/wgpu-hal < /work/uos20/wgpu-hal-30.0.1.patch
sed -i '/^\[patch\.crates-io\]$/a wgpu-hal = { path = "third_party/wgpu-hal" }' Cargo.toml
# package.sh builds with --locked; refresh Cargo.lock for the path override first.
cargo metadata --format-version 1 > /dev/null

export WORDCRAFT_VERSION="$version"
export WORDCRAFT_BUILD_CHANNEL=stable
export CARGO_TARGET_DIR=/work/target
export DIST=/work/out
bash packaging/linux/package.sh --formats deb

# The newest glibc symbol the binaries need must be no newer than UOS 20's 2.28.
for bin in /work/target/release/wordcraft /work/target/release/wordcraft-cli; do
    need=$(objdump -T "$bin" | grep -o 'GLIBC_[0-9][0-9.]*' | sort -uV | tail -n 1)
    echo "$(basename "$bin") needs ${need:-none}"
    [ -n "$need" ]
    if [ "$(printf '%s\nGLIBC_2.28\n' "$need" | sort -V | tail -n 1)" != GLIBC_2.28 ]; then
        echo "GLIBC baseline is newer than 2.28: $need" >&2
        exit 1
    fi
done

deb="/work/out/wordcraft-${version}-linux-aarch64.deb"
[ -f "$deb" ]
# The package must install and answer --version on Debian 10 (same glibc/libgcc as UOS 20).
dpkg -i "$deb"
wordcraft-cli --version
wordcraft --version
chmod -R a+rX /work/out
