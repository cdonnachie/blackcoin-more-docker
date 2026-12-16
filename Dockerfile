# syntax=docker/dockerfile:1
#
# Blackcoin More (blackmored and blackmore-cli), built from source.
#
# The release tag is checked out and its commit compared with the one pinned here, so a
# moved tag fails the build instead of producing a different node. The build stage runs on
# the build machine and cross-compiles for the target with the source's own depends tree,
# which is far faster than building arm64 under emulation.
#
#   docker buildx build --platform linux/amd64,linux/arm64 .
#
# BLK_REF may also be a branch, to try a release before it is tagged; BLK_COMMIT still pins it.

ARG BUILD_IMAGE=debian:bookworm
ARG RUNTIME_IMAGE=debian:bookworm-slim

FROM --platform=${BUILDPLATFORM} ${BUILD_IMAGE} AS build
ARG TARGETARCH
ARG BLK_REPO=https://github.com/CoinBlack/blackcoin-more.git
ARG BLK_REF=v28.4.1
ARG BLK_COMMIT=440d76b70a27377b735030de40d8b2d59963b999

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      autoconf automake binutils bison bsdmainutils ca-certificates cmake curl g++ git libtool make \
      patch pkg-config python3 xz-utils \
      g++-aarch64-linux-gnu binutils-aarch64-linux-gnu \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /src
RUN git clone --depth=1 --branch "${BLK_REF}" "${BLK_REPO}" . \
 && test "$(git rev-parse HEAD)" = "${BLK_COMMIT}" \
 || { echo "${BLK_REF} is not ${BLK_COMMIT}" >&2; exit 1; }

RUN set -eu; \
    case "${TARGETARCH}" in \
        amd64) echo x86_64-pc-linux-gnu > /host ;; \
        arm64) echo aarch64-linux-gnu > /host ;; \
        *) echo "No build for ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    host="$(cat /host)"; \
    make -C depends -j"$(nproc)" HOST="${host}" NO_QT=1 NO_QR=1 NO_UPNP=1 NO_NATPMP=1 NO_ZMQ=1 NO_USDT=1

RUN set -eu; \
    host="$(cat /host)"; \
    ./autogen.sh; \
    ./configure --prefix=/out/usr/local CONFIG_SITE="/src/depends/${host}/share/config.site" \
        --without-gui --without-miniupnpc --without-natpmp --disable-zmq --disable-tests \
        --disable-bench --disable-fuzz-binary --disable-man --disable-gui-tests; \
    make -j"$(nproc)"; \
    make install-strip; \
    cd /out/usr/local/bin; \
    rm -f blackmore-tx blackmore-util blackmore-wallet blackmore-qt; \
    mv blackmore-cli blackmore-cli-bin

# The binaries alone: docker buildx build --target binaries --output type=local,dest=out .
FROM scratch AS binaries
COPY --from=build /out/usr/local/bin/ /

FROM ${RUNTIME_IMAGE}
ARG BLK_REF
LABEL org.opencontainers.image.title="Blackcoin More" \
      org.opencontainers.image.version="${BLK_REF}" \
      org.opencontainers.image.source="https://github.com/cdonnachie/blackcoin-more-docker" \
      org.opencontainers.image.licenses="MIT"

RUN apt-get update \
 && apt-get install -y --no-install-recommends tini \
 && rm -rf /var/lib/apt/lists/*

COPY --from=build /out/usr/local/bin/ /usr/local/bin/
COPY --chmod=0755 entrypoint.sh /usr/local/bin/entrypoint.sh
# blackmore-cli is a wrapper that supplies -datadir; the real program is blackmore-cli-bin.
COPY --chmod=0755 blackmore-cli.sh /usr/local/bin/blackmore-cli

ENV BLK_DATA=/data/blackcoin \
    HOME=/data
# P2P and RPC
EXPOSE 15714 15715
USER 1000:1000
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
