# Planner: how NCL is built from this repository

## Starting point

* This repo (`ncl-source-code`) is the NCL 6.6.2 source tree (NCAR/ncl tag
  `6.6.2`, the final release; NCL is in maintenance mode / archived upstream).
  It was imported from `https://github.com/NCAR/ncl` with LF line endings
  preserved; the upstream `README.md` is kept as `README.upstream.md`.
* The build system is NCAR's **ymake** (csh + `cpp -traditional` generating
  Makefiles from `yMakefile`s), configured by `config/LINUX` (system) and
  `config/Site.local` (site). The interactive `./Configure` script only writes
  `config/Site.local` and runs `config/ymkmf`; the harness does both
  non-interactively.

## Decision: Docker container, not a bare WSL install

| option | pros | cons |
|---|---|---|
| WSL Ubuntu directly | no image overhead | pollutes the distro, not reproducible, hard to rebuild clean, results depend on what else is installed |
| **Docker (chosen)** | reproducible, disposable, one tagged image per source state, image carries NCL + its executables + the exact source it was built from | ~2 GB image, full rebuild after a source change |

Docker Desktop already runs on the WSL2 backend here, so WSL is still what
executes the build. Nothing is installed into the user's Ubuntu distro.

## Decision: base image Ubuntu 20.04

NCL 6.6.2 (2019) predates several upstream breaking changes. On 20.04 every
dependency comes from apt except JasPer, and **no NCL source file has to be
patched**:

| issue | 20.04 | 22.04+ |
|---|---|---|
| gcc 10+ defaults to `-fno-common` (duplicate globals in NCL) | gcc 9 (`-fcommon` also set) | needs `-fcommon` |
| gfortran 10+ rejects argument mismatches | gfortran 9 | needs `-fallow-argument-mismatch` (auto-added) |
| `nfp/TransformCoordinate.c` uses `proj_api.h` | PROJ 6.3 still ships it | removed in PROJ 8: **source change required** |
| JasPer | build from source | build from source |

`--base ubuntu:22.04` is accepted by the harness and the compiler flags adapt,
but the PROJ API change means it will not build without a source patch.

## Feature set

| feature | status | provided by |
|---|---|---|
| NetCDF 3/4 | on | libnetcdf-dev 4.7.3 |
| HDF5 | on | libhdf5-dev 1.10 (serial) |
| HDF4 | on | libhdf4-alt-dev (netCDF-2 symbols renamed, no clash with libnetcdf) |
| HDF-EOS5 | on | libhe5-hdfeos-dev + libgctp-dev |
| HDF-EOS2 | **off** | Ubuntu's libhdfeos links the non-alt HDF4, whose netCDF symbols clash with libnetcdf |
| GRIB1 | on | built in |
| GRIB2 | on | bundled `external/g2clib-1.6.0` + JasPer 2.0.33 + libpng |
| GDAL/OGR (shapefiles, KML) | on | libgdal-dev 3.0 + libproj-dev 6.3 |
| udunits2 | on | libudunits2-dev |
| EEMD | on | libgsl-dev |
| Cairo graphics (PNG/PDF/PS/SVG), X11 | on | libcairo2-dev, libx11/xt/xaw |
| Triangle | off | needs non-free `triangle.c` from netlib |
| ESMF regridding, V5D, OpenCL | off | not required |

## Container-local fixups (the repo is never modified)

Applied by `harness/docker/build-ncl.sh` to the copy of the tree inside the
build stage:

1. `ni/src/{scripts,ncl}/yMakefile`: `sed` delimiter `+` to `|`, the same fix
   as upstream's own `.build/conda_build.sh`.
2. `external/g2clib-1.6.0/enc_jpeg2000.c`: drop `image.inmem_=1;`. No JasPer
   release still has that member. NOAA g2clib 1.6.2+ makes the same change.
3. g2clib is compiled with its own `makefile` before ymake runs. `GRIB2lib`
   points at the resulting `libgrib2c.a`, and so does `GDALlib`, because GDAL
   embeds its own grib2c symbols.

## Roles

| role | artifact |
|---|---|
| planner | this file; `harness.sh plan` (preflight) |
| creator/generator | `docker/Dockerfile` (deps, build, runtime), `docker/build-ncl.sh`, `docker/Site.local.in` |
| documenter | `README.md` (procedure), plus the per-run records in `runs/` |
| evaluator | `tests/run-tests.sh` + `tests/ncl/*.ncl` |

## Tracking changes

* Image tag = git revision, plus `-dirty-<content-hash>` when the working tree
  has uncommitted changes. Each source state gets its own image.
* Every run writes `harness/runs/<run-id>/` with `manifest.env`, the
  `git-status.txt`/`source.patch` of uncommitted changes, `build.log`, the
  in-image `build-info/` (generated `Site.local`, `make Everything` log, error
  lines, `ldd`), and `test-results/`.
* `harness/runs/index.tsv` gets one line per run and is the only run file
  committed to git.
* The image stores the git SHA in OCI labels and `/opt/ncl/BUILD_INFO`.

## Defects found by the evaluator (first full run)

| symptom | root cause | fix (harness only, no source change) |
|---|---|---|
| `ncl` segfaults on **any** HDF5 file | `config/LINUX` compiles C with `-ansi -std=c99 -D_XOPEN_SOURCE`. glibc then hides `strdup()`, so the HDF5/HDF-EOS5 readers get an implicit `int strdup()`. Pointers above 4 GB (PIE heap) are truncated, causing a crash in `NclNewHDF5.c:_addH5address`. | `-D_DEFAULT_SOURCE` added to `CcOptions`. `build-ncl.sh` writes `pointer-truncation-warnings.txt` to catch regressions |
| `ng4ex -W png` falls back to X11 | `ng4ex` edits example scripts with `ed`, which was not installed (errors go to /dev/null) | `ed` added to the deps stage |
| NUG examples "don't have the necessary data" | those User Guide scripts need files downloaded from ncl.ucar.edu | reported as SKIP |
