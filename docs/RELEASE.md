# 출시 순서

[PLAN.md](PLAN.md) 7.2(Apple 팀, 알림 열쇠, 서버 계정)를 마친 뒤 위에서 아래로 해요. 7.3의 문의 이메일과 공개 페이지 승인은 4장 전에, 실제 iPhone 확인과 심사 제출은 5장과 6장에서 해요. `[[ ]]`로 싸인 곳이 실제 값을 넣을 자리예요. 남은 자리는 이렇게 찾아요.

    grep -rn "\[\[" docs server/fly.toml ios/Runner

**저장소는 공개예요.** 비밀 열쇠(.p8, 신고를 여는 열쇠)와 `release.json`은 올리지 않아요. 팀 ID와 서버 주소는 앱과 웹에 드러나는 값이라 올려도 되지만, 올리기 전에 한 번 더 봐요.

| 자리 | 정하는 것 | 들어가는 곳 |
|---|---|---|
| 서버 이름, 서버 주소 | `이름.fly.dev`나 산 도메인. 출시 뒤에 바꾸면 옛 초대가 끊겨요 | `server/fly.toml`, `release.json`, 권한 파일 |
| 팀 ID | Apple 개발자 팀 | `server/fly.toml` |
| 신고를 여는 공개 열쇠 | 1단계에서 만들어요 | `release.json` |
| 문의 이메일 | 사용자가 정해요. 앱, 처리방침, 스토어에 보여요 | `release.json`, `docs/legal`, `docs/store` |
| 처리방침, 이용 약관, 지원 주소 | 승인한 뒤 공개한 페이지 | `release.json`, `docs/store` |
| App Store 주소 | 앱을 만들면 생겨요 | `server/fly.toml` |

## 1. 신고를 여는 열쇠 만들기 (맥에서 한 번)

    cd server && go run ./cmd/reports keygen ~/memory-report.key

- 나온 공개 열쇠를 `release.json`에 넣어요.
- `memory-report.key`는 비밀이에요. 맥 말고 한 곳에 더 보관해요. **잃어버리면 이미 온 신고를 열 수 없어요.**

## 2. 서버 켜기

`server/fly.toml`의 빈자리를 채우고 `server` 폴더에서 해요. 계정과 카드가 필요해요. 처음 한 번만 하는 일이에요.

1. 앱과 디스크를 만들어요. 디스크는 하나, 서버도 한 대예요.

       fly apps create [[서버 이름]]
       fly volumes create memory_data --region nrt --size 3

2. 알림 열쇠를 넣어요. 열쇠는 파일로 읽어야 하므로 `fly.toml`에 아래를 더해요. 값은 비밀 창고에만 들어가요.

       [[files]]
         guest_path = "/secrets/apns.p8"
         secret_name = "APNS_KEY"

       fly secrets set APNS_KEY="$(base64 < 받은열쇠.p8)" MEMORY_APNS_KEY_FILE=/secrets/apns.p8 MEMORY_APNS_KEY_ID=[[열쇠 번호]] MEMORY_APNS_TEAM_ID=[[팀 ID]]

3. 올려요.

       fly deploy --ha=false

4. 확인해요.
   - `https://[[서버 주소]]/healthz`가 200으로 답해요.
   - `https://[[서버 주소]]/.well-known/apple-app-site-association`에 팀 ID가 보여요.
   - **접속 주소 설정(`MEMORY_IP_HEADER`)이 맞아요.** 다른 인터넷을 쓰는 휴대폰 두 대로 가입해 보고, 한쪽에서 가입을 11번 되풀이해 막힌 뒤에도 다른 쪽은 가입되는지 봐요. 함께 막히면 설정이 빠진 거예요. Fly.io 앞에 다른 프록시를 두면 헤더를 다시 골라야 해요.
   - 요청에 `Fly-Client-IP`를 거짓으로 적어 보내도 횟수 제한을 피하지 못하는지 봐요. Fly.io 문서에는 늘 새로 적는다는 말이 또렷하지 않아요.
   - `fly ssh sftp get /data/backups/…`와 `fly ssh console -C "/memoryd"`가 돼요. 이 이미지에는 셸이 없어서 처음에 꼭 확인해요. `fly ssh console -C "/memoryd copy"`를 쓰고 `fly apps restart`를 한 뒤에도 서버가 켜지는지도 봐요. 안 되면 `Dockerfile`의 바탕을 `debian:12-slim`으로 바꿔요.

디스크와 명령은 관리자(root)의 것이어도 돼요. 서버가 켜질 때 주인을 맞추고 권한을 내려놓아요. 맥의 Docker로는 확인했어요(`server/container_test.sh`).

위의 셋째부터 다섯째는 아직 실제 서버에서 해 보지 못했어요.

### 새 버전 올리기

    fly deploy --ha=false

서버는 받던 사진을 20초까지 마저 받고, 줄에 선 알림은 3초까지만 보낸 뒤 꺼져요. 그사이 앱이 보내지 못한 것은 앱이 나중에 다시 보내요.

## 3. 서버 돌보기

- **상태:** Fly.io가 30초마다 `/healthz`를 보고, 답이 없으면 알려 줘요. 기록에 `disk is almost full`이 나오면 디스크를 늘려요(`fly volumes extend`).
- **백업:** 서버가 하루 한 번 `/data/backups/memory-날짜.db`를 만들고 7개만 남겨요. 디스크 전체의 사본은 Fly.io가 날마다 만들어 5일 보관해요.

### 백업으로 되돌리기

DB가 깨졌거나 잘못 지웠을 때 해요. 그날 뒤에 맺은 친구와 새 이름표는 사라져요. 앱은 이름표가 없으면 다시 등록하지만, 친구는 다시 맺어야 해요.

1. 날짜를 골라 준비해요. 서버는 켜 둔 채예요. 깨진 백업이면 여기서 멈춰요.

       fly ssh console -C "/memoryd restore 2026-12-22"

2. 다시 켜면 바뀌어요.

       fly apps restart [[서버 이름]]

3. 쓰던 DB는 `backups/memory-날짜-before-시각.db`로 남아요. 다른 백업처럼 오래되면 지워져요. 잘못 되돌렸으면 `fly ssh sftp ls /data/backups`로 이름을 보고 같은 방법으로 취소해요.

       fly ssh console -C "/memoryd restore 2026-12-22-before-150405"
       fly apps restart [[서버 이름]]

**이미 지운 사람은 저절로 다시 지워져요.** '모두 지우기'를 하면 서버가 이름표의 해시와 시각을 `/data/deleted`에 14일 동안 적어 두고, 켤 때마다 되살아난 이름표를 지워요. 기록에 `erased again`이 나와요. 백업한 뒤에 끊거나 차단한 것은 서버에서 되살아나지만, 차단한 사람의 휴대폰은 그대로 막아요.

디스크를 통째로 잃어 Fly.io의 사본으로 되돌릴 때(`fly volumes create memory_data --snapshot-id … --size 3`)는 `/data/deleted`도 옛것이에요. 사본을 만든 뒤에 지운 사람은 알 수 없어요. 길어야 하루 치예요. 이때는 지원 페이지에 '어제 모두 지우기를 한 분은 문의해 주세요'라고 알려요.

맥에서 연습하는 법:

    cd server
    go run ./cmd/memoryd                      # 켰다가 Ctrl+C. 백업이 하나 생겨요
    go run ./cmd/memoryd restore 2026-12-22   # 그 백업의 날짜
    go run ./cmd/memoryd                      # 되돌린 DB로 켜져요

### 온 신고 열어 보기

하루에 한 번은 꼭 봐요. 약관 초안에 24시간 안에 확인한다고 적었어요.

1. 지금까지 온 신고를 담은 사본을 만들어, `blobs` 폴더와 함께 가져와요. 서버는 켜 둔 채예요. 켜져 있는 `memory.db`를 그대로 복사하면 최근 것이 빠질 수 있어요.

       mkdir -p ~/memory-reports && cd ~/memory-reports && rm -rf memory.db blobs
       fly ssh console -C "/memoryd copy"
       fly ssh sftp get /data/copy.db memory.db
       fly ssh sftp get --recursive /data/blobs blobs

   서버의 사본은 하루가 지나면 저절로 지워져요.

2. 저장소의 `server` 폴더에서 열어요.

       go run ./cmd/reports open -key ~/memory-report.key -dir ~/memory-reports -out ~/신고

3. 신고마다 폴더가 생겨요. 앞면, 뒷면, 이유, 보낸 사람의 이름표가 들어 있어요. **신고한 사람이 적은 것이라 확인된 사실은 아니에요.** 신고한 사람이 누구인지는 나오지 않아요.
4. 보고 나서 할 일(제안):

   | 본 것 | 할 일 |
   |---|---|
   | 약관을 어기지 않음 | 아무것도 하지 않아요. 신고한 사람의 휴대폰에서는 이미 지웠고 차단도 고를 수 있어요 |
   | 괴롭힘, 광고 | 같은 이름표의 신고가 또 있는지 봐요. 되풀이되면 막아요 |
   | 협박, 당장 위험한 일 | 바로 막고 경찰(112)에 알려요 |
   | 아동 성 착취물로 보임 | **복사하거나 다른 사람에게 보내지 않아요.** 바로 막고 경찰(112)에 신고한 뒤 안내를 따라요 |

   막을 때는 신고에 나온 이름표를 넣어요. 그 이름표와 맡긴 것이 서버에서 지워지고, 다시 등록할 수 없어요. 앱을 지우고 새로 시작할 수는 있지만 친구는 모두 끊겨요.

       fly ssh console -C "/memoryd ban [이름표]"
       fly ssh console -C "/memoryd unban [이름표]"   # 잘못 막았을 때
5. 다 봤으면 맥의 `~/memory-reports`와 `~/신고`를 지워요. 서버의 신고는 90일 뒤 저절로 지워져요.

## 4. 앱 묶기

1. `release.example.json`을 `release.json`으로 복사해 다섯 값을 채워요. **하나라도 비면 출시용 빌드가 멈춰요.** 서버 주소는 `https://`로 시작해야 해요.
2. 초대와 사진 링크가 앱을 바로 열게 `ios/Runner/Runner.entitlements`에 더해요.

       <key>com.apple.developer.associated-domains</key>
       <array><string>applinks:[[서버 주소]]</string></array>

3. Apple 개발자 사이트의 `app.mie.memory`에 Push Notifications, Associated Domains, Sensitive Content Analysis를 켜요.
4. `pubspec.yaml`의 `version`을 `1.0.0+1`로 올려요. 다시 올릴 때마다 `+` 뒤의 수를 키워요.
5. 묶어요. 서버 주소가 `https://`로 시작하지 않으면 아무것도 묶지 않고 멈춰요. 그냥 묶으면 켜자마자 꺼지는 앱이 돼요.

       grep -q '"MEMORY_SERVER": "https://' release.json && flutter build ipa --release --dart-define-from-file=release.json

6. **알림 설정이 출시용인지 확인해요.** 저장소의 파일에는 `development`라고 적혀 있고, 스토어용으로 묶을 때 Xcode가 `production`으로 바꿔요. 바뀌지 않으면 알림이 오지 않아요.

       cd "$(mktemp -d)" && unzip -q [[저장소]]/build/ios/ipa/*.ipa
       codesign -d --entitlements - --xml Payload/Runner.app | plutil -p -

   `aps-environment`가 `production`이고, `associated-domains`에 서버 주소가 보여야 해요.
7. 묶은 앱에 개발용 주소가 없는지 봐요. 아무것도 나오지 않아야 해요.

       strings Payload/Runner.app/Frameworks/App.framework/App | grep "localhost:8080"

## 5. 실제 iPhone 두 대로 확인

TestFlight로 받아 [PLAN.md](PLAN.md) 7.3의 목록을 봐요. 그리고:

- 메모와 카카오톡에서 초대 링크를 누르면 웹 안내 없이 앱이 바로 열려요. 안 열리면 앱을 지웠다 다시 깔아요. iPhone은 앱을 깔 때 서버의 파일을 읽어요.
- 앱을 끈 채로 사진을 받으면 "친구가 던진 사진이 도착했어요"가 와요.
- 설정에 문의, 처리방침, 이용 약관이 모두 있고 열려요.
- 신고를 하나 보내고 3장의 순서로 열어 봐요.

## 6. 스토어에 올리기

1. **글과 페이지 승인.** [legal](legal)의 처리방침, 이용 약관, 지원 글을 사용자가 읽고 승인한 뒤에 공개해요. 지금은 모두 초안이에요. 법률 전문가가 본 글이 아니에요.
2. **스토어 글:** [store/listing.ko.md](store/listing.ko.md), [store/listing.en.md](store/listing.en.md)
3. **개인정보 표시, 연령, 암호, 심사 메모:** [store/review.md](store/review.md)
4. **스크린샷:** 6.9인치 iPhone. 만드는 법은 [store/review.md](store/review.md)에 있어요.
5. 심사에 내요.
