# syntax=docker/dockerfile:1
#
# NCL build harness — multi-stage image.
#
#   deps    : Ubuntu + compilers + every third-party library NCL links against
#   build   : copies an NCL source tree, configures (ymake) and compiles NCL
#   runtime : deps + installed NCL (/opt/ncl) + pristine source (/src/ncl)
#             + harness test suite (/opt/ncl-harness/tests)
#
# Two build contexts:
#   main context      = the NCL source tree to compile (any checkout)
#   "harness" context = this harness/ directory (scripts + tests)
#
#   harness/harness.sh build [--src DIR]     (recommended; records the run)
#   docker build -f harness/docker/Dockerfile --build-context harness=harness -t ncl-local:dev .
#
# Files excluded from the source context: harness/docker/Dockerfile.dockerignore
#
ARG BASE_IMAGE=ubuntu:20.04

###############################################################################
FROM ${BASE_IMAGE} AS deps
ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl git patch file ed \
        build-essential gfortran cmake make pkg-config \
        tcsh csh byacc flex libfl-dev xutils-dev \
        libx11-dev libxext-dev libxt-dev libxaw7-dev libxmu-dev libxrender-dev libsm-dev libice-dev \
        libcairo2-dev libpixman-1-dev libfreetype6-dev libfontconfig1-dev libexpat1-dev \
        libpng-dev zlib1g-dev libbz2-dev libjpeg-dev libcurl4-openssl-dev \
        libnetcdf-dev netcdf-bin libhdf5-dev libaec-dev \
        libhdf4-alt-dev libhe5-hdfeos-dev libgctp-dev \
        libudunits2-dev libgsl-dev libgdal-dev libproj-dev \
        imagemagick \
    && rm -rf /var/lib/apt/lists/*

# JasPer (JPEG2000, needed by the bundled g2clib for GRIB2) is not packaged in
# Ubuntu 20.04, so build it from source into /usr/local.
# (g2clib-1.6.0 writes jas_image_t.inmem_, which no JasPer release still has;
#  build-ncl.sh drops that line exactly like NOAA g2clib >= 1.6.2 does.)
ARG JASPER_VERSION=2.0.33
RUN mkdir -p /tmp/jasper && cd /tmp/jasper \
    && curl -fsSL https://github.com/jasper-software/jasper/archive/refs/tags/version-${JASPER_VERSION}.tar.gz \
        | tar -xz --strip-components=1 \
    && cmake -S . -B build -DCMAKE_INSTALL_PREFIX=/usr/local -DCMAKE_BUILD_TYPE=Release \
        -DJAS_ENABLE_SHARED=ON -DJAS_ENABLE_DOC=OFF -DJAS_ENABLE_OPENGL=OFF \
    && cmake --build build -j"$(nproc)" && cmake --install build \
    && ldconfig && rm -rf /tmp/jasper

ENV NCARG_ROOT=/opt/ncl
ENV PATH=/opt/ncl/bin:${PATH}

###############################################################################
FROM deps AS build
ARG MAKE_JOBS=1
COPY . /build/ncl
COPY --from=harness docker/build-ncl.sh docker/Site.local.in /build/harness/
RUN bash /build/harness/build-ncl.sh /build/ncl /opt/ncl

###############################################################################
FROM deps AS runtime
ARG GIT_SHA=unknown
ARG GIT_DIRTY=unknown
ARG BUILD_ID=unknown
LABEL org.opencontainers.image.title="ncl-local" \
      org.opencontainers.image.description="NCL built from local source tree" \
      org.opencontainers.image.revision="${GIT_SHA}" \
      ncl.harness.git_dirty="${GIT_DIRTY}" \
      ncl.harness.build_id="${BUILD_ID}"

COPY --from=build /opt/ncl /opt/ncl
# Pristine copy of the exact source that was compiled (no object files).
COPY . /src/ncl
COPY --from=harness tests /opt/ncl-harness/tests
RUN printf 'git_sha=%s\ngit_dirty=%s\nbuild_id=%s\n' "${GIT_SHA}" "${GIT_DIRTY}" "${BUILD_ID}" \
        > /opt/ncl/BUILD_INFO \
    && ncl -V

WORKDIR /work
CMD ["bash"]
