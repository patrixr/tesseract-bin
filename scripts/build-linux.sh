#!/bin/bash
# Build a fully static tesseract (musl) inside an Alpine container.
# Runs natively on the matching architecture — no cross toolchain.
#
# Every imaging dependency is built from source into one prefix,
# static-only: alpine's -static packages carry the archive but not
# the headers, so system-probe-based formats get silently disabled
# (leptonica "function not present" at scan time). Source builds make
# the format support visible and deterministic.
# Expects the versions as env: TESSERACT_VERSION, LEPTONICA_VERSION.
set -euo pipefail

PREFIX=/opt/prefix
WORK=/tmp/build
OUT=${OUT:-/tmp/out}
NPROC=$(nproc)
ZLIB_VERSION=1.3.1
LIBPNG_VERSION=1.6.44
JPEG_VERSION=9f
GIFLIB_VERSION=5.2.2
TIFF_VERSION=4.7.0

apk add --no-progress --no-cache \
  build-base autoconf automake libtool pkgconfig \
  curl ca-certificates bash file

mkdir -p "$WORK" "$OUT" "$PREFIX"

fetch() { # fetch <url> [name]
  local url=$1 name=${2:-$(basename "$1")}
  curl -fsSL --retry 3 -o "$WORK/$name" "$url"
  echo "fetched $name"
}

build_autoconf() { # build_autoconf <archive> <srcdir> [extra configure args...]
  local archive=$1 dir=$2; shift 2
  tar -C "$WORK" -xzf "$WORK/$archive"
  cd "$WORK/$dir"
  ./configure --prefix="$PREFIX" --disable-shared --enable-static "$@"
  make -j"$NPROC"
  make install
}

# ── zlib (base for png and tiff) ──────────────────────────────────────
fetch "https://github.com/madler/zlib/releases/download/v${ZLIB_VERSION}/zlib-${ZLIB_VERSION}.tar.gz"
tar -C "$WORK" -xzf "$WORK/zlib-${ZLIB_VERSION}.tar.gz"
cd "$WORK/zlib-${ZLIB_VERSION}"
./configure --static --prefix="$PREFIX"
make -j"$NPROC"
make install

# ── libpng ────────────────────────────────────────────────────────────
fetch "https://download.sourceforge.net/libpng/libpng-${LIBPNG_VERSION}.tar.gz"
build_autoconf "libpng-${LIBPNG_VERSION}.tar.gz" "libpng-${LIBPNG_VERSION}" \
  CPPFLAGS="-I$PREFIX/include" LDFLAGS="-L$PREFIX/lib"

# ── libjpeg (the reference implementation; plain C, no cmake/nasm) ────
fetch "https://www.ijg.org/files/jpegsrc.v${JPEG_VERSION}.tar.gz" jpeg.tar.gz
build_autoconf "jpeg.tar.gz" "jpeg-${JPEG_VERSION}"

# ── giflib (sourceforge's "download" endpoint redirects to a mirror) ──
# 5.2.x ships a plain Makefile, not autotools: PREFIX + make.
fetch "https://sourceforge.net/projects/giflib/files/giflib-${GIFLIB_VERSION}.tar.gz/download" giflib.tar.gz
tar -C "$WORK" -xzf "$WORK/giflib.tar.gz"
cd "$WORK/giflib-${GIFLIB_VERSION}"
# The default target regenerates the project logo via ImageMagick,
# and install-lib expects the shared lib we don't build — install
# the static archives and header explicitly.
make -j"$NPROC" libgif.a libutil.a
install -d "$PREFIX/lib" "$PREFIX/include"
install -m 644 libgif.a libutil.a "$PREFIX/lib/"
install -m 644 gif_lib.h "$PREFIX/include/"

# ── libtiff (needs zlib + jpeg from the prefix) ───────────────────────
fetch "https://download.osgeo.org/libtiff/tiff-${TIFF_VERSION}.tar.gz"
build_autoconf "tiff-${TIFF_VERSION}.tar.gz" "tiff-${TIFF_VERSION}" \
  CPPFLAGS="-I$PREFIX/include" LDFLAGS="-L$PREFIX/lib" \
  --disable-lzma --disable-zstd --disable-webp --disable-jbig

# ── leptonica (static) ────────────────────────────────────────────────
fetch "https://github.com/DanBloomberg/leptonica/releases/download/${LEPTONICA_VERSION}/leptonica-${LEPTONICA_VERSION}.tar.gz"
build_autoconf "leptonica-${LEPTONICA_VERSION}.tar.gz" "leptonica-${LEPTONICA_VERSION}" \
  PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig" \
  CPPFLAGS="-I$PREFIX/include" LDFLAGS="-L$PREFIX/lib"

# ── tesseract (static, against the static leptonica) ──────────────────
fetch "https://github.com/tesseract-ocr/tesseract/archive/refs/tags/${TESSERACT_VERSION}.tar.gz" tesseract.tar.gz
tar -C "$WORK" -xzf "$WORK/tesseract.tar.gz"
cd "$WORK/tesseract-${TESSERACT_VERSION}"
./autogen.sh
# Static at configure time — libtool records the flags into every
# link probe, so the final binary inherits them. Plain -static is
# understood by gcc AND libtool; it statics every library, but libtool
# still leaves the program's libc dynamic — so -all-static (libtool's
# "not even libc") is injected at make time, when every link runs
# through libtool (never at configure: direct gcc probes choke on it).
# OpenMP is disabled: it drags in libgomp, which has no static package.
LDFLAGS="-static -static-libstdc++ -static-libgcc" \
PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig" \
CPPFLAGS="-I$PREFIX/include" \
  ./configure --prefix="$PREFIX" --disable-shared --enable-static \
    --disable-doc --disable-openmp
make -j"$NPROC" LDFLAGS="-all-static -static-libstdc++ -static-libgcc"

# ── assemble the bundle ───────────────────────────────────────────────
BUNDLE="$OUT/tesseract-${TESSERACT_VERSION}-$(uname -m)-linux"
mkdir -p "$BUNDLE/bin" "$BUNDLE/tessdata" "$BUNDLE/LICENSES"
BIN=$(find "$WORK/tesseract-${TESSERACT_VERSION}" -type f -name tesseract -perm -u+x ! -name "*.sh" | while read -r f; do file -b "$f" | grep -q ELF && echo "$f"; done | head -1)
[ -n "$BIN" ] || { echo "tesseract binary not found after build" >&2; find "$WORK/tesseract-${TESSERACT_VERSION}" -name "tesseract*" | head; exit 1; }
echo "binary: $BIN"
cp "$BIN" "$BUNDLE/bin/"
chmod +x "$BUNDLE/bin/tesseract"

# The binary must prove its independence before we ship it: not a
# dynamic-linked artifact, and it runs. musl's ldd words its "this
# binary has nothing to resolve" verdict differently from glibc's —
# accept both.
LDD_OUT=$(ldd "$BUNDLE/bin/tesseract" 2>&1 || true)
echo "$LDD_OUT"
if echo "$LDD_OUT" | grep -qi "not a dynamic executable\|not a valid dynamic program"; then
  echo "binary is fully static"
else
  echo "WARNING: binary is not fully static" >&2
  exit 1
fi
"$BUNDLE/bin/tesseract" --version

# Bundled languages: every one must land — a missing pack is a broken
# release, not a warning.
for lang in ${LANGS:-eng}; do
  [ -s "$BUNDLE/tessdata/$lang.traineddata" ] && continue
  fetch "https://github.com/tesseract-ocr/tessdata_fast/raw/main/$lang.traineddata"
  cp "$WORK/$lang.traineddata" "$BUNDLE/tessdata/"
done
ls "$BUNDLE/tessdata" | wc -l | xargs -I{} echo "{} language packs bundled"

curl -fsSL -o "$BUNDLE/LICENSES/tesseract-apache-2.0.txt" \
  https://raw.githubusercontent.com/tesseract-ocr/tesseract/${TESSERACT_VERSION}/LICENSE
curl -fsSL -o "$BUNDLE/LICENSES/leptonica-apache-2.0.txt" \
  https://raw.githubusercontent.com/DanBloomberg/leptonica/${LEPTONICA_VERSION}/leptonica-license.txt

tar -C "$OUT" -czf "$BUNDLE.tar.gz" "$(basename "$BUNDLE")"
cd "$OUT" && sha256sum "$(basename "$BUNDLE").tar.gz" > "$(basename "$BUNDLE").tar.gz.sha256"

echo "── done: $BUNDLE.tar.gz ──"
