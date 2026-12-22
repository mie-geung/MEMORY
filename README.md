# MEMORY

사진 앞뒤를 꾸며 친구에게 던져 보내는 Flutter 앱. MIE(Make it easy)의 앱.

- 앱 ID: `app.mie.memory` (제안)
- 지금 되는 것: 사진 고르기·찍기, 앞뒤 꾸미기(펜·글자·오려 붙이기), 뒤집기, 다시 그려지기, 사진첩에 저장. 모두 휴대폰 안에서만 동작한다. 서버는 아직 앱과 이어지지 않았다.
- 디자인 기준: Figma 「MEMORY」 방향 F, 뒷면과 꾸미기는 F-4
- 구현 계획: [docs/PLAN.md](docs/PLAN.md) (S0~S9). 단계마다 PR 하나이고, 최종 검증을 통과한 뒤에만 `main`에 합친다.

## 구조

- `lib/src/models` 카드 한 장(원본 사진 + 앞면 기록 + 뒷면 기록). 그림으로 굳히지 않고 그린 순서와 시간을 남긴다.
- `lib/src/data` SQLite와 사진 파일
- `lib/src/state` 사진 모음, 꾸미기 상태(실행 취소 포함)
- `lib/src/render` 카드 그리기, 사진 오리기, 종이처럼 넘기기
- `server` 잠긴 사진을 전해 주는 Go 서버. 설명은 [server/README.md](server/README.md), 주고받는 형식은 [docs/protocol.md](docs/protocol.md)
- `lib/src/screens`, `lib/src/widgets` 화면

## 명령

```sh
flutter pub get
flutter analyze
flutter test
```
