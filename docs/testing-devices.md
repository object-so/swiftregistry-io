# 재사용 가능한 테스트 기기 가이드

공식 자료 확인 기준: 2026-10-27. 이 문서는 구성·검증 절차이며 실제 설치·생성·실행 결과가 아니다.
사용 단계에서 공식 안정 채널·모델·OS 조합과 이미지 revision을 다시 확인한다.

## 선택 기준

| 환경 | 모델 | 기준 OS | 목적 |
|---|---|---|---|
| Xcode 27.1 Device Hub | iPhone 18 Pro | iOS 27.0 | 일반 휴대전화 |
| 동일 | iPhone 18 Pro Max | iOS 27.0 | 큰 휴대전화 |
| 동일 | iPad Pro 13-inch (M5) | iPadOS 27.0 | 태블릿·가변 창 |
| 동일 | iPhone Duo | iOS 27.1 | 외부·내부 화면·접힘 전환 |
| Android AVD | Pixel 10 Pro / `pixel_10_pro` | Android 17 QPR1/API 37.1 | 일반 휴대전화 |
| 동일 | Pixel 10 Pro XL / `pixel_10_pro_xl` | 동일 | 큰 휴대전화 |
| 동일 | Pixel Tablet / `pixel_tablet` | 동일 | 태블릿·멀티윈도 |
| 동일 | Pixel 10 Pro Fold / `pixel_10_pro_fold` | 동일 | 화면·접힘 전환 |

Apple의 [iPhone 지원](https://support.apple.com/en-nz/guide/iphone/iphe3fa5df43/ios),
[iPad 지원](https://support.apple.com/guide/ipad/ipad-models-compatible-with-ipados-27-ipad213a25b2/27/ipados/27),
[Duo 안내](https://developer.apple.com/iphone-duo/prepare/)에서 지원 근거를 확인했다.
정확한 Simulator 모델·runtime 조합의 로컬 선택 가능 여부는 별도로 확인해야 한다.
Android 모델 식별자는 [공식 프로필 정의](https://android.googlesource.com/platform/tools/base/+/mirror-goog-studio-main/sdklib/src/main/resources/com/android/sdklib/devices/nexus.xml) 기준이다.

## Android 버전 기준

| 구성 | 버전 |
|---|---|
| Android Studio | Rabbit 1 / 2026.2.1 Stable |
| Emulator | 37.2.12 Stable |
| SDK Command-line Tools | 23.0 |
| SDK Platform-Tools | 37.0.1 |
| Google APIs 16 KB system image | API 37.1, revision 9 |

[Studio](https://developer.android.com/studio/releases)·[Emulator](https://developer.android.com/studio/releases/emulator)
릴리스 본문과 Google [도구](https://dl.google.com/android/repository/repository2-3.xml)·
[이미지 메타데이터](https://dl.google.com/android/repository/sys-img/google_apis/sys-img2-3.xml)를 대조했다.
패키지 경로는 `system-images;android-37.1;google_apis_ps16k;<ABI>`다.
Apple Silicon은 `arm64-v8a`, Intel/AMD는 `x86_64`를 기준으로 호스트 지원을 확인한다.
[안정 OS 목록](https://developer.android.com/topic/generic-system-image/releases?hl=en)과 별도로 대조하며
숫자가 크거나 배포 채널이 같다는 이유만으로 QPR Beta를 안정판으로 선택하지 않는다.

## 구성 절차

1. Apple: Xcode 27.1의 [시스템 요구 사항](https://developer.apple.com/xcode/system-requirements)을 확인한다.
   Device Hub를 열어 `+`에서 모델과 OS를 지정한다. runtime이 없으면 Components에서 준비한다.
2. Android: SDK Manager에서 기준 도구·이미지를 확인하고 Device Manager의 Create Device에서 공식 프로필을
   선택한다. 화면·밀도·힌지 기본값을 유지한다. Play Store가 필요한 검증만 Google Play 이미지로 분리한다.
3. 기기는 매 단계 새 이름/식별자로 생성한다. 기존 사용자 기기를 사용하지 않는다.
4. 도구 build, 모델·프로필, OS/API build, 이미지 revision·ABI를 기록한다.
5. 검증 후 기기를 종료하고 Simulator/AVD 자체·데이터·스냅샷을 삭제한다. 식별자로 재조회해 부재를 확인한다.
   기존 공용 SDK·runtime·다른 기기는 삭제하지 않는다.

공식 절차: [Device Hub 구성](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub),
[Apple 회전·접힘](https://developer.apple.com/documentation/xcode/interacting-with-your-app-in-device-hub),
[AVD 구성](https://developer.android.com/studio/run/managing-avds),
[Android Extended Controls](https://developer.android.com/studio/run/emulator-extended-controls).

## 점검표

- 모든 모델: 세로·가로의 잘림·가로 넘침·시스템 바·터치 영역·스크롤.
- 전환 중: 입력·선택·탐색 이력·목록 위치·모달·포커스 유지, 중복 요청·저장 여부.
- 태블릿: 창 크기 변경·멀티윈도·키보드·포인터·여백.
- 폴더블: 닫힘·완전 펼침·반쯤 펼침의 책/탁상 자세, 각 지원 방향과 연속 전환.
  Duo는 Closed/Partially Open/Open과 중간 각도, Android는 접힘·자세 제어를 사용한다.
- 접근성: 큰 글자·화면 읽기 순서·밝은/어두운 테마·긴 문구.
- 결과: 방향·자세·기대/실제 결과·화면 근거와 정리 결과를 남긴다.

시뮬레이터·AVD 결과는 실기기 성능·센서·보안 하드웨어의 증명이 아니다. 실제 부팅·동작은 여기서 미검증이다.
해당 기능의 수용 기준이 요구할 때만 기기를 사용하며 모든 서버·웹 변경에서 전체 매트릭스를 실행하지 않는다.
