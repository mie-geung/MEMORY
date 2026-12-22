# 우체국 서버

잠긴 사진을 잠깐 맡았다가 전해 주는 프로그램이에요. 내용을 열 열쇠는 휴대폰에만 있어요. 주고받는 형식은 [docs/protocol.md](../docs/protocol.md)에 있어요.

    go run ./cmd/memoryd     # http://127.0.0.1:8080
    go test -race ./...
    ./container_test.sh      # Docker로 이미지까지 볼 때

맡은 것은 `data/`에 저장해요(`memory.db`, `blobs/`, `backups/`). `deleted`에는 '모두 지우기'를 한 이름표를 알아볼 수 없게 바꾼 값과 시각이 14일 남고, `banned`에는 막은 이름표가 있어요.

| 환경 변수 | 뜻 | 없으면 |
|---|---|---|
| `MEMORY_DIR` | 저장하는 폴더 | `data` |
| `MEMORY_USER` | 관리자(root)로 켜졌을 때 대신 쓸 사용자 번호. 저장하는 폴더도 이 사용자의 것으로 맞춰요 | 켠 사용자 그대로(이미지에서는 65532) |
| `MEMORY_ADDR` | 여는 주소 | `127.0.0.1:8080` |
| `MEMORY_IP_HEADER` | 앞의 프록시가 진짜 IP를 적는 헤더. 프록시가 늘 새로 적는 헤더만 넣어요 | 연결한 주소 |
| `MEMORY_APPLE_APP_ID` | 링크로 iPhone 앱을 열 때 쓰는 `팀ID.app.mie.memory` | 그 파일을 주지 않음 |
| `MEMORY_ANDROID_FINGERPRINT` | Android 앱 서명의 지문 | 그 파일을 주지 않음 |
| `MEMORY_STORE_URL` | 안내 페이지의 '앱 받기' | 단추 없음 |
| `MEMORY_APNS_KEY_FILE` | Apple 알림 열쇠(.p8) 파일. 저장소에 넣지 않아요 | 알림을 보내지 않고 기록만 함 |
| `MEMORY_APNS_KEY_ID`, `MEMORY_APNS_TEAM_ID` | 그 열쇠의 번호와 팀 번호. 열쇠 파일이 있으면 꼭 필요해요 | |
| `MEMORY_APNS_TOPIC` | 알림을 받을 앱 | `app.mie.memory` |

## 사본, 되돌리기, 막기

    memoryd copy                 # 지금의 DB를 copy.db로. 신고를 바로 볼 때 써요. 하루 뒤 지워져요
    memoryd restore 2026-12-22   # 그날 백업으로 되돌릴 준비. 서버를 다시 켜면 바뀌어요
    memoryd ban <이름표>          # 신고된 사람의 이름표를 지우고, 다시 등록하지 못하게 막기
    memoryd unban <이름표>

되돌려도 그 뒤에 '모두 지우기'를 한 사람은 켤 때 다시 지워져요. 그 사이에 지운 꾸러미의 봉투도 저절로 정리돼요. 되돌리기 전의 DB는 `backups/`에 `memory-날짜-before-시각.db`로 남고, `restore 날짜-before-시각`으로 취소할 수 있어요. 명령을 관리자로 써도 파일은 서버의 것으로 만들어져요. 자세한 순서는 [docs/RELEASE.md](../docs/RELEASE.md)에 있어요.

## 신고 열어 보기

신고는 운영자만 열 수 있게 잠겨서 와요. 여는 도구는 `cmd/reports`이고, 운영자의 맥에서만 써요.

    go run ./cmd/reports keygen ~/memory-report.key
    go run ./cmd/reports open -key ~/memory-report.key -dir data -out ~/신고

1. `keygen`은 비밀 열쇠를 파일에 넣고, 앱을 빌드할 때 넣을 공개 열쇠를 알려 줘요. 비밀 열쇠는 서버와 저장소에 두지 않아요. 잃어버리면 이미 온 신고를 열 수 없어요.
2. 켜져 있는 서버에서는 `memoryd copy`로 만든 `copy.db`를 `memory.db`라는 이름으로, `blobs`와 함께 맥으로 가져와요. 그 폴더로 `open`을 하면 신고마다 폴더가 생기고 앞면, 뒷면 그림과 이유가 들어 있어요. 신고한 사람은 나오지 않아요.
3. 공개 열쇠 없이 만든 앱에서는 '지금은 신고를 보낼 수 없어요'라고 나와요.
