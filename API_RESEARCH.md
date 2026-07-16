# ArcheRage 10.5 공격대 API 조사

조사 자료:

- 제공된 `api_functions.txt`, `ui_functions.txt`, `apitypes.lua`, 업데이트 채널 기록
- 제공된 9.5 원본 UI 스크립트의 `popup_menu_proc.lua`, `role.lua`, `combat_text.lua`
- 설치된 예제 애드온 `autorule`, `pocketsorter`, `statuspanel`

## 확인된 실제 API

| 목적 | 확인된 API/이벤트 | 구현에서 사용 |
|---|---|---|
| 슬롯별 이름 | `X2Unit:UnitName("team" .. memberIndex)` | 사용 |
| 역할값 | `X2Team:GetRole(teamIndex, memberIndex)` | 사용 안 함 |
| 본인 역할 설정 | `X2Team:SetRole(role)` (500ms 쿨다운) | 사용 안 함 |
| 슬롯 이동/교환 | `X2Team:MoveTeamMember(fromMemberIndex, toMemberIndex)` (1초 쿨다운) | 사용 |
| 파티로 이동 | `X2Team:MoveTeamMemberToParty(fromMemberIndex, toParty)` (1초 쿨다운) | 정확한 슬롯을 보장하지 않아 사용 안 함 |
| 공격대 변경 | `TEAM_MEMBERS_CHANGED` | 사용 |
| 역할 변경 | `TEAM_ROLE_CHANGED` | UI 갱신에 사용 |
| 전투 상태 | `X2Player:PlayerInCombat()` / `UNIT_COMBAT_STATE_CHANGED` | 사용 |
| 권한 문자열 | `X2Unit:UnitTeamAuthority("player")` | 사용 |
| 저장 | `ADDON:LoadData`, `ADDON:SaveData`, `ADDON:ClearData` | Load/Save 사용 |

## 인덱스 체계

원본 UI는 일반 공격대원을 `team%d` 유닛 토큰으로 참조하며 `memberIndex`를 이동 함수에 전달합니다. 이 구현은 1~50의 선형 인덱스를 다음처럼 표시합니다.

```text
memberIndex = (party - 1) * 5 + slot
party       = floor((memberIndex - 1) / 5) + 1
slot        = ((memberIndex - 1) % 5) + 1
```

따라서 1은 1-1, 5는 1-5, 21은 5-1, 25는 5-5, 50은 10-5입니다.

## 지원되지 않거나 사용하지 않은 기능

- 공격대 프레임에 렌더링된 색상을 직접 읽는 API: **지원되지 않음**
- 요청한 공격형/보조형/일반형/수비형/힐러 5분류를 직업·스킬셋으로 정확히 자동 판정: **지원되지 않음**
- 공격대 관리 창의 기존 위젯에 애드온 컨트롤을 안전하게 삽입하는 공개 API: **지원되지 않음**
- 임의 빈 슬롯을 생성하는 API: **지원되지 않음**

`X2Team:GetRole`과 `TMROLE_*` 상수는 존재하지만 게임 기본 역할(근거리/원거리/탱커/힐러/없음) 체계이며, 요청한 빨강/보라/일반/녹색/힐러 분류와 일대일 대응한다고 확인할 근거가 없습니다. 잘못된 자동 분류를 피하기 위해 이름별 수동 역할을 SavedData에 저장합니다.

기존 공격대 관리 창 삽입 대신 독립된 관리 창과 화면 왼쪽 토글 버튼을 제공합니다. 이는 문서에 없는 전역 위젯 이름에 의존하지 않기 위한 대체 방식입니다.

## 이동 제약

`MoveTeamMember`는 두 memberIndex 사이를 이동/교환하는 실제 API입니다. 애드온은 매 호출 후 변경 이벤트 또는 3초 타임아웃을 기다리고 실제 이름 위치를 확인합니다. 힐러가 10명을 넘거나 일반 슬롯 용량을 넘으면 요구 규칙과 실제 50슬롯 점유를 동시에 만족시킬 수 없으므로, 임의 이동하지 않고 미리보기에 미배치로 표시하며 실행을 막습니다.
