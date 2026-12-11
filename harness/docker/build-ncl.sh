#!/usr/bin/env bash
#
# build-ncl.sh SRC_DIR PREFIX
#
# Configures and compiles NCL from SRC_DIR (a copy of the local repo) and
# installs it into PREFIX (NCARG_ROOT). Runs inside the "build" stage of
# harness/docker/Dockerfile, but works in any Linux box that has the same
# packages installed (see harness/README.md).
#
# Every change made to the source tree here is container-local; the repo on
# the host is never modified.
#
set -euo pipefail

SRC=${1:?usage: build-ncl.sh SRC_DIR PREFIX}
PREFIX=${2:?usage: build-ncl.sh SRC_DIR PREFIX}
HERE=$(cd "$(dirname "$0")" && pwd)
INFO=$PREFIX/share/ncl-harness
mkdir -p "$INFO"

log() { printf '\n==== [build-ncl] %s  %s\n' "$(date -u +%H:%M:%S)" "$*"; }

cd "$SRC"

# --- 0. sanity -------------------------------------------------------------
log "sanity checks"
if file config/ymake config/ymkmf Configure | grep -q CRLF; then
    echo "ERROR: build scripts have CRLF line endings." >&2
    echo "       Re-checkout with 'git -c core.autocrlf=false checkout .' (see harness/README.md)." >&2
    exit 1
fi
cat version
gcc --version | head -1
gfortran --version | head -1

# gfortran >= 10 rejects NCL's legacy argument passing unless told otherwise.
EXTRA_FFLAGS=""
if [ "$(gfortran -dumpversion | cut -d. -f1)" -ge 10 ]; then
    EXTRA_FFLAGS="-fallow-argument-mismatch"
fi

# --- 1. container-local fixups (same as upstream .build/conda_build.sh) ----
log "applying container-local fixups"
# sed in these yMakefiles uses '+' as delimiter, which breaks when flags
# contain '+'. Switch to '|'.
sed -i 's/+/|/g' ni/src/scripts/yMakefile ni/src/ncl/yMakefile
# g2clib-1.6.0 sets jas_image_t.inmem_, a member removed from JasPer long ago.
# NOAA g2clib >= 1.6.2 simply deletes this line; do the same.
sed -i '/image\.inmem_ *= *1;/d' external/g2clib-1.6.0/enc_jpeg2000.c

# --- 2. bundled GRIB2 C library (plain makefile, not part of ymake tree) ---
G2=$SRC/external/g2clib-1.6.0
log "building g2clib in $G2"
make -C "$G2" CC=gcc \
     CFLAGS="-O2 -fPIC -I/usr/local/include -DUSE_JPEG2000 -DUSE_PNG -D__64BIT__" \
     > "$INFO/g2clib.log" 2>&1 || { tail -50 "$INFO/g2clib.log"; exit 1; }
test -f "$G2/libgrib2c.a"

# --- 3. Site.local ---------------------------------------------------------
log "generating config/Site.local"
sed -e "s|@PREFIX@|$PREFIX|g" \
    -e "s|@GRIB2_DIR@|$G2|g" \
    -e "s|@EXTRA_FFLAGS@|$EXTRA_FFLAGS|g" \
    "$HERE/Site.local.in" > config/Site.local
cp config/Site.local "$INFO/Site.local"

# --- 4. top-level Makefile (what ./Configure does non-interactively) -------
log "running config/ymkmf"
./config/ymkmf
make Info | tee "$INFO/make-info.txt"

# --- 5. compile + install ---------------------------------------------------
log "make Everything (this takes a while)"
set +e
make Everything > "$INFO/make-everything.log" 2>&1
MAKE_RC=$?
set -e
echo "make Everything exit code: $MAKE_RC"

# ymake's recursive targets do not always propagate failures, so judge the
# build by what got installed and by error lines in the log.
grep -nE '(\*\*\*|[Ee]rror[: ]|undefined reference)' "$INFO/make-everything.log" \
    | grep -vE 'Werror|-Wno-error|error\.(c|o|h)|_error\b|errors\.(c|o)' \
    > "$INFO/make-errors.txt" || true
log "error-looking lines in log: $(wc -l < "$INFO/make-errors.txt")"

# 64-bit hazard report: undeclared functions whose int result is used as a
# pointer. These compile fine but crash at run time (see Site.local.in).
grep -E "makes pointer from integer without a cast|implicit declaration of function '(strdup|strndup|getenv|malloc|calloc|realloc)'" \
    "$INFO/make-everything.log" > "$INFO/pointer-truncation-warnings.txt" || true
log "pointer-truncation warnings: $(wc -l < "$INFO/pointer-truncation-warnings.txt") (see pointer-truncation-warnings.txt)"

# --- 6. verify artifacts ----------------------------------------------------
log "verifying installed artifacts"
REQUIRED_BINS="ncl ncargf77 ncargcc nhlf77 nhlcc ctrans ncargex ng4ex idt med fontc ncl_filedump ncl_convert2nc WRAPIT"
REQUIRED_LIBS="libncarg.a libncarg_gks.a libncarg_c.a libhlu.a libnfp.a libnio.a libngmath.a"
missing=0
for b in $REQUIRED_BINS; do
    if [ -x "$PREFIX/bin/$b" ]; then echo "  ok   bin/$b"; else echo "  MISSING bin/$b"; missing=$((missing+1)); fi
done
for l in $REQUIRED_LIBS; do
    if [ -f "$PREFIX/lib/$l" ]; then echo "  ok   lib/$l"; else echo "  MISSING lib/$l"; missing=$((missing+1)); fi
done
for d in lib/ncarg/nclscripts lib/ncarg/data lib/ncarg/colormaps lib/ncarg/fontcaps lib/ncarg/database; do
    if [ -d "$PREFIX/$d" ]; then echo "  ok   $d/"; else echo "  MISSING $d/"; missing=$((missing+1)); fi
done

if [ "$missing" -ne 0 ]; then
    echo "---- last 80 lines of make-everything.log ----"
    tail -80 "$INFO/make-everything.log"
    echo "---- first 40 error lines ----"
    head -40 "$INFO/make-errors.txt"
    echo "BUILD FAILED: $missing required artifact(s) missing" >&2
    exit 1
fi

NCARG_ROOT=$PREFIX "$PREFIX/bin/ncl" -V | tee "$INFO/ncl-version.txt"
ldd "$PREFIX/bin/ncl" > "$INFO/ncl-ldd.txt"
if grep -q 'not found' "$INFO/ncl-ldd.txt"; then
    grep 'not found' "$INFO/ncl-ldd.txt"; echo "BUILD FAILED: unresolved shared libs" >&2; exit 1
fi
log "BUILD OK"
