# MEMORY

사진 앞뒤를 꾸며 친구에게 던져 보내는 Flutter 앱. MIE(Make it easy)의 앱.

- 앱 ID: `app.mie.memory` (제안)
- 지금 되는 것: 사진 고르기·찍기, 앞뒤 꾸미기(펜·글자·오려 붙이기), 뒤집기, 다시 그려지기, 사진첩에 저장, QR과 링크로 친구 맺기, 잠가서 던져 보내고 받기, 알림(보내려면 서버에 Apple 알림 열쇠가 필요), 받은 사진에 덧그려 반응 되던지기, 다른 앱으로 그림과 7일짜리 링크 보내기. 설정, 내 이름과 사진 바꾸기, '열어 봤어요', 차단과 신고, 비밀번호로 잠근 백업과 가져오기, 모두 지우기. 스토어에는 아직 없다. 출시 순서는 [docs/RELEASE.md](docs/RELEASE.md)
- 디자인 기준: Figma 「MEMORY」 방향 F, 뒷면과 꾸미기는 F-4
- 구현 계획: [docs/PLAN.md](docs/PLAN.md) (S0~S9). 단계마다 PR 하나이고, 최종 검증을 통과한 뒤에만 `main`에 합친다.

## 구조

- `lib/src/models` 카드 한 장(원본 사진 + 앞면 기록 + 뒷면 기록). 그림으로 굳히지 않고 그린 순서와 시간을 남긴다.
- `lib/src/data` SQLite와 사진 파일
- `lib/src/crypto` 이름표(열쇠), 잠긴 소개, 봉투와 꾸러미
- `lib/src/net` 서버와 통신
- `lib/src/state` 사진 모음, 친구, 보낼 것과 받은 것, 꾸미기 상태(실행 취소 포함)
- `lib/src/render` 카드 그리기, 사진 오리기, 종이처럼 넘기기
- `server` 잠긴 사진을 전해 주는 Go 서버. 설명은 [server/README.md](server/README.md), 주고받는 형식은 [docs/protocol.md](docs/protocol.md)
- `lib/src/screens`, `lib/src/widgets` 화면

## 명령

```sh
flutter pub get
flutter analyze
flutter test
```

`flutter test`는 서버를 직접 만들어 켜므로 Go가 필요하다.

맥에서 서버와 이어 보기:

```sh
(cd server && go run ./cmd/memoryd)
flutter run
```

다른 서버를 쓰려면 `flutter run --dart-define=MEMORY_SERVER=https://…`

빌드할 때 넣는 값. 개발용에서는 없으면 그 줄이나 기능이 나오지 않는다. 출시용(`--release`)은 `MEMORY_SERVER`까지 모두 있어야 하고, 하나라도 비면 빌드가 멈춘다. `release.example.json`을 `release.json`으로 복사해 채우고 `flutter build ipa --release --dart-define-from-file=release.json`으로 묶는다. `release.json`은 저장소에 넣지 않는다.

| 값 | 뜻 |
|---|---|
| `MEMORY_REPORT_KEY` | 신고를 여는 운영자의 공개 열쇠. 만드는 법은 [server/README.md](server/README.md) |
| `MEMORY_CONTACT` | 문의할 이메일 |
| `MEMORY_PRIVACY_URL`, `MEMORY_TERMS_URL` | 처리방침과 이용 약관의 주소 |

## 출시 문서

- [docs/RELEASE.md](docs/RELEASE.md) 서버를 올리고 앱을 내는 순서, 백업에서 되살리기, 신고 열어 보기
- [docs/legal](docs/legal) 처리방침, 이용 약관, 지원 글의 초안(한국어, 영어). 공개 전에 승인이 필요하다
- [docs/store](docs/store) 스토어 글과 심사 때 넣을 답의 초안
