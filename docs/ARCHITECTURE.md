# 아키텍처

- **Android**는 Flutter와 Riverpod을 사용합니다. 하나의 연결 서비스가 화면별 상태를 분리하고, Kotlin은 mDNS 조회, 네트워크 변경, 위젯, 타일, 앱 화면 켜짐을 담당합니다. 연결은 화면 전환과 회전에도 유지되며 앱이 백그라운드에 들어가면 닫힙니다.
- **Windows**는 .NET 10과 WinForms 시스템 트레이를 사용합니다. Kestrel이 인증된 TLS 네트워크를 제공하고, 입력 트래픽은 전용 소켓으로 분리합니다. NAudio, Win32 SendInput 및 GSMTC가 실제 Windows 로그인 세션에 연결됩니다.
- **Chromium** MV3 콘텐츠 스크립트가 YouTube Music 탭의 미디어와 공개 UI를 읽습니다. 서비스 워커가 Native Messaging으로 현재 Windows 사용자의 파이프에 연결합니다. 현재 재생 중인 확장 세션을 GSMTC보다 우선합니다. 출처가 모호한 Chrome 및 Edge GSMTC 세션은 음악으로 분류하지 않습니다.
- Windows는 OS DNS-SD로 서비스 존재를 알립니다. Android는 주소 복구에 광고를 참고하고 기존 페어링의 TLS 인증서 지문을 확인합니다.
- 이미지 바이트는 인증된 HTTPS 엔드포인트에서 별도로 전송하고, 두 앱에서 크기 및 캐시 수를 제한합니다.

Windows 호스트는 전용 서비스 계정이 아닌 현재 로그인 상태에서 동작합니다. 보안 데스크톱, 높은 권한의 다른 프로세스, RDP 세션에 따라 제어 범위가 달라집니다.
