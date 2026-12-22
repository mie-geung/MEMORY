# 심사 때 넣을 답 (초안)

## 심사 메모 (App Review Notes, 영어로 넣어요)

심사자는 친구가 없어서 받기, 신고, 차단을 볼 수 없어요. 내기 직전에 우리 iPhone에서 초대 링크 하나와 사진 링크 하나를 만들어 넣고, 화면 녹화도 붙여요. 초대는 7일 동안 한 사람만 쓸 수 있고 사진 링크는 7일 동안 50번까지 열려요. **심사가 7일 넘게 걸리면 새 링크로 바꿔요.** 심사가 끝날 때까지 우리 iPhone에서 앱을 가끔 열어 주어야 친구 맺기가 마무리되고 답장도 보낼 수 있어요.

> MEMORY needs no account. Type any name to start.
>
> To try it without a friend:
> 1. Open this photo link on the iPhone: [[사진 링크]]. It opens a photo from us. Tap the "…" button to report it.
> 2. Open this invite link: [[초대 링크]]. Tap "Become friends". Our test phone is now your friend.
> 3. On the home screen, pick a photo, decorate both sides, choose the friend, and swipe the photo up to send it. VoiceOver users get a "Send" action instead of the swipe.
> 4. We will send a photo back during review. Open it, then tap "…" to report or block.
> A screen recording between two iPhones is attached.
>
> User-generated content (guideline 1.2):
> - Filtering: photos arrive only from friends you added yourself. The first photo from a new friend stays covered until you tap to open it. Text with severe slurs cannot be sent. If Sensitive Content Warning is on, sensitive photos are covered.
> - Reporting: "…" on any received photo. With consent, a copy locked to our key is sent to us, and the photo is removed from the phone.
> - Blocking: "…" on a received photo, or long-press a friend. Blocked people can be managed in Settings.
> - Contact: Settings > Contact us, and the support page.
>
> Photos are end-to-end encrypted, so we cannot scan them on the server. We only see what a user chooses to report.
>
> Account deletion (5.1.1): Settings > Erase everything deletes the server record and all data on the phone.

내기 전에 위의 단추 이름이 그때의 영어 화면과 같은지 다시 봐요.

## 개인정보 표시 (App Privacy)

Apple은 '읽을 수 있는 꼴로 필요한 시간보다 오래 보관하는 것'을 수집이라고 해요. 잠긴 사진은 우리가 읽을 수 없지만, 신고한 사진은 읽을 수 있어요. 줄여 적는 쪽보다 넉넉히 적는 쪽을 골랐어요. (제안)

- 추적(Tracking): **아니요.** 광고와 분석 도구가 없어요.

| 종류 | 무엇 | 쓰는 까닭 | 사용자와 이어짐 |
|---|---|---|---|
| User ID | 무작위 이름표 | App Functionality | 예 |
| Device ID | 알림 주소 | App Functionality | 예 |
| Contacts | 앱 안의 친구 관계. 휴대폰 연락처는 읽지 않아요 | App Functionality | 예 |
| Photos or Videos | 신고할 때 동의하고 보낸 사진 | App Functionality | 예 |
| Other User Content | 신고한 사진 속의 글과 그림, 신고한 까닭 | App Functionality | 예 |

앱에 든 `ios/Runner/PrivacyInfo.xcprivacy`도 같은 내용이에요. 하나를 바꾸면 함께 고쳐요.

## 연령 등급

질문에 사실대로 답해요. 사용자가 만든 내용과 사람끼리 주고받기가 **있어요**. 광고, 도박, 웹 둘러보기는 없어요. 이용 약관에는 만 14세 이상이라고 적었어요. (제안)

## 암호 사용 신고

- 앱이 암호를 쓰나요: **예.** 잠가서 보내고 백업을 잠그는 데 써요.
- 어떤 암호인가요: Apple 운영체제의 것이 아닌 **표준 암호**(libsodium: X25519, XSalsa20/XChaCha20-Poly1305, Ed25519, Argon2id)
- Apple 안내로는 프랑스에서 출시할 때만 프랑스 신고서가 필요해요. 처음에는 **프랑스를 빼고** 출시하는 것을 추천해요. (제안)
- 미국에 해마다 내는 자체 보고가 필요한지는 출시 전에 따로 확인해야 해요. 아직 확인하지 못했어요.
- `Info.plist`에는 답을 적어 두지 않았어요. 올릴 때마다 App Store Connect가 물어봐요.

## 스크린샷

6.9인치 iPhone(iPhone 18 Pro Max 시뮬레이터)에서 한국어와 영어로 5장씩 찍어요. 실제 사람의 사진과 이름은 쓰지 않아요.

1. 앞면을 꾸민 사진: "사진에 그리고" / "Draw on it"
2. 뒷면의 손글씨: "뒷면에 몰래 써서" / "Write on the back"
3. 던지는 순간: "위로 던지면" / "Flick it up"
4. 도착한 사진: "친구에게 도착해요" / "It lands with a friend"
5. 덧그린 반응: "덧그려서 다시 던져요" / "Draw back"

    xcrun simctl status_bar booted override --time 9:41 --batteryState charged --batteryLevel 100
    xcrun simctl io booted screenshot 1.png

시험 삼아 찍은 견본(1320×2868)은 S9 PR에 있어요. 자동으로 그린 선이라 스토어에는 쓰지 않아요. 낼 때는 사람이 손으로 꾸민 사진으로 다시 찍고 위의 글을 얹어요. (제안)

투명한 부분이 있으면 받지 않아요. 6.9인치에 맞는 크기는 올리는 날 [Apple 안내](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)에서 다시 봐요.
