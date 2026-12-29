FROM rust:1-bookworm AS builder
WORKDIR /build
COPY Cargo.toml Cargo.lock ./
COPY src/ src/
RUN cargo build --release --locked

FROM debian:bookworm-slim
COPY --from=builder /build/target/release/genuineci-server /usr/local/bin/genuineci-server
USER 10001:10001
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/genuineci-server"]
