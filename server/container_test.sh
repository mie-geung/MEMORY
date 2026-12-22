#!/bin/sh
# 이미지를 만들어, 관리자 것인 디스크와 관리자로 쓴 명령 뒤에도 서버가 켜지는지 본다.
# 자기가 만든 컨테이너와 디스크(memoryd-test)만 지운다.
set -eu
cd "$(dirname "$0")"
name=memoryd-test
port=${PORT:-18080}
clean() {
  docker rm -f "$name" >/dev/null 2>&1 || true
  docker volume rm "$name" >/dev/null 2>&1 || true
}
trap clean EXIT
clean
healthy() { curl -fsS --retry 10 --retry-delay 1 --retry-all-errors "localhost:$port/healthz" >/dev/null; }
stopped() {
  docker stop "$name" >/dev/null
  test "$(docker inspect -f '{{.State.ExitCode}}' "$name")" = 0
}

docker build -q -t "$name" . >/dev/null

echo '권한이 하나도 없는 사용자로 켜진다'
docker run -d --name "$name" --user 65532:65532 --read-only --cap-drop ALL -p "$port:8080" "$name" >/dev/null
healthy
stopped
docker rm "$name" >/dev/null

echo '관리자의 것인 디스크로 켜져도 권한을 내려놓는다'
docker volume create "$name" >/dev/null
docker run --rm -v "$name:/data" alpine:3 sh -c 'echo > /data/old && chown -R 0:0 /data && chmod 700 /data'
docker run -d --name "$name" --read-only -v "$name:/data" -p "$port:8080" "$name" >/dev/null
healthy
# docker top은 pid 칸이 있어야 답한다.
docker top "$name" -eo pid,uid | awk 'NR == 2 { print $2 }' | grep -qx 65532

echo '관리자로 명령을 써도 파일은 서버의 것이고 다시 켜진다'
docker exec -u 0 "$name" /memoryd copy
docker exec -u 0 "$name" /memoryd ban AAAAAAAAAAAAAAAAAAAAAA
docker exec -u 0 "$name" /memoryd restore "$(date -u +%F)"
test -z "$(docker run --rm -v "$name:/data" alpine:3 find /data ! -user 65532)"
docker restart "$name" >/dev/null
healthy
test -n "$(docker run --rm -v "$name:/data" alpine:3 find /data/backups -name '*-before-*')"
stopped
echo '모두 통과'
