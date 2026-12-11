# NCL build harness

Builds **NCL 6.6.2 from this local source tree** inside a Docker container,
packs the compiled NCL, its executables and the exact source into one image,
runs a test suite against it, and records every build/test run against the
git state of the tree.

```
harness/
├── harness.sh            host driver: plan | build | test | all | shell | history
├── PLAN.md               planner: decisions, feature matrix, fixups
├── README.md             documenter: this procedure
├── docker/
│   ├── Dockerfile        generator: deps -> build -> runtime stages
│   ├── build-ncl.sh      generator: configure + compile + verify (inside container)
│   └── Site.local.in     ymake site config template
├── tests/
│   ├── run-tests.sh      evaluator (inside container)
│   └── ncl/*.ncl         NCL test cases (+ assert.ncl helpers)
└── runs/                 one directory per run + index.tsv (history)
```

## Quick start

Requirements: Docker Desktop (WSL2 backend) or any Docker engine, about 6 GB
of free disk, and network access for the first build (apt and GitHub). Run
from Git Bash, WSL or any Linux shell:

```bash
cd ncl-source-code
harness/harness.sh plan       # preflight checks
harness/harness.sh all        # build image + run evaluator, recorded as one run
harness/harness.sh history    # list all runs
harness/harness.sh shell      # bash inside the newest image (repo mounted at /repo)
```

Use NCL from the image directly:

```bash
docker run --rm -it -v "$PWD:/work" ncl-local:latest ncl myscript.ncl
```

## Procedure in detail

### 1. Get the source with correct line endings

The tree must have **LF** line endings: `config/ymake`, `Configure` and the
yMakefiles are processed by csh and `cpp`. This machine has
`core.autocrlf=true` globally, so the repo ships a `.gitattributes`
(`* -text`) that turns off conversion for this repo. If a checkout still has
CRLF (`file config/ymake` says "CRLF"), run:

```bash
git -c core.autocrlf=false rm -r --cached -q . && git -c core.autocrlf=false reset --hard
```

How the source was imported (for reference / to re-import):

```bash
git clone --depth 1 --branch 6.6.2 https://github.com/NCAR/ncl.git /tmp/ncl-upstream
git -C /tmp/ncl-upstream -c core.autocrlf=false archive --format=tar --prefix=x/ 6.6.2 | tar -x -C /tmp
mv /tmp/x/README.md /tmp/x/README.upstream.md
(cd /tmp/x && tar -cf - .) | tar -xf - -C ncl-source-code
```

### 2. Dependencies (`deps` stage)

Base `ubuntu:20.04` (see PLAN.md for why). Packages:

| purpose | packages |
|---|---|
| toolchain | `build-essential gfortran cmake make pkg-config` |
| ymake | `tcsh csh xutils-dev` (makedepend), `byacc flex libfl-dev` |
| X11 / graphics | `libx11-dev libxext-dev libxt-dev libxaw7-dev libxmu-dev libxrender-dev libsm-dev libice-dev libcairo2-dev libpixman-1-dev libfreetype6-dev libfontconfig1-dev libexpat1-dev libpng-dev zlib1g-dev libbz2-dev libjpeg-dev` |
| data formats | `libnetcdf-dev netcdf-bin libhdf5-dev libaec-dev libhdf4-alt-dev libhe5-hdfeos-dev libgctp-dev libcurl4-openssl-dev` |
| analysis | `libudunits2-dev libgsl-dev libgdal-dev libproj-dev` |
| tests / tools | `imagemagick file ed` (`ng4ex` edits example scripts with `ed`) |

JasPer is not packaged for 20.04, so it is built from source:

```bash
curl -fsSL https://github.com/jasper-software/jasper/archive/refs/tags/version-2.0.33.tar.gz | tar -xz --strip-components=1
cmake -S . -B build -DCMAKE_INSTALL_PREFIX=/usr/local -DCMAKE_BUILD_TYPE=Release \
      -DJAS_ENABLE_SHARED=ON -DJAS_ENABLE_DOC=OFF -DJAS_ENABLE_OPENGL=OFF
cmake --build build -j && cmake --install build && ldconfig
```

Library locations that `Site.local.in` relies on (Ubuntu 20.04):

| lib | headers | libs / link flags |
|---|---|---|
| HDF5 serial | `/usr/include/hdf5/serial` | default path, `-lhdf5_serial_hl -lhdf5_serial -lsz` (no `-L…/x86_64-linux-gnu/…`: see troubleshooting) |
| HDF4 alt | `/usr/include/hdf` | `/usr/lib`, `-lmfhdfalt -ldfalt` |
| HDF-EOS5 | `/usr/include/hdf-eos5` (**must be last**: it ships its own `proj.h`) | `-lhe5_hdfeos -lgctp` |
| GDAL | `/usr/include/gdal` | `-lgdal -lproj` |
| JasPer | `/usr/local/include` | `/usr/local/lib`, `-ljasper` |

### 3. Configure and compile (`build` stage, `docker/build-ncl.sh`)

The script runs on a copy of the tree at `/build/ncl` and installs into
`NCARG_ROOT=/opt/ncl`:

1. **Sanity:** stop if the tree has CRLF endings. Add
   `-fallow-argument-mismatch` when gfortran is 10 or newer.
2. **Container-local fixups:** fix the yMakefile sed delimiters, and drop the
   `inmem_` line from g2clib (see PLAN.md).
3. **g2clib:** `make -C external/g2clib-1.6.0` builds `libgrib2c.a` with PNG
   and JPEG2000 support.
4. **`config/Site.local`:** generated from `docker/Site.local.in`. This file
   holds the feature switches (`BuildHDF4`, `BuildGRIB2`, ...), the link
   libraries, include/lib search paths, `byacc`/`-lfl`, and the overridden
   `CcOptions` (`-fcommon -D_DEFAULT_SOURCE -DACCEPT_USE_OF_DEPRECATED_PROJ_API_H`) and
   `FcOptions`.
5. **`./config/ymkmf`** generates the top-level Makefile, which is what
   `./Configure` would do.
6. **`make Everything`** runs `Makefiles`, `clean`, `includes`, `depend`,
   `all` and `install`. The log goes to
   `/opt/ncl/share/ncl-harness/make-everything.log`.
7. **Verify:** check that the required binaries (`ncl`, `ncargf77`, `ctrans`,
   `WRAPIT`, ...), libraries and `lib/ncarg/*` data directories exist, and
   that `ldd ncl` reports no missing libraries. ymake's recursive make does not
   reliably report failures, so the build is judged on these artifacts.

To change features, edit `docker/Site.local.in` and rebuild. For example, set
`#define BuildGDAL 0` together with `#define GDALlib`.

The same script works outside Docker on an Ubuntu 20.04 machine or WSL distro
that has the packages above:
`bash harness/docker/build-ncl.sh "$PWD/copy-of-tree" "$HOME/ncl"`. It
modifies the tree it is given, so pass it a copy.

### 4. Runtime image

`runtime` = `deps` + `/opt/ncl` + `/src/ncl` (the pristine source that was
compiled) + `/opt/ncl-harness/tests`. `NCARG_ROOT` and `PATH` are preset. The
git SHA is in the OCI label `org.opencontainers.image.revision` and in
`/opt/ncl/BUILD_INFO`.

### 5. Evaluate (`tests/run-tests.sh`)

| group | test | checks |
|---|---|---|
| install | `install_version` | `ncl -V` equals `./version` of the source |
| | `install_layout` | key files exist, `ldd ncl` is fully resolved |
| NCL | `ncl_core` | arrays, reductions, `#` matmul, strings, `_FillValue`, coordinate subscripting |
| | `ncl_math` | linint1, regline, FFT round trip, LAPACK inverse, gc_latlon, natgrid, cd_/ut_calendar (udunits2), EEMD (GSL) |
| | `ncl_netcdf` | classic + NetCDF-4/deflate write/read round trip, checked with `ncdump -k`; shipped sample file |
| | `ncl_grib` | GRIB1 + three GRIB2 sample files installed in `lib/ncarg/data/grb` (g2clib/JasPer/PNG) |
| | `ncl_hdf` | HDF4 SD, HDF-EOS2 granule via HDF4, HDF-EOS5, native HDF5 driver on a plain HDF5 file generated with `h5cc` |
| | `ncl_gdal` | `states.shp` via OGR |
| | `ncl_graphics` | contour map to PNG/PDF/PS/NCGM, plus an XY plot; checks file magic |
| tools | `tool_ncl_filedump` | `ncl_filedump` on a sample file |
| | `tool_wrapit` | compile a Fortran routine with `WRAPIT` and call it from NCL |
| | `tool_ncargex_ctrans` | NCAR Graphics Fortran example via `ncargf77`, NCGM converted to PS with `ctrans` |
| | `tool_ng4ex` | bundled NCL example driver, `ng4ex -W png xy01n` |
| examples | `nug_*` | first `NUG_LIMIT` (default 12) runnable NCL User Guide scripts from the source tree (no ESMF); each must produce a PNG. Scripts whose input data NCL does not ship report **SKIP** (not counted) |

Results go to `runs/<id>/test-results/` (`summary.md`, `summary.tsv`,
per-test logs, and the rendered PNG/PDF files in `artifacts/`).

Run the evaluator on its own against any image:

```bash
harness/harness.sh test ncl-local:latest
docker run --rm -v "$PWD/out:/results" -e NUG_LIMIT=40 ncl-local:latest \
       /opt/ncl-harness/tests/run-tests.sh /results
```

## Tracking changes

Typical loop after editing NCL source:

```bash
vim ni/src/ncl/SomeFile.c
harness/harness.sh all          # -> image ncl-local:<rev>-dirty-<hash>, run recorded
git commit -am "fix ..."
harness/harness.sh all          # -> image ncl-local:<newrev>
harness/harness.sh history      # which revision built / passed what
```

Each `runs/<run-id>/` holds:

| file | content |
|---|---|
| `manifest.env` | run id, git rev/branch/dirty, image tag, base image, build/test status, durations |
| `git-status.txt`, `git-diff.stat`, `source.patch` | the uncommitted changes that were built |
| `build.log` | full `docker build` output |
| `build-info/` | generated `Site.local`, `make-everything.log`, `make-errors.txt`, `make-info.txt`, `ncl-ldd.txt` |
| `test.log`, `test-results/` | evaluator output |

`runs/index.tsv` is the one-line-per-run history and is the only run file
tracked by git.

Comparing two source states: `diff runs/A/source.patch runs/B/source.patch`,
or `git diff <revA> <revB>` using the revisions from `index.tsv`. Compare
`test-results/summary.tsv` to see which tests changed.

## Build time and incremental work

Any source change invalidates the `COPY` layer, so `docker build` recompiles
everything. The `deps` layer stays cached. For fast edit-compile cycles, keep
a dev container with a build tree:

```bash
docker run -d --name ncl-dev -v "$(pwd -W 2>/dev/null || pwd):/repo:ro" ncl-local-deps:focal sleep infinity
docker exec ncl-dev bash -c 'mkdir -p /build/ncl /build/harness && cd /repo &&
    tar --exclude=.git -cf - . | tar -xf - -C /build/ncl && cp harness/docker/* /build/harness/ &&
    bash /build/harness/build-ncl.sh /build/ncl /opt/ncl'
# after editing a file on the host, copy it in and rebuild just that directory:
docker cp ni/src/ncl/Foo.c ncl-dev:/build/ncl/ni/src/ncl/Foo.c
docker exec -w /build/ncl/ni/src/ncl ncl-dev make && docker exec -w /build/ncl/ni/src/ncl ncl-dev make install
```

(`ncl-local-deps:focal` is built with
`docker build -f harness/docker/Dockerfile --target deps -t ncl-local-deps:focal .`)

## Troubleshooting

| symptom | cause / fix |
|---|---|
| `build-ncl.sh: CRLF line endings` | see step 1 |
| `enc_jpeg2000.c: no member named 'inmem_'` | fixup 2 did not run, or a different g2clib is in use |
| `proj_api.h: No such file` | base image has PROJ 8 or newer (Ubuntu 22.04+). Use 20.04 |
| `multiple definition of ...` at link | gcc 10 or newer without `-fcommon`. Check `CcOptions` in Site.local |
| `Type mismatch in argument` (gfortran) | gfortran 10 or newer. Needs `-fallow-argument-mismatch` (added automatically) |
| `cannot find -lhdf5` / paths like `/usr/lib/1-1-gnu/...` | ymake runs Site.local through cpp, which predefines `x86_64` and `linux` as `1`. Never put those words in Site.local.in |
| `ncl` segfaults opening any HDF5 file (`_addH5address` / `NrmStringToQuark` in gdb) | `strdup()` is implicitly declared under `-ansi -D_XOPEN_SOURCE`, which truncates 64-bit pointers. Fixed by `-D_DEFAULT_SOURCE` in `CcOptions`. `build-info/pointer-truncation-warnings.txt` must be empty |
| `ng4ex -W png` still tries X11 | `ed` is missing (ng4ex edits scripts with it and hides errors) |
| missing `bin/xxx` after build | search `build-info/make-errors.txt`, then look up the first error in `make-everything.log` |
