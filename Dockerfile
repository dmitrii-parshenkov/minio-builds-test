# MinIO Dockerfile based on official build process
# Supports building from source for any release version
# * Build layer courtesy of https://github.com/coollabsio/minio

ARG MINIO_VERSION=latest
ARG TARGETARCH

# Build stage - compile MinIO from source
FROM golang:1.24-alpine AS builder

ARG MINIO_VERSION
ARG TARGETARCH

ENV GOPATH=/go
ENV CGO_ENABLED=0

WORKDIR /workspace

# Install build dependencies and minisign
RUN apk add -U --no-cache ca-certificates && \
  apk add -U --no-cache git && \
  apk add -U --no-cache make && \
  apk add -U --no-cache curl && \
  apk add -U --no-cache bash && \
  go install aead.dev/minisign/cmd/minisign@v0.2.1

# Clone MinIO source code at the specified version
RUN git clone https://github.com/minio/minio.git . && \
  if [ "$MINIO_VERSION" != "latest" ]; then \
  echo "Checking out version: $MINIO_VERSION" && \
  git checkout ${MINIO_VERSION}; \
  else \
  echo "Building from latest master"; \
  fi

# Get commit info and prepare version variables for ldflags
RUN COMMIT_ID=$(git rev-parse HEAD) && \
  SHORT_COMMIT_ID=$(git rev-parse --short=12 HEAD) && \
  COMMIT_TIME=$(git show -s --format=%ci HEAD) && \
  # Extract release tag: try git first, fallback to MINIO_VERSION, then DEVELOPMENT tag
  RELEASE_TAG=$(git describe --tags --exact-match 2>/dev/null || echo "${MINIO_VERSION}") && \
  if [ "$RELEASE_TAG" = "latest" ]; then \
  RELEASE_TAG="DEVELOPMENT.$(date -u +%Y-%m-%dT%H-%M-%SZ)"; \
  fi && \
  # Convert release tag to RFC3339 timestamp format for Version field
  # Example: RELEASE.2025-09-07T16-13-09Z -> 2025-09-07T16:13:09Z
  VERSION_TIME=$(echo ${RELEASE_TAG} | sed 's/RELEASE\.//' | sed 's/T/ /' | sed 's/-/:/3' | sed 's/-/:/3' | sed 's/ /T/') && \
  COPYRIGHT_YEAR=$(date -d "${COMMIT_TIME}" +%Y 2>/dev/null || date -j -f "%Y-%m-%d %H:%M:%S %z" "${COMMIT_TIME}" +%Y 2>/dev/null || date +%Y) && \
  echo "Building MinIO version: $RELEASE_TAG commit: $SHORT_COMMIT_ID" && \
  echo "Version time: $VERSION_TIME" && \
  echo "Commit ID: $COMMIT_ID" && \
  echo "Copyright year: $COPYRIGHT_YEAR"

# Build MinIO binary with all proper version flags matching official build
RUN COMMIT_ID=$(git rev-parse HEAD) && \
  SHORT_COMMIT_ID=$(git rev-parse --short=12 HEAD) && \
  COMMIT_TIME=$(git show -s --format=%ci HEAD) && \
  # Extract release tag: try git first, fallback to MINIO_VERSION, then DEVELOPMENT tag
  RELEASE_TAG=$(git describe --tags --exact-match 2>/dev/null || echo "${MINIO_VERSION}") && \
  if [ "$RELEASE_TAG" = "latest" ]; then \
  RELEASE_TAG="DEVELOPMENT.$(date -u +%Y-%m-%dT%H-%M-%SZ)"; \
  fi && \
  # Convert release tag to RFC3339 timestamp format for Version field
  VERSION_TIME=$(echo ${RELEASE_TAG} | sed 's/RELEASE\.//' | sed 's/T/ /' | sed 's/-/:/3' | sed 's/-/:/3' | sed 's/ /T/') && \
  COPYRIGHT_YEAR=$(date -d "${COMMIT_TIME}" +%Y 2>/dev/null || date -j -f "%Y-%m-%d %H:%M:%S %z" "${COMMIT_TIME}" +%Y 2>/dev/null || date +%Y) && \
  CGO_ENABLED=0 go build -trimpath \
  -ldflags "-s -w \
  -X github.com/minio/minio/cmd.Version=${VERSION_TIME} \
  -X github.com/minio/minio/cmd.ReleaseTag=${RELEASE_TAG} \
  -X github.com/minio/minio/cmd.CommitID=${COMMIT_ID} \
  -X github.com/minio/minio/cmd.ShortCommitID=${SHORT_COMMIT_ID} \
  -X github.com/minio/minio/cmd.CopyrightYear=${COPYRIGHT_YEAR}" \
  -o /usr/bin/minio .

# Verify the binary works
RUN /usr/bin/minio --version

# Download MinIO Client (mc) binary and signature files
RUN curl -s -q https://dl.min.io/client/mc/release/linux-${TARGETARCH}/mc -o /usr/bin/mc && \
  curl -s -q https://dl.min.io/client/mc/release/linux-${TARGETARCH}/mc.minisig -o /usr/bin/mc.minisig && \
  curl -s -q https://dl.min.io/client/mc/release/linux-${TARGETARCH}/mc.sha256sum -o /usr/bin/mc.sha256sum && \
  chmod +x /usr/bin/mc

# Verify mc binary signature using MinIO public key
RUN /go/bin/minisign -Vqm /usr/bin/mc -x /usr/bin/mc.minisig -P RWTx5Zr1tiHQLwG9keckT0c45M3AGeHD6IvimQHpyRywVWGbP1aVSGav

# Verify mc binary works
RUN /usr/bin/mc --version

FROM cgr.dev/chainguard/wolfi-base:latest AS final
ENV LANG="C.UTF-8"

RUN apk add --no-cache wget bash tzdata
RUN mkdir /data && chmod 777 /data

COPY --from=builder /workspace/CREDITS /licenses/CREDITS
COPY --from=builder /workspace/LICENSE /licenses/LICENSE
COPY --from=builder --chmod=777 /usr/bin/minio /usr/bin/
COPY --from=builder --chmod=777 /usr/bin/mc /usr/bin/

VOLUME ["/data"]
USER nonroot

ENTRYPOINT ["minio"]
CMD ["server", "/data"]
