# 작업 순서와 미결정 사항

## 완료

- 저장소 세팅: 훅, Xcode 프로젝트, 패키지 (`docs/setup.md`)
- `PostureCore`: 점수, 상태 기계, 평활, 기준 잡기, 거리 변화, 말풍선 고르기, 공부 타이머, 일시정지 (`docs/detection.md`)
- 최소 앱: 카메라 + Vision + 엔진 연결, 메뉴 막대 상태 표시
- 카메라 장치: 내장 카메라 우선, 없으면 `systemPreferredCamera`, 실행 중에는 바꾸지 않음 (`docs/detection.md` 카메라 설정)
- 온보딩: 시작 화면 애니메이션, 권한, 기준 잡기(미리보기와 얼굴 영역·눈·코·입 표시), 완료 여부 저장,
  메뉴의 "기준 잡기" 창 (`docs/intro.md`, `docs/architecture.md`)
- 거북이 오버레이: 크기 설정(작게·보통·크게), "전체 화면에서도 표시"(기본 꺼짐) (`docs/overlay.md`)
- 말풍선 6종, 공부 타이머(집중 25분·휴식 5분), 스트레칭 알림, 거리 말풍선을 누르면 기준 잡기 (`docs/overlay.md`)
- 메인 창과 설정: 1280×832 메인 창, 사이드바, 설정 화면(본문 스크롤), 기준 잡기 창 가운데 배치,
  미리보기의 어두운 대기 배경 (`docs/app-window.md`)
- 앱 정보: 표시 이름 "펴부기", 버전 0.1.0, 앱 아이콘, 한국어 표준 메뉴 (`docs/architecture.md`)
- Dock 아이콘: 제목 막대가 있는 창이 열려 있는 동안만 표시, 닫으면 메뉴 막대 전용 (`docs/architecture.md`)
- 일시정지: 메뉴 막대에서 30분·1시간·다시 켤 때까지, 자동 재개, 그동안 거북이 숨김 (`docs/architecture.md`)
- 자리비움: 설정 토글(기본 꺼짐), 얼굴이 5분 안 보이면 감지 멈춤, 토스트와 메뉴 막대 안내 (`docs/detection.md`)
- 로컬 이벤트 저장소: 이벤트 8종, 사용 구간, 날짜별 파일, 비정상 종료 복구, 90일 보관·하루 상한 (`docs/events.md`)
- 로컬 리포트: 서버와 같은 규칙의 계산(`ReportCalculator`), `ReportSource` 로컬 구현, 데이터 화면, 날짜 선택과 달력.
  차트는 Swift Charts 대신 SwiftUI 도형 (`docs/report.md`)
- 감지 중 CPU: 감지만 할 때 카메라 15fps. 합계 41.41% → 25.89% (`docs/detection.md` 카메라 설정).
  1280×720 형식은 평균 pitch 차이 1.66°(기준 1.5°)로 하지 않음 (`docs/detection.md` 감지 중 1280×720 형식)

## 남은 일

### 기능

1. **서버 연동 (`PyeobugiAPI`)**: 아래 순서로, 로컬 서버(`docs/setup.md` 5번)로 확인한다
   1. 로컬 서버와 리포트 숫자 대조: 같은 이벤트로 로컬 `ReportCalculator`와 서버 리포트가 같은 값을 내는지
   2. 기기 등록: 기기 ID 생성(`docs/events.md`), `deviceSecret`은 키체인
   3. 저장된 이벤트 전송: 안 보낸 이벤트(`sent == false`)를 꺼내고 보낸 것을 표시하는 저장소 메서드, 큐 전송
   4. 서버 리포트로 전환: `ReportSource` 서버 구현만 만들고, 조회 전에 남은 이벤트를 먼저 보낸다
      (`docs/report.md` 서버 구현으로 바꿀 때). 오류 상태를 쓴다
2. **로그인 시 실행**: `SMAppService.mainApp`. 로그인으로 켜질 때는 메인 창 없이 메뉴 막대만 띄운다.
   실행 직후는 `.regular`라 Dock 아이콘이 남으므로 `.accessory`로 시작해야 한다.
   로그인으로 켜졌는지 판별하는 방법은 확인 필요
3. **다중 모니터**: 지금 거북이는 주 화면에만 나온다
4. **설정 객체 분리**: 감지 쪽 설정(교정 강도, 자리비움)이 `TurtleOverlay`에 있다. 설정 상태를 별도 객체로 떼어 낸다
5. **xcconfig 위치 정리**: 루트 `Config/`와 `PyeobugiMac/Config/`에 같은 파일이 있고, 프로젝트는 `PyeobugiMac/Config/`를 쓴다.
   `CLAUDE.md`와 `docs/setup.md`는 `Config/`를 가리킨다. 한쪽으로 합치고 문서를 맞춘다

### 배포

- **Bundle ID 결정**: 지금 `com.m2nwo079.PyeobugiMac`. 바꾸면 설정·기록·카메라 권한이 초기화된다 (`docs/architecture.md`)
- **Apple Developer Program 가입 여부**: Developer ID 직접 배포와 Mac App Store 모두 필요
- **Developer ID 서명과 공증**: 가입하면 ad-hoc 서명 대신 쓴다.
  지금은 ad-hoc 서명 테스트용 dmg만 만든다 (`scripts/make-dmg.sh`, `docs/setup.md` 7번)
- **저작권 문구**: `INFOPLIST_KEY_NSHumanReadableCopyright`가 비어 있다
- **CI**: GitHub Actions macOS 러너에서 빌드와 `swift test`
- **Mac App Store로 낼 경우 할 일**
  - `PrivacyInfo.xcprivacy` 추가: `UserDefaults` 사용 이유 신고, 수집 데이터 종류
  - 개인정보처리방침 페이지와 앱 안 링크
  - `Info.plist`에 `ITSAppUsesNonExemptEncryption` 설정
  - 쓰지 않는 엔타이틀먼트 `files.user-selected.read-only` 제거 (파일 열기·저장 패널을 쓰지 않음)
  - 서버 연동 뒤 개인정보 라벨(익명 사용 기록) 작성
  - 연령 등급 설문
  - 앱 설명과 화면 문구에서 치료·진단으로 읽힐 수 있는 표현 점검

### 검증

- 교정 강도 각도(진입 느슨 15°·보통 10°·엄격 6.5°)가 Vision pitch에서 맞는지
  - 라벨: 바른 자세 / 거북목(머리 내밀기) / 고개 숙임 / 필기·자료 보기
  - 조명·거리를 바꿔 라벨당 2~3회, 라벨별 오탐률·검출률로 비교
  - 기록에는 pitch·크기·시각만 저장, 영상 저장 금지 (`recordings/`는 gitignore)
- 화상회의 앱과 카메라 동시 사용
- App Nap이 백그라운드 감지 주기에 주는 영향
- 최신 macOS(26 이후)에서 앱 아이콘이 회색 틀 없이 보이는지. 틀이 생기면 Icon Composer `.icon` 형식을 함께 둔다
- 내장 카메라가 없는 Mac에서 카메라 선택, iPhone 연속성 카메라를 연결한 상태
- Finder 재실행과 Dock 아이콘 클릭으로 창이 앞으로 오는지, Xcode의 Run으로 실행할 때 창이 맨 앞에 뜨는지,
  마지막 창을 닫거나 Dock으로 내렸을 때의 Dock 아이콘 (`open` 재실행과 실행 파일 직접 실행으로는 확인함)
- 기준 잡기 미리보기에서 얼굴 표시가 거울 모드 영상과 맞게 겹치는지, `.medium` 화질이 창 전체에서 충분한지

### 선택

- 감지 중 CPU 남은 후보: 영상 형식 `420f`(앱 안 변환), Vision 요청 정리. 프로파일에서 각 부분이 차지한 몫이 1.87%p, 1.38%p로
  같은 빌드끼리의 합계 차이(+0.63~+3.69%p)와 비슷한 크기라, 줄여도 측정에서 구분하기 어렵다. 효과는 측정하지 않았다.
  측정 조건: Release, 거북이 표시, 감지 켬, 3라운드, 실행 후 6~71초, 앱 + `cameracaptured` 합계, 코어 1개 기준,
  실내 조명 켬, 시스템 비디오 효과 꺼짐. 시스템 비디오 효과의 `Info.plist` 키는 제안으로만 남긴다

## 미결정 사항

| 항목 | 선택지 | 메모 |
| --- | --- | --- |
| 최소 macOS | 13 / 14 / 15 | 지금 14.0. `@Observable` 14+ |
| 배포 채널 | Developer ID / App Store | 둘 다 유료 Program 필요 |
| 서명 | Developer ID / ad-hoc | ad-hoc은 빌드마다 권한 재요청 가능 |
