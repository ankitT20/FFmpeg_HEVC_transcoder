#!/usr/bin/env bash
# install.sh: installs the HEVC Transcoder for Linux into ~/.local (no sudo) and starts it.
#
#   curl -fsSL https://raw.githubusercontent.com/ankitT20/FFmpeg_HEVC_transcoder/main/linux/install.sh | bash
#
# What it does:
#   1. FFmpeg: uses an ffmpeg >= 9.1 with libx265, libsvtav1 and zscale if one is found; else downloads the static
#      FFmpeg 9.1 build of BtbN (linked from ffmpeg.org) into ~/.local/share/hevc-transcoder/ffmpeg (checksum checked).
#   2. The app: downloads hevc-transcoder + hevc-core.sh from the latest GitHub release (checksum checked) into ~/.local/bin.
#      Run from a git clone (bash linux/install.sh), it builds the app from that clone with cargo instead.
#   3. Starts hevc-transcoder (set HEVC_NO_START=1 to only install).
#
# Everything is in main(), called on the last line: with "curl | bash", bash reads the script from the pipe, and a
# half-downloaded script must not run.

set -euo pipefail

REPO="ankitT20/FFmpeg_HEVC_transcoder"
BIN_DIR="$HOME/.local/bin"
DATA_DIR="$HOME/.local/share/hevc-transcoder"
FFMPEG_DIR="$DATA_DIR/ffmpeg"
BTBN_URL="https://github.com/BtbN/FFmpeg-Builds/releases/download/latest"

say() { printf '%s\n' "hevc-transcoder install: $*"; }
fail() { printf '%s\n' "hevc-transcoder install: ERROR: $*" >&2; exit 1; }

# true if this ffmpeg is version 9.1 or newer and has what the app uses: libx265 (HEVC), libsvtav1 (AV1), zscale (HDR tone mapping)
ffmpeg_is_usable() {
    local ffmpeg="$1" version major minor encoders filters
    [ -x "$ffmpeg" ] || return 1
    # The outputs are read whole into variables: "ffmpeg | grep -q" would stop ffmpeg early (SIGPIPE) and fail under pipefail.
    # "ffmpeg version n9.1-..." (BtbN) or "ffmpeg version 9.1.1-..." (distributions); git builds ("N-12345-g...") are not trusted
    version=$("$ffmpeg" -hide_banner -version 2>/dev/null | sed -nE '1s/^ffmpeg version n?([0-9]+)\.([0-9]+).*/\1 \2/p') || return 1
    [ -n "$version" ] || return 1
    read -r major minor <<< "$version"
    [ "$major" -gt 9 ] || { [ "$major" -eq 9 ] && [ "$minor" -ge 1 ]; } || return 1
    encoders=$("$ffmpeg" -hide_banner -encoders 2>/dev/null) || return 1
    filters=$("$ffmpeg" -hide_banner -filters 2>/dev/null) || return 1
    [[ "$encoders" == *" libx265 "* && "$encoders" == *" libsvtav1 "* && "$filters" == *" zscale "* ]]
}

# Downloads a URL into a file
download() {
    curl -fL --retry 3 --progress-bar -o "$2" "$1"
}

install_ffmpeg() {
    local btbn_arch="$1" work="$2" archive line
    if ffmpeg_is_usable "$FFMPEG_DIR/bin/ffmpeg"; then
        say "FFmpeg: using $FFMPEG_DIR/bin/ffmpeg (installed before)."
        return
    fi
    if command -v ffmpeg >/dev/null 2>&1 && command -v ffprobe >/dev/null 2>&1 && ffmpeg_is_usable "$(command -v ffmpeg)"; then
        say "FFmpeg: using $(command -v ffmpeg) (version 9.1 or newer, with libx265, libsvtav1 and zscale)."
        return
    fi
    archive="ffmpeg-n9.1-latest-$btbn_arch-gpl-9.1.tar.xz"
    say "FFmpeg: no ffmpeg 9.1 or newer with libx265, libsvtav1 and zscale was found; downloading $archive (about 120 MB)..."
    download "$BTBN_URL/$archive" "$work/$archive"
    download "$BTBN_URL/checksums.sha256" "$work/checksums.sha256"
    # The checksum file has "<sha256>  <file name>" lines; only the line of this archive is checked
    line=$(awk -v name="$archive" '$2 == name' "$work/checksums.sha256")
    [ -n "$line" ] || fail "the FFmpeg checksum list has no line for $archive. Nothing was installed."
    (cd "$work" && printf '%s\n' "$line" | sha256sum -c --quiet -) \
        || fail "the FFmpeg download is damaged (checksum does not match). Nothing was installed; run the installer again."
    mkdir -p "$work/ffmpeg"
    tar -xJf "$work/$archive" -C "$work/ffmpeg" --strip-components=1
    ffmpeg_is_usable "$work/ffmpeg/bin/ffmpeg" || fail "the downloaded FFmpeg does not run on this computer."
    # The old copy is replaced only after the new one is known to work
    rm -rf "$FFMPEG_DIR"
    mv "$work/ffmpeg" "$FFMPEG_DIR"
    say "FFmpeg: installed into $FFMPEG_DIR."
}

# Builds the app from the git clone this script is in (needs cargo, https://rustup.rs)
install_app_from_clone() {
    local clone="$1"
    command -v cargo >/dev/null 2>&1 || fail "cargo is needed to build from a clone: install Rust from https://rustup.rs and run again."
    # cargo from rustup fails when rustup has no default toolchain; then stable is installed and made the default
    # (the fix rustup itself suggests). There was no default before, so no other choice is replaced.
    if ! cargo --version >/dev/null 2>&1; then
        command -v rustup >/dev/null 2>&1 || fail "cargo does not run (cargo --version fails); repair the Rust install and run again."
        say "App: rustup has no default Rust toolchain; installing Rust stable (minimal: compiler, cargo, standard library) and making it the default..."
        # rustup can report an error after the toolchain is already in place, so the check that counts is
        # whether cargo runs afterwards
        rustup toolchain install stable --profile minimal || say "App: rustup reported an error; checking whether Rust stable works anyway..."
        rustup default stable >/dev/null 2>&1 || true
        cargo --version >/dev/null 2>&1 \
            || fail "Rust stable could not be installed (see the rustup message above); run 'rustup default stable' yourself and run the installer again."
    fi
    say "App: building from $clone with cargo..."
    cargo build --release --manifest-path "$clone/tui/Cargo.toml"
    mkdir -p "$BIN_DIR"
    install -m 755 "$clone/tui/target/release/hevc-transcoder" "$BIN_DIR/hevc-transcoder"
    install -m 755 "$clone/core/hevc-core.sh" "$BIN_DIR/hevc-core.sh"
}

install_app_from_release() {
    local arch="$1" work="$2" name="hevc-transcoder-$1-linux"
    say "App: downloading $name.tar.gz from the latest release of github.com/$REPO..."
    download "https://github.com/$REPO/releases/latest/download/$name.tar.gz" "$work/$name.tar.gz" \
        || fail "could not download the app; check https://github.com/$REPO/releases (a release for $arch Linux is needed)."
    download "https://github.com/$REPO/releases/latest/download/$name.tar.gz.sha256" "$work/$name.tar.gz.sha256" \
        || fail "could not download the checksum of the app."
    (cd "$work" && sha256sum -c --quiet "$name.tar.gz.sha256") \
        || fail "the app download is damaged (checksum does not match). Nothing was installed; run the installer again."
    tar -xzf "$work/$name.tar.gz" -C "$work"
    mkdir -p "$BIN_DIR"
    install -m 755 "$work/$name/hevc-transcoder" "$BIN_DIR/hevc-transcoder"
    install -m 755 "$work/$name/hevc-core.sh" "$BIN_DIR/hevc-core.sh"
}

main() {
    local arch btbn_arch clone=""
    [ "$(uname -s)" = "Linux" ] || fail "this installer is for Linux; on Windows use HEVCTranscoderGUI.ps1."
    case "$(uname -m)" in
        x86_64 | amd64) arch="x86_64"; btbn_arch="linux64" ;;
        aarch64 | arm64) arch="aarch64"; btbn_arch="linuxarm64" ;;
        *) fail "CPU type $(uname -m) is not supported (x86_64 and aarch64 are)." ;;
    esac
    for tool in curl tar xz sha256sum awk; do
        command -v "$tool" >/dev/null 2>&1 || fail "'$tool' is needed; install it with your package manager (xz is in the package xz-utils or xz)."
    done

    # Run as a file from a git clone: install that clone (BASH_SOURCE is empty with "curl | bash")
    if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
        clone=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
        [ -f "$clone/tui/Cargo.toml" ] && [ -f "$clone/core/hevc-core.sh" ] || clone=""
    fi

    mkdir -p "$DATA_DIR"
    # Global (not local): the EXIT trap runs after main has returned. The download folder is deleted also on errors.
    work=$(mktemp -d "$DATA_DIR/download.XXXXXX")
    trap 'rm -rf "$work"' EXIT

    install_ffmpeg "$btbn_arch" "$work"
    if [ -n "$clone" ]; then
        install_app_from_clone "$clone"
    else
        install_app_from_release "$arch" "$work"
    fi
    say "Installed: $BIN_DIR/hevc-transcoder (the window) and $BIN_DIR/hevc-core.sh (the same work without the window, see hevc-core.sh --help)."

    case ":$PATH:" in
        *":$BIN_DIR:"*) ;;
        *) say "Note: $BIN_DIR is not in PATH. Add this line to ~/.bashrc to start the app by name: export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
    esac

    # The app reads keys from the terminal; with "curl | bash" stdin is the pipe, so it gets /dev/tty
    if [ -z "${HEVC_NO_START:-}" ] && (: < /dev/tty) 2>/dev/null; then
        rm -rf "$work"
        trap - EXIT
        exec "$BIN_DIR/hevc-transcoder" < /dev/tty > /dev/tty
    fi
    say "Start it with: $BIN_DIR/hevc-transcoder"
}

main "$@"
