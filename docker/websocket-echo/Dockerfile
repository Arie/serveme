# WebSocket echo server for the /ping latency tester, see src/main.rs.
#
# Used by config/deploy.ws-echo.yml (regional /ping) and pushed
# separately to Docker Hub for DockerHostSetupService cloud hosts.
FROM rust:1.101.0-alpine3.25 AS build

# Puts the list of crates in the binary, where trivy reads it.
RUN cargo install cargo-auditable --locked --version 0.7.8

WORKDIR /src
COPY Cargo.toml Cargo.lock ./
COPY src ./src
RUN cargo auditable build --release --locked

FROM scratch
COPY --from=build /src/target/release/websocket-echo /websocket-echo

ENV BIND_PORT=8083 \
    BIND_ADDRESS=0.0.0.0

USER 65534:65534
EXPOSE 8083
ENTRYPOINT ["/websocket-echo"]
