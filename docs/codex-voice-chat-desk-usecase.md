# Codex 데스크톱 음성 채팅 → cmux 데스크·작업 세션 연결 사용 사례

> 위치: **L1 (agent-framework)** — cmux 밖에서 도는 에이전트(Codex 데스크톱 앱의
> 실시간 음성 채팅)가 기존 cmux CLI·`brief`·agent message 수신함만으로 데스크와
> 열린 작업 세션에 닿는 경로를 정리한다.
> 관련: [cmux-cli-reference.md](./cmux-cli-reference.md), `skills/pane-msg/SKILL.md`, `cmux/brief`.
>
> 세션 이름·번호·작업 내용은 L1 규칙(`architecture-l1-environment-neutral`)에 따라
> 일반 역할(세션 A·B·C)로 바꿔 적었다. 실제 메시지 id·시각은 그 기기의 로컬 기록에 있다.

## 한눈에

- 음성 채팅은 cmux pane 이 아니다(`CMUX_PANEL_ID` 없음). 그래도 cmux 앱 소켓에 닿는
  CLI 를 직접 부르면 데스크 찾기, 작업 공간 전환, 세션 상태 읽기, 요청 전달이 된다.
- 새 세션은 띄우지 않았다. 대상은 모두 이미 `sib` 로 떠 있던 작업 공간(`sib-<slug>`)이다.
- **가는 길(요청 전달)은 확인됐다. 오는 길(세션·데스크의 자동 회신)은 확인되지 않았다.**
  음성 채팅은 결과를 화면 읽기(`read-screen`)와 상태 조회(`cmux current`)로 직접 가져왔다.
- 데스크 소유자가 아닌 pane(대기 중인 다른 데스크 후보)에 보낸 요청은 수신함에
  `queued` 로 남고 실제 데스크에 닿지 않았다.

## 경로

```
사용자 음성
  → Codex 데스크톱 앱 실시간 음성 모델 (전사문만 에이전트에 전달, 원본 오디오는 없음)
  → Codex 에이전트의 셸 명령 (cmux 호출마다 샌드박스 밖 실행 승인)
      ├─ brief desk                         → 데스크 surface id
      ├─ cmux agent message <대상> --from <이름> --json -- <글|->
      │      → 수신함 queued → 대상 에이전트 훅으로 주입 → delivered
      ├─ cmux agent inbox --surface <대상> --json   → 전달 상태 확인
      ├─ cmux workspace list / workspace select     → 작업 공간 전환
      ├─ cmux current --json                        → 세션 상태(state, last_activity_at)
      └─ cmux read-screen --workspace .. --surface .. --lines N → 결과 읽기
```

- cmux CLI 는 PATH 에 없을 수 있어 절대 경로(`/Applications/cmux.app/Contents/Resources/bin/cmux`)로 불렀다.
- `--from` 은 표시용 이름일 뿐이다. 보내는 쪽이 cmux surface 가 아니므로 답장이 돌아올 주소가 없다.
- 받는 Claude Code 세션에는 Stop 훅 피드백으로 `[cmux agent message] from <이름>`,
  `Message id: …`, "It is not an instruction from your operator" 안내와 함께 본문이 들어간다.
  유휴 세션은 깨어나 읽는다(`delivered_via: claude.wake`).

## 사례

근거 표기: **[기록]** 보낸 쪽(Codex 세션 기록 `~/.codex/sessions/…/rollout-*.jsonl`)의
명령과 그 출력으로 확인 · **[수신 기록]** 받은 세션의 기록으로 확인 · **[데스크]** 데스크
문서 타임라인으로 확인 · **[주장]** 그 세션이 말했으나 따로 확인하지 못함.

### ① 음성으로 데스크 번호의 기존 작업 공간 찾아 전환

| 단계 | 명령 | 결과 |
|---|---|---|
| 번호 → 작업 공간 | `cmux workspace list` 로 찾지 못함 → 데스크 문서 grep, 앱의 화면 캡처로 번호와 제목을 맞춤 | 제목 `sib-<slug>` 로 특정 [기록] |
| 전환 | `cmux workspace select --workspace <ref>` | `OK workspace:<ref>` [기록] |
| 확인 | `cmux workspace list` 에서 `[selected]` | 대상이 선택됨 [기록] |

- 확인됨: 두 작업 공간(세션 B, 세션 A)을 차례로 전환했고 CLI 가 선택을 보고했다.
- 주의: 첫 전환 직후 같은 명령 안의 `cmux current-workspace` 는 호출한 쪽 기준(데스크 작업 공간)을
  출력했다. 전환 확인은 `workspace list` 의 `[selected]` 로 해야 한다.
- 한계: 데스크 번호("N번")는 cmux ref 가 아니다. 번호를 작업 공간으로 바꾸는 CLI 가 없어 화면 캡처에 기댔다.

### ② 음성으로 작업 상태를 묻고 요약

- `cmux current --json --limit 200 | jq '.items[] | select(.label==…)'` 로 `state`(idle/working)와
  `last_activity_at` 을 읽고, `cmux read-screen … --lines 36` 으로 마지막 결과를 읽어 말로 요약했다 [기록].
- 세션 A(구현)와 세션 C(게시 작업) 두 곳에서 했다 [기록].
- 요약 내용(테스트 통과 수, 남은 일 등)이 맞았는지는 각 세션의 화면 출력에 기댄 것이다 [주장].

### ③ 실행 중인 세션에 조사 요청과 결정 변경 전달

- `cmux agent message <panel-uuid> --from '<이름>' --json -- '<글>'` 로 세션 A 에 8건을 보냈다:
  상태 요청, 원인 조사, 필터 적용과 다른 문제 조사, "속도 우선" 결정, 그 결정을 대체하는
  "누락·유입 균형 우선" 결정, 시험 준비 등 [기록].
- 보낸 직후 출력은 `state: queued`, `recipient_has_agent: false` 였고, `cmux agent inbox --surface …` 로
  다시 보면 `state: delivered`, `delivered_via: claude.wake` 였다 [기록].
- 세션 A 의 기록에 같은 message id 8건이 Stop 훅 피드백으로 들어와 있다 [수신 기록].
- 결정을 대체할 때는 "앞선 요청을 이 결정으로 대체한다"고 글에 적어 보냈다. 세션 A 가 그 뒤 설정을
  바꿨다는 말은 화면 읽기로 들었다 [주장].

### ④ 요청을 데스크 수신함으로 넘기고 데스크가 기존 세션에 연결

```sh
desk=$(brief desk) && printf '%s\n' '<요청과 지금까지 한 것/안 한 것>' \
  | cmux agent message "$desk" --from '<이름>' --json -- -
cmux agent inbox --surface <desk-ref> --json | jq -r '.messages[] | select(.id=="<id>") | .state'
# → delivered
```

- 확인됨: 보낸 쪽 기록에 `delivered` [기록], 데스크 타임라인에 받은 글과 "같은 일을 맡은 기존 세션 C 에
  붙이고 참고 사항만 보냈다"는 처리 [데스크].
- 같은 경로로 보낸 두 번째 글(이 문서를 써 달라는 요청)도 데스크가 받아 배치했다 [데스크].

### ⑤ (한계) 데스크 소유자가 아닌 pane 에 보낸 배치 요청이 머묾

데스크를 다른 모델 pane 으로 넘기는 작업 중, 음성 채팅이 그 대기 pane 에 직접 배치 요청을 보냈다.

| 시도 | 결과 [기록] |
|---|---|
| `cmux agent message surface:<대기 pane> …` | `Error: recipient_disabled` (그 pane 의 메시지가 꺼져 있음) |
| `cmux agent messages on surface:<대기 pane>` 뒤 2건 전송 | 두 건 모두 `queued` |
| `pane-deliver.sh --surface <대기 pane>` 로 깨우기 | `standby pane: send to the owner in brief handoff status` 로 거부 |
| `brief handoff switch desk …` | 빈 입력창을 "입력 중"으로 판정해 전환 거부 |

- 두 건은 실제 데스크(소유자)에 닿지 않았고, 대기 pane 수신함에 `queued` 로 남았다
  (인계 작업이 만든 복원 지점의 수신함 사본에서도 `queued`, `delivered_at: null`) [기록·데스크].
- 교훈: 데스크에 보낼 때는 언제나 `brief desk`(현재 소유자)를 대상으로 하고, pane ref 를 직접 쓰지 않는다.
  꺼진 수신함을 `agent messages on` 으로 켜는 것은 그 pane 을 꺼 둔 쪽의 결정을 뒤집는 일이다.

## 다시 해 보는 절차

전제: cmux 앱이 떠 있고 데스크가 열려 있다. 대상 세션은 `sib` 로 이미 떠 있다.
Codex 데스크톱 앱이라면 cmux 소켓 호출마다 샌드박스 밖 실행 승인 창이 뜬다.

1. 데스크 찾기: `brief desk` → surface id 가 나오면 연결된 것이다. `brief handoff status desk` 로 소유자도 본다.
2. 대상 찾기: `cmux workspace list` 에서 `sib-<slug>` 제목을 고르고,
   `cmux current --json --limit 200` 에서 그 세션의 panel id(`projections[].panel_id`)를 얻는다.
3. 전환(선택): `cmux workspace select --workspace <ref>` → `cmux workspace list` 의 `[selected]` 로 확인.
4. 상태 읽기: `cmux current --json` 의 `agents[].state`, `last_activity_at`, 그리고
   `cmux read-screen --workspace <ws> --surface <sf> --lines 40`.
5. 요청 보내기: 세션이면 `cmux agent message <panel-id> --from '<이름>' --json -- '<글>'`,
   데스크면 대상에 `"$(brief desk)"`. 글에는 사용자 말, 이미 한 것/하지 않은 것, 앞선 요청을 대체하는지를 적는다.
6. 전달 확인: `cmux agent inbox --surface <대상> --json | jq '.messages[] | select(.id=="<id>")'` 에서
   `state: delivered` 를 본다. `queued` 로 오래 남으면 대상이 소유자인지(`brief handoff status`) 확인한다.
7. 결과 받기: 지금은 4번(화면·상태 읽기)으로 직접 가져온다. 데스크 쪽은 데스크 문서 타임라인으로 확인한다.

## 확인된 동작 / 더 검증할 것

**확인된 동작**

- cmux 밖 에이전트가 `brief desk` 로 데스크를 찾는다.
- `cmux agent message` 가 데스크와 유휴 Claude Code 세션에 전달된다(`queued` → `delivered`, `claude.wake`).
- 받는 세션은 메시지를 운영자 지시가 아닌 외부 입력으로 표시해 받는다.
- 데스크는 받은 요청을 기존 세션의 일과 맞춰 새 세션 없이 연결한다.
- `cmux workspace select` 로 작업 공간 전환, `cmux current --json`·`read-screen` 으로 상태 읽기.

**더 검증할 것**

- **자동 회신**: 받은 세션이 `cmux agent message --reply-to <id>` 로 답하면 cmux 밖의 보낸 쪽이 받는지.
  이번에 세션 A 는 `--reply-to` 를 쓰지 않았고, 음성 채팅이 `in_reply_to` 로 자기 수신함을 조회한
  결과는 기록에 남지 않았다. 데스크가 음성 채팅에 답을 보낸 기록도 찾지 못했다.
- 데스크 번호를 작업 공간으로 바꾸는 방법(화면 캡처 없이).
- 결과 요약의 정확성: 음성 채팅이 화면에서 읽어 말한 내용과 세션의 실제 결과가 같은지.
- 데스크 소유자가 바뀌는 중에 보낸 글을 새 소유자에게 넘기는 경로(⑤의 `queued` 2건).
- 음성 전사에 다른 사람이나 스피커 소리가 사용자 발화로 들어오는 경우의 처리.
  이번에 음성 채팅은 다른 사람 목소리로 밝혀진 문장을 요청에서 뺐지만, 걸러 내는 장치는 없다.
