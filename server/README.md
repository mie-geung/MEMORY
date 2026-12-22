# 우체국 서버

잠긴 사진을 잠깐 맡았다가 전해 주는 프로그램이에요. 내용을 열 열쇠는 휴대폰에만 있어요. 주고받는 형식은 [docs/protocol.md](../docs/protocol.md)에 있어요.

    go run ./cmd/memoryd     # http://127.0.0.1:8080
    go test -race ./...

맡은 것은 `data/`에 저장해요(`memory.db`, `blobs/`, `backups/`).

| 환경 변수 | 뜻 | 없으면 |
|---|---|---|
| `MEMORY_DIR` | 저장하는 폴더 | `data` |
| `MEMORY_ADDR` | 여는 주소 | `127.0.0.1:8080` |
| `MEMORY_IP_HEADER` | 앞의 프록시가 진짜 IP를 적는 헤더. 프록시가 늘 새로 적는 헤더만 넣어요 | 연결한 주소 |
| `MEMORY_APPLE_APP_ID` | 링크로 iPhone 앱을 열 때 쓰는 `팀ID.app.mie.memory` | 그 파일을 주지 않음 |
| `MEMORY_ANDROID_FINGERPRINT` | Android 앱 서명의 지문 | 그 파일을 주지 않음 |
| `MEMORY_STORE_URL` | 안내 페이지의 '앱 받기' | 단추 없음 |
| `MEMORY_APNS_KEY_FILE` | Apple 알림 열쇠(.p8) 파일. 저장소에 넣지 않아요 | 알림을 보내지 않고 기록만 함 |
| `MEMORY_APNS_KEY_ID`, `MEMORY_APNS_TEAM_ID` | 그 열쇠의 번호와 팀 번호. 열쇠 파일이 있으면 꼭 필요해요 | |
| `MEMORY_APNS_TOPIC` | 알림을 받을 앱 | `app.mie.memory` |

DB를 백업으로 되돌리면, 그 사이에 지운 꾸러미의 봉투는 켤 때 저절로 정리돼요.
