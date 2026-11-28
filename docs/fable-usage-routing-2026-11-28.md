# Fable 우선 사용 — 남은 사용량을 읽어 세션 모델을 고르는 방법 조사

> 작성: 2026-11-28 / 확인 환경: Claude Code 2.1.332 (native), claude.ai 구독 로그인, macOS
> 위치: **L1 (agent-framework)** — `sib spawn` 의 모델 선택을 바꾸기 전의 근거 문서. 이 문서는 조사와 권고까지이며 sib·설정·훅은 바꾸지 않았다.
> 표기: **[확인]** 공식 문서나 이 기기의 실제 출력으로 확인한 것 · **[관찰]** 설치본 내부 문자열 등 문서에 없는 근거 · **[추정]** 근거가 간접적인 판단.

## TL;DR

1. 기계가 읽을 수 있는 **Fable 전용 잔량은 `claude -p /usage` 한 가지**다. 이 명령은 `Current week (Fable): N% used · resets …` 줄을 출력하고, 토큰은 0, 비용은 $0, 걸리는 시간은 약 1.6초다 [확인]. 상태 줄 JSON 의 `rate_limits` 에는 5시간 창과 7일 창만 있고 Fable 창은 없다 [확인].
2. 내장 기능만으로는 "남은 양을 보고 Fable 을 쓰다가 내리기"를 할 수 없다. `--fallback-model`/`fallbackModel` 은 과부하·서버 오류에서만 동작하고, rate limit 과 사용 한도에서는 동작하지 않는다 [확인]. Fable 주간 한도에 닿으면 대화형 확인 창이 뜬다. 지켜보는 사람이 없는 pane 에서는 이 창에서 멈춘다 [확인].
3. 권고: **sib spawn 이 `--model` 을 받지 않았을 때만**, 캐시해 둔 `claude -p /usage` 값으로 Fable 을 고른다. 고르는 조건은 Fable 주간 사용률이 주간 경과율보다 앞서지 않는 것(페이스 기준)이다. 값을 읽지 못하면 계정 기본 모델(Opus)로 띄운다. 명시한 `--model` 은 언제나 우선한다.

## 1. 남은 사용량을 읽는 경로

| 경로 | 무엇이 나오나 | 모델별 값 | 스크립트에서 쓸 수 있나 | 근거 |
|---|---|---|---|---|
| 상태 줄 stdin JSON `rate_limits` | `five_hour`, `seven_day` 의 `used_percentage`(0–100)와 `resets_at`(epoch 초). gateway 뒤에서는 `spend_limit` 도 나온다 | **없음** | 쓸 수 있음. 단 claude.ai Pro/Max/Ultra 구독에서, 세션의 첫 API 응답 뒤에만 나온다 | [확인] code.claude.com/docs/en/statusline (2026-11-28) · `~/.cache/cmux/claude-limits.json`(L1 `statusline.sh` 가 이미 기록함)에도 두 창만 있음 |
| `claude -p /usage` (텍스트) | `Current session`(5h) · `Current week (all models)` · `Current week (Fable)` 의 `N% used · resets <시각>`. 이어서 사용 기여 분석이 나온다 | **Fable 주간 창 있음** | 쓸 수 있음. `--output-format json` 을 붙여도 본문은 `.result` 문자열 안에 있다. 토큰 0, `total_cost_usd` 0 | [확인] 이 기기에서 2026-11-28 실행 |
| 대화형 `/usage` 화면 | 위와 같은 사용량 막대, 기여도, 권고 | 있음 | 사람이 보는 용도 | [확인] docs/en/costs §Plan usage breakdown |
| `/api/oauth/usage` (Claude Code 내부 호출) | `five_hour`, `seven_day`, `seven_day_opus`, `seven_day_sonnet`, `seven_day_overage_included` 등. 마지막 키는 화면에 "Fable limit" 으로 표시된다 | 있음 | **권장하지 않음.** 문서에 없는 엔드포인트이고, Keychain 의 OAuth 토큰이 필요하다(권한 창이 뜰 수 있음) | [관찰] 2.1.332 바이너리 문자열 |
| 응답 헤더 `anthropic-ratelimit-unified-*` | 5h/7d reset, utilization, overage 상태, representative-claim 등 | 일부 | 쓸 수 없음. Claude Code 내부에서만 읽고 hook 이나 상태 줄에 넘기지 않는다 | [관찰] 같은 바이너리 |
| API 헤더 `anthropic-ratelimit-{requests,tokens,input-tokens,output-tokens}-*` | 분당 RPM/ITPM/OTPM 잔량. 모델 클래스별 버킷이 있고 Fable 5.2 는 별도 버킷 | 있음 | **해당 없음.** API 키(Console) 과금 경로의 분당 rate limit 이고, 구독의 5h·주간 한도와는 다른 것이다 | [확인] platform.claude.com/docs/en/api/rate-limits (2026-11-28) |

참고 사항:

- `/usage` 는 사용량 엔드포인트를 호출하는데, 이 엔드포인트 자체가 rate limit 에 걸릴 수 있다. 실패하면 60분 안의 마지막 값을 `Showing last-known usage` 로 보여 준다 [확인 docs/en/costs]. 그러니 spawn 할 때마다 부르지 말고 TTL 캐시를 두어야 한다.
- 상태 줄 캐시 파일은 "마지막으로 상태 줄을 그린 세션"의 값이라 늦을 수 있다. 같은 시각에 `/usage` 값과 다른 것을 실제로 봤다 [확인].
- `claude -p` 는 실행할 때 로그인 만료 예정 경고를 stderr 로 출력할 수 있다. 파서는 stdout 의 `Current …` 줄만 읽어야 한다.

## 2. 한도의 구조 (모델별 한도가 따로 있나)

- **5시간(session)과 주간(all models) 한도는 모든 모델이 함께 쓴다.** 모델을 바꿔도 회복되지 않는다 [확인 docs/en/errors §Usage limits].
- **Opus·Sonnet 계열 한도**("You've hit your Opus limit" / "Sonnet limit")는 그 계열에만 걸린다. 다른 계열로 `/model` 을 바꾸면 계속 쓸 수 있다 [확인 같은 문서].
- **Fable**: 플랜과 seat 등급에 따라 Fable 사용량은 플랜 포함분 대신 usage credits 로 과금될 수 있다 [확인 docs/en/model-config §Fable and usage credits]. 이 계정의 `/usage` 에는 `Current week (Fable)` 줄이 따로 있으므로, **주간 Fable 포함분이 있고 그것을 넘으면 credits 로 넘어가는 구조**다 [확인: 출력 · 문구 "Fable limit reached · continuing on Fable 5.2 uses usage credits" 는 docs/en/errors].
- Fable 사용량이 5h·주간(all models) 창에도 함께 계산되는지는 문서가 직접 말하지 않는다. "Usage counts against the session and weekly allowances at the same time" 이라는 문장으로 보아 함께 계산된다고 본다 [추정]. Fable 의 토큰 단가는 Opus 5.5 의 2배(API 기준 $8/$40 대 $4/$20, claude-api 스킬)이므로, 같은 일을 하면 공용 창도 더 빨리 쓸 것이다 [추정].

### Fable 주간 한도에 닿으면 생기는 일

- 대화형 세션: "You've reached your Fable limit for this week. Switch models?" 창이 뜨고 선택지는 `Switch to <기본 모델>`(이 세션만), `Continue with usage credits`(credits 가 켜져 있을 때), `Not now` 다 [관찰 바이너리 · 동작은 docs/en/model-config 에서 확인]. 세션 중에 창을 닫으면 그 턴은 기본 모델로 계속된다 [확인].
- Remote Control·background·teammate 세션: `dialogExpiry`(기본 5분) 동안 기다린 뒤 요청을 보내지 않고 턴을 끝낸다 [확인].
- `-p` 비대화형: **묻지 않고 credits 로 과금한다** [확인]. `claude -p --model fable` 로 도는 스크립트가 있다면 주의해야 한다. 현재 L1 의 `-p` 호출(`cmux/brief-lead`)은 `opus` 를 쓴다.
- sib pane 은 보통 대화형 터미널이다. 그래서 지켜보는 사람이 없으면 이 창에서 멈춘 채로 남는다 [추정: 일반 대화형 세션에는 만료 시간이 적용된다는 서술이 없음].

## 3. 내장 기능으로 되는 것과 안 되는 것

| 기능 | 동작 | 이번 목적에 쓸 수 있나 |
|---|---|---|
| `--fallback-model a,b` / `fallbackModel` | 주 모델이 과부하·사용 불가·non-retryable 서버 오류일 때 그 턴만 전환한다. "Authentication, billing, rate-limit, request-size, and transport errors never trigger a switch." | **안 됨** [확인 docs/en/model-config] |
| Fable 한도 확인 창 | 한도에 닿은 뒤 사람이 고른다 | 사람이 지켜볼 때만 됨 |
| `autoContinueAtUsageLimit` | 한도가 풀릴 때까지 기다린 뒤 이어서 한다 | 모델 선택과는 상관없음 |
| `ANTHROPIC_DEFAULT_MODEL` / settings `model` / `--model` | 시작 모델을 고정한다 | 정적 선택만 할 수 있음 |
| `availableModels` | 고를 수 있는 모델을 제한한다 | 상관없음 |
| 안전 분류기 fallback | cyber/bio 로 거절되면 다른 Opus 로 다시 실행한다 | 상관없음 |

"남은 양이 X% 이하이면 다른 모델로" 같은 내장 설정은 확인한 문서 범위(model-config, costs, errors, settings-reference, statusline; 2026-11-28)에 없다.

## 4. 현재 L1 의 모델 지정 위치

- `agents/orch.md` frontmatter 의 `model: "fable"` — 데스크는 항상 Fable 로 뜬다.
- `bin/sib spawn` — `--model` 을 주지 않으면 플래그 없이 `claude` 를 띄우므로 계정 기본 모델(Opus 5.5)로 뜬다. 준 값은 `claude --model <m>` / `codex -m <m>` 으로 넘긴다.
- `bin/agent-scout`, `cmux/seeds/agent-committee.md` — 위원회 멤버는 기본 `opus`.
- `cmux/brief-lead` — `claude -p --model ${BRIEF_LEAD_MODEL:-opus}`.
- `configs/claude/statusline.sh` — `rate_limits` 를 `~/.cache/cmux/claude-limits.json` 에 기록하고, `cmux/brief`(사무실 계량기)가 읽는다. Fable 창은 이 파일에 없다.

## 5. 선택지 비교

| # | 방식 | 바꾸는 것 | 장점 | 한계 |
|---|---|---|---|---|
| A | **spawn 할 때 잔량으로 고름**: sib 가 `--model` 없이 claude 를 띄울 때 캐시된 Fable 주간 사용률을 보고 `--model fable` 을 붙인다 | `bin/sib`(모델을 정하는 작은 함수), 새 캐시 파일(예: `~/.cache/cmux/claude-usage.json`, TTL 10분, `claude -p /usage` 를 파싱), bats 테스트 | 실제 잔량을 반영한다. 명시한 `--model` 과 Codex 에는 영향이 없다. 값을 읽지 못하면 지금 동작과 같다 | 판단은 띄우는 순간에 한 번만 한다(긴 세션은 도중에 한도에 닿을 수 있음). `/usage` 텍스트 형식은 문서화되지 않아서 버전이 바뀌면 파싱이 깨질 수 있다. 이때는 기본 모델로 떨어지므로 안전하다 |
| B | **일 종류별 기본 모델 표**: 데스크가 dispatch 할 때 일 종류(장기·설계·조사 / 단순 수정 등)로 `--model` 을 정한다 | `agents/orch.md` 또는 dispatch 스킬의 규칙 표 | 단순하다. 실시간 값이 필요 없다 | 잔량을 모르고 쓰므로 주 후반에 한도에 닿기 쉽다 |
| C | **모두 Fable 로 시작하고 내장 확인 창에 맡김**: sib 기본값을 `fable` 로 하거나 settings 에 `model` 을 둔다 | `bin/sib` 기본값 또는 `~/.claude/settings.json` | 가장 적게 바꾼다 | 한도에 닿으면 사람 없는 pane 이 확인 창에서 멈춘다. `Continue with usage credits` 를 잘못 누르면 과금된다. 데스크의 pane-msg 는 승인 화면에 입력하기를 거부한다 |
| D | `fallbackModel` 로 내림 | settings | — | 한도에서는 동작하지 않으므로 **제외**한다 |
| E | 상태 줄 캐시만 사용 | 없음 | 이미 있다 | Fable 창이 없다. 5h 보조 지표로만 쓸 수 있다 |

## 6. 권고

**A 를 중심으로 하고 B 를 보조로 쓴다.**

1. `sib spawn` 에서 agent 가 claude 이고 `--model` 이 없을 때만 자동으로 고른다. 명시한 `--model`(위원회 `opus` 포함)과 `--codex` 는 그대로 둔다.
2. 잔량 소스: `claude -p /usage` 의 `Current session` 과 `Current week (Fable)` 두 줄. 캐시 파일에 TTL 10분 정도로 두고, 엔드포인트 rate limit 을 피하려고 spawn 마다 새로 부르지 않는다. 캐시 갱신은 sib 안에서 해도 되고, 아침 브리프·데스크 순찰에서 해도 된다.
3. 판정은 **페이스 기준**이다. `fable_used% ≤ min(90, 주간 경과% + 15)` 이고 `session% < 80` 이면 `--model fable`, 아니면 기본 모델(Opus 5.5)로 띄운다. 이렇게 하면 주 초반에 다 쓰지 않고 주 후반까지 Fable 을 고르게 남긴다. 숫자는 처음 값이고, 1–2주 써 본 뒤 조정한다. 주간 경과율은 `resets` 시각에서 7일을 빼서 계산한다.
4. 값을 읽지 못하면 언제나 기본 모델로 띄운다. 파싱 실패, `-p` 오류, `last-known` 값이 1시간보다 오래된 경우 모두 해당한다. spawn 출력에 `model: fable (fable week 32% ≤ pace 41%)` 처럼 고른 이유를 한 줄 남긴다.
5. B(보조): 데스크 문서에 "Fable 을 아낄 일"(짧은 기계적 수정, 위원회처럼 여러 pane 을 동시에 띄우는 일)을 적어 둔다. 그런 일은 `--model opus` 를 명시하게 한다.
6. 별도 결정으로 남길 것: Fable 한도 확인 창이 뜬 pane 을 데스크가 발견했을 때 `Switch to <기본 모델>` 을 골라도 되는지. 이 선택은 과금이 없지만, 확인 창에 입력하는 일이라 사용자의 승인 범위를 먼저 정해야 한다. `Continue with usage credits` 는 자동으로 고르지 않는다.

적용 순서(승인 뒤 별도 작업): 사용량 캐시 헬퍼 → `bin/sib` 모델 선택 → bats(파싱 실패 시 기본 모델, 명시 `--model` 우선, codex 영향 없음) → 데스크 문서 한 줄.

## 7. L1 에 들어간 것 (2026-11-28)

판정 로직과 정책은 L1 에 두지 않는다. 플랜마다 Fable 줄이 있는지, 임계값이 얼마인지가 기기와 사용자에 따라 다르기 때문이다. L1 `bin/sib` 에는 연결 지점만 넣었다.

- `sib spawn --kind <k>`: 작업 종류 이름(lowercase-kebab). 상태 파일에 `kind=` 로 남긴다.
- 모델 피커(선택): `--model` 이 없을 때 `$SIB_MODEL_PICKER_FILE`(기본 `~/.config/sib/model-picker`)의 첫 줄에 있는 실행 파일을 `--agent <a> --workdir <dir> [--kind <k>]` 로 부른다. stdout 1줄째가 모델 이름(빈 줄이면 기본 모델), 2줄째가 이유다. 파일이 없거나, 피커가 실패하거나, 이름이 잘못되면 지금 동작 그대로 띄운다. 고른 모델은 상태 파일에 `model=` 로 남긴다.
- 위 §6 의 페이스 판정, 작업 종류별 규칙 표, 적용 범위(작업 폴더)는 하위 레이어의 피커와 정책 파일이 맡는다.

## 출처 (모두 2026-11-28 확인)

- code.claude.com/docs/en/statusline — `rate_limits` 필드, 나오는 조건
- code.claude.com/docs/en/model-config — aliases, `--fallback-model` 범위, Fable and usage credits, `-p` 의 자동 과금
- code.claude.com/docs/en/costs — `/usage`, plan usage breakdown, usage 엔드포인트 rate limit, 한도 메시지의 의미
- code.claude.com/docs/en/errors §Usage limits — session/weekly/Opus/Sonnet 한도, Fable 확인 창이 응답 없이 닫힐 때
- code.claude.com/docs/en/settings-reference — `autoContinueAtUsageLimit`, `dialogExpiry`, `fallbackModel`
- platform.claude.com/docs/en/api/rate-limits — API 헤더와 모델별 버킷(Fable 5.2 별도)
- claude-api 스킬(번들 2.1.332) — 모델 ID와 단가
- 이 기기의 실행: `claude -p "/usage"`(텍스트·json), `~/.cache/cmux/claude-limits.json`, 설치본 2.1.332 의 문자열(`seven_day_overage_included` → "Fable limit", `/api/oauth/usage`, `anthropic-ratelimit-unified-*`)
