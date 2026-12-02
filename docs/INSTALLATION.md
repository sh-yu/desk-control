# 설치

## Windows 11 x64

1. Windows ZIP을 사용자가 쓸 수 있는 폴더에 풀고 `DeskControl.exe`를 실행합니다. 사용자별 설치는 ZIP 옆의 `install-windows.ps1`로 할 수 있으며, 제거할 때는 `-Uninstall`을 사용합니다. 트레이의 **로그인 시 시작**은 선택 사항입니다.
2. 다른 기기에서 접속이 실패하고 Windows 방화벽이 차단 중이면 개인 네트워크의 TCP 47831 인바운드를 로컬 서브넷으로 한정해 허용합니다. 관리자 PowerShell에서 아래와 같이 추가할 수 있습니다. 제거할 때는 같은 이름의 규칙을 삭제합니다.

```powershell
New-NetFirewallRule -DisplayName 'DESK CONTROL TCP 47831' -Direction Inbound -Action Allow -Protocol TCP -LocalPort 47831 -Profile Private -RemoteAddress LocalSubnet
Remove-NetFirewallRule -DisplayName 'DESK CONTROL TCP 47831'
```

3. 트레이에서 **새 기기 페어링**을 열고 Android와 연결된 어댑터의 IPv4 주소를 선택합니다. 같은 Wi-Fi 공유기에서 접속하거나 USB 테더링에서 Windows에 부여된 주소를 선택합니다. 일부 게스트 Wi-Fi는 기기 사이 통신을 막습니다.

## Android 10 이상

1. `DeskControl-Android-debug.apk`를 휴대전화에 옮겨 설치합니다. Android가 출처 허용을 요청하면 APK를 연 앱에만 설치 권한을 부여합니다. 또는 개발 장치에서 `adb install -r DeskControl-Android-debug.apk`를 실행합니다.
2. Android의 **PC 페어링**에서 카메라로 QR을 스캔하거나, Windows에 표시된 `deskcontrol:` 코드 전체를 붙여넣습니다. QR은 2분 동안 유효합니다.
3. Windows 승인 창에서 이름과 권한을 확인한 뒤 승인합니다. PC 주소가 바뀌면 자동 재연결이 mDNS를 시도합니다. 필요하면 Android의 **PC 주소 변경**에서 새 주소를 입력합니다.

## Chrome 및 Edge

1. `DeskControl-Chromium.zip`을 고정된 폴더에 풉니다. Chrome의 `chrome://extensions` 또는 Edge의 `edge://extensions`에서 개발자 모드를 켜고 **압축해제된 확장 프로그램을 로드합니다**를 선택합니다.
2. 같은 Windows 사용자로 Native Messaging 호스트를 등록합니다.

```powershell
.\register-browser.ps1 -Browser Both -HostExe 'C:\PATH\TO\DeskControl.exe'
```

3. Windows 호스트를 실행한 상태에서 YouTube Music 탭을 새로고침하고 곡을 재생합니다. 확장 권한은 `https://music.youtube.com/*`의 콘텐츠 스크립트와 Native Messaging입니다. 스토어 심사나 등록 없이 로컬에서 로드하는 ZIP입니다.
4. 제거하려면 확장 관리 화면에서 확장을 제거하고 `.\register-browser.ps1 -Unregister`를 실행합니다. Windows 호스트는 트레이에서 자동 시작을 해제하고 종료한 뒤 펼친 폴더를 지웁니다. 저장된 페어링 및 액션을 초기화하려면 별도로 `%LOCALAPPDATA%\DeskControl`의 데이터를 제거합니다.

## Android 릴리스 서명

`DeskControl-Android-release-unsigned.apk`는 배포 전에 서명이 필요합니다. 서명 키는 저장소 밖에 보관합니다. `android_client/android/key.properties`에 `storeFile`, `storePassword`, `keyAlias`, `keyPassword`를 설정한 환경에서 릴리스를 다시 빌드하거나 Android SDK의 `apksigner`를 사용합니다. 배포 서명과 기존 디버그 앱의 서명이 다르면 Android가 인플레이스 업데이트를 거부합니다.
