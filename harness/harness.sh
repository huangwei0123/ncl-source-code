#!/usr/bin/env bash
#
# NCL build harness — host-side driver (Git Bash, WSL, Linux, macOS).
#
#   harness/harness.sh [--src DIR] plan            preflight checks + what will happen
#   harness/harness.sh [--src DIR] build [opts]    build image ncl-local:<src>-<rev>
#   harness/harness.sh [--src DIR] test  [IMAGE]   run the evaluator in the image
#   harness/harness.sh [--src DIR] all   [opts]    build + test (one recorded run)
#   harness/harness.sh shell [IMAGE]               interactive shell in the image
#   harness/harness.sh history                     table of recorded runs
#
# --src DIR       NCL source checkout to build (default: the repo containing
#                 this harness). Any git checkout works, e.g. a fork.
# build/all options:
#   --base IMAGE  base image (default ubuntu:20.04)
#   --no-cache    pass --no-cache to docker build
#
# Every build/test is a "run" recorded in harness/runs/<run-id>/ with the git
# revision of the source, a patch of uncommitted changes, logs and test
# results; one line per run is appended to harness/runs/index.tsv. That is how
# source changes are tracked against build/test outcomes.
#
set -euo pipefail

HARNESS=$(cd "$(dirname "$0")" && pwd)
RUNS=$HARNESS/runs
INDEX=$RUNS/index.tsv
IMAGE_REPO=${IMAGE_REPO:-ncl-local}
BASE_IMAGE=${BASE_IMAGE:-ubuntu:20.04}
SRC=${NCL_SRC:-$(cd "$HARNESS/.." && pwd)}
export MSYS_NO_PATHCONV=1   # stop Git Bash from mangling container paths

die() { echo "error: $*" >&2; exit 1; }
say() { printf '\n\033[1m== %s\033[0m\n' "$*"; }

# Global option: --src DIR (must precede the sub-command).
if [ "${1:-}" = --src ]; then
    [ -d "${2:-}" ] || die "--src: '${2:-}' is not a directory"
    SRC=$(cd "$2" && pwd); shift 2
fi
SRC_NATIVE=$(cd "$SRC" && (pwd -W 2>/dev/null || pwd))   # git.exe under Git Bash needs C:/...
SRC_NAME=$(basename "$SRC" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9_.\n-' '-')

# When the source is the repo that also holds the harness, harness edits are
# not source changes.
PATHSPEC=(.)
[ "$SRC/harness" -ef "$HARNESS" ] && PATHSPEC=(. ':(exclude)harness')

# Path docker can bind-mount (Windows path under Git Bash).
host_path() { (cd "$1" && (pwd -W 2>/dev/null || pwd)); }

# safe.directory/filemode: the same checkout may be read from Windows and WSL.
g() { git -c safe.directory="*" -c core.filemode=false -C "$SRC_NATIVE" "$@"; }
git_rev()   { g rev-parse --short=10 HEAD 2>/dev/null || echo nogit; }
git_dirty() { [ -n "$(g status --porcelain -- "${PATHSPEC[@]}" 2>/dev/null)" ] && echo yes || echo no; }

# Content hash of the uncommitted state (tracked diff + untracked files and
# their contents), so identical working trees map to identical tags.
dirty_hash() {
    {
        g diff HEAD --binary -- "${PATHSPEC[@]}"
        (cd "$SRC" && git -c safe.directory="*" ls-files --others --exclude-standard -z -- "${PATHSPEC[@]}" | xargs -0 -r sha1sum 2>/dev/null)
    } | sha1sum | cut -c1-8
}

# Take ONE snapshot of the source state per invocation. Everything (image
# tag, manifest, index line) uses it, so commits made while a long build is
# running cannot make the build and test steps disagree.
snapshot() {
    [ -n "${REV:-}" ] && return 0
    REV=$(git_rev)
    DIRTY=$(git_dirty)
    TAG="$IMAGE_REPO:$SRC_NAME-$REV"
    [ "$DIRTY" = yes ] && TAG="$TAG-dirty-$(dirty_hash)"
    return 0
}
image_tag() { snapshot; echo "$TAG"; }

new_run() {
    snapshot
    RUN_ID=$(date +%Y%m%d-%H%M%S)-$SRC_NAME-$REV$([ "$DIRTY" = yes ] && echo -dirty || true)
    RUN_DIR=$RUNS/$RUN_ID
    mkdir -p "$RUN_DIR"
    {
        echo "run_id=$RUN_ID"
        echo "date_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        echo "source_dir=$SRC"
        echo "source_remote=$(g remote get-url origin 2>/dev/null || echo none)"
        echo "git_rev=$(g rev-parse HEAD 2>/dev/null || echo none)"
        echo "git_branch=$(g rev-parse --abbrev-ref HEAD 2>/dev/null || echo none)"
        echo "git_dirty=$DIRTY"
        echo "image=$TAG"
        echo "base_image=$BASE_IMAGE"
        echo "ncl_version=$(cat "$SRC/version" 2>/dev/null || echo unknown)"
    } > "$RUN_DIR/manifest.env"
    g status --porcelain -- "${PATHSPEC[@]}" > "$RUN_DIR/git-status.txt" 2>/dev/null || true
    g diff HEAD --stat -- "${PATHSPEC[@]}" > "$RUN_DIR/git-diff.stat" 2>/dev/null || true
    # Full patch of tracked changes (untracked files are listed in git-status.txt).
    g diff HEAD -- "${PATHSPEC[@]}" > "$RUN_DIR/source.patch" 2>/dev/null || true
    echo "run: $RUN_DIR"
}

index_line() {  # build_status test_status tests_passed
    [ -f "$INDEX" ] || printf 'run_id\tsource\tgit_rev\tdirty\timage\tbuild\ttest\tpassed\n' > "$INDEX"
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$RUN_ID" "$SRC_NAME" "$REV" "$DIRTY" \
        "$TAG" "$1" "$2" "$3" >> "$INDEX"
}

# ---------------------------------------------------------------- plan
cmd_plan() {
    say "Preflight"
    local ok=1
    command -v docker >/dev/null && echo "docker: $(docker version --format '{{.Server.Version}}' 2>/dev/null || echo 'NOT RUNNING')" \
        || { echo "docker: MISSING"; ok=0; }
    [ -f "$SRC/version" ] && echo "NCL source: $(cat "$SRC/version") at $SRC" || { echo "NCL source: MISSING (no $SRC/version)"; ok=0; }
    if file "$SRC/config/ymake" "$SRC/Configure" 2>/dev/null | grep -q CRLF; then
        echo "line endings: CRLF detected -> see 'line endings' in harness/README.md"; ok=0
    else echo "line endings: LF ok"; fi
    snapshot
    echo "git: $(g remote get-url origin 2>/dev/null || echo no-remote) rev $REV, dirty=$DIRTY"
    echo "image tag that 'build' would produce: $TAG"
    say "Plan"
    cat <<EOF
 1. deps    stage: $BASE_IMAGE + gcc/gfortran + X11/cairo + netCDF/HDF5/HDF4/HDF-EOS5
                   + GDAL/PROJ + udunits2 + GSL; JasPer built from source.
 2. build   stage: COPY $SRC -> harness/docker/build-ncl.sh:
                   fixups -> g2clib -> config/Site.local -> ymkmf -> make Everything
                   -> verify bins/libs -> install /opt/ncl
 3. runtime stage: deps + /opt/ncl + pristine source /src/ncl + tests
 4. evaluate     : harness/tests/run-tests.sh inside the image
 Records go to harness/runs/<run-id>/ and harness/runs/index.tsv
EOF
    [ $ok -eq 1 ] || die "preflight failed"
}

# ---------------------------------------------------------------- build
cmd_build() {
    local cache=""
    while [ $# -gt 0 ]; do
        case $1 in
            --base) BASE_IMAGE=$2; shift 2;;
            --no-cache) cache=--no-cache; shift;;
            *) die "unknown build option $1";;
        esac
    done
    [ -f "$SRC/version" ] || die "$SRC does not look like an NCL source tree"
    if file "$SRC/config/ymake" | grep -q CRLF; then die "$SRC has CRLF line endings (see README)"; fi
    [ -n "${RUN_DIR:-}" ] || new_run
    snapshot; local tag=$TAG
    say "Building $tag from $SRC  (log: $RUN_DIR/build.log)"
    local t0=$SECONDS rc=0
    docker build $cache --progress=plain \
        -f "$(host_path "$HARNESS/docker")/Dockerfile" \
        --build-context harness="$(host_path "$HARNESS")" \
        --build-arg BASE_IMAGE="$BASE_IMAGE" \
        --build-arg GIT_SHA="$(g rev-parse HEAD 2>/dev/null || echo none)" \
        --build-arg GIT_DIRTY="$DIRTY" \
        --build-arg BUILD_ID="$RUN_ID" \
        -t "$tag" -t "$IMAGE_REPO:latest" \
        "$(host_path "$SRC")" > "$RUN_DIR/build.log" 2>&1 || rc=$?
    echo "build_seconds=$((SECONDS-t0))" >> "$RUN_DIR/manifest.env"
    if [ $rc -ne 0 ]; then
        tail -60 "$RUN_DIR/build.log"
        echo "build=FAIL" >> "$RUN_DIR/manifest.env"
        BUILD_STATUS=FAIL
        return 1
    fi
    # Pull the in-image build records (Site.local, make logs, ldd, ...).
    local cid; cid=$(docker create "$tag")
    docker cp "$cid:/opt/ncl/share/ncl-harness" "$RUN_DIR/build-info" >/dev/null
    docker rm "$cid" >/dev/null
    echo "build=PASS" >> "$RUN_DIR/manifest.env"
    BUILD_STATUS=PASS
    echo "built $tag in $((SECONDS-t0))s"
}

# ----------------------------------------------------------------- test
cmd_test() {
    snapshot; local tag=${1:-$TAG}
    if ! docker image inspect "$tag" >/dev/null 2>&1; then echo "error: image $tag not found (run build first)" >&2; TEST_STATUS=FAIL; TEST_PASSED=-; return 1; fi
    [ -n "${RUN_DIR:-}" ] || new_run
    echo "tested_image=$tag" >> "$RUN_DIR/manifest.env"
    mkdir -p "$RUN_DIR/test-results"
    say "Evaluating $tag"
    local rc=0
    docker run --rm -v "$(host_path "$RUN_DIR/test-results"):/results" "$tag" \
        /opt/ncl-harness/tests/run-tests.sh /results > "$RUN_DIR/test.log" 2>&1 || rc=$?
    cat "$RUN_DIR/test.log"
    TEST_PASSED=$(grep -oE 'RESULT: [0-9]+ / [0-9]+' "$RUN_DIR/test.log" | sed 's/RESULT: //;s/ //g' || true)
    TEST_PASSED=${TEST_PASSED:-?}
    TEST_STATUS=$([ $rc -eq 0 ] && echo PASS || echo FAIL)
    echo "test=$TEST_STATUS" >> "$RUN_DIR/manifest.env"
    echo "tests_passed=$TEST_PASSED" >> "$RUN_DIR/manifest.env"
    [ $rc -eq 0 ]
}

cmd_all() {
    new_run
    BUILD_STATUS=FAIL; TEST_STATUS=SKIP; TEST_PASSED=-
    if cmd_build "$@"; then cmd_test "$TAG" || true; fi
    index_line "$BUILD_STATUS" "$TEST_STATUS" "$TEST_PASSED"
    say "Run $RUN_ID: build=$BUILD_STATUS test=$TEST_STATUS ($TEST_PASSED)"
    [ "$BUILD_STATUS" = PASS ] && [ "$TEST_STATUS" = PASS ]
}

cmd_shell() {
    local tag=${1:-$IMAGE_REPO:latest}
    docker run --rm -it -v "$(host_path "$SRC"):/repo" -w /work "$tag" bash
}

cmd_history() {
    [ -f "$INDEX" ] || die "no runs recorded yet"
    column -t -s $'\t' "$INDEX" 2>/dev/null || cat "$INDEX"
}

case ${1:-} in
    plan)    shift; cmd_plan "$@";;
    build)   shift; new_run; BUILD_STATUS=FAIL; rc=0; cmd_build "$@" || rc=$?
             index_line "$BUILD_STATUS" SKIP -; exit $rc;;
    test)    shift; new_run; TEST_STATUS=FAIL; TEST_PASSED=-; rc=0; cmd_test "$@" || rc=$?
             index_line - "$TEST_STATUS" "$TEST_PASSED"; exit $rc;;
    all)     shift; cmd_all "$@";;
    shell)   shift; cmd_shell "$@";;
    history) shift; cmd_history;;
    *) sed -n '3,22p' "$0" | sed 's/^# \{0,1\}//'; exit 1;;
esac
