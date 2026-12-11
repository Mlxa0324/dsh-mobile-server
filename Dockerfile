# syntax=docker/dockerfile:1

# dsh-relay 一键镜像：源码多阶段构建。
#
# 三个 stage 的分工（都是实测踩坑后的选择，详见 docs/dev-map.md A1-11）：
#   1) relay-builder: rust:1.90-slim-bookworm（glibc 2.36）编默认 gnu 目标。
#      Alpine 版 rust 的 host 是 musl，编 displaydoc 这类 proc-macro 会直接报
#      "cannot produce proc-macro ... target aarch64-unknown-linux-musl"；
#      该镜像自带 gcc 与 CA 证书；runtime 同用 bookworm（glibc 2.36），
#      避免 rust:1.90 默认 trixie（glibc 2.39）编出的二进制在 runtime 上报 GLIBC_2.39 not found。
#   2) console-builder: node:22-alpine 单独编前端（纯 JS，与 Rust 工具链解耦）。
#      若把 nodejs 塞进 rust 镜像靠 apt 装，deb.debian.org 的 node-* 依赖在本机超时。
#   3) runtime: debian:bookworm-slim 自带 glibc，跑上面编出的 gnu 二进制。

FROM rust:1.90-slim-bookworm AS relay-builder

ENV CARGO_TARGET_DIR=/cargo-target
WORKDIR /src

# 先复制依赖清单，让 Cargo 缓存层尽量复用。
COPY server/relay-core/rust/Cargo.toml server/relay-core/rust/Cargo.toml
COPY server/relay-core/rust/Cargo.lock server/relay-core/rust/Cargo.lock
COPY server/relay/rust/Cargo.toml server/relay/rust/Cargo.toml
COPY server/relay/rust/Cargo.lock server/relay/rust/Cargo.lock

RUN mkdir -p server/relay-core/rust/src server/relay/rust/src \
    && touch server/relay-core/rust/src/lib.rs server/relay/rust/src/main.rs \
    && cargo fetch --manifest-path server/relay-core/rust/Cargo.toml \
    && cargo fetch --manifest-path server/relay/rust/Cargo.toml

COPY . .

RUN cargo build --release --manifest-path server/relay/rust/Cargo.toml \
    && mkdir -p /out \
    && strip "$CARGO_TARGET_DIR/release/dsh-relay" \
    && cp "$CARGO_TARGET_DIR/release/dsh-relay" /out/dsh-relay

FROM node:22-alpine AS console-builder

WORKDIR /src/server/relay/rust/console

COPY server/relay/rust/console/package.json server/relay/rust/console/package-lock.json ./
COPY server/relay/rust/console/tsconfig.json server/relay/rust/console/tsconfig.app.json server/relay/rust/console/tsconfig.node.json server/relay/rust/console/vite.config.ts server/relay/rust/console/index.html ./
COPY server/relay/rust/console/src ./src
COPY server/relay/rust/console/scripts ./scripts

RUN npm ci --no-audit --no-fund \
    && npm run build \
    && mkdir -p /out \
    && cp -r /src/server/relay/rust/dist-console /out/dist-console

FROM debian:bookworm-slim AS runtime

LABEL org.opencontainers.image.title="dsh-relay" \
      org.opencontainers.image.description="DSH Mobile relay server"

RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates wget \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --system dshrelay \
    && useradd --system --gid dshrelay --home-dir /opt/dsh-relay dshrelay \
    && mkdir -p /opt/dsh-relay/data /opt/dsh-relay/logs /opt/dsh-relay/dist-console \
    && chown -R dshrelay:dshrelay /opt/dsh-relay

COPY --from=relay-builder /out/dsh-relay /opt/dsh-relay/dsh-relay
COPY --from=console-builder /out/dist-console /opt/dsh-relay/dist-console

USER dshrelay
WORKDIR /opt/dsh-relay

# 容器内由 compose 注入 HOST=0.0.0.0 / 密钥等运行时配置；自更新关闭，避免改写运行中的二进制。
ENV HOST=0.0.0.0 \
    PORT=18788 \
    PLATFORM_WEB_ROOT=/opt/dsh-relay/dist-console \
    PLATFORM_DB_PATH=/opt/dsh-relay/data/console.db \
    SELF_UPDATE=0

VOLUME ["/opt/dsh-relay/data", "/opt/dsh-relay/logs"]

EXPOSE 18788

HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD wget -qO- http://127.0.0.1:18788/healthz >/dev/null || exit 1

ENTRYPOINT ["/opt/dsh-relay/dsh-relay"]
