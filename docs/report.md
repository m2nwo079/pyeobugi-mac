# 리포트

기기에 저장한 이벤트로 리포트를 계산해 메인 창의 리포트 화면에 보여 준다.
응답 모양과 계산 규칙은 서버의 `GET /api/reports/summary`와 같아서, 나중에 데이터를 주는 쪽만 서버로 바꾸면 된다.

## 구조

```
EventRecorder ──reportSource()──▶ LocalReportSource ──▶ ReportCalculator
  (store files, open segment)        (ReportSource)          (pure, same rules as the server)
                                          │
                                          ▼
                     ReportModel (date, ReportState, recorded days)
                                          │
                                          ▼
               ReportScreen (draws ReportState only) + ReportDatePicker
```

- `PyeobugiAPI`
  - `Report.swift`: 응답 모델(`ReportSummary` 등, 서버 JSON과 같은 키, null은 옵셔널)과 `ReportCalculator`
  - `ReportSource.swift`: `ReportSource` 프로토콜과 로컬 구현 `LocalReportSource`
  - `FileEventStore.events(in:from:through:)`: 저장 파일을 바꾸지 않고 읽기만 한다. 메인 액터 밖에서 불러도 된다
- 앱
  - `EventRecorder.reportSource()`: 저장 폴더를 읽는 리더와 열린 사용 구간 스냅샷으로 로컬 소스를 만든다
  - `ReportModel`: `ReportSource`만 안다. 날짜, `ReportState`, 기록 있는 날을 들고 있다
  - `ReportScreen`, `ReportCharts`, `ReportDatePicker`: 상태와 값만 받아 그린다. 저장소나 계산 코드를 모른다

`ReportSource`는 `summary(for:)`(KST 날짜 `YYYY-MM-DD`의 리포트)와 `recordedDays()`(기록 있는 날) 두 가지다.

## 불러오기

- 리포트 화면이 나타날 때마다 날짜를 오늘로 돌리고 불러온다. 처음에는 불러오는 중 상태를 보여 준다
- 날짜를 바꾸면 새 결과가 올 때까지 이전 화면을 그대로 둔다
- 조회가 끝날 때마다 `recordedDays()`로 달력의 기록 있는 날을 다시 받는다
- 파일 읽기와 계산은 `@concurrent` 함수가 메인 액터 밖에서 하고, 결과만 메인으로 넘긴다.
  메인에서는 열린 사용 구간 스냅샷만 가져온다
- 상태
  - 결과의 `hasData`가 참이고 그날 사용 시간이 0보다 크면 `.ready`
  - 그 밖에는 `.empty` (나쁜 자세나 뽀모도로만 있는 날도 그릴 사용 시간이 없어 빈 화면)
  - 읽기에 실패하면 `.failed(offline: false)`. 로컬 소스에는 오프라인 상태가 없다

## 계산 규칙

서버 집계와 같다. `ReportTests`가 서버 테스트와 같은 입력과 기대값으로 확인한다.

- 날짜: 사용 구간은 `startedAt`의 KST 날짜, 나머지 이벤트는 `occurredAt`의 KST 날짜 (`Event.reportDay`)
- 기간
  - `day`: 요청 날짜 D
  - `yesterday`: D − 1일 (주가 바뀌어도 그대로)
  - `week`: D가 속한 주의 월요일부터 D까지
  - `lastWeek`: 지난주 월요일부터 D − 7일까지 (이번 주와 같은 길이)
- 기간 값
  - `usageSeconds`: `durationSec` 합
  - `postureKeepRate`: (사용 − 나쁜 자세) ÷ 사용 × 100을 마지막에 한 번만 반올림(0.5는 올림). 사용 시간이 0이면 null
  - `turtleNeckCount`: `POSTURE_BAD` 개수 (살짝 숙임 포함)
  - `pomodoroCount`: `POMODORO_COMPLETED` 개수
- `hasData`: D에 사용 시간, `POSTURE_BAD`, `POMODORO_COMPLETED` 중 하나라도 있음
- `hourly`: 항상 0~23시 24개. 구간은 시작한 시에 통째로 넣는다(시 경계를 넘어도 나누지 않음). 사용 시간이 없는 시는 null
- `turtleNeckTimeline`
  - `occurredAt`: D의 `POSTURE_BAD` 시각, 시간순
  - `peakHours`: 감지가 가장 많은 시. 2회 이상일 때만, 동점은 모두, 오름차순
- `distribution`: D의 사용 시간이 0이면 null
  - 바른 자세 = 사용 − 나쁜 자세, 살짝 숙임 = `mildDurationSec` 합, 거북목 = 나쁜 자세 − 살짝 숙임
  - `goodRate`는 유지율과 같고, 나머지(100 − `goodRate`)를 살짝 숙임 : 거북목 시간 비율로 최대 잔여 방식으로 나눈다. 나머지가 같으면 거북목에 준다
  - `mildDurationSec`가 없는 구간의 나쁜 자세는 모두 거북목
- `comment`: D의 유지율 80 이상 `GOOD` "오늘 잘했어요", 50 이상 `NORMAL` "조금만 더 신경 써 볼까요?", 그 밖 `BAD` "목을 쭉 펴 볼 시간이에요". 사용 시간이 0이면 null
- 미래 날짜: 기록 없는 날과 같은 빈 응답
- 계산에 필요한 범위: D − 13일(지난주 월요일이 가장 이를 때)부터 D까지만 읽는다

### 서버와 다른 점

- 오늘 리포트에는 아직 끊기지 않은 사용 구간(`UsageTracker.snapshot()`)을 더한다. 메모리에서만 더하고 저장하지 않으므로,
  리포트를 열어도 저장된 구간이 잘게 나뉘지 않는다. 스냅샷은 얼굴을 마지막으로 본 시점까지만 센다
- 서버는 같은 `eventId`를 한 번만 저장하지만, 로컬 저장소는 복구할 때 이미 중복을 걸러 두므로 계산에서 다시 거르지 않는다

## 달력의 기록 있는 날

- 날짜 목록을 주는 서버 API는 없다
- 로컬 소스는 저장된 날짜(최대 보관 90일)를 모두 읽어 날마다 `hasData`를 계산하고, 오늘 이후 날짜는 뺀다.
  열린 사용 구간도 더한다
- 걸리는 시간은 재지 않았다. 느리면 보고 있는 달만 읽도록 좁힌다

## 서버 구현으로 바꿀 때

- `ReportSource`의 서버 구현만 만들어 `EventRecorder.reportSource()` 대신 넘긴다. 화면, `ReportModel`, 이벤트 기록 코드는 그대로 둔다
- 조회 전에 열린 사용 구간을 마감하고 남은 이벤트를 먼저 보낸 뒤 조회해야 한다.
  서버는 받은 이벤트만 세므로, 그렇지 않으면 진행 중 구간과 아직 안 보낸 이벤트가 빠져 로컬 리포트와 숫자가 달라진다.
  보내기가 오래 걸리면 기다리는 시간에 상한을 두고 조회한다
- 오류 상태(`.failed(offline:)`)를 연결 끊김과 그 밖으로 나눠 쓴다
- `recordedDays()`: 날짜 목록 API가 없으면 한 번이라도 받아 둔 날짜 중 `hasData`인 날로 채운다
- 응답 디코딩은 `ReportSummary`를 그대로 쓴다. 이전 형식 예시(`today` 키) 응답은 지금 모델로 디코드되지 않는다

## 화면

크기와 글꼴 상수는 `docs/app-window.md` 리포트.

- 지표 카드 4개
  - 정자세 유지율: 값이 없으면 "–"
  - 거북목 횟수
  - 뽀모도로 완료: 아래 문구는 "이번 주 누적 N개"
  - 총 사용 시간: 1시간 미만은 "N분", 그 이상은 "N시간 M분"
  - 어제 비교 문구: "어제보다 N%p 올랐어요/줄었어요", "어제보다 N회 늘었어요/줄었어요", "어제보다 N분 늘었어요/줄었어요", 같으면 "어제와 같아요".
    어제 사용 시간(`yesterday.usageSeconds`)이 0이면 비교하지 않고 "어제 기록이 없어요"
- 시간대별 정자세 비율: 기록 있는 시 중 마지막 6개를 막대로. 80 이상 main4, 70 이상 main3, 그 밖 main2 (범례 "80% 이상", "70 ~ 80%", "70% 미만"과 같은 기준)
- 자세 분포: 바른 자세 main4, 살짝 숙임 main3, 거북목 main2. 도넛과 범례의 비율은 응답의 비율이 아니라 초로 다시 계산한다. 아주 작은 조각도 둥근 끝 점으로 보인다
- 거북목 감지 시점
  - 축: 끝은 지금(오늘일 때)과 마지막 감지 중 늦은 쪽, 거기서 10시간 앞까지. 첫 감지가 더 앞이면 그만큼 늘린다. 양끝은 2시간 단위로 맞추고, 눈금 라벨은 6개를 넘지 않게 간격을 벌린다. 감지가 없으면 10시~20시
  - 오른쪽 문구: 감지가 없으면 "감지된 거북목이 없어요", 몰린 시간대가 있으면 "오후 2시대에 몰려 있어요" 또는 "오전 9시대와 오후 2시대에 몰려 있어요",
    감지는 있지만 몰린 시간대가 없으면(감지 1회 등) "특별히 몰린 시간대는 없어요"
  - 시간대 이름: 0시 "밤 12시대", 1~11시 "오전 N시대", 12시 "낮 12시대", 13~17시 "오후 N시대", 18~23시 "저녁 N시대"
- 차트는 Swift Charts 없이 SwiftUI 도형으로 그린다. 막대·도넛·점 배치가 단순해서 축과 주석을 꺼야 하는 Swift Charts보다 짧고 모양을 정확히 맞출 수 있다

### 날짜 선택과 달력

- 버튼 문구: 오늘이면 "오늘", 어제면 "어제", 그 밖에는 "월요일"처럼 요일, 뒤에 "(2026.11.29)"
- 달력
  - 그 달 1일이 속한 주의 일요일부터 5주. 끝 날짜가 잘리는 달은 6주
  - 날짜 상태: 오늘(main2 배경, 흰 글자), 기록 있음(굵게, main3), 기록 없음(grey700), 다른 달·미래(grey300). 오늘이 아닌 선택 날짜는 main3 테두리
  - 미래 날짜는 고를 수 없고, 이번 달에서는 다음 달로 넘어가지 않는다
  - 열 때마다 선택한 날짜의 달로 시작한다
- 달력은 리포트 화면 전체를 덮는 맨 위 레이어에 그린다. 버튼은 `anchorPreference`로 위치만 알리고,
  레이어가 버튼 오른쪽 끝·아래 8pt에 달력을 둔다. 그래서 다른 카드나 제목 막대에 가려지지 않는다
- 닫기: 날짜를 고르거나, 버튼을 다시 누르거나, 리포트 화면의 다른 곳을 누르면 닫힌다.
  다른 곳을 누른 클릭은 달력보다 아래에 깔린 투명 레이어가 받으므로 달력만 닫히고 그 아래 요소에는 전달되지 않는다.
  사이드바는 레이어 밖이라 누르면 그 동작만 한다

## 확인 방법

- 로직 테스트: `cd Packages/PyeobugiAPI && swift test` (`ReportTests`)
- 실제 기록으로 보기: 감지를 잠시 켠 뒤 메인 창의 리포트 화면을 연다. 저장 파일 위치는 `docs/events.md`
