# LiteBridge

[English](README.md) · **한국어**

LiteBridge는 Mac·Windows PC와 Android 휴대폰을 잇는 가벼운 개인용 연동 도구입니다. 지금 할 수 있는 일은 네 가지입니다.

- **클립보드 공유.** 한쪽에서 복사한 텍스트와 이미지가 다른 쪽 클립보드에 바로 들어갑니다. 파일은 클립보드로 보내지 않습니다.
- **파일 보내기.** 휴대폰 파일은 공유 메뉴로 Mac에 보내고, Mac의 `다운로드/LiteBridge`에 저장됩니다.
- **인증번호 자동 복사.** 휴대폰에 온 문자·앱 알림에서 인증번호를 찾아 Mac 클립보드에 넣고, 60초 뒤 지웁니다.
- **휴대폰 조작.** Mac의 키보드와 마우스로 휴대폰을 조작합니다. 휴대폰에 마우스 포인터가 뜨고, 한글은 휴대폰 키보드 앱이 조합합니다.

구성은 **허브 하나와 클라이언트 여러 개**입니다. 허브는 집 서버, Mac, 클라우드 VM 등 어디에나 둘 수 있습니다. Mac 앱, Windows 앱, Android 앱은 모두 허브에 TLS WebSocket으로 접속하고, 허브에 붙은 기기끼리 클립보드를 공유합니다.

```
 Mac 앱 ─────┐                 ┌── Android 앱
             ├── 허브 (Bun) ───┤
 Windows 앱 ─┘    Tailscale    └── Android 앱
```

| 휴대폰에 온 인증번호를 Mac에서 붙여 넣기 | 한쪽에서 복사, 다른 쪽에서 붙여 넣기 |
| --- | --- |
| ![인증번호 자동 복사](assets/demo-otp.gif) | ![클립보드 공유](assets/demo-clipboard.gif) |

<sub>실제 Mac 앱과 Android 15 에뮬레이터에서 돌린 0.5.2 Android 앱을 녹화했습니다. 전화번호와 인증번호는 가짜입니다.</sub>

## 준비물

| 대상 | 요구 사항 |
| --- | --- |
| 허브 | Docker, 또는 [Bun](https://bun.sh) 1.3 이상 |
| 네트워크 | **[Tailscale](https://tailscale.com) 필수.** 허브와 모든 기기를 같은 tailnet에 넣습니다 |
| Mac | macOS 14 이상 |
| Windows | Windows 10 이상 (64비트) |
| Android | Android 13 이상 |
| 선택 | 휴대폰에서 복사만 해도 보내기, 가려진 인증번호 읽기: [Shizuku](https://shizuku.rikka.app) |

설치 순서는 다음과 같습니다. 처음이면 15분쯤 걸립니다.

1. 허브를 띄웁니다.
2. [Releases](https://github.com/hongmono/lite-bridge/releases/latest)에서 Mac용 `LiteBridge-<버전>.dmg`와 Android용 `LiteBridge-<버전>.apk`를 받아 설치합니다.
3. 각 앱에 허브의 Tailscale 주소만 입력합니다. 기기 토큰은 허브가 자동으로 발급하고 앱이 알아서 보관합니다.

## 1. 허브 설치

허브는 의존성 없는 Bun 프로그램 하나입니다. 데이터 디렉터리에 다음을 저장합니다.

- `config.json`: 등록된 기기. 토큰 원문이 아니라 SHA-256 해시만 들어갑니다.
- `tls.crt`, `tls.key`: 허브가 처음 실행될 때 직접 만든 TLS 인증서.
- 복사한 파일: 최대 10분 동안만 보관합니다.

### Docker로 실행

```sh
git clone https://github.com/hongmono/lite-bridge.git
cd lite-bridge/hub
LITEBRIDGE_BIND=100.x.y.z docker compose up -d --build
docker compose logs hub | head -3     # 주소와 인증서 지문 확인
```

`LITEBRIDGE_BIND`에는 허브 호스트의 Tailscale IP(`100.x.y.z`)를 넣습니다. 비워 두면 `127.0.0.1`에만 열려 같은 컴퓨터에서만 접속할 수 있습니다. 데이터는 Docker 볼륨 `hub-data`에 남으므로 컨테이너를 다시 만들어도 기기와 인증서가 유지됩니다.

### 바로 실행 (Mac·Linux)

```sh
cd lite-bridge/hub
bun run build                       # dist/lite-bridge-hub 단일 실행 파일
LITEBRIDGE_HOST=100.x.y.z LITEBRIDGE_DATA_DIR=~/.lite-bridge ./dist/lite-bridge-hub serve
```

다른 플랫폼용 실행 파일은 `bun build src/main.ts --compile --target=bun-linux-x64 --outfile dist/lite-bridge-hub-linux`처럼 만듭니다.

Mac에서 로그인할 때마다 자동으로 띄우려면 [hub/deploy/com.litebridge.hub.plist](hub/deploy/com.litebridge.hub.plist)의 `__BINARY__`, `__HOST__`, `__DATA_DIR__`를 채워 `~/Library/LaunchAgents/`에 넣고 `launchctl load ~/Library/LaunchAgents/com.litebridge.hub.plist`를 실행합니다.

허브가 뜨면 다음처럼 출력합니다.

```
lite-bridge hub listening on https://100.x.y.z:18420 with 0 device(s); config /Users/you/.lite-bridge/config.json
certificate fingerprint f0253c09…
devices join by entering this hub's address in their app
```

연결 확인은 `curl -k https://100.x.y.z:18420/health`로 합니다. `{"ok":true,"protocol":2}`가 나오면 정상입니다.

### 환경 변수

| 이름 | 기본값 | 설명 |
| --- | --- | --- |
| `LITEBRIDGE_HOST` | `127.0.0.1` | 수신 주소. 다른 기기에서 접속하려면 그 인터페이스의 IP나 `0.0.0.0` |
| `LITEBRIDGE_PORT` | `18420` | 포트. TCP(HTTPS·WSS)와 UDP(휴대폰 조작의 마우스 이동)를 같은 번호로 씁니다 |
| `LITEBRIDGE_DATA_DIR` | `./data` | `config.json`, 인증서, 임시 파일 위치 |
| `LITEBRIDGE_ENROLLMENT` | `open` | `closed`이면 앱에서 새 기기를 등록할 수 없고 CLI로만 추가합니다 |
| `LITEBRIDGE_BIND` | `127.0.0.1` | Docker Compose에서 포트를 열 호스트 IP |

### 보안

- **연결 암호화.** 허브는 HTTPS와 WSS로만 통신합니다. 인증서는 허브가 직접 만들고, 앱은 처음 등록할 때 본 인증서의 지문을 저장해 두었다가 그 인증서가 아니면 연결하지 않습니다. 앱 설정의 "인증서 지문"이 허브 로그의 지문 앞부분과 같은지 한 번 확인해 두면 좋습니다.
- **마우스 이동은 UDP로 갑니다.** 휴대폰 조작 중 포인터 이동만 조작마다 새로 만든 토큰을 붙인 UDP 패킷으로 보내며, 이 패킷은 암호화하지 않습니다. 키 입력과 클릭은 TLS WebSocket으로 갑니다.
- **허브는 내용을 봅니다.** 암호화는 기기와 허브 사이 구간입니다. 허브는 클립보드 내용을 평문으로 중계하므로 믿을 수 있는 컴퓨터에서 실행하십시오.
- **Tailscale 안에서만.** 허브는 Tailscale IP에만 여십시오. 허브 주소를 아는 기기는 누구나 등록할 수 있기 때문입니다. 새 기기가 등록되면 이미 연결된 모든 기기에 알림이 뜨고, 모르는 기기는 설정의 기기 목록에서 바로 삭제할 수 있습니다. 등록을 아예 막으려면 `LITEBRIDGE_ENROLLMENT=closed`로 실행합니다.
- 클라우드 VM에 띄운다면 방화벽에서 18420 포트(TCP와 UDP 모두)의 공인 인터페이스 접근을 막으십시오.

### 기기 관리 (선택)

보통은 앱 설정 화면에서 기기 목록을 보고 이름을 바꾸거나 삭제합니다. 허브에서 직접 관리할 수도 있습니다.

```sh
docker compose exec hub bun src/main.ts device list
docker compose exec hub bun src/main.ts device remove galaxy-z-fold8
```

삭제한 기기는 바로 연결이 끊기고 "이 기기는 허브에서 삭제되었습니다"라고 표시합니다. 다시 쓰려면 그 기기에서 **다시 등록**을 누릅니다.

## 2. Mac 앱

1. [Releases](https://github.com/hongmono/lite-bridge/releases/latest)에서 `LiteBridge-<버전>.dmg`를 받아 엽니다.
2. LiteBridge를 **Applications** 폴더로 끌어 놓고 실행합니다. Apple 공증을 받은 앱이라 경고 없이 열립니다.
3. 설정 창에 허브 주소(`100.x.y.z` 또는 `hub.tailnet.ts.net`)를 넣고 **연결**을 누릅니다. 포트를 생략하면 18420입니다. 기기 이름은 Mac 이름이 기본값입니다.
4. 알림 허용을 물으면 **허용**합니다. 받은 클립보드, 인증번호, 새 기기 등록을 배너로 알려 줍니다.

메뉴 막대 아이콘에서 연결 상태를 보고, **설정…**에서 다음을 바꿉니다.

| 항목 | 내용 |
| --- | --- |
| 허브 | 주소, 연결 상태, 이 Mac의 이름, 인증서 지문, 연결 해제 |
| 허브에 등록된 기기 | 다른 기기의 온라인 여부와 삭제 버튼 |
| 공유 | 텍스트 공유, 이미지·파일 공유, 인증번호 받기, 받았을 때 알림. 끄면 보내기와 받기를 둘 다 멈춥니다 |
| 휴대폰 조작 | 조작할 휴대폰(기본 **자동**: 먼저 연결된 휴대폰), 조작 전환 단축키(기본 ⌃⌥⌘L), 한영 전환 키(기본 Caps Lock). **변경**을 누르고 쓸 키를 누릅니다. 한영 전환 키는 오른쪽 Command나 F18도 됩니다 |
| 휴대폰 단축키 | 조작하는 동안 쓰는 휴대폰 동작의 단축키. 아래 [휴대폰 단축키](#휴대폰-단축키)를 봅니다 |
| 권한과 시작 | 알림 권한, 손쉬운 사용 권한, 로그인할 때 자동 실행(기본 켜짐) |
| 업데이트 | 현재 버전, 자동 확인(기본 켜짐), 지금 확인, 설치. 아래 [업데이트](#업데이트)를 봅니다 |

알아 둘 점은 다음과 같습니다.

- **자동 실행.** 처음 실행할 때 로그인 항목에 스스로 등록합니다. 재부팅하면 자동으로 켜지고 허브에 다시 붙습니다. macOS가 승인을 요구하면 설정 창의 **로그인 항목 열기**를 누릅니다.
- **권한.** 클립보드 공유에는 알림 외에 따로 필요한 권한이 없습니다. 휴대폰 조작에는 **손쉬운 사용** 권한이 필요합니다. 처음 조작을 시작할 때 macOS가 물어보면 시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용에서 LiteBridge를 켭니다.
- **보내지 않는 것.** 1Password, 암호 앱, Bitwarden, KeePassXC가 앞에 있을 때 복사한 내용과 `org.nspasteboard.ConcealedType` 표시가 있는 내용은 보내지 않습니다.
- **스크립트로 등록.** `/Applications/LiteBridge.app/Contents/MacOS/LiteBridge --enroll 100.x.y.z "MacBook Pro"`

## 3. Windows 앱

1. [Releases](https://github.com/hongmono/lite-bridge/releases/latest)에서 `LiteBridge-<버전>-windows.exe`를 받아 원하는 폴더(예: `%LOCALAPPDATA%\LiteBridge`)에 두고 실행합니다. 아직 서명하지 않은 실행 파일이라(SignPath로 Windows 서명을 준비 중입니다. [Code signing policy](#code-signing-policy) 참고) SmartScreen이 막으면 **추가 정보** → **실행**을 누릅니다.
2. 설정 창에 허브 주소를 넣고 **연결**을 누릅니다. 기기 이름은 컴퓨터 이름이 기본값입니다.
3. 설정 창을 닫아도 알림 영역(시계 옆) 아이콘으로 계속 동작합니다. 아이콘을 누르면 설정 창이, 오른쪽 클릭하면 메뉴가 열립니다.

> 첫 버전입니다. 0.6.0 다음 배포본부터는 [GitHub Actions](docs/releasing.md)에서 빌드합니다. 허브 통신·조작 흐름은 검증했지만, 실제 Windows에서 키보드·마우스 훅, 알림 영역 아이콘, 클립보드는 아직 돌려 보지 않았습니다. 문제가 생기면 `%APPDATA%\LiteBridge\litebridge.log`를 확인합니다.

Mac 앱과 기능이 같고, 다른 점은 다음과 같습니다.

- **허브 버전.** Windows 기기는 이 버전 이후의 허브에만 등록됩니다. 예전 허브는 "허브가 Windows 기기를 모릅니다"라고 거절하므로 허브를 다시 빌드합니다.
- **자동 실행.** 처음 실행할 때 로그인 시 자동 실행(`HKCU\...\Run`)에 스스로 등록합니다. 설정 창에서 끌 수 있습니다.
- **토큰 보관.** 기기 토큰은 Windows 사용자 계정에 묶인 DPAPI로 암호화해 `%APPDATA%\LiteBridge`에 둡니다.
- **휴대폰 조작.** 조작 전환 단축키 기본값은 Ctrl+Alt+P, 한영 전환 키 기본값은 한/영 키입니다. Ctrl·Alt·Shift는 휴대폰에서도 같은 뜻이고 Windows 키는 휴대폰의 Meta입니다. 휴대폰 단축키 기본값은 Win+H(홈), Win+Backspace(뒤로), Win+Tab(최근 앱), Win+N(알림 창)입니다. 조작하는 동안 PC 마우스 포인터는 화면 가운데에 멈춰 있습니다. 관리자 권한으로 실행한 창이 앞에 있으면 Windows가 입력을 넘겨주지 않으니 다른 창을 누른 뒤 시작합니다.
- **보내지 않는 것.** 1Password, Bitwarden, KeePass, KeePassXC가 앞에 있을 때 복사한 내용과, 클립보드 기록 제외 표시가 있는 내용은 보내지 않습니다. 받은 인증번호는 Windows 클립보드 기록과 클라우드 동기화에 남기지 않습니다.
- **업데이트.** 새 버전이 나오면 알림을 띄우고 설정 창에서 릴리스 페이지를 엽니다. 실행 파일에 서명이 없어 받은 파일을 검증할 방법이 없으므로 스스로 바꿔 끼우지 않습니다.

## 4. Android 앱

1. 휴대폰에서 [Releases](https://github.com/hongmono/lite-bridge/releases/latest)의 `LiteBridge-<버전>.apk`를 받아 엽니다. "출처를 알 수 없는 앱 설치"를 허용하라고 하면 허용합니다.
2. LiteBridge를 열고 허브 주소를 넣은 뒤 **연결**을 누릅니다. 위쪽 상태가 "연결됨: MacBook Pro"처럼 바뀌면 됩니다.
3. 아래 **준비 상태**에서 "설정" 버튼이 있는 항목을 위에서부터 하나씩 누릅니다. 버튼이 필요한 설정 화면으로 바로 보내 줍니다.

| 항목 | 하는 일 | 켜는 방법 |
| --- | --- | --- |
| 알림 표시 | 연결 상태와 받은 항목 알림 | "설정" → 허용. 두 번 거절했다면 앱 알림 설정 화면이 열립니다 |
| 알림 접근 | 문자·앱 알림에서 인증번호 찾기 | "설정" → LiteBridge 허용. "제한된 설정"이라며 막히면 **앱 정보 열기** → ⋮ → **제한된 설정 허용** 후 다시 "설정". Shizuku가 켜져 있으면 버튼 한 번으로 켜집니다 |
| 가려진 인증번호 읽기 | Android 15부터 가려지는 인증번호 알림 읽기 | Shizuku를 켠 뒤 "설정" 한 번 |
| 복사하면 바로 보내기 | 휴대폰에서 복사만 해도 보내기 | 아래 Shizuku 설정 |
| 배터리 제한 없음 | 백그라운드 연결 유지 | "설정" → 허용. Galaxy는 설정 → 배터리 → 백그라운드 사용 제한에서 "절전 안 함"에도 넣습니다 |

**기능** 카드에서 텍스트, 이미지·파일, 인증번호, 받았을 때 알림을 하나씩 끌 수 있습니다. **허브에 등록된 기기**에서 다른 기기를 보고 삭제합니다.

휴대폰을 재부팅하면 LiteBridge는 자동으로 다시 연결됩니다. 다시 해야 하는 일은 Shizuku 시작 하나이고, 필요하면 **Shizuku를 다시 시작하세요** 알림이 뜹니다.

### Shizuku (선택)

Android는 화면 앞에 있는 앱과 키보드에게만 클립보드를 읽게 합니다. 그래서 휴대폰에서 복사한 것을 바로 보내려면 Shizuku가 필요합니다. LiteBridge는 Shizuku로 셸 권한의 작은 감시 프로세스를 띄워 복사를 감지합니다. Android 15의 가려진 인증번호 권한도 셸 권한이 있어야 켜집니다. Shizuku가 없어도 공유 메뉴, 빠른 설정 타일, 문자 인증번호(가려지지 않은 것)는 동작합니다.

1. [Shizuku](https://shizuku.rikka.app)를 설치합니다.
2. Shizuku 앱에서 **무선 디버깅으로 시작**을 따라 서비스를 시작합니다. 컴퓨터 없이 휴대폰만으로 됩니다.
3. LiteBridge의 **복사하면 바로 보내기**에서 "설정"을 눌러 Shizuku 권한을 **항상 허용**합니다.
4. **가려진 인증번호 읽기**의 "설정"을 누릅니다. 알림 접근도 함께 켜집니다.

## 사용법

| 하고 싶은 일 | 방법 |
| --- | --- |
| Mac → 휴대폰 텍스트·이미지 | Mac에서 복사하면 휴대폰 클립보드에 들어갑니다. Finder에서 이미지 파일 하나를 복사해도 이미지로 갑니다. 그 밖의 파일과 폴더는 보내지 않습니다 |
| 휴대폰 → Mac 텍스트·이미지 | Shizuku를 켜 두면 복사만 하면 됩니다. 아니면 공유 메뉴의 **Mac으로 보내기**나 빠른 설정 타일 **Mac으로 클립보드**를 씁니다 |
| 휴대폰 → Mac 파일 | 공유 메뉴의 **Mac으로 보내기**. Mac의 `다운로드/LiteBridge`에 저장되고 알림이 뜹니다. 여러 개를 고르면 zip 하나로 갑니다. 이미지는 Mac 클립보드에 들어갑니다 |
| 인증번호 | 휴대폰에 문자나 알림이 오면 Mac 클립보드에 들어가고 알림이 뜹니다 |
| LiteBridge 켜고 끄기 | 빠른 설정 편집에서 **LiteBridge** 타일을 추가하면 자동 회전처럼 눌러서 켜고 끕니다. 타일 아래에 연결 상태가 보입니다. 앱의 **LiteBridge 끄기/켜기** 버튼도 같습니다. 끄면 재부팅해도 다시 켤 때까지 꺼져 있습니다 |
| 휴대폰 조작 시작 | 조작 전환 단축키(기본 ⌃⌥⌘L)를 누르거나 메뉴 막대의 **(휴대폰 이름) 조작하기**를 고릅니다. Mac 커서가 멈추고 휴대폰에 포인터가 뜹니다. 휴대폰이 여러 대면 메뉴 막대에 휴대폰마다 항목이 생기고, 고른 휴대폰이 다음부터 단축키로 조작할 휴대폰이 됩니다 |
| Mac으로 돌아오기 | 단축키를 다시 누르거나 마우스 왼쪽·오른쪽 버튼을 함께 누릅니다. Mac이 잠자기에 들어가거나 화면이 잠겨도 돌아옵니다 |

휴대폰을 조작할 때 Mac 단축키는 이렇게 바뀝니다. ⌘는 Ctrl이 되어 ⌘C, ⌘V, ⌘A, ⌘Z가 휴대폰에서도 같은 일을 합니다. ⌥는 Alt, ⌃는 Meta가 됩니다. 한영 전환 키, 한/영 키, ⌃Space는 휴대폰 키보드의 한영 전환(Shift+Space)이 됩니다. 휴대폰 조작은 Shizuku가 켜져 있어야 합니다. 조작을 마치고 메뉴 막대를 열면 최근 조작의 왕복 지연이 보입니다. 마우스 이동은 UDP로 보내 모바일 망에서 늦은 패킷이 뒤 패킷을 붙잡지 않게 합니다. 허브의 UDP 18420이 막혀 있으면 자동으로 WebSocket을 씁니다. 그래도 휴대폰이 LTE에 있으면 망이 패킷을 잠깐 붙잡는 순간 포인터가 멈칫할 수 있습니다. 가장 매끄러운 건 휴대폰이 Wi‑Fi에 있을 때입니다. 조작하는 동안 휴대폰은 Wi‑Fi 절전을 끄고 저지연 모드로 둡니다. 조작을 마치고 메뉴 막대를 열면 왕복 지연과 함께 휴대폰에 입력이 고르게 도착했는지(멈춘 횟수와 가장 긴 멈춤)가 보입니다.

### 휴대폰 단축키

키보드에 없는 휴대폰 동작은 설정 창의 **휴대폰 단축키**에서 Mac 단축키를 붙입니다. 조작하는 동안에만 쓰이고, 그 키는 휴대폰에 보내지 않습니다. 기본값은 ⌃(휴대폰의 Meta) 조합입니다. 최근 Android도 Meta와 같은 키로 같은 동작을 하므로 휴대폰에서 빼앗기는 단축키가 없도록 골랐습니다.

| 동작 | 기본 단축키 |
| --- | --- |
| 홈 | ⌃H |
| 뒤로 | ⌃⌫ |
| 최근 앱 | ⌃⇥ |
| 알림 창 | ⌃N |
| 스크린샷, 볼륨 크게·작게, 재생·일시정지, 화면 켜기·끄기 | 없음 |
| 다음 휴대폰으로 전환 | 없음. 누르면 Mac 입력을 그대로 둔 채 연결된 다음 휴대폰으로 넘어갑니다 |

조작 전환 단축키와 같은 조합은 받지 않습니다. 다른 동작에 이미 쓴 조합을 고르면 그 동작에서는 빠집니다. 볼륨 단축키는 누르고 있으면 계속 바뀝니다. 휴대폰 동작은 휴대폰 앱이 Shizuku로 해당 Android 키를 누르는 방식이라, Mac 앱과 휴대폰 앱을 둘 다 이 기능이 있는 버전으로 올려야 합니다.

한 번에 보낼 수 있는 파일 크기는 50MB, 텍스트는 256KB입니다. 받은 내용은 다시 보내지 않으므로 기기끼리 같은 내용이 계속 오가는 일은 없습니다.

### 업데이트

두 앱은 GitHub [Releases](https://github.com/hongmono/lite-bridge/releases/latest)의 최신 릴리스를 12시간마다 확인합니다. 새 버전이 있으면 알림이 한 번 뜹니다.

| 앱 | 설치 방법 |
| --- | --- |
| Mac | 메뉴 막대의 **LiteBridge (버전)(으)로 업데이트**나 설정 창의 **설치하고 다시 열기**를 누릅니다. DMG를 받아, 안의 앱이 지금 앱과 같은 개발자(Developer ID 팀)의 유효한 서명인지 확인한 뒤 바꿔 끼우고 다시 엽니다. 앱이 있는 폴더에 쓸 권한이 없으면 설치하지 않습니다 |
| Android | 앱 화면 맨 아래 **업데이트 설치**를 누릅니다. 처음 한 번은 LiteBridge의 **알 수 없는 앱 설치**를 허용해야 합니다. Android 설치 화면에서 **업데이트**를 누르면 끝납니다. Android는 같은 서명 키로 만든 APK만 업데이트로 받습니다 |

허브는 스스로 업데이트하지 않습니다. 허브를 바꾼 릴리스면 [허브 설치](#1-허브-설치)대로 다시 빌드합니다.

## 제거 (Uninstall)

먼저 다른 기기의 설정이나 허브의 `device remove <이름>`으로 허브에서 그 기기를 삭제합니다. 그래야 더는 클립보드를 받지 않습니다. 그다음:

| 대상 | 방법 |
| --- | --- |
| Windows | 1. 알림 영역 아이콘을 오른쪽 클릭해 **LiteBridge 종료**를 누릅니다. 2. `LiteBridge-<버전>-windows.exe --uninstall`을 실행합니다. 로그인 시 자동 실행 항목(`HKCU\Software\Microsoft\Windows\CurrentVersion\Run`의 `LiteBridge` 값)과 `%APPDATA%\LiteBridge`(설정, 암호화된 허브 연결 정보, 로그, 캐시)를 지웁니다. 3. 실행 파일을 지웁니다. 받은 파일은 `다운로드\LiteBridge`에 남아 있으니 필요 없으면 지웁니다. 이 밖에 시스템에 쓰는 것은 없습니다. 2번을 손으로 하려면 `reg delete HKCU\Software\Microsoft\Windows\CurrentVersion\Run /v LiteBridge /f`와 `rmdir /s /q "%APPDATA%\LiteBridge"`를 실행합니다 |
| Mac | 1. **설정… → 권한과 시작**에서 로그인할 때 자동 실행을 끄고, 메뉴 막대 메뉴에서 **LiteBridge 종료**를 누릅니다. 2. `/Applications/LiteBridge.app`을 휴지통으로 옮깁니다. 시스템 설정 → 일반 → 로그인 항목에 LiteBridge가 남아 있으면 거기서도 뺍니다. 3. 나머지를 지웁니다: `security delete-generic-password -s com.litebridge.mac`(Keychain의 허브 연결 정보, 찾을 수 없다고 나올 때까지 반복), `defaults delete com.litebridge.mac`, `rm -rf ~/Library/Caches/LiteBridge`. 받은 파일은 `~/Downloads/LiteBridge`에 남습니다. 4. 필요하면 시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용에서 LiteBridge를 빼거나 `tccutil reset All com.litebridge.mac`을 실행합니다 |
| Android | LiteBridge 아이콘을 길게 눌러 **앱 정보** → **제거**. 설정, 토큰, 캐시가 함께 지워집니다. Shizuku로 준 가려진 알림 권한도 앱과 함께 사라집니다. 빠른 설정 타일이 남아 있으면 빼 줍니다 |
| 허브 (Docker) | `hub/`에서 `docker compose down -v`. 허브를 멈추고 `hub-data` 볼륨(기기, 인증서, 파일)을 지웁니다. 그다음 내려받은 저장소를 지웁니다 |
| 허브 (실행 파일) | `launchctl unload ~/Library/LaunchAgents/com.litebridge.hub.plist` 후 그 plist, 실행 파일, 데이터 디렉터리(`LITEBRIDGE_DATA_DIR`, 예: `~/.lite-bridge`)를 지웁니다 |

## 문제 해결

| 증상 | 확인할 것 |
| --- | --- |
| 연결 버튼에서 "허브에 연결하지 못했습니다" | Tailscale이 켜져 있는지, 그 기기에서 `curl -k https://주소:18420/health`가 되는지 확인합니다 |
| 앱이 "재연결 대기"에 머묾 | 위와 같습니다. 허브가 꺼져 있으면 켜질 때 자동으로 다시 붙습니다 |
| "이 기기는 허브에서 삭제되었습니다" | 다른 기기나 허브 CLI에서 삭제한 경우입니다. 본인이 한 일이면 **다시 등록**을 누릅니다 |
| "허브 인증서가 등록할 때와 다릅니다" | 허브의 데이터 디렉터리(`tls.crt`)가 바뀐 경우입니다. 허브를 새로 설치했다면 **다시 등록**을 누릅니다. 아니라면 다른 서버가 허브 주소를 가로챈 것일 수 있으니 확인하십시오 |
| "업데이트가 필요합니다" | 허브와 앱의 프로토콜 버전이 다릅니다. 허브와 앱을 모두 최신으로 올립니다 |
| 휴대폰에서 복사해도 안 감 | 준비 상태의 **복사하면 바로 보내기**가 "켜짐"인지 봅니다. 재부팅했다면 Shizuku 서비스를 다시 시작합니다. 화면이 잠긴 동안에는 클립보드를 읽을 수 없습니다 |
| Shizuku가 "실행 안 됨"으로만 보임 | Shizuku 서비스가 켜져 있는데도 그렇다면 LiteBridge를 강제 종료한 뒤 다시 엽니다 |
| 인증번호가 안 옴 | **알림 접근**과 **가려진 인증번호 읽기**가 둘 다 "켜짐"인지 봅니다. 기능 카드의 **인증번호 보내기**(휴대폰)와 **휴대폰 인증번호 받기**(Mac)도 확인합니다 |
| Mac에서 알림이 안 뜸 | 설정 창의 **알림 설정 열기**로 LiteBridge 알림을 허용하고, **받았을 때 알림 보기**가 켜졌는지 봅니다 |
| 단축키를 눌러도 조작이 시작되지 않음 | 메뉴 막대에 "조작할 휴대폰이 연결되어 있지 않음"이 보이면 휴대폰 앱이 허브에 붙어 있지 않은 것입니다. 설정 창에서 **손쉬운 사용**이 "허용됨"인지도 봅니다 |
| 휴대폰에 포인터가 안 뜸 | 휴대폰에서 Shizuku 서비스가 켜져 있는지 봅니다. 꺼져 있으면 "키보드·마우스 조작을 받을 수 없습니다" 알림이 뜹니다. 무선 디버깅으로 띄운 Shizuku는 휴대폰을 USB로 컴퓨터에 꽂거나 디버깅 설정이 바뀔 때 함께 꺼질 수 있습니다 |
| 한영 전환이 안 됨 | 삼성 키보드의 물리 키보드 설정에서 언어 전환 단축키가 Shift+Space인지 봅니다 |
| 한참 뒤 연결이 끊김 | **배터리 제한 없음**을 켜고, Galaxy의 절전 예외 목록에 LiteBridge를 넣습니다 |

연결은 60초마다 ping을 보냅니다. 끊기면 1, 2, 4, 8, 15초 간격으로 다시 붙고, 네트워크가 바뀌면 바로 다시 붙습니다. 끊긴 동안 생긴 인증번호는 60초 안에 다시 연결되면 보내고, 그보다 늦으면 버립니다.

## 진행 상태

| 단계 | 내용 | 상태 |
| --- | --- | --- |
| Phase 1 | 허브, 기기별 토큰, 텍스트 클립보드, 인증번호 | 완료 |
| Phase 2 | Shizuku 백그라운드 클립보드, 파일·이미지 | 완료 |
| v0.2 | TLS와 인증서 고정, 자동 기기 등록, 기기 목록, 기능 켜고 끄기, 설치 파일 배포 | 완료 |
| Phase 3 | Mac 키보드·마우스로 휴대폰 조작 (v0.3) | 완료 |
| v0.4 | 조작할 휴대폰 고르기, 휴대폰 단축키 설정, 앱 자동 업데이트 | 완료 |
| v0.5 | Windows 앱, Android 빠른 설정 켜고 끄기 타일, 새 Mac 설정 창 | 완료 |
| Phase 4 | 안정화 | 예정 |

## 개발

메시지 형식은 [docs/protocol.md](docs/protocol.md)에 있습니다.

| 위치 | 검증 명령 |
| --- | --- |
| `hub/` | `bun test`. 입력 채널 지연은 `bun bench/latency.ts` |
| `mac-agent/` | `swift run CoreChecks` (Command Line Tools만으로 도는 실행형 검사) |
| `windows-agent/` | `cargo test` (프로토콜·키 처리 규칙과, `bun`으로 실제 허브를 띄워 등록·클립보드·파일·인증서·삭제를 확인). 허브 유휴 시간 초과 확인은 `cargo test -- --ignored` |
| `android-agent/` | `./gradlew :app:testDebugUnitTest` (인증번호 추출 규칙, 업데이트 버전 비교) |

0.6.0 다음 릴리스부터 배포는 버전 태그를 푸시하면 GitHub Actions가 빌드해 릴리스에 올립니다. 절차, 앱 업데이트가 기대하는 파일 이름, 워크플로에 필요한 시크릿은 [docs/releasing.md](docs/releasing.md)에 있습니다. `scripts/check-version.sh`가 모든 앱의 버전이 같은지 확인합니다. 로컬 시험 빌드는 `mac-agent/scripts/build-dmg.sh`, `android-agent/scripts/build-release.sh`, `windows-agent/scripts/build-release.sh`(macOS에서 크로스 빌드, `rustup target add x86_64-pc-windows-gnu`, `brew install mingw-w64` 필요)로 합니다.

Windows 앱은 macOS에서도 빌드하고 실행됩니다(`cd windows-agent && cargo run`). 키보드·마우스 조작만 빠지며, 디버그 빌드는 `LiteBridge-dev` 폴더를 따로 씁니다. `LITEBRIDGE_SCREENSHOT=<png 경로>`를 주면 4.5초 뒤 설정 창을 PNG로 저장하고 끝납니다. `LITEBRIDGE_PAGE`(`hub`, `devices`, `sharing`, `control`, `shortcuts`, `app`)로 처음 보일 페이지를 고릅니다.

개발용 Mac 앱은 `LITEBRIDGE_DEV=1 mac-agent/scripts/build-app.sh`로 만듭니다. 번들 ID와 Keychain 항목이 따로라서 쓰고 있는 앱을 건드리지 않습니다.

인증번호 추출은 인증 키워드와 4~8자리 숫자가 숫자 아닌 글자 40자 안에 함께 있을 때만 잡습니다. 날짜, 전화번호, 금액, 시각은 먼저 가린 뒤 찾습니다.

토큰, `config.json`, 인증서, 서명 키는 커밋하지 않습니다(`.gitignore`).

## Code signing policy

Free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org).

(SignPath.io가 무료 코드 서명을, SignPath Foundation이 인증서를 제공합니다.) SignPath Foundation이 프로젝트를 승인하면 Windows 앱에 적용되며, 그 전까지 Windows exe는 서명되지 않은 상태입니다. Mac 앱은 관리자 본인의 Apple Developer ID로 서명하고 Apple 공증을 받으며, Android 앱은 관리자 본인의 릴리스 키로 서명합니다.

0.6.0 다음 릴리스부터 모든 배포 파일은 GitHub 호스팅 러너에서 [릴리스 워크플로](.github/workflows/release.yml)가 이 저장소의 소스로 빌드하며([docs/releasing.md](docs/releasing.md)), 개인 컴퓨터에서 만든 파일은 배포하지 않습니다. 0.6.0까지는 관리자의 Mac에서 빌드했습니다.

역할:

| 역할 | 구성원 |
| --- | --- |
| 커미터·리뷰어 | [hongmono](https://github.com/hongmono) (소유자). 다른 사람의 변경은 풀 리퀘스트로 받아 소유자가 리뷰합니다 |
| 승인자 | [hongmono](https://github.com/hongmono) (소유자). 모든 서명 요청을 직접 승인합니다 |

### 개인정보 처리 (Privacy statement)

LiteBridge에는 자체 서버, 계정, 분석, 오류 보고가 없습니다. 클립보드 내용, 인증번호, 파일, 기기 이름은 사용자가 직접 운영하는 허브로만 가고, 그 허브를 거쳐 같은 허브에 등록한 다른 기기로만 갑니다.

그 밖의 네트워크 요청은 업데이트 확인뿐입니다. 각 앱은 12시간마다 GitHub(`api.github.com`)에 최신 LiteBridge 릴리스를 묻고, 업데이트를 설치할 때 `github.com`에서 받습니다. 이 요청에는 클립보드 내용, 인증번호, 파일, 기기 이름이 담기지 않으며, GitHub는 일반 HTTPS 요청(IP 주소와 클라이언트 User-Agent, Windows는 앱 버전 포함)만 봅니다. [GitHub 개인정보 처리방침](https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement)이 적용됩니다. Mac과 Windows는 설정에서 자동 확인을 끌 수 있고, Android 앱은 항상 확인합니다.

## 라이선스

Copyright © 2026 hongmono. LiteBridge는 [GNU General Public License v3.0 이상](LICENSE)(`GPL-3.0-or-later`)으로 배포하는 자유 소프트웨어입니다.

0.6.0까지의 배포본은 MIT 라이선스로 나갔고, 그 사본은 계속 MIT입니다. 이후 버전은 GPL-3.0-or-later입니다.
