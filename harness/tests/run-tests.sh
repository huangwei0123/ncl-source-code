#!/usr/bin/env bash
#
# run-tests.sh [RESULTS_DIR]
#
# Evaluator for an NCL install (NCARG_ROOT). Runs inside the runtime image:
#   docker run --rm -v "$PWD/out:/results" ncl-local:<tag> /opt/ncl-harness/tests/run-tests.sh /results
#
# Writes per-test logs, summary.tsv (name, status, seconds) and summary.md.
# Exit status: 0 if every test passed, 1 otherwise.
#
set -uo pipefail

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
RESULTS=${1:-$PWD/ncl-test-results}
NUG_LIMIT=${NUG_LIMIT:-12}          # how many NUG example scripts to run
export NCL_TEST_DIR=$TEST_DIR/ncl
export NCARG_ROOT=${NCARG_ROOT:-/opt/ncl}
export PATH=$NCARG_ROOT/bin:$PATH

mkdir -p "$RESULTS"
WORK=$(mktemp -d /tmp/ncl-tests.XXXXXX)
SUMMARY=$RESULTS/summary.tsv
printf 'test\tstatus\tseconds\n' > "$SUMMARY"
pass=0; fail=0; skip=0

record() {  # name status(PASS|FAIL|SKIP) seconds [reason]
    printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$SUMMARY"
    case $2 in
        PASS) pass=$((pass+1)); printf '  PASS  %-40s %4ss\n' "$1" "$3";;
        SKIP) skip=$((skip+1)); printf '  SKIP  %-40s %4ss   (%s)\n' "$1" "$3" "${4:-}";;
        *)    fail=$((fail+1)); printf '  FAIL  %-40s %4ss   (see %s.log)\n' "$1" "$3" "$1";;
    esac
}

# run_shell NAME CMD...   -> PASS if CMD exits 0
run_shell() {
    local name=$1; shift
    local t0=$SECONDS log=$RESULTS/$name.log
    ( cd "$WORK" && "$@" ) > "$log" 2>&1
    local rc=$?
    record "$name" "$([ $rc -eq 0 ] && echo PASS || echo FAIL)" $((SECONDS-t0))
}

# run_ncl NAME SCRIPT  -> PASS if exit 0, "TEST_OK" printed, no "fatal:" lines
run_ncl() {
    local name=$1 script=$2
    local t0=$SECONDS log=$RESULTS/$name.log
    ( cd "$WORK" && timeout 600 ncl -n -Q "$script" ) > "$log" 2>&1
    local rc=$?
    local st=FAIL
    if [ $rc -eq 0 ] && grep -q '^TEST_OK' "$log" && ! grep -q 'fatal:' "$log"; then st=PASS; fi
    record "$name" $st $((SECONDS-t0))
}

echo "NCL harness evaluator"
echo "  NCARG_ROOT = $NCARG_ROOT"
echo "  results    = $RESULTS"
[ -f "$NCARG_ROOT/BUILD_INFO" ] && sed 's/^/  /' "$NCARG_ROOT/BUILD_INFO"
echo

# ---------------------------------------------------------------- 1. install
t_version() {
    local v; v=$(ncl -V)
    echo "ncl -V -> $v"
    if [ -f /src/ncl/version ]; then
        echo "source version -> $(cat /src/ncl/version)"
        [ "$v" = "$(cat /src/ncl/version)" ]
    else
        [ -n "$v" ]
    fi
}
run_shell install_version t_version

t_layout() {
    local rc=0
    for p in bin/ncl bin/ncargf77 bin/ctrans bin/WRAPIT bin/ncl_filedump \
             lib/ncarg/nclscripts/csm/gsn_code.ncl lib/ncarg/colormaps \
             lib/ncarg/fontcaps lib/ncarg/database lib/ncarg/data/cdf; do
        if [ -e "$NCARG_ROOT/$p" ]; then echo "ok $p"; else echo "MISSING $p"; rc=1; fi
    done
    ldd "$NCARG_ROOT/bin/ncl" | tee ldd.txt
    ! grep -q 'not found' ldd.txt && [ $rc -eq 0 ]
}
run_shell install_layout t_layout

# ------------------------------------------------- fixtures for NCL scripts
# A plain HDF5 file (no netCDF-4 conventions) for the native HDF5 driver test.
cat > "$WORK/mkh5.c" <<'EOF'
#include "hdf5.h"
int main(void) {
    hsize_t d[1] = {5}; double v[5] = {1, 2, 3, 4, 5};
    hid_t f = H5Fcreate("plain.h5", H5F_ACC_TRUNC, H5P_DEFAULT, H5P_DEFAULT);
    hid_t s = H5Screate_simple(1, d, NULL);
    hid_t ds = H5Dcreate2(f, "z", H5T_NATIVE_DOUBLE, s, H5P_DEFAULT, H5P_DEFAULT, H5P_DEFAULT);
    H5Dwrite(ds, H5T_NATIVE_DOUBLE, H5S_ALL, H5S_ALL, H5P_DEFAULT, v);
    H5Dclose(ds); H5Sclose(s); H5Fclose(f);
    return 0;
}
EOF
( cd "$WORK" && h5cc -o mkh5 mkh5.c && ./mkh5 ) > "$RESULTS/fixture_hdf5.log" 2>&1 \
    || echo "  (warning: could not create plain.h5 fixture, see fixture_hdf5.log)"

# ------------------------------------------------------------ 2. NCL scripts
for s in "$NCL_TEST_DIR"/t[0-9]*.ncl; do
    n=$(basename "$s" .ncl)
    run_ncl "ncl_${n#t??_}" "$s"
done

# ---------------------------------------------------------- 3. tools / APIs
t_filedump() {
    ncl_filedump "$NCARG_ROOT/lib/ncarg/data/cdf/sst30e_netcdf.nc" | tee out.txt
    grep -q 'Variable' out.txt
}
run_shell tool_ncl_filedump t_filedump

t_wrapit() {   # Fortran -> shared object -> called from NCL
    cat > ex.f <<'EOF'
C NCLFORTSTART
      subroutine addone(x, n)
      integer n
      double precision x(n)
C NCLEND
      integer i
      do i = 1, n
        x(i) = x(i) + 1.d0
      end do
      end
EOF
    WRAPIT ex.f && test -f ex.so || return 1
    cat > wrapit.ncl <<'EOF'
external EX "./ex.so"
begin
  x = (/1.d, 2.d, 3.d/)
  EX::addone(x, 3)
  if (all(x .eq. (/2.d, 3.d, 4.d/))) then
    print("TEST_OK")
  end if
end
EOF
    ncl -n -Q wrapit.ncl | tee out.txt
    grep -q '^TEST_OK' out.txt
}
run_shell tool_wrapit t_wrapit

t_ncargex() {  # NCAR Graphics Fortran API via ncargf77, then ctrans
    ncargex -clean cpex01 && ls -l cpex01.ncgm || return 1
    ctrans -d ps.color cpex01.ncgm > cpex01.ps 2>ctrans.err; cat ctrans.err
    test "$(stat -c %s cpex01.ps)" -gt 2000
}
run_shell tool_ncargex_ctrans t_ncargex

t_ng4ex() {    # bundled NCL example via its own driver (default is X11 -> force PNG)
    ng4ex -W png xy01n 2>&1 | tee ng4ex.out
    ls -l xy01n* 2>/dev/null
    ! grep -q 'fatal:' ng4ex.out && ls xy01n*.png >/dev/null 2>&1
}
run_shell tool_ng4ex t_ng4ex

# ------------------------------------------------------- 4. NUG examples
# Users' Guide scripts shipped in the source tree (/src/ncl). Skip ESMF
# (not built) and anything needing internet.
NUG_SRC=/src/ncl/ni/src/examples/nug
NUG_DATA=$NCARG_ROOT/lib/ncarg/data/nug
if [ -d "$NUG_SRC" ] && [ -d "$NUG_DATA" ]; then
    mkdir -p "$WORK/nug" && cp -r "$NUG_DATA"/. "$WORK/nug/"
    count=0
    for s in $(ls "$NUG_SRC"/NUG_*.ncl | grep -viE 'ESMF|regrid|shapefile|country' ); do
        [ $count -ge "$NUG_LIMIT" ] && break
        n=$(basename "$s" .ncl)
        t0=$SECONDS
        ( cd "$WORK/nug" && timeout 300 ncl -n -Q "$s" ) > "$RESULTS/nug_$n.log" 2>&1
        rc=$?
        if grep -q "necessary data for this script" "$RESULTS/nug_$n.log"; then
            # Script wants data that NCL does not ship (downloaded from ncl.ucar.edu).
            record "nug_$n" SKIP $((SECONDS-t0)) "input data not shipped"
            continue
        fi
        if [ $rc -eq 0 ] && ! grep -q 'fatal:' "$RESULTS/nug_$n.log" && ls "$WORK/nug/$n"*.png >/dev/null 2>&1; then
            record "nug_$n" PASS $((SECONDS-t0))
        else
            record "nug_$n" FAIL $((SECONDS-t0))
        fi
        count=$((count+1))
    done
fi

# ------------------------------------------------------------- artifacts
mkdir -p "$RESULTS/artifacts"
find "$WORK" -maxdepth 2 \( -name '*.png' -o -name '*.pdf' \) -exec cp {} "$RESULTS/artifacts/" \;

total=$((pass+fail))   # SKIPs are reported but not counted
{
    echo "# NCL harness test summary"
    echo
    [ -f "$NCARG_ROOT/BUILD_INFO" ] && { echo '```'; cat "$NCARG_ROOT/BUILD_INFO"; echo '```'; echo; }
    echo "**$pass / $total passed** ($skip skipped)"
    echo
    echo "| test | status | seconds |"
    echo "|---|---|---|"
    tail -n +2 "$SUMMARY" | awk -F'\t' '{printf "| %s | %s | %s |\n", $1, $2, $3}'
} > "$RESULTS/summary.md"

echo
echo "RESULT: $pass / $total passed ($skip skipped)"
rm -rf "$WORK"
[ "$fail" -eq 0 ]
