# The image is built from committed inputs only: the vendored modules and the generated UI
# under pkg/ui/dist. No network, no module download, no UI build, no credentials. The builder
# runs on the build platform and cross-compiles for the target, so one buildx invocation
# produces every architecture from the same bytes.
FROM --platform=$BUILDPLATFORM golang:1.27.4-alpine AS go-builder

ARG TARGETOS
ARG TARGETARCH

WORKDIR /app
COPY . .
RUN GOTOOLCHAIN=local CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -mod=vendor -trimpath -o /out/podboard .

# Final runtime image
FROM alpine:3.19

# Install ca-certificates for HTTPS requests
RUN apk --no-cache add ca-certificates

# Create the non-root runtime user before anything references it.
RUN addgroup -g 1001 -S podboard && \
    adduser -u 1001 -S podboard -G podboard

# The binary lives in a world-searchable directory, root-owned and
# world-executable, so it runs under the image's own user AND under any
# arbitrary uid a Pod securityContext assigns (the k8s manifests use 65534).
# It must never sit under /root, which is mode 0700.
WORKDIR /app
COPY --from=go-builder --chmod=0755 /out/podboard /app/podboard

USER podboard
ENV HOME=/home/podboard

EXPOSE 9999

CMD ["/app/podboard"]
