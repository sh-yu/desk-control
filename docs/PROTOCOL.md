# 로컬 프로토콜 v1

TLS 포트는 기본 TCP 47831입니다. QR에는 `deskcontrol:`과 Base64로 인코딩한 UTF-8 JSON `host`, `port`, `pin`, `code`가 있습니다. `pin`은 인증서 DER 바이트의 SHA-256 16진수입니다.

| 경로 | 용도 |
| --- | --- |
| `POST /pair` | `name`, `code`를 보내고 PC가 승인하면 `token`, `id`, `expires`, `pc`를 받습니다. |
| `GET /ws/control` | 상태, 오디오, 미디어, 기기 권한, 프로그램 실행, 전원 관리 |
| `GET /ws/input` | 상대 좌표, 버튼, 스크롤, 키보드, 입력이 필요한 등록 액션 |
| `GET /art/{sha256}` | 미디어 권한으로 앨범아트 원본을 가져옵니다. |

`/pair` 이외의 경로는 `Authorization: Bearer <token>`을 사용합니다. 웹 브라우저의 Origin이 있는 요청은 거부됩니다. 소켓 메시지는 `protocolVersion`, `messageType`, `messageId`, `sequence`, `timestamp`, `payload`와 선택적인 `requestId`를 포함합니다. `sequence`는 각 연결 및 방향에서 증가합니다. 앱 요청은 16,384바이트까지 허용합니다.

- `connection.hello`와 `connection.capabilities`는 개설 후 전송합니다. `connection.subscribe`의 `view`는 `home`, `remote`, `audio`, `actions`, `system` 중 하나입니다. `connection.heartbeat`로 생존을 확인합니다.
- `media.state`에는 가능한 제어와 앨범아트 해시가 포함됩니다. `media.control`의 `command`는 해당 세션이 발표한 제어 이름입니다.
- `audio.state`에는 Windows 출력과 앱 세션이 포함됩니다. `audio.volume`의 `value`는 0–1입니다. 앱 세션 하나는 `id`, 그룹은 `ids`, 출력은 `output`으로 지정합니다. `audio.mute`는 `muted`, `audio.device.select`는 장치 `id`를 사용합니다.
- `input.mouse.move` 및 `input.mouse.scroll`은 상대 `x`, `y`를 받습니다. `input.keyboard.text`는 Unicode `text`와 지울 글자 수 `erase`를 받습니다. `input.keyboard.shortcut`은 허용된 Windows 가상 키 `keys`를 받습니다. `input.release_all`은 해당 입력 연결의 키와 버튼을 해제합니다.
- `action.execute`에서 Windows에 등록된 `id`를 참조합니다. `system.power`에서 `sleep`, `restart`, `shutdown`에는 `confirmed: true`가 필요합니다.
- `connection.result` 및 `connection.error`는 `requestId`를 통해 요청과 연결됩니다. 입력 이동 이벤트는 매번 결과를 반환하지 않습니다.
