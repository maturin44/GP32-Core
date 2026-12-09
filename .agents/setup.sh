#!/usr/bin/env bash
set -euo pipefail

OSS_CAD_SUITE_TAG="2026-12-08"
OSS_CAD_SUITE_VER="20261208"
OSS_CAD_SUITE_DIR="$HOME/opt/oss-cad-suite"
MILL_VERSION="1.4.1"
MILL_CACHE_DIR="$HOME/.cache/mill/download"
MILL_BIN="$MILL_CACHE_DIR/$MILL_VERSION"
COURSIER_DIR="$HOME/.config/coursier"
COURSIER_MIRROR_FILE="$COURSIER_DIR/mirror.properties"
GAMEBUB_VENV="$HOME/.venvs/gamebub"
REF_DIR="$HOME/ref"
ENV_FILE="$HOME/.gp32-gamebub-env.sh"

# 1. Install missing Ubuntu build, simulation, and ARMv4T cross-compile packages
missing_pkgs=()
for pkg in build-essential pkg-config libsdl2-dev libelf-dev zlib1g-dev \
           curl unzip xz-utils ca-certificates \
           gcc-arm-none-eabi binutils-arm-none-eabi \
           python3-pip python3-venv; do
  dpkg -s "$pkg" >/dev/null 2>&1 || missing_pkgs+=("$pkg")
done

if ! command -v java >/dev/null 2>&1; then
  missing_pkgs+=(openjdk-21-jdk-headless)
fi

if [ "${#missing_pkgs[@]}" -gt 0 ]; then
  sudo DEBIAN_FRONTEND=noninteractive apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${missing_pkgs[@]}"
fi

# 2. Install OSS CAD Suite (Yosys + Slang/GHDL plugins, Verilator, Icarus Verilog, GHDL)
mkdir -p "$HOME/opt"
installed_ver=""
if [ -f "$OSS_CAD_SUITE_DIR/VERSION" ]; then
  installed_ver=$(tr -d '[:space:]' < "$OSS_CAD_SUITE_DIR/VERSION")
fi

if [ ! -x "$OSS_CAD_SUITE_DIR/bin/yosys" ] || [ "$installed_ver" != "$OSS_CAD_SUITE_VER" ]; then
  tmp_tarball=$(mktemp /tmp/oss-cad-suite.XXXXXX.tgz)
  trap 'rm -f "$tmp_tarball"' EXIT
  curl -fsSL --retry 3 \
    "https://github.com/YosysHQ/oss-cad-suite-build/releases/download/${OSS_CAD_SUITE_TAG}/oss-cad-suite-linux-x64-${OSS_CAD_SUITE_VER}.tgz" \
    -o "$tmp_tarball"
  rm -rf "$OSS_CAD_SUITE_DIR"
  tar -xzf "$tmp_tarball" -C "$HOME/opt"
  rm -f "$tmp_tarball"
  trap - EXIT
fi

# 3. Pre-cache Mill launcher and configure Coursier Maven Central mirror (avoids HTTP 429)
mkdir -p "$MILL_CACHE_DIR" "$COURSIER_DIR"
if [ ! -x "$MILL_BIN" ]; then
  tmp_mill="${MILL_BIN}.tmp.$$"
  curl -fsSL --retry 3 \
    "https://maven-central.storage-download.googleapis.com/maven2/com/lihaoyi/mill-dist/${MILL_VERSION}/mill-dist-${MILL_VERSION}.exe" \
    -o "$tmp_mill"
  chmod +x "$tmp_mill"
  mv -f "$tmp_mill" "$MILL_BIN"
fi

cat > "$COURSIER_MIRROR_FILE" <<'EOF'
central.from=https://repo1.maven.org/maven2
central.to=https://maven-central.storage-download.googleapis.com/maven2
EOF

# 4. Create dedicated Python virtualenv for Game Bub tooling (isolated from ESP-IDF)
mkdir -p "$HOME/.venvs"
if [ ! -x "$GAMEBUB_VENV/bin/python" ]; then
  /usr/bin/python3 -m venv "$GAMEBUB_VENV"
fi

if ! "$GAMEBUB_VENV/bin/python" -c "import importlib.metadata as m, edalize, heatshrink2, PIL; assert m.version('edalize') == '0.6.7'" >/dev/null 2>&1; then
  "$GAMEBUB_VENV/bin/pip" install --no-input --quiet --upgrade pip
  "$GAMEBUB_VENV/bin/pip" install --no-input --quiet edalize==0.6.7 heatshrink2 pillow
fi

# 5. Clone upstream GP32_MiSTer and Game Bub core-example reference repositories
mkdir -p "$REF_DIR"
if [ ! -d "$REF_DIR/GP32_MiSTer/.git" ]; then
  git clone --depth 1 https://github.com/greivax/GP32_MiSTer.git "$REF_DIR/GP32_MiSTer"
fi
if [ ! -d "$REF_DIR/core-example/.git" ]; then
  git clone --depth 1 --recursive --shallow-submodules https://github.com/gamebub/core-example.git "$REF_DIR/core-example"
fi

# 6. Persist environment exports for interactive and non-interactive bash shells
sed -i '/case \$- in/,/esac/d' "$HOME/.bashrc" 2>/dev/null || true

cat > "$ENV_FILE" <<'EOF'
export OSS_CAD_SUITE="$HOME/opt/oss-cad-suite"
export VERILATOR_ROOT="$OSS_CAD_SUITE/share/verilator"
export GHDL_PREFIX="$OSS_CAD_SUITE/lib/ghdl"
export COURSIER_MIRRORS="$HOME/.config/coursier/mirror.properties"
export GAMEBUB_VENV="$HOME/.venvs/gamebub"
export GP32_MISTER_REF="$HOME/ref/GP32_MiSTer"
export GAMEBUB_EXAMPLE_REF="$HOME/ref/core-example"
export JAVA_OPTS="${JAVA_OPTS:--Xmx2g}"
if [[ ":$PATH:" != *":$OSS_CAD_SUITE/bin:"* ]]; then
  export PATH="$PATH:$OSS_CAD_SUITE/bin"
fi
EOF

bashrc_line='[ -f "$HOME/.gp32-gamebub-env.sh" ] && source "$HOME/.gp32-gamebub-env.sh"'
grep -qxF "$bashrc_line" "$HOME/.bashrc" || echo "$bashrc_line" >> "$HOME/.bashrc"
