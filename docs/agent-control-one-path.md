# 에이전트 제어 경로를 하나로 — 목록과 통합 계획

- 작성: 2026-11-23
- 원칙: [`architecture-one-agent-control-path`](../agent-context/constraints/architecture-one-agent-control-path.md) (R1–R10)
- 관련: [ADR-008 Codex 는 cmux pane 에서만](../agent-context/decisions/2026-11-23-codex-runs-in-cmux-panes-only.md)
- 이 문서는 규칙과 설계만 둔다. 한 기기에서 조사한 경로 목록·숫자·사용자 원문은 그 기기의 하위 계층에 둔다
  (제약 `architecture-l1-environment-neutral` R2).

## 1. 원칙 한 줄

에이전트를 **띄우고 · 보고 · 일을 보내고 · 멈추고 · 보고받는** 방식은 하나만 둔다.
모델(Codex·Claude)과 쓰임(단독·collab·여러 모델 묶음)은 그 하나로 보내는 *내용*만 다르다.
도구(cmux·sib)가 바뀌어도 원칙은 남고, 다섯 단계가 함께 새 도구로 옮겨 간다.
여러 제어 방식을 두면 품질이 갈리므로, 가장 좋은 방식 하나를 유지하는 것이 사용자의 원칙이다.

## 2. 지금의 "그 하나"

| 단계 | 명령 | 비고 |
|---|---|---|
| 띄우기 | `sib spawn <slug> [--codex] [--worktree] [--workdir] -- <brief>` | Claude·Codex 같은 명령, 플래그만 다름 |
| 보기 | `brief sessions` · `brief tree` · Sessions 패널 · 사무실 화면 | pane 이 단위 |
| 일 보내기 | `brief send <ref> <글>` (내부: `pane-deliver.sh`) | 전달 확인 포함 |
| 멈추기 | `sib kill <slug>` · `brief done` | pane 을 닫으면 에이전트도 끝 |
| 보고받기 | `brief report "done-report: ..."` | 데스크가 실제와 대조 |

## 3. 제어 경로의 종류와 판정

판정: **맞음** = 위의 하나를 쓴다 · **어긋남** = 다른 방식 · **예외** = 원칙 밖에 둘 근거가 있음(4절).

**목록을 만드는 방법.** 이 저장소의 `bin/ cmux/ skills/ agents/ scripts/`, 하위 계층(L2·L3) 저장소, 개인 스크립트
폴더, `~/.claude/{skills,agents,hooks,rules}`, `~/.config/cmux`, LaunchAgents·crontab, 실행 중 프로세스를
`codex exec` · `claude -p` · `sib` · `claude --agent` 와 다른 오케스트레이터 이름으로 grep 한다. 찾은 경로마다 아래
종류 하나로 판정한다. 기기별 목록과 판정 결과는 그 기기의 하위 계층에 둔다.

| 종류 | 예(이 저장소) | 판정 | 근거 |
|---|---|---|---|
| `sib spawn` (claude · `--codex`) | `bin/sib` | **맞음** | 기준 경로 |
| `sib` 위의 배치 규칙 | `skills/dispatch`, `skills/collab` | **맞음** | 같은 명령으로 두 모델이 뜬다 |
| 데스크 기동 | `cmux/morning-brief.sh` → `sib spawn --agent orch --new-workspace` | **맞음** | 4단계에서 옮김. 아침 정리가 지난 데스크를 "☀" 제목으로 닫는 것은 `brief done` 과 같은 cmux 닫기다(5절 5단계에서 본다) |
| agent-scout 자리 기동 | `bin/agent-scout` `run_pane()` → `sib spawn [--codex]` | **맞음** | Claude·Codex 자리가 같은 명령으로 뜬다(4단계) |
| 일 보내기의 여러 이름 | `sib send` · `brief send` · `/pane-msg` | **맞음** | 셋 다 `pane-deliver.sh` 하나를 부른다(5절 3단계) |
| 쓰임마다 다른 "끝났다" 신호 | `/collab` 워커 폴링, `agent-scout` 의 답 파일 폴링 | **어긋남(경미)** | 결과 파일은 괜찮지만 완료 신호가 갈린다 |
| 헤드리스 Codex | `codex exec` | **어긋남** | ADR-008. 가드가 막는다 |
| 도구 있는 헤드리스 Claude | `claude -p --agent …`, `--permission-mode acceptEdits` 로 파일을 고치는 예약 작업 | **어긋남** | 도구 있는 헤드리스 에이전트(R1) |
| 도구 없는 한 번짜리 호출 | `cmux/brief-lead` 의 `claude -p --tools ""` | **예외(R7)** | 조건을 모두 채울 때만(4절 A) |
| 계측용 세션 | 자동 모드 분류기 탐침(샌드박스·스텁 CLI) | **예외(R10)** | 일꾼이 아니라 측정 대상(4절 B) |
| 세션 안 서브에이전트·워크플로 | Claude Code `Agent` · `Workflow`, pstack `arena`·`swarm`·`interrogate` | **예외(R8·R9)** | 4절 C |
| 클라우드 에이전트 | `Agent isolation:"remote"`, `/schedule` 루틴, swarm `environment:"cloud"` | **어긋남** | 데스크가 못 본다 |
| 두 번째 오케스트레이터 | 자체 worktree·질의응답을 가진 다른 에이전트 터미널 | **어긋남** | 다섯 단계를 전부 따로 가진다(R4) |
| 남의 스킬의 평가 스크립트 | 동기화되는 스킬의 `claude -p` 평가 스크립트 | **어긋남(외부)** | 여기서 못 고친다. 사용자가 직접 시킬 때만 |
| 대상 아님 | cmux automations, 메모리 데몬, 사람이 직접 친 명령 | — | 에이전트를 띄우지 않거나 제약의 Excludes |

## 4. 판단이 갈리는 것

사용자는 A·B·C 셋 다 예외로 정했다(R7, R10, R8+R9). 판정 전에 "예외 없이도 되는가"를 따졌고, 답은
'구조상 된다(`sib` 가 pane 안에서 아무 명령이나 실행할 수 있음), 단 B 는 pane 에서 측정값이 같은지 비교 실행이
필요'였다. 그 위에서 예외를 택했다.

### A. 도구 없이 한 번 답하고 끝나는 `claude -p` 는 에이전트 제어인가

- **에이전트로 본다(pane 으로 옮긴다)**: 모델이 돌고 시간과 돈을 쓰며, 멈추거나 MCP·훅을 끌고
  오면 보이지 않는 프로세스가 남는다(판정 호출이 MCP 서버를 띄우는 경우). "방식은 하나"를
  글자 그대로 지키면 예외가 없다.
- **함수 호출로 본다(예외)**: 도구가 없으면 세상을 바꾸지 못하고, 대화도 없어 "보고·일 보내기"가 의미가
  없다. 결과는 호출자가 검사하는 데이터다. 판정 수십 번을 pane 으로 띄우면 화면과 비용만 늘고 얻는 통제가
  없다. 호출자(스크립트·세션)가 이미 보이는 곳이다.
- **권고: 예외(R7)로 두되 조건을 강제한다.** 조건: `--tools ""`, stdin 닫힘, 세션 기록 없음, 타임아웃,
  MCP·훅 격리, 호출자가 프로세스 트리를 회수. 하나라도 빠지면 에이전트로 본다. `brief-lead` 는 격리·트리 회수를
  더해야 한다(5절 7단계).

### B. 측정 대상으로 띄우는 헤드리스 세션 (계측용 세션)

- **어긋남으로 본다**: 도구가 있고 `--permission-mode auto` 로 실제로 실행까지 한다. 제약의 "Never"
  (도구 있는 헤드리스 에이전트)에 정면으로 걸린다.
- **예외로 본다**: 이 세션은 일을 맡기는 대상이 아니라 *자동 모드 분류기를 재는 계측기*다. pane 으로
  띄우면 사용자의 설정·훅이 섞여 측정이 틀어진다. OS 샌드박스(임시 폴더 밖 쓰기 금지, 네트워크 없음)와
  echo 만 하는 스텁 CLI 로 실제 영향이 없다.
- **권고였던 것: 예외.** 판정대로 제약에 "계측용 세션" 예외(샌드박스·스텁·임시 폴더 조건)를 R10 으로 더했다. 판정이 어긋남이면 분류기 측정을 다른 방법으로 바꿔야
  하므로 비용이 크다 — 그래서 예외 쪽을 권한다.

### C. 세션 안의 서브에이전트·워크플로

- **어긋남으로 본다**: 데스크의 `brief tree` 에 따로 안 보이고, 사용자가 서브에이전트에 직접 말을 걸 수
  없다. pstack `arena` 처럼 "여러 모델이 겨루는" 쓰임은 여러 모델 묶음인데 길이 다르다.
- **예외로 본다**: 서브에이전트는 부모 세션의 내부 작업이다. 부모 pane 에 보이고, 부모가 멈추며
  (`TaskStop`), 결과는 부모에게 돌아오고, 부모가 `brief report` 한다 — 제어의 단위는 여전히 pane 하나.
  Claude Code 세션에서 Codex 를 서브에이전트로 띄울 수는 없으므로 모델 간 비대칭도 생기지 않는다.
- **권고: 예외(R8)로 두되 R9 로 막는다.** 같은 묶음(collab·arena) 안에서 한 모델은 서브에이전트,
  다른 모델은 `sib` 로 띄우는 것은 금지. 모델이 섞이는 묶음은 전부 `sib`.

## 5. 하나로 모으는 순서

앞 단계가 뒤 단계의 전제다. 각 단계는 따로 배치할 수 있는 크기로 잘랐다. 기기별 진행 기록은 하위 계층에 둔다.

1. ~~사용자 판정 받기~~ — 완료: 셋 다 예외(R7, R8+R9, R10). 예외는 측정·평가하고 문제가 되면 바꾼다(R11–R13, 7절).
1a. **예외 측정 도구** — 제약의 측정표를 주 1회 뽑는 검사(예: `brief audit` 의 한 항목 또는 `agent-scout` 식 스크립트).
   R7: `claude -p` 호출 수·타임아웃·호출자 종료 뒤 남은 모델 프로세스(`ps`), 조건을 빠뜨린 호출처(grep).
   R8: 데스크 결정 기록에서 서브에이전트 때문에 멈추거나 놓친 건. R10: 탐침 실행 기록의 임시 폴더 밖 쓰기·네트워크 시도,
   같은 입력 재실행 시 판정 차이. 도구가 생기기 전 첫 평가는 손으로 센다.
2. **`codex exec` 마무리** — 가드가 새 사용을 막고, 남은 사용처(개인 스크립트 포함)는 `sib spawn --codex` 로 바꾸거나 없앤다.
3. **보내기 한 갈래로** — `pane-deliver.sh` 를 유일한 전달기로 삼고 `sib send` 가 그것을 부르게 한다.
   `brief send`·`/pane-msg` 는 그 위의 이름만 남는다. 이게 먼저여야 4·5 단계가 같은 전달 확인을 얻는다.
   **완료**: `sib spawn` 의 첫 글·`sib send`·`brief send` 가 모두 `pane-deliver.sh` 를 부른다(`sib send` 의 맨
   `cmux send` 대체 경로 삭제). `brief send` 는 일하는 세션에도 `cmux agent message` 대신 그 pane 의 입력 대기열(`--queue`)을
   쓴다: 전달기를 하나로 두기 위해서다. 처음에는 한 pane 으로 보낸 `cmux agent message` 를 같은 워크스페이스의 다른
   에이전트가 읽어, cmux 가 pane 이 아니라 워크스페이스의 에이전트를 깨운다고 보았다. 지금은 아니다: cmux 0.65.2 로
   한 워크스페이스의 두 pane 에 각각 보내 보니 각 pane 이 자기 메시지만 받았다(surface 단위 전달). 도착 확인은
   '보내기 전에 없던 꼬리가 새로 보임'과 '붙여넣기 자리표시 뒤가 글의 끝'을 더해, `…[Pasted text #1].` 와 아주 좁은 pane 을 통과한다.
   남은 것: `brief report`·순찰 알림의 데스크행 `cmux agent message` 는 5단계(보고)에서 본다.
4. **agent-scout 자리를 한 길로** — `agent-scout` 의 claude 자리도 `run_pane()` 으로(`sib spawn` + 결과 파일).
   `sib spawn` 에 `--agent <name>` 을 더해 에이전트 정의를 pane 에서 쓰게 하고, 안내 문구도 그것으로 바꾼다.
   같은 `--agent` 로 **데스크 기동**도 `sib spawn --agent orch` 로 옮긴다.
   **완료**: 자리는 Claude·Codex 모두 `run_pane()` 의 `sib spawn [--codex] [--model]` 하나로 뜬다(처음부터 그랬다).
   `sib spawn` 에 `--agent <name>`·`--plugin-dir <dir>`(Claude 전용, Codex 에 주면 pane 을 열기 전에 거절)과
   `--name <title>`(새 워크스페이스 제목)을 더했고, `--new-workspace` 는 pane 밖 호출자에게도 열었다(분할은 여전히 pane 안에서만).
   데스크는 `morning-brief.sh` 가 `sib spawn desk-<MM-DD-HHMMSS> --agent orch --plugin-dir … --new-workspace --name "☀ Desk MM-DD" --no-report -- <아침 글>`
   로 띄운다. sib 가 입력창을 기다리므로 뒤에서 돌려 자동화의 30초 제한과 데스크가 뜨는 시점을 그대로 둔다.
   **자리에는 `--agent` 를 쓰지 않는다**: 자리 정의의 도구가 `Read, Grep, Glob` 라 `--agent` 로 띄우면 답 파일을 못 쓰고,
   Codex 에는 에이전트 정의가 없어 Claude 자리만 `--agent` 를 쓰면 같은 묶음이 다르게 뜬다(R3·R9). 그래서 두 모델 모두
   정의 본문을 과제 파일에 넣는 지금 방식을 유지한다. 예외가 아니라 같은 길로 보내는 *내용*의 차이다.
5. **보고 한 갈래로** — 결과는 파일로 두되 "끝남" 신호는 모두 `brief report`(또는 그 한 함수)로.
   `/collab` 워커와 agent-scout 자리 pane 도 같은 완료 계약을 받는다.
6. **파일을 고치는 예약 작업** — 권고: *도구 없는 호출*로 바꿔 diff 를 데이터로 받고, 스크립트가
   worktree 에 적용·검증한다(R7 로 들어옴). 대안은 예약 작업에서 `sib spawn` 으로 pane 을 여는 것인데,
   `sib` 가 cmux pane 밖에서 못 돌고 밤에 사람이 없어 얻는 통제가 적다.
7. **영역 담당 격리** — `brief-lead` 의 호출에 `CLAUDE_ISOLATED` 와 프로세스 트리 회수를 더해
   R7 조건을 채운다(프로세스 트리 회수 도구를 공용으로 옮기는 것도 이 단계).
8. **두 번째 오케스트레이터 걷어내기** — 앱 종료, 그 스킬 링크 제거, 원본을 보관 폴더로 옮김(Codex 도 못 보게),
   그 앱이 심은 훅은 백업을 남기고 사용자가 지운다(설정 파일은 에이전트가 고치지 않는다, `no-permission-bypass`).
9. **바깥 에이전트 막기** — 클라우드 에이전트와 남의 스킬의 평가 스크립트는 사용자가 직접
   시킬 때만 쓴다는 줄을 `cmux/session-report.md` 규칙 또는 별도 가드에 둔다. 가능하면
   `guard-codex-exec.sh` 를 일반화해 도구 있는 `claude -p` 도 막는 가드(예외 조건 검사 포함)로 만든다.
10. **제약 승격** — 1–9 가 끝나 grep·`ps` 에 예외(R7·R8·R10) 밖의 경로가 0 이면 제약 Severity 를 High → Critical 로
    올리고 AGENTS.md 에 싣는다.

## 6. 도구가 바뀔 때 (R5)

cmux 나 sib 를 다른 것으로 바꾸면, 2절 표의 다섯 줄을 새 도구의 명령으로 한꺼번에 다시 채운다.
옛 도구를 "폴백"으로 남기지 않는다(ADR-008 이 `codex exec` 폴백을 없앤 것과 같은 이유).
3절의 방법으로 경로 목록을 그때 다시 grep 해서 새로 만든다.

## 7. 예외 결정 기록과 평가

예외는 결정이지 고정된 사실이 아니다. 측정하고, 정한 날에 평가하고, 문제가 되면 바꾼다(제약 R11–R13).
형식은 영역 프로파일의 결정 기록과 같다: `날짜 | 예외 | 측정값 | 판정(유지·조건 고침·제거) | by`.
기록 자체는 측정값이 기기마다 다르므로 그 기기의 하위 계층에 둔다.
