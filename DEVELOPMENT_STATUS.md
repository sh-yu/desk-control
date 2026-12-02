# 개발 상태

## 2026-12-01

v0.1의 Android·Windows·Chromium 소스와 빌드 결과를 생성했습니다. Windows 호스트는 TLS 페어링, GSMTC, Core Audio, SendInput, 로컬 액션 및 매크로를 연결합니다. Android는 세로·가로 대시보드, 리모컨, 기본 IME, 시스템 화면, Wake-on-LAN 및 위젯·타일 바로가기를 제공합니다.

- 변경 경로는 `windows_host/`, `android_client/`, `browser_extension/`, `shared_protocol/`, `tests/`, `scripts/`, `docs/`입니다.
- `dist/`에 Windows x64 ZIP, Android 디버그 및 미서명 릴리스 APK, Chromium ZIP, 설치 및 등록 스크립트가 있습니다.
- Windows 실제 TLS·권한·Core Audio 스모크, Android 15 에뮬레이터 페어링·재연결·Windows 볼륨 양방향 제어, Chromium 확장 스모크 및 Windows 설치·제거를 실행했습니다.
- Android NDK/CMake가 Windows의 한글 경로에서 실패했습니다. `scripts/build-android.ps1`은 영문 임시 경로에서 빌드해 APK를 `dist/`에 반환합니다.

전체 빌드는 `.\scripts\build.ps1`입니다. Android만 빌드하려면 `.\scripts\build-android.ps1`을 실행합니다. Windows 테스트는 `dotnet run --project tests/windows_smoke/DeskControl.Smoke.csproj`, Flutter 테스트는 `android_client`에서 `flutter test`입니다.

다음 작업은 실제 YouTube Music 및 Windows 입력 검증, 물리 Android·네트워크·장시간 검증과 릴리스 서명입니다. 구현 범위와 실측 상태는 [제한사항](docs/KNOWN_LIMITATIONS.md)과 [테스트 보고서](docs/TEST_REPORT.md)를 참조하세요.
