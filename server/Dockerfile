FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /memoryd ./cmd/memoryd && mkdir /data

# 셸도 관리자도 없는 이미지. 65532는 nonroot 사용자다.
FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /memoryd /memoryd
COPY --from=build --chown=65532:65532 /data /data
ENV MEMORY_DIR=/data MEMORY_ADDR=:8080
VOLUME /data
EXPOSE 8080
USER 65532:65532
ENTRYPOINT ["/memoryd"]
