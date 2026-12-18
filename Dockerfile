# NETIX Republisher web daemon (republisherd): hardened, minimal image.
#
#   docker build -t netix-republisher .
#   docker run -p 8080:8080 -v republisher-data:/data \
#     -e REPUBLISHER_ADMIN_PASSWORD=change-me netix-republisher
#
# The final image is distroless/static (no shell, no package manager, nonroot)
# holding one fully static musl binary with the web GUI embedded. BACnet
# broadcast discovery needs host networking (see docker-compose.bacnet.yml);
# Modbus TCP and OPC UA work on ordinary bridge networking.

# ---- build stage -----------------------------------------------------------
FROM rust:1-alpine@sha256:68c96a48cf7f805dc474b7f73379b03b79753d9894bf35d2fbdfa5c59b06e8b0 AS build
ARG TARGETARCH

# build-base/cmake/perl/linux-headers: required to compile the rustls crypto
# provider (aws-lc-sys); git: cargo fetches the netix-protocol-core crates.
RUN apk add --no-cache build-base cmake perl linux-headers git

WORKDIR /src
COPY . .

# Build a fully static binary for the *native* platform of this build stage
# (CI runs one build per architecture on native runners). Passing --target
# explicitly keeps RUSTFLAGS off build scripts/proc-macros. Refresh source
# timestamps on a layer miss so Cargo rebuilds local crates after an old checkout.
RUN --mount=type=cache,id=republisher-registry-${TARGETARCH},target=/usr/local/cargo/registry,sharing=locked \
    --mount=type=cache,id=republisher-git-${TARGETARCH},target=/usr/local/cargo/git,sharing=locked \
    --mount=type=cache,id=republisher-release-musl-web-${TARGETARCH},target=/src/target,sharing=locked \
    set -eux; \
    target="$(rustc -vV | sed -n 's/host: //p')"; \
    rustup target add "$target"; \
    find . -path ./target -prune -o -type f -exec touch {} +; \
    RUSTFLAGS="-C target-feature=+crt-static" \
      cargo build --locked --release \
      --no-default-features --features web \
      --bin republisherd --target "$target"; \
    install -D "target/$target/release/republisherd" /out/republisherd; \
    # Pre-create the config volume mountpoint owned by distroless nonroot.
    install -d -o 65532 -g 65532 /out/data

# ---- runtime stage ---------------------------------------------------------
FROM gcr.io/distroless/static-debian13:nonroot@sha256:8ce6dd87e9823c5b48dcfb2c8604714ccb351ce59607327bcc4957448da279b5

COPY --from=build /out/republisherd /usr/local/bin/republisherd
COPY --from=build --chown=65532:65532 /out/data /data

ENV REPUBLISHER_BIND=0.0.0.0:8080 \
    REPUBLISHER_CONFIG=/data/config.toml

EXPOSE 8080
VOLUME ["/data"]
USER nonroot

# No shell/curl in the image: the binary probes itself.
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD ["/usr/local/bin/republisherd", "healthcheck"]

ENTRYPOINT ["/usr/local/bin/republisherd"]
