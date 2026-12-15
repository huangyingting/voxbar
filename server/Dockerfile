# Build: docker build -t voxbar-server .
FROM golang:1.26-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
ARG VERSION=dev
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w -X main.version=${VERSION}" -o /voxbar-server ./cmd/voxbar-server

FROM gcr.io/distroless/static-debian12:nonroot
ARG VERSION=dev
LABEL org.opencontainers.image.title="voxbar-server" \
      org.opencontainers.image.description="VoxBar Cloud: accounts, plans, billing and AI routing for the VoxBar app" \
      org.opencontainers.image.source="https://github.com/huangyingting/voxbar" \
      org.opencontainers.image.version="${VERSION}"
COPY --from=build /voxbar-server /voxbar-server
COPY config /config
ENV VOXBAR_MODELS_CONFIG=/config/models.yaml
EXPOSE 8080
ENTRYPOINT ["/voxbar-server"]
