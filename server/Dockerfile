FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /memoryd ./cmd/memoryd && mkdir /data

# 셸이 없는 이미지. 서버는 관리자로 켜져 디스크의 주인을 맞춘 뒤 곧바로 65532(nonroot)가 된다.
# 새로 붙인 디스크는 관리자의 것일 수 있어서다.
FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /memoryd /memoryd
COPY --from=build --chown=65532:65532 /data /data
ENV MEMORY_DIR=/data MEMORY_ADDR=:8080 MEMORY_USER=65532
VOLUME /data
EXPOSE 8080
USER 0:0
ENTRYPOINT ["/memoryd"]
