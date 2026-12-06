# veritra-notify image (M7, D139). UNREVIEWED: built with the SDK's
# unreviewed-demo gate open; never published as a release before the
# independent review and release evidence exist (D05/D20). Contract:
# docs/notify-bot.md. Build it with scripts/notify-image.sh, which packages
# only committed files (git archive) and never pushes.
#
# Static (musl) build, so the runtime image is empty apart from the binary:
# TLS roots are bundled in the binary (webpki-roots), no shell, no libc.
FROM rust:1.94.0@sha256:f17e723020f87c1b4ac4ff6d73c9dfbb7d5cb978754c76641e47337d65f61e12 AS build

ARG COMMIT=unknown
RUN apt-get update -qq \
 && apt-get install -y -qq --no-install-recommends musl-tools \
 && rm -rf /var/lib/apt/lists/* \
 && rustup target add x86_64-unknown-linux-musl
WORKDIR /src
COPY . .
RUN test "$(rustc --version | cut -d' ' -f2)" = "1.94.0"
RUN cargo build --locked --release \
      --target x86_64-unknown-linux-musl \
      -p veritra_notify --features unreviewed-demo \
 && install -D -m 0555 target/x86_64-unknown-linux-musl/release/veritra-notify /out/veritra-notify \
 && mkdir -p /out/state && chown 65532:65532 /out/state

FROM scratch
ARG COMMIT=unknown
LABEL org.opencontainers.image.revision="${COMMIT}" \
      org.opencontainers.image.title="veritra-notify" \
      org.veritra.unreviewed="true" \
      org.veritra.contract="docs/notify-bot.md"
COPY --from=build /out/veritra-notify /usr/local/bin/veritra-notify
COPY --from=build --chown=65532:65532 /out/state /state
ENV VERITRA_NOTIFY_STATE_DIR=/state
VOLUME ["/state"]
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/veritra-notify"]
CMD ["run"]
