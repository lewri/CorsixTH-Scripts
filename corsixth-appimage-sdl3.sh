#!/bin/bash
## This runs suitably on LXC Ubuntu 24.04. Not currently tested on any other format/distro
## NOTE: Not suitable for use on Corsix-TH versions prior to v0.71.0 (or pre PR3436)!

set -euo pipefail

# Initialise
echo ":: CorsixTH AppImage Builder ::"
echo " "

echo "Would you like to specify a fork of CorsixTH?"
echo "e.g. lewri to use the fork lewri/CorsixTH; or leave blank to use the upstream."
read -r fork || true

echo "Would you like to specify a branch or tag? (must be at least 0.71.0 or newer)"
echo "e.g. v0.71.0, or leave blank to create an appimage from master"
read -r ver || true

# If $fork is unset or empty, default it to 'CorsixTH'
fork="${fork:-CorsixTH}"
repo_url="https://github.com/$fork/CorsixTH.git"

# Let's make sure we know where we are first
cd / || exit 1

# Check the branch at the fork exists first, so we can exit early if so.
apt-get update && apt-get install -y git

# If $ver is unset or empty, default it to 'master'
ver="${ver:-master}"
# Check the branch specified exists
if ! git ls-remote --exit-code --heads "$repo_url" "$ver" &>/dev/null && ! git ls-remote --exit-code --tags "$repo_url" "$ver" &>/dev/null; then
  echo "Error: '$ver' is neither a branch nor a tag in $repo_url. Exiting..."
  exit 1
fi

# Install packages
apt-get install -y \
    build-essential cmake doxygen ffmpeg graphviz libavfilter-dev libavformat-dev \
    libavutil-dev libavcodec-dev libavdevice-dev libcurl4-openssl-dev libfreetype-dev libflac++-dev \
    libfluidsynth-dev liblua5.4-dev lua5.4 libmikmod-dev libmpg123-dev libogg-dev \
    libswresample-dev libswscale-dev libvorbis-dev lua-filesystem luarocks libwhereami-dev \
    librtmidi-dev libjack-jackd2-0 zlib1g libzstd-dev wget pkg-config \
    libasound2-dev libpulse-dev libx11-dev libxext-dev libxrandr-dev libxcursor-dev \
    libxfixes-dev libxi-dev libxss-dev libxtst-dev libxkbcommon-dev libwayland-dev \

    libegl1-mesa-dev libgl1-mesa-dev libudev-dev libdbus-1-dev

# Build and install SDL3 (latest release)
# Important! CorsixTH's currently fetches SDL3_Mixer uses 3.2.4 which
# may become incompatible with newer SDL3 releases.
sdl_repo="https://github.com/libsdl-org/SDL.git"
sdl_version=$(git ls-remote --tags --refs "$sdl_repo" 'release-3.*' |
    awk '{print $2}' |
    sed 's|refs/tags/||' |
    grep -E '^release-3\.[0-9]+\.[0-9]+$' |
    sort -V |
    tail -n 1)

echo "Building SDL3 $sdl_version..."
git clone "$sdl_repo" --branch "$sdl_version" --depth 1 SDL3
cmake -S SDL3 -B SDL3/build \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr/local \
    -DSDL_TESTS=OFF \
    -DSDL_EXAMPLES=OFF
cmake --build SDL3/build --parallel "$(nproc)"
cmake --install SDL3/build
ldconfig

## Clone repo
# Clone with specified version set with $ver
if [ -n "$ver" ]; then
    echo "Cloning $ver..."
    git clone "$repo_url" --branch "$ver"
else
# Clone from master if no version set
    echo "Cloning from master..."
    ver="master"
    git clone "$repo_url" --branch "$ver"
fi

# Go to project
cd CorsixTH || exit 1

# Compile
# CorsixTH only added workaround for ffmpeg < 7 on 2026123,
# if running a build before that use -DCMAKE_CXX_FLAGS=-fpermissive
# There is also a fluidsynth bug in 24.04 that causes build to fail with cmake find
fluidsynth_args=()
if [ "$(. /etc/os-release; printf %s "$VERSION_ID")" = "24.04" ]; then
  fluidsynth_args=(-DCMAKE_DISABLE_FIND_PACKAGE_FluidSynth=TRUE)
fi
mkdir build
cd build || exit 1
cmake \
    -DCMAKE_INSTALL_PREFIX=../AppDir/usr \
    -DCMAKE_BUILD_TYPE=Release \
    -DSEARCH_LOCAL_DATADIRS=ON \
    -DUSE_SOURCE_DATADIRS=OFF \
    -DLUA_INCLUDE_DIR='/usr/include/lua5.4' \
    -DLUA_LIBRARY='/usr/lib/x86_64-linux-gnu/liblua5.4.so' \
    -DCMAKE_INSTALL_RPATH='\$ORIGIN/../lib' \
    "${fluidsynth_args[@]}" \
    -DFETCH_UNICODE_FONT=ON \
    -DFETCH_SDL_MIXER=ON \
    ..
make -j"$(nproc)"
make install

# Get linuxdeploy
wget https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-x86_64.AppImage
chmod +x linuxdeploy-x86_64.AppImage

# Copy some deps over manually
luarocks install lpeg --lua-version 5.4
cp  /usr/lib/x86_64-linux-gnu/lua/5.4/lfs.so \
    /usr/local/lib/lua/5.4/lpeg.so \
../AppDir/usr/share/corsix-th/
wget https://github.com/Jacalz/fluid-soundfont/raw/master/SF3/FluidR3.sf3 -P ../AppDir/usr/share/corsix-th

# Make SDL3_mixer discoverable by linuxdeploy
mixer_lib=$(find . -name 'libSDL3_mixer.so.0' -print -quit)
export LD_LIBRARY_PATH="$(dirname "$mixer_lib"):${LD_LIBRARY_PATH:-}"

# Make .appimage
./linuxdeploy-x86_64.AppImage \
    --appdir ../AppDir \
    --output appimage \
    --desktop-file ../AppDir/usr/share/applications/com.corsixth.corsixth.desktop \
    --icon-file ../AppDir/usr/share/icons/hicolor/scalable/apps/corsix-th.svg \
    --library=/usr/lib/x86_64-linux-gnu/libjack.so.0 \
    --library=/usr/local/lib/libSDL3.so.0

# Rename
if [ -n "$ver" ]
then
  echo "Renaming the AppImage to the version requested."
  mv CorsixTH-x86_64.AppImage CorsixTH-"$ver"-x86_64.AppImage
fi
