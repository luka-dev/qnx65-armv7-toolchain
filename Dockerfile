# syntax=docker/dockerfile:1.7
# Polyglot QNX 6.5 / ARMv7 (armle-v7) cross-toolchain: C/C++ + Go + Rust.
# Single multi-stage build on Debian 13 (trixie-slim) with full GNU binutils 2.47.
#
# Clean, one-tag-per-image scheme:
#
#   TAG       STAGE        WHAT
#   :latest   full         GCC 15.3 + binutils 2.47 + Go + Rust (default modern stack)
#   :15       base-env     GCC 15.3 + binutils 2.47 (C23 / C++23 / LTO)
#   :go       with-go      :15 + Go GOOS=qnx GOARCH=arm
#   :rust     with-rust    :15 + Rust full-std (armv7-unknown-nto-qnx650)
#   :8.5      env-8.5      GCC 8.5.0 + binutils 2.47 (compat C/C++17 for mib2q emu / legacy)
#   :qemu     qemu-runner  lightweight qemu-system-arm runner for tests/qemu-run.sh

# -------------------- base: QNX 6.5 SDP (sysroot + host tools) -----------------
# Pinned by digest for reproducible builds (Debian 13 trixie-slim).
FROM --platform=linux/amd64 debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS qnx-sdp
RUN dpkg --add-architecture i386 && apt-get update && \
    apt-get install -y --no-install-recommends \
        libc6:i386 libstdc++6:i386 zlib1g:i386 \
        libgmp10 libmpfr6 libmpc3 make gcc libc6-dev \
        ca-certificates curl xz-utils && \
    rm -rf /var/lib/apt/lists/*

COPY sdp/ /opt/qnx650/

ENV QNX_HOST=/opt/qnx650/host/linux/x86 \
    QNX_TARGET=/opt/qnx650/target/qnx6 \
    QNX_CONFIGURATION=/opt/qnx650/etc/qnx \
    PATH=/opt/qnx650/host/linux/x86/usr/bin:/usr/bin:/bin \
    LD_LIBRARY_PATH=/opt/qnx650/host/linux/x86/usr/lib

# ------------------ binutils-build: full GNU binutils 2.47 ---------------------
FROM qnx-sdp AS binutils-build
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential flex bison file && \
    rm -rf /var/lib/apt/lists/*
COPY binutils/ /opt/binutils-src/
ARG BINUTILS_VER=2.47
ARG BINUTILS_SHA256=154ab23b60070e8f27013c22977f1129425d67d1e8acd6e13010e617811e4cff
RUN curl -fsSL "https://ftp.gnu.org/gnu/binutils/binutils-${BINUTILS_VER}.tar.xz" -o /tmp/binutils.tar.xz && \
    echo "${BINUTILS_SHA256}  /tmp/binutils.tar.xz" | sha256sum -c - && \
    bash /opt/binutils-src/build.sh /tmp/binutils.tar.xz /binutils-out && \
    rm -rf /tmp/binutils.tar.xz /tmp/binutilsbuild

# ------------------ qnx-binutils: SDP + binutils 2.47 active -------------------
# Stock 2.19 tools stay reachable as arm-unknown-nto-qnx6.5.0eabi-*-2.19.
FROM qnx-sdp AS qnx-binutils
ARG BINUTILS_VER=2.47
COPY --from=binutils-build /binutils-out /tmp/binutils-out
RUN set -eux; \
    TGT=arm-unknown-nto-qnx6.5.0eabi; \
    BIN=/opt/qnx650/host/linux/x86/usr/bin; \
    TDIR=/opt/qnx650/host/linux/x86/usr/$TGT; \
    mkdir -p "$TDIR/bin" "$TDIR/lib"; \
    cp -a /tmp/binutils-out/$TGT/lib/ldscripts "$TDIR/lib/"; \
    for t in as ld ld.bfd ar ranlib nm strip objcopy objdump readelf addr2line c++filt size strings; do \
        [ -x "/tmp/binutils-out/bin/$TGT-$t" ] || continue; \
        cp -a "/tmp/binutils-out/bin/$TGT-$t" "$BIN/$TGT-$t-${BINUTILS_VER}"; \
        ln -sf "$TGT-$t-${BINUTILS_VER}" "$BIN/$TGT-$t"; \
        ln -sf "$TGT-$t-${BINUTILS_VER}" "$BIN/ntoarmv7-$t"; \
        ln -sf "$BIN/$TGT-$t-${BINUTILS_VER}" "$TDIR/bin/$t"; \
    done; \
    rm -rf /tmp/binutils-out; \
    "$BIN/$TGT-as" --version | head -1; \
    "$BIN/$TGT-ld" --version | head -1

# --------------------------- gcc-15-build: GCC 15.3.0 from source --------------
# Latest supported modern compiler (C23 / C++23 / LTO) - backs :15, :go, :rust, :latest.
FROM qnx-binutils AS gcc-15-build
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential libgmp-dev libmpfr-dev libmpc-dev flex bison texinfo file && \
    rm -rf /var/lib/apt/lists/*
COPY gcc/15/build.sh /opt/gcc15-src/build.sh
COPY gcc/15/port/    /opt/gcc15-src/port/
ARG GCC15_VER=15.3.0
ARG GCC15_SHA256=fa59c1beef8995f27c4d71c1df227587189315d3e6faff1bb4306e61b0c530eb
RUN curl -fsSL "https://ftp.gnu.org/gnu/gcc/gcc-${GCC15_VER}/gcc-${GCC15_VER}.tar.xz" -o /tmp/gcc15.tar.xz && \
    echo "${GCC15_SHA256}  /tmp/gcc15.tar.xz" | sha256sum -c - && \
    bash /opt/gcc15-src/build.sh /tmp/gcc15.tar.xz /gcc15-out && \
    rm -rf /tmp/gcc15.tar.xz /tmp/gccbuild

# ---------------- base-15: GCC 15.3.0 + binutils 2.47 --------------------------
FROM qnx-binutils AS base-15
COPY --from=gcc-15-build /gcc15-out /opt/qnx650/host/linux/x86/usr
RUN arm-unknown-nto-qnx6.5.0eabi-gcc --version | head -1 && \
    arm-unknown-nto-qnx6.5.0eabi-as  --version | head -1 && \
    arm-unknown-nto-qnx6.5.0eabi-ld  --version | head -1

# --------------------------- go-build: GOOS=qnx port from source ---------------
# Builds vanilla upstream Go 1.27.5 + our compact go-port/ (32 *qnx* overlay
# files + ~34 KB patch). Upgrading Go is a version + SHA256 bump here.
FROM qnx-sdp AS go-build
RUN apt-get update && apt-get install -y --no-install-recommends patch && \
    rm -rf /var/lib/apt/lists/*
ARG GO_VER=1.27.5
ARG GO_SRC_SHA256=72b8bac669666b1a72706f0703babf8936f316183afd4cdc479adb2a59b34779
ARG GO_BOOTSTRAP_SHA256=174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91
COPY go-port/ /opt/go-port/
RUN curl -fsSL "https://go.dev/dl/go${GO_VER}.src.tar.gz" -o /tmp/go-src.tar.gz && \
    echo "${GO_SRC_SHA256}  /tmp/go-src.tar.gz" | sha256sum -c - && \
    curl -fsSL "https://go.dev/dl/go${GO_VER}.linux-amd64.tar.gz" -o /tmp/go-boot.tar.gz && \
    echo "${GO_BOOTSTRAP_SHA256}  /tmp/go-boot.tar.gz" | sha256sum -c - && \
    bash /opt/go-port/build.sh /tmp/go-src.tar.gz /tmp/go-boot.tar.gz /opt/go && \
    rm -rf /tmp/go-src.tar.gz /tmp/go-boot.tar.gz /opt/go-port

# --------------------------- rust-build: nightly + rust-src --------------------
FROM qnx-sdp AS rust-build
ENV RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo
ARG RUST_NIGHTLY=nightly-2026-12-15
ARG RUST_LIBC_VER=0.2.191
ARG RUST_LIBC_SHA256=65cd87c9a6d60536580b316ad985726104730a5151c99845f2490428ef91240a
RUN curl -fsSL https://sh.rustup.rs | \
        sh -s -- -y --default-toolchain "${RUST_NIGHTLY}" --profile minimal --component rust-src && \
    /opt/cargo/bin/rustup --version && \
    rm -rf /opt/cargo/registry/cache
ENV PATH=/opt/cargo/bin:/opt/qnx650/host/linux/x86/usr/bin:/usr/bin:/bin
COPY rust/ /opt/rust/
RUN curl -fsSL "https://static.crates.io/crates/libc/libc-${RUST_LIBC_VER}.crate" -o /tmp/libc.crate && \
    echo "${RUST_LIBC_SHA256}  /tmp/libc.crate" | sha256sum -c - && \
    mkdir -p /opt/rust/libc-qnx65 && \
    tar -xzf /tmp/libc.crate --strip-components=1 -C /opt/rust/libc-qnx65 && \
    rm -f /tmp/libc.crate && \
    cd /opt/rust && bash port/apply_std_port.sh && \
    chmod -R a+rX /opt/rustup /opt/cargo /opt/rust

# ------------------- base-env (:15): GCC 15.3 + build tooling ------------------
FROM base-15 AS base-env
ENV PATH=/opt/qnx650/host/linux/x86/usr/bin:/usr/local/bin:/usr/bin:/bin \
    LD_LIBRARY_PATH=/opt/qnx650/host/linux/x86/usr/lib
RUN apt-get update && apt-get install -y --no-install-recommends \
        cmake meson ninja-build pkg-config file && \
    rm -rf /var/lib/apt/lists/*
COPY tools/ /opt/tools/
RUN ln -sf /opt/tools/qcc/bin/qcc /opt/qnx650/host/linux/x86/usr/bin/qcc
COPY cross/ /opt/qnx-cross/
RUN sh /opt/qnx-cross/patch-sysroot.sh
COPY entrypoint.sh /usr/local/bin/entrypoint
RUN chmod +x /usr/local/bin/entrypoint
WORKDIR /src
ENTRYPOINT ["/usr/local/bin/entrypoint"]
CMD ["bash"]

# --------------------------- with-go (:go): :15 + Go ---------------------------
FROM base-env AS with-go
COPY --from=go-build /opt/go /opt/go
ENV GOROOT=/opt/go GOTOOLCHAIN=local PATH=/opt/go/bin:${PATH}

# ------------------------- with-rust (:rust): :15 + Rust -----------------------
FROM base-env AS with-rust
COPY --from=rust-build /opt/rustup /opt/rustup
COPY --from=rust-build /opt/cargo  /opt/cargo
COPY --from=rust-build /opt/rust   /opt/rust
ENV RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo PATH=/opt/cargo/bin:${PATH}
RUN cd /opt/rust/shim && \
    arm-unknown-nto-qnx6.5.0eabi-gcc -c unwind_shim.c -o unwind_shim.o && \
    arm-unknown-nto-qnx6.5.0eabi-ar rcs libqnxunwind.a unwind_shim.o && \
    printf '#!/bin/sh\nexec /opt/rust/build_std.sh "$@"\n' > /usr/local/bin/build-std && \
    ln -sf /opt/rust/qnx-cargo /usr/local/bin/qnx-cargo && \
    chmod +x /usr/local/bin/build-std /opt/rust/qnx-cargo /opt/rust/build_std.sh /opt/rust/qnx-cc && \
    CARGO_TARGET_DIR=/tmp/warm-target \
        qnx-cargo build --release --manifest-path /opt/rust/tests/stdhello/Cargo.toml && \
    rm -rf /tmp/warm-target /opt/rust/tests/stdhello/Cargo.lock && \
    chmod -R a+rX /opt/cargo && \
    chmod a+rwx /opt/cargo && \
    chmod -R a+rwX /opt/cargo/registry && \
    find /opt/cargo -maxdepth 1 -name '.package-cache*' -exec chmod a+rw {} +

# ------------------------------- full (:latest): :15 + Go + Rust ---------------
FROM with-rust AS full
COPY --from=go-build /opt/go /opt/go
ENV GOROOT=/opt/go GOTOOLCHAIN=local PATH=/opt/go/bin:${PATH}

# ------------------- qemu-runner (:qemu): lightweight QNX 6.5 QEMU host --------
FROM --platform=linux/amd64 debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS qemu-runner
RUN apt-get update && apt-get install -y --no-install-recommends \
        qemu-system-arm ipxe-qemu python3 && \
    rm -rf /var/lib/apt/lists/*
ENTRYPOINT ["qemu-system-arm"]

# --------------------------- gcc-8.5-build: GCC 8.5.0 compat -------------------
# Compat C/C++17 compiler (for mib2q emu, RetroArch, legacy C, 4.4-compatible
# plugins). Placed after `full` so building :15/:go/:rust/:latest never builds 8.5.
FROM qnx-binutils AS gcc-8.5-build
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential libgmp-dev libmpfr-dev libmpc-dev flex bison texinfo file && \
    rm -rf /var/lib/apt/lists/*
COPY gcc/build.sh /opt/gcc-src/build.sh
COPY gcc/port/   /opt/gcc-src/port/
ARG GCC_VER=8.5.0
ARG GCC_SHA256=d308841a511bb830a6100397b0042db24ce11f642dab6ea6ee44842e5325ed50
RUN curl -fsSL "https://ftp.gnu.org/gnu/gcc/gcc-${GCC_VER}/gcc-${GCC_VER}.tar.xz" -o /tmp/gcc.tar.xz && \
    echo "${GCC_SHA256}  /tmp/gcc.tar.xz" | sha256sum -c - && \
    bash /opt/gcc-src/build.sh /tmp/gcc.tar.xz /gcc-out && \
    rm -rf /tmp/gcc.tar.xz /tmp/gccbuild

FROM qnx-binutils AS base-8.5
COPY --from=gcc-8.5-build /gcc-out /opt/qnx650/host/linux/x86/usr
RUN arm-unknown-nto-qnx6.5.0eabi-gcc --version | head -1 && \
    arm-unknown-nto-qnx6.5.0eabi-as  --version | head -1 && \
    arm-unknown-nto-qnx6.5.0eabi-ld  --version | head -1

FROM base-8.5 AS env-8.5
ENV PATH=/opt/qnx650/host/linux/x86/usr/bin:/usr/local/bin:/usr/bin:/bin \
    LD_LIBRARY_PATH=/opt/qnx650/host/linux/x86/usr/lib
RUN apt-get update && apt-get install -y --no-install-recommends \
        cmake meson ninja-build pkg-config file && \
    rm -rf /var/lib/apt/lists/*
COPY tools/ /opt/tools/
RUN ln -sf /opt/tools/qcc/bin/qcc /opt/qnx650/host/linux/x86/usr/bin/qcc
COPY cross/ /opt/qnx-cross/
RUN sh /opt/qnx-cross/patch-sysroot.sh
COPY entrypoint.sh /usr/local/bin/entrypoint
RUN chmod +x /usr/local/bin/entrypoint
WORKDIR /src
ENTRYPOINT ["/usr/local/bin/entrypoint"]
CMD ["bash"]
