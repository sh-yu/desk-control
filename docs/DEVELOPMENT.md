# 개발 및 빌드

기준 환경은 Flutter 3.41.6 / Dart 3.11.4, JDK 17, Windows .NET SDK 10.0.404, Node.js 22 이상입니다. Android SDK와 프로젝트가 요구하는 SDK 플랫폼, Build Tools 및 NDK를 준비합니다. JDK가 자동 검색되지 않으면 `JAVA_HOME`을 설정하고 그 `bin`을 PATH에 추가합니다.

Windows에서 한 번에 빌드하려면 저장소에서 `.\scripts\build.ps1`을 실행합니다. PATH에 없는 .NET SDK는 `-Dotnet <절대 경로>`로 넘길 수 있습니다.

```powershell
dotnet run --project tests/windows_smoke/DeskControl.Smoke.csproj
dotnet publish windows_host/DeskControl.csproj -c Release -r win-x64 --self-contained -o dist/windows-x64
Set-Location android_client
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter build apk --debug
flutter build apk --release
Set-Location ../browser_extension
npm ci --ignore-scripts
npm run build
```

두 Android 빌드 모두 `android_client/build/app/outputs/flutter-apk` 또는 Gradle의 `build/app/outputs/apk`에 생성됩니다. Windows의 Android NDK/CMake가 비ASCII 경로를 처리하지 못하면 `.\scripts\build-android.ps1`이 영문 경로에 임시 소스 복사본을 만들고 APK를 `dist`에 반환합니다. 해당 스크립트는 `-DebugOnly`와 `-ReleaseOnly`를 지원합니다.

프로토콜 스모크 테스트는 격리된 설정으로 HTTPS 서버를 실제 실행하며, 운영 호스트와 별도의 테스트 코드입니다. 에뮬레이터로 검증할 때는 테스트 프로젝트에 `-- --emulator-fixture <임시 JSON 경로>`를 넘기고, 해당 파일의 포트를 `adb reverse`로 전달합니다. 테스트 호스트는 루프백에서 7분간 실행되며 `Desk QA`라는 기기 이름을 사용합니다. Windows 테스트에 `-- --audio-write-smoke`를 전달하면 실제 출력 볼륨을 잠시 변경하고 복원하는 통합 테스트도 실행합니다.
