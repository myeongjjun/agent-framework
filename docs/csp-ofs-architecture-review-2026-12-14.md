# agent-framework를 어디까지 해체할 수 있는가

**CSP · OFS 아키텍처 검토 | 2026-12-14 | 의사결정 제안**

> **후속 결정** · [ADR-014](../agent-context/decisions/2026-12-14-staged-standards-transition.md)에서 B → C를 채택했다. 아래의 설치 조건 불일치는 검토 당시 기준이다. [0단계 검증 결과](csp-ofs-phase-0-2026-12-14.md)에 수정한 설치 조건과 외부 프로젝트 도입을 보류한 근거를 기록했다.

규모와 변경 빈도는 L1 커밋 `9d4fa587ceb2eded657102342eb7d02bd14d1814`를 기준으로 계산했다. 이후 `1863e45`의 전송·완료 요청 변경까지 검토했다. 기존 ADR·제약의 효력은 그대로다. 실험은 공개 예제와 임시 파일로 한정했다. [검증 부록](csp-ofs-evidence-2026-12-14.md)에 고정 버전, 실행 절차, 실패와 재시험 결과를 실었다.

[기술 분석](#2-csp--ofs-기술-분석) · [구성 요소별 판단](#3-기존-구성-요소별-gap-analysis) · [시나리오](#5-네-시나리오의-비용과-위험) · [목표 구조](#6-권장-목표-아키텍처와-개선-루프) · [전환 순서](#7-단계별-마이그레이션) · [삭제 후보](#8-삭제할-수-있는-기존-코드와-남길-기능) · [성공 기준](#9-호환성-시험과-성공-기준)

## 1. Executive Summary

**B로 시작해 C로 끝내는 방안을 권한다.** 먼저 검토한 경험의 저장과 회수부터 CSP에 맡기고, OFS는 평가 과제와 역할을 다른 도구에 전달할 때 쓴다. 현재 실행 경로는 유지한다. 장기적으로 독립 프레임워크와 통합 설치기의 존속을 목표에서 뺀다.

| 판단을 가른 사실 | 결정에 미치는 영향 |
|---|---|
| CSP 명세 검사 431건과 파일 백엔드 테스트 311건이 통과했다. 읽기 전용 서버는 8개, 쓰기 가능 서버는 17개 메서드를 광고했다. 따로 회수한 판본은 다시 조회해야 기존 객체에서도 차단됐다. | 검증·저장·개정은 위임할 수 있다. 사용 직전 상태 확인과 승인 범위는 로컬 책임이다. |
| OFS 자체 가이드의 단일 문서 예제는 8/8 통과했다. Warp 제품 예제의 루트는 0/22, 버전만 바꿔도 3/22 통과했다. 현재 역할 3개도 도구 제한을 그대로 담으면 0/3이다. | 이식 단위는 검증된 일부 필드다. 제품 예제나 Worker 파일만으로 실행 권한을 복원할 수 없다. |
| 주요 5개 실행·설치 파일은 10,018줄이다. 최근 100개 커밋 중 35개가 이 중 하나 이상을 건드렸다. `brief`만 6,017줄이고 22개 커밋에 등장한다. | 저장 형식을 바꿔도 가장 자주 바뀌는 세션 운영은 남는다. 장기 비용은 세션 책임을 줄이거나 통째로 위임해야 내려간다. |
| 로컬 scout 테스트 50건이 통과했다. 그런데 승인 플래그만으로 재현 평가 없이 설치하는 성공 경로도 테스트한다. | 첫 번째 선결 과제는 승인과 평가의 관계를 명확히 하는 일이다. 현재 테스트 통과만으로 ADR 준수를 판정할 수 없다. |

**첫 시범의 범위**는 하나의 비공개 업무에서 선별한 교훈을 로컬 Store에 복사하고 검색·회수·복구를 비교하는 데까지다. 별도 데몬, 범용 OFS 실행기, 자동 대화 수집, 클라우드 계정, 새 정책 언어를 추가할 근거는 없다. 이 검토에서 운영 전환·설치·삭제를 시행하지 않았다.

## 2. CSP / OFS 기술 분석

### 2.1 무엇이 배포되었는가

| 항목 | Craft Sharing Protocol | Open Factory Spec |
|---|---|---|
| 검토 기준 | [ServiceNow AI Research, Apache-2.0](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/README.md) · [0.19.0](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/specification/VERSION) · `2954bbf`, 12월 10일 | [Warp, MIT](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/README.md) · [0.1](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/SPEC.md) · `a2e08ab`, 12월 10일 |
| 릴리스 신호 | 원격 [`csp--v0.19.0` 태그](https://github.com/craftsharingprotocol/craftsharingprotocol/tree/csp--v0.19.0)가 있다. [GitHub Releases](https://github.com/craftsharingprotocol/craftsharingprotocol/releases)는 비어 있었다. SDK·CLI·파일 백엔드·플러그인은 이 커밋에서 각각 0.19.0이다. 패키지는 독립 버전이다. | 원격 태그와 [GitHub Releases](https://github.com/warpdotdev/open-factory-spec/releases)가 모두 비어 있었다. 명세 리비전과 [제품 예제 리비전](https://github.com/warpdotdev/warp-factory-examples/blob/3d3bc5df1fe23192b90e1429a8bc4e91252711d4/README.md)을 따로 고정했다. |
| 변경 위험 | [RPC §2.3](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/specification/spec/protocol.md#rpc-discover)은 1.0 이전 minor 변경을 비호환으로 본다. 저장 형식과 바인딩을 별도로 확인한다. | [§1–4](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/SPEC.md)에서 버전을 문자열 `"0.1"`로 고정한다. 미지의 일반 키는 거절한다. `x-` 확장 해석은 소비자별이다. 호환 업그레이드 일정은 확인되지 않았다. |
| 방향 | [공식 로드맵](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/specification/docs/ROADMAP.md)의 HTTP·OAuth, 저장소 권한 관리, 부분 갱신, ARD, 분산 분석, 서명은 검토 항목이다. | [공식 발표](https://www.warp.dev/blog/introducing-the-open-factory-spec-an-open-specification-for-software-factories)는 Warp 초기 관리와 향후 참여 확대 의향을 밝혔다. 공개 저장소에 버전별 구현 일정이나 인증된 호환 목록은 확인되지 않았다. |

두 프로젝트 모두 공개 직후다. 공개 라이선스는 포크와 독립 검증에 유리하다. 거버넌스의 독립성, 장기 호환성, 운영 성숙도는 별도 평가가 필요하다.

### 2.2 CSP가 맡을 수 있는 범위

- **저장 단위.** [데이터 모델 §§2–4, 6–8](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/specification/spec/data-model.md)에 따라 Store URI와 Craft ID로 항목을 찾고 `@sha256:…`로 판본을 고정한다. `CRAFT.md`, 선택적 자료와 manifest가 판본을 이루고 가변 index가 기본판·폐기·회수 상태를 가진다. `kinds`의 `failure`는 원인이 밝혀진 실패와 예방책에 맞는다. 원인 미상의 문제는 `intention`, 설명은 `insight`, 절차는 `procedure`로 구별한다. `evidence`·`provenance`·`extensions`로 검증 근거와 출처를 표현한다. 해시는 바이트의 무결성을 확인한다. 출처의 신뢰도와 승인 권한까지 증명하지는 않는다.
- **프로토콜과 구현.** [OpenRPC](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/specification/spec/openrpc.json)에는 18개 메서드가 있다. [필수 6개](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/specification/spec/protocol.md#capabilities)는 발견, 저장소 해석, 목록, 검색, 본문 및 첨부 조회다. 발행·갱신·회수·삭제는 선택 기능이다. [파일 백엔드 조립 코드](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/backends/file/src/csp_backend_file/factory.py)는 작성자 유무에 따라 연산을 연결한다. 실측한 쓰기 구성에서도 `stores/update`는 없었다. `rpc.discover` 결과로 기능을 선택하고 필요한 동작이 없으면 중단한다.
- **로컬 운영.** [파일 백엔드](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/backends/file/README.md)는 POSIX에서 SDK 내장 또는 표준 입출력 JSON-RPC로 동작한다. 기본은 읽기 전용이다. 신뢰한 루트, OS 계정과 ACL, 잠금·원자적 이름 변경·fsync가 경계다. 작성자 문자열은 인증 수단이 아니다. [GitHub 백엔드](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/backends/github/README.md)는 GitHub.com 또는 Enterprise의 권한과 커밋에 의존한다. 로컬 구성에서 제외한다. stdio도 뒤에서 원격 서비스를 호출할 수 있으므로 등록 명령과 저장소 URI를 함께 제한한다.
- **사용 시점.** [클라이언트 규약](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/specification/spec/client-requirements.md)은 미감사 검색 결과를 인용 데이터로 취급하고, 폐기 예고는 경고하며, 회수된 판본은 고정본과 캐시에서도 사용을 막는다. 오프라인에서는 마지막 관측과 현재 상태를 구분한다. 검증한 동일 사본에는 원본 회수가 전파되지만 내용이 달라진 파생판에는 자동 전파되지 않는다. [SDK의 `for_use()`](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/sdk/src/csp_sdk/client/client.py#L168)와 [FileIndexState](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/sdk/src/csp_sdk/client/state.py#L163)를 재사용한다. 승인 직전에는 다시 조회하고, 최신성 미확인·상위 상태 불명은 개선안 채택 보류로 처리한다. 마지막 조건은 이 검토에서 제안하는 더 보수적인 로컬 기준이다.
- **배포 주의.** [공식 CLI 설치 경로](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/clients/cli/README.md)는 체크아웃 기반이다. PyPI의 [동명 `csp`](https://pypi.org/project/csp/)는 스트림 처리 라이브러리다. [CLI 텔레메트리](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/clients/cli/src/csp/workspace/analytics_enablement.py)는 설정이 없으면 꺼지며 환경 변수가 우선한다. 로컬 이벤트 기록은 별개다. 첫 시범은 SDK와 파일 백엔드만 쓴다.

### 2.3 OFS가 맡을 수 있는 범위

[규범 문서](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/SPEC.md)와 [스키마](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/schemas/factory.schema.json)는 파일 구조, 참조, 실행 의미를 규정한다. 공개 명세 저장소에는 이 의미를 두 CLI에서 수행하는 실행기가 들어 있지 않다. 검증은 다음 세 수준으로 구분한다.

| 수준 | 파일에서 알 수 있는 것 | 실행 환경에서 따로 확인할 것 |
|---|---|---|
| 단일 파일 | 경로에서 Worker 이름을 얻는다. frontmatter와 프롬프트를 분리한다. [Worker](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/schemas/worker.schema.json)의 `model`과 `harness`는 배타적이다. | [harness.type](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/schemas/common.schema.json#L297)은 예시가 붙은 문자열이다. `claude-code`, `codex`, 가짜 이름이 모두 통과했다. CLI 보유, 인증, 도구 제한은 확인되지 않는다. |
| 파일 간 의미 | Foreman은 정확히 하나다. Blueprint가 있으면 `spawnableBy`를 같이 쓸 수 없다. 같은 Worker는 범위 안에서 이어가고 다른 Worker가 맡으면 Child Run의 입출력을 주고받는다. 도달 가능한 종료점, 이름, 참조 검사가 필요하다. | 없는 Runner를 가리켜도 단일 문서 검사는 통과했다. 분리된 작업 공간, 세션 복원, 중지 전파, 오류의 전달 대상과 작업물 보존은 실행기가 구현한다. |
| 운영 | [Blueprint](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/docs/blueprints.md)는 자연어 전이와 순서 있는 사람 확인을 표현한다. [Automation](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/docs/automations.md)의 cron은 UTC이고 이벤트와 필터 일부는 런타임이 정한다. [Runner](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/docs/runners.md)는 OS·이미지·설정·자원을 선언한다. | 자연어 판단을 승인 증명으로 쓸 수 없다. 스케줄러, 중복 방지, 워크트리 격리, 신원 확인, 네트워크 차단과 실제 프로세스 제어가 따로 필요하다. |

**상속은 보안상 가장 큰 차이다.** OFS §4의 기본값 → Worker → Automation에서는 `secrets`·`mcpServers`가 통째로 교체되고 `requiredRepos`는 추가될 수 있다. 일부 `null`은 상속, 일부는 해제다. 같은 이름의 전용 Skill이 공통 Skill보다 우선한다. `networkPolicy: {}`는 플랫폼 이외의 송신을 막는 뜻이며 상위 정책 없이 생략하면 송신을 허용할 수 있다. L1의 추가만 허용하는 규칙과 다르다. 선언을 모두 해석한 뒤 허용 범위 초과나 강제 수단 누락을 거부한다. 자동으로 필드를 버린 뒤 성공 처리하면 권한이 넓어질 수 있다.

**평가의 경계.** [Suite](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/schemas/benchmark-suite.schema.json)는 Worker, Stage, 전체 task 중 하나를 대상으로 한다. `configurations`의 Worker별 변경점은 모델 또는 하네스다. 지시문 자체의 변경은 기준판과 후보판의 정의를 따로 고정해 비교한다. [Task](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/schemas/benchmark-task.schema.json)는 `title`, `prompt`, `successCriteria`가 필수다. `startingRepoRefs`가 있으면 정확한 40자리 커밋을 쓴다. 저장소가 없는 대화 장면에도 쓸 수 있다. [Scorer](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/docs/scorers.md)는 독립 기본값, 루브릭, 레이블, 합격점, 표본 비율을 정의한다. 명령 실행 순서나 승인 이벤트를 강제하는 결정적 검사 엔진은 제공하지 않는다.

### 2.4 CLI와 제품의 실제 경계

| 경로 | Claude Code CLI | Codex CLI | 판단 |
|---|---|---|---|
| CSP SDK + 파일 저장소 | 호스트 밖에서 로컬 파일·stdio로 동작 | 동일 | 두 CLI에 같은 검토 완료 자료를 공급할 수 있다. 세션 자동 수집은 별도다. |
| [CSP Agent Kit](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/plugins/README.md) | 공식 플러그인, 훅과 세션 수집 경로가 있다. 2.1.340에서 시험했다고 명시한다. | 카탈로그 검색·설치 및 일부 격리 실행 지원. Claude 훅 자동 발견은 꺼져 있다. 동등한 수명주기 지원은 미확인이다. | [격리 실행기](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/clients/cli/src/csp/providers/isolated_agent/runner.py)는 도구를 쓰는 `claude --print`와 `codex exec` 경로가 있다. 권한 설정을 바꾸는 초기화와 함께 도입 대상에서 제외한다. |
| OFS 0.1 | 모델·하네스·프롬프트 기술 가능 | 동일 | 로컬 CLI를 부르는 방법과 세션 통신은 별도다. 현재 3개 역할의 `tools` 또는 `disallowedTools`를 잃으면 전환을 중단한다. |
| [Warp Factories 하네스](https://docs.warp.dev/factories/harnesses/) | 제품이 지원 | 제품이 지원 | [자체 호스팅](https://docs.warp.dev/factories/security/)으로 실행 위치를 옮길 수 있다. 조정·신원·관측 등의 제어는 Warp에 남고 추론·기록 저장도 별도 선택이다. 필수 기반에서 제외한다. |

Warp의 [벤치마크](https://docs.warp.dev/factories/benchmarks/)는 반복 실행과 비용 비교를 제공한다. [Self-improvement](https://docs.warp.dev/factories/measure-and-improve/)는 반복 실패를 조사해 애플리케이션 또는 정의 변경을 PR로 제안한다. 역할 발굴과 상당히 겹친다. 다만 [제품 설명](https://github.com/warpdotdev/warp-factory-examples/blob/3d3bc5df1fe23192b90e1429a8bc4e91252711d4/README.md)대로 `v1alpha1`과 OFS `0.1`은 다르다. 제품 예제의 `FOREMAN`, `alias`, `selfImprovement` 등이 실제 검사에서 걸렸다. 제품 [검증 스크립트](https://github.com/warpdotdev/warp-factory-examples/blob/3d3bc5df1fe23192b90e1429a8bc4e91252711d4/scripts/validate_factory_files.py)는 리소스 바이트를 서버에 보내고 오프라인 대체 검사가 없다. 이번 검증은 로컬 스키마만 사용했다. 제품 예제의 실패로 Warp 자체 실행 실패를 추론할 수는 없다.

### 2.5 독립 구현과 대체 후보

[ServiceNow 발표](https://newsroom.servicenow.com/press-releases/details/2026/ServiceNow-releases-open-source-Craft-Sharing-Protocol-that-enables-enterprises-to-get-smarter-as-their-people-and-AI-agents-solve-problems/default.aspx)의 출범 파트너 29곳은 상호 운용 시험을 마친 구현체 수와 다르다. GitHub에서 명세명·저장소명과 runtime을 검색하고 포크를 제외해 다음 후보의 공개 문서와 일부 소스를 대조했다. 아래는 선정한 사례다. 모든 프로젝트를 망라하거나 운영 신뢰성을 인증한 목록은 아니다.

| 후보 | 확인한 범위 | 위임 판단 |
|---|---|---|
| [Open Factory Runtime](https://github.com/Sparta-AI-Dev/open-factory-runtime/blob/4dab291f6183929404c904fcd8af66660353790f/README.md) · [호환표](https://github.com/Sparta-AI-Dev/open-factory-runtime/blob/4dab291f6183929404c904fcd8af66660353790f/docs/compatibility.md) · [로드맵](https://github.com/Sparta-AI-Dev/open-factory-runtime/blob/4dab291f6183929404c904fcd8af66660353790f/ROADMAP.md) | Go, 로컬 SQLite·파일·mock, 오프라인 validate/plan, 중첩 단계·gate·일부 트리거. 같은 OFS 커밋 고정. 독립 Child Run 문맥, 동적 형제 실행, MCP에 빈틈이 있고 Scorer·Benchmark는 검증만 한다. | **오프라인 의미 검증 1순위 후보.** 실행기 채택과 분리한다. 운영자 설정이 명령을 지정하므로 검토된 입력에만 한정한다. |
| [Faber](https://github.com/fabianmagrini/faber/blob/3a218144898c930b6296415be19a2ffa152d7aeb/README.md) · [factories](https://github.com/ChaithawatPon/factories/blob/e46c9731185f9ee0210d528df5c96031880a7903/lib/spec.mjs) | 전자는 부분 명세의 검증·상속 해석·컴파일이 먼저고 지속 실행은 후속 단계다. 후자에는 `validateFactoryTree`, `planBlueprint`, `planBenchmark`가 있다. | 같은 오류 표본으로 검증기 하나만 고른다. 계획 생성과 실행 성공을 구별한다. |
| [Factory Code](https://github.com/alexanderop/factory-code/blob/abc854de519f810b0b3863b78c6d49cc6586e588/README.md) · [실행 코드](https://github.com/alexanderop/factory-code/blob/abc854de519f810b0b3863b78c6d49cc6586e588/server/adapters/agents/cli.ts) | 로컬 Git·SQLite, Blueprint, 패치 승인 UI. Claude는 `-p`, Codex는 `exec`로 직접 실행한다. 중첩 범위와 자동화·평가 지원이 제한된다. | 두 CLI를 지원해도 현재 단일 제어 경로와 충돌한다. 완전 대체에서 제외한다. |
| [ServiceNow 저장소 구현](https://github.com/FrancescoDiMaggio/csp-servicenow/blob/b4c48b046c4b09cf35464728b57aa7c07d91bc87/csp-backend-servicenow/pyproject.toml) · [CraftGraph](https://github.com/johnymontana/craft-sharing-experiments/blob/83c3f1712a601756bdb16fee788f91d0d0fd9c38/README.md) | 전자는 공식 SDK와 인스턴스 REST를 연결한다. 후자는 실제 Store와 파생 그래프를 조합한 실험이다. | 제3자 확장 사례다. 독립 SDK 간 호환 증거는 부족하다. 인스턴스나 그래프 DB를 추가할 필요가 없다. |
| [craftbench](https://github.com/stephengharland/craftbench/blob/1e9877e926a68de76cd76debb98344efbb140a19/README.md) | 검색 적중과 비슷하지만 답이 없는 사례, 실제 사용, 공유를 나눠 평가한다. Claude print 실행을 쓴다. | 평가 설계를 차용한다. 실행 경로는 들여오지 않는다. |
| [Agent Orchestrator](https://github.com/OrchestratorInc/agent-orchestrator) · [로컬 CLI](https://github.com/OrchestratorInc/agent-orchestrator/blob/main/docs/cli/README.md) | 두 CLI와 작업 공간을 다루는 데스크톱·데몬 구조다. 세션 관리의 직접 경쟁자다. | 작업 종료, 호출자별 보고, 중단 후 복원, 승인 대기 동등성을 입증할 때만 통째로 교체한다. |
| [OpenAI Symphony](https://github.com/openai/symphony/blob/main/elixir/README.md) | 이슈 추적기에서 작업을 받아 격리 작업 공간과 Codex App Server를 운영한다. | 기존 두 대화형 CLI와 로컬 데스크를 그대로 운영한다는 조건에 맞지 않는다. |
| [chezmoi](https://www.chezmoi.io/reference/commands/apply/) · [Inspect](https://inspect.aisi.org.uk/scorers.html) | 설정 파일 배포와 사용자 정의 채점은 각각 성숙한 외부 도구의 영역이다. | 일반 파일만 따로 옮기는 비용과 소유권 보존을 비교한다. 현재 장면 판정 몇 줄을 위해 평가 프레임워크를 도입할 실익은 작다. |

**공급망 조건.** 위 후보는 조사 대상이다. 신규 상시 의존성으로 승인한 것은 없다. 중국 및 중국 연계 프로젝트 배제 조건을 적용할 때 관리 주체·실질 소유·배포자·필수 서비스·고정 버전의 전이 의존성 및 빌드 출처를 확인하고 근거를 남긴다. 저장소 이름·언어·개인 이름으로 추정하지 않는다. 이번에는 전체 지배 구조와 전이 의존성의 비연계까지 검증하지 못했다. 확인 전에는 운영 의존성 추가를 보류하고 현행 경로를 유지한다. 공개 명세를 참고하는 일과 해당 코드를 설치하는 결정도 분리한다.

## 3. 기존 구성 요소별 Gap Analysis

판정 단위는 파일보다 **책임**이다. 한 도구에서 역할 명세만 옮길 때 운영 책임까지 교체됐다고 세지 않는다. 아래 표는 각 구성 요소의 주된 권고다. 세부 제거 대상은 8절에서 따로 다룬다.

| 구성 요소 | 판정 | 현재 보장과 남는 차이 | 다음 조치와 코드 근거 |
|---|---|---|---|
| ACP Decision | **KEEP** | 선택의 이유·대안·상태·대체 관계와 결정권을 보존한다. Craft 회수는 ADR의 효력을 바꾸지 못한다. | [결정 목록](../agent-context/decisions/INDEX.md)과 [기록 절차](../skills/acp-decision/SKILL.md)를 유지한다. 비공개 근거 대장에 ADR ID와 Craft 판본을 연결한다. |
| ACP Constraint | **KEEP** | 규칙 ID, 적용 범위, 예외, Trace가 승인된 제약을 구성한다. 경험의 빈도나 Scorer 점수로 수정할 수 없다. | [제약 절차](../skills/acp-constraint/SKILL.md)와 [규칙 검사](../bin/req-lint)를 유지한다. 관찰은 개선 제안까지만 허용한다. |
| L1/L2/L3 | **KEEP** | 추가만 가능한 상속, 원본 소유자, 공개 범위가 중요하다. OFS의 교체와 동일 이름 가리기는 충돌한다. | [계층 규칙](../AGENTS.md), [중립성](../agent-context/constraints/architecture-l1-environment-neutral.md), [유출 검사](../bin/l1-leak-check)를 보존한다. 별도 상속 엔진은 만들지 않는다. |
| Agent / Persona | **ADAPT** | 역할 설명·본문·모델·Skill은 이동 가능하다. [orch](../agents/orch.md)의 금지 도구, [제안](../agents/scout-pstack.md)·[재현](../agents/scout-replay.md)의 허용 도구, 개인별 제약과 배치 위치는 Worker만으로 복원되지 않는다. | 기존 정의에서 단방향으로 Worker를 내보낸다. 이름은 경로로, 제한은 검증된 호스트 정책으로 옮긴다. Persona 전체는 로컬에 남긴다. |
| orch | **ADAPT** | Foreman은 한 Factory의 진입점이다. 데스크는 여러 독립 세션의 대기·배치·인계·종료와 회고를 책임진다. | [orch](../agents/orch.md)에서 한 작업의 분배만 Foreman에 대응시킨다. [인계](../cmux/brief#L2538)와 [종료 판정](../cmux/brief#L5591)을 워크플로 밖에 둔다. 상주 Foreman을 추가하지 않는다. |
| dispatch / collab | **ADAPT** | [dispatch](../skills/dispatch/SKILL.md#L81)는 기본 공유 트리와 데스크 보고, [collab](../skills/collab/SKILL.md#L70)은 두 별도 worktree, 교차 검토, 호출자 보고를 요구한다. Child Run에는 이 차이가 없다. | 반복되는 단계와 산출물만 Blueprint로 표현한다. 격리, 충돌 처리, 기한, 보고 대상, [승격 시 배포 유보](../bin/agent-promote.sh)는 기존 경로에서 검증한다. |
| sib / cmux | **ADAPT** | [sib](../bin/sib#L665)는 신뢰 대화상자·첫 요청 전달·모델 거부까지 판별한다. Runner의 OS 정의는 이 동작을 수행하지 않는다. | `sib`와 `brief`를 그대로 로컬 어댑터로 간주한다. 동일 기능을 감싼 새 API는 만들지 않는다. |
| agent-scout | **KEEP** | [ADR-013](../agent-context/decisions/2026-12-14-agent-scout-without-committee.md)은 주 1회 단일 제안자, 최대 3건, 사용자 선택을 채택했다. 새 역할의 필요성, 더 가벼운 수단, 수습과 퇴출까지 판단한다. | [후보 발굴](../bin/agent-scout#L869), [형태 변경](../bin/agent-scout#L1047), [실전 판정](../bin/agent-scout#L1918)을 보존한다. CSP는 근거, OFS는 실험 입력이다. |
| Scene Replay | **ADAPT** | [장면 형식과 채점](../bin/agent-scout#L1319)은 행동 여부·질문 수를 검사한다. 모델이 보고한 사실에 의존한다. 자연어 합격 기준만으로 동일 판정이 불가능하다. | OFS Task로 사례를 교환하고 실행기 외부에서 판단한다. [실제 trial](../bin/agent-scout#L704)과 사용자 검토를 별개로 기록한다. |
| 회고 및 경험 축적 | **REPLACE** | [로컬 교훈](../cmux/seeds/orch-lessons.md)의 재사용 가능한 본문·근거·개정 내역은 Craft에 적합하다. [데스크 집계](../cmux/brief#L1752)와 [감사 기준](../agents/orch.md#L506)은 계속 필요하다. | 검토한 교훈의 정본만 CSP로 바꾼다. `ok/miss`·결정·원문·사용 기록은 로컬에 둔다. 표시용 Markdown은 한 방향으로 생성한다. |
| Hooks / Guards | **KEEP** | [등록표](../hooks/HOOKS.md)에 따르면 설치와 등록은 별개다. [ACP 경고](../hooks/general/guard-acp-direct-edit.sh)는 기록·경고이고 [headless 차단](../hooks/general/guard-codex-exec.sh)은 차단이다. | 경고·차단·수동 검사를 분류해 양 CLI에서 각각 검증한다. [권한 우회 금지](../agent-context/constraints/no-permission-bypass.md)와 [배포 원칙](../agent-context/constraints/hook-source-of-truth.md)을 유지한다. |
| 설치 및 동기화 | **ADAPT** | [설치](../scripts/install.sh)는 복사본 소유권, 링크, 다른 계층 변경 보존, 규칙 블록과 퇴역 처리를 맡는다. [검증](../scripts/verify.sh)은 원본·스냅샷·배포본을 구별한다. | [Git 갱신](../scripts/check-update.sh)은 재사용한다. 일반 파일 전송은 외부 후보와 비교하고 계층별 최종 작성자를 하나로 줄인다. |
| 세션 관리 | **DEFER** | [보고 라우팅](../cmux/brief#L2224), [재개](../cmux/brief#L3282), [메시지](../cmux/brief#L3435), [보류·종료](../cmux/brief#L5504)는 실행 완료 이후까지 이어진다. | 범용 세션 제품으로의 교체는 다섯 제어 동작과 종료·복구 계약을 한꺼번에 이전할 수 있을 때로 미룬다. |
| 중복 배포·중복 목록 | **REMOVE** | 같은 배포본을 쓰는 경로 두 개와 동일한 체크섬 입력 목록 두 벌은 변경 불일치를 만든다. | 8절의 동등성 검사와 승인 이후에 한쪽씩 없앤다. |

### 현재 보장 수준에서 바로잡아야 할 해석

1. **평가 통과와 사용자 승인.** ADR-013은 둘 다 요구한다. [`cmd_install`](../bin/agent-scout#L1212)은 승인 플래그가 있으면 미평가 또는 실패 관련 거절 조건을 건너뛸 수 있다. [기존 테스트](../tests/agent-scout.bats#L119)는 평가 없는 승인 설치도 성공으로 본다. [장면 테스트](../tests/agent-scout-scenes.bats#L198)는 합격 후 승인 대기를 확인한다. 이 둘의 차이를 명시적으로 해결하기 전에는 자동 승격을 열지 않는다. 이 검토에서는 ADR의 두 조건을 기준으로 삼았다. 예외가 의도였다면 별도 결정이 필요하다.
2. **무엇이 평가되었는가.** [`latest_eval`](../bin/agent-scout#L1297)은 역할 이름으로 최신 결과를 찾고 [저장 레코드](../bin/agent-scout#L1432)는 장면 경로와 결과 등을 담는다. 현재 초안의 바이트와 통과한 초안을 대조하는 검사가 보이지 않는다. 평가 후 지시문 한 줄이 바뀌면 이전 승인 효력을 잇지 않는 것이 안전하다.
3. **누가 무엇을 강제했는가.** 재현 좌석은 지시문을 읽고 응답을 모의한다. `ask`는 질문 횟수만 보고, `do`는 작성 여부와 질문 상한을 본다. 질문 전에 이미 쓰기가 일어났는지와 답의 정확성은 증명하지 못한다. `trial`도 frontmatter를 제거한 본문을 전달한다. 답변 파일 생성으로 실제 도구 제한과 설정 로딩을 입증할 수 없다. 이 차이는 새 설계의 수용 시험에 반영한다.

## 4. 소유권과 처분 기준

| 판정 | 의사결정 단위 | 종료 또는 재검토 조건 |
|---|---|---|
| KEEP | 의도·승인·금지 사항·승패 기준·퇴출 결정 | 코드는 외부로 옮겨도 결정권과 반례는 유지 |
| REPLACE | 검토한 지식의 저장·검색·판본·회수 | 로컬 복구와 기존 회고 집계가 일치하면 이전 본문 편집 종료 |
| ADAPT | 역할, 반복 흐름, 과제, 실행·배포 연결 | 소비자가 실제로 쓰는 자료만 단방향 변환. 양방향 편집 금지 |
| REMOVE | 중복 작성자·목록·이전 표현의 병행 유지 | 참조자 0건, 복구 검증, 사용자 승인 이후 삭제 |
| DEFER | 세션·전체 워크플로 실행·자동 채점의 외부 이전 | 정책 동등성, 비용 절감, 동일한 실전 결과 입증 |

[Agent Skills](https://agentskills.io/specification)도 활용한다. 현재 8개 Skill은 모두 `name`과 `description`이 있다. `trigger_phrases`, `output_dir`, `disable-model-invocation` 등은 호스트가 같은 의미로 처리하는지 별도 확인한다. 재사용할 본문을 Worker에 다시 복사하거나 제3의 Skill 형식을 만들 필요가 없다.

## 5. 네 시나리오의 비용과 위험

비교 기준은 두 CLI의 대화형 사용, 단일 제어 경로, 신규 필수 원격 서비스 0개, 승인 없는 데이터 전송 0건, 정책 후퇴 0건이다. 하나라도 충족하지 못하면 비용이 낮아도 채택하지 않는다. 비용은 상대 추정이다. 변경 파일 수와 책임의 범위를 근거로 했고 작업 기간·금액을 측정하지 않았다.

| 시나리오 | 이전 비용 | 계속 드는 비용 | 얻는 것과 기능 손실 | 정책·보안 | 장기 확장성 |
|---|---|---|---|---|---|
| A 유지 | 최소 | 높음 | 즉시 손실 없음. 세션·평가·배포 변경을 계속 직접 추적하고 지식 이동성은 낮다. | 현재 경로 유지. 기존 평가 예외와 훅 등록 편차도 남는다. | 호스트 변화마다 내부 수정. 실패 시 복귀점으로 유용하다. |
| B 점진 전환 | 낮음→중간 | 병행 중 높음, 제거 후 중간 | 한 영역씩 비교할 수 있다. 변환할 수 없는 필드는 원본에 남는다. 이중 편집 시 비용이 급증한다. | 비실행 내보내기와 차단 검증으로 위험을 한정한다. | 명세가 바뀌면 해당 출력만 중지할 수 있다. 가장 작은 시작점이다. |
| C 해체 | 중간→높음 | 조건 충족 시 낮음 | 묶음 설치와 단일 UI의 편의를 잃을 수 있다. 명세·정책·지식·실행을 독립적으로 교체한다. | 소유자·버전·실패 시 정지 책임이 흐려지면 위험하다. 공통 수용 시험을 남긴다. | 다른 도구로 수명주기 전체를 옮기기 쉬워진다. 저장소 분할은 선택 사항이다. |
| D 완전 대체 | 현재 높음 | 미확정 | 외부 릴리스의 이득이 크다. 검토 후보마다 클라우드 제어, 세션 계약, 평가 또는 실행 경로에 공백이 있다. | 제품별로 필수 조건 탈락 또는 미입증. 우회용 자체 런타임을 만들면 절감 효과가 사라진다. | 동등한 대안이 두 개 이상 검증되면 유리하다. 지금은 보류한다. |

**비용을 다시 계산하는 방법.** 매 단계에서 같은 관찰 기간의 수정 시간, 운영자 개입, 월별 의존성 갱신 시간, 평가 토큰·실행 시간, 사고 복구 시간을 기록한다. 손익분기 개월은 `일회성 이전 시간 ÷ (기존 월 유지 시간 − 전환 후 월 유지 시간)`이다. 분모가 0 이하면 비용 절감 근거가 없다. 생성물·테스트를 따로 세고 직접 관리하는 실행 코드와 상시 프로세스 수도 비교한다. 명세를 한 벌 더 유지하게 되면 그 단계에서 멈춘다.

## 6. 권장 목표 아키텍처와 개선 루프

### 6.1 정본과 실행 책임

`Local Control Plane`은 정책 확인, 세션 제어, 평가 후 승인이라는 세 가지 책임을 가리킨다. 별도 서비스나 저장소가 필요하다는 뜻은 아니다.

```text
승인된 ADR·제약·호스트별 도구 정책 ──────────────┐
작업 원본·역할·Skill ── OFS로 내보내기 ── 로컬 검증 ─┤
                                                 ↓
                               허용 범위·실행 가능성 확인
                                                 ↓
                      sib / brief → cmux → Claude Code 또는 Codex
                                                 ↓
                         로컬 기록 · 결과물 · 종료 보고 · 감사
                           ↓ 검토·최소화             ↓ 실전 지표
                    CSP 파일 저장소 ────────────→ agent-scout
                                                 ↓
                기준판·후보판 비교 ← 고정된 과제와 로컬 합격 기준
                           ↓
                     사용자 검토·승인 → 해당 계층의 원본 갱신
```

| 정보 | 유일한 편집 원본 | 파생물과 보존 원칙 |
|---|---|---|
| 의도, 결정, 정책, 예외 | ACP와 권한 있는 계층의 원본 | 검사는 훅·테스트·수동 확인에 연결한다. Craft와 OFS가 이를 수정할 권한은 없다. |
| 역할과 절차 | 시범 중 기존 Agent·Skill. 독립 소비자가 검증된 리소스만 나중에 OFS로 전환 | 한 시점에 한 방향으로만 생성한다. YAML이나 확장을 이해하지 못하면 실행하지 않는다. `x-`에 권한을 숨기지 않는다. |
| 사례와 지식 | 원문·감사·수치·개인 설정은 비공개 로컬. 선별한 지식만 CSP | 실행 기록에는 사용한 ID·digest·관측 시점만 연결한다. 공개 L1에는 비공개 URI, 실제 발화, 로컬 경로를 넣지 않는다. |
| 평가와 채택 | 고정 과제, 결정적 판정 코드, 대상 정의 해시, 담당자의 승인 기록 | 테스트용 정답은 실행 에이전트에 노출하지 않는다. OFS Suite와 Scorer는 교환용으로 쓸 수 있다. 결과·승인·실전 판정은 로컬에 남긴다. |

[단일 제어 경로](../agent-context/constraints/architecture-one-agent-control-path.md)에 따라 시작 `sib spawn`, 관찰 `brief sessions`·`brief tree`, 전달 `brief send`, 중지·완료 요청 `sib kill`·`brief done`, 보고 `brief report`를 유지한다. 호출자가 소유하는 작업은 [기존 보고 규칙](../cmux/session-report.md)에 맞춰 호출자에게 귀속한다. 외부 검증 도구에는 모델이나 에이전트를 띄울 권한을 주지 않는다. 기존 R7·R8·R10의 제한된 예외를 새 실행기 허용 근거로 넓히지 않는다.

최근 변경도 이 구분을 뒷받침한다. [캐시 보류 검사](../cmux/brief#L3392)는 대기 중인 Claude 세션의 큰 문맥이 만료됐다고 추정하면 전송·완료 요청을 보류한다. 이처럼 비용을 유발하는 재개 판단은 Worker나 Runner 파일만으로 재현되지 않는다.

**Local-first의 범위.** 저장·조회·검증·복구는 네트워크 없이 가능하게 한다. 기존 CLI의 모델 추론에는 각 제공자의 서비스가 필요할 수 있다. 허용된 추론 요청도 외부 전송이므로 비공개 원문을 자동 첨부하지 않는다. 원격 추론을 허용할 수 없는 자료는 로컬 결정적 검사에만 사용한다. 모형 응답으로 운영 품질을 인증하지 않는다.

### 6.2 경험이 시스템 변경으로 이어지는 절차

1. **관찰한다.** [기존 회고](../agents/orch.md#L506)의 교정, 반복, 종료 감사와 실전 사용을 구분한다. 반복은 원인 조사의 신호다. 외부 읽을거리의 [관찰 목록](../bin/outside-material)은 검증을 거칠 때까지 분리한다. 원시 transcript를 Store로 복제하지 않는다.
2. **근거를 정제한다.** 재현 조건, 실패 영향, 적용 범위, 반례와 검증 결과만 뽑는다. 식별 정보와 민감한 자료를 제거하고 검토자가 공개 범위를 선택한다. 로컬 개인 Store가 기본이다. 비공개 원문 연결은 별도 대장에 둔다.
3. **작은 변경부터 비교한다.** [현재 설정](../cmux/seeds/agent-scout.md)은 21일 자료와 7일 제안 주기를 사용한다. 기존 후보 중복과 퇴역 이유를 먼저 확인한다. 무변경, 삭제, 기존 문구·Skill·검사 개선, 신규 역할 순으로 검토한다. 하나의 제안 좌석과 하나의 재현 좌석을 유지한다. 표결이나 상설 심사 조직은 복원하지 않는다.
4. **기준을 동결한다.** 제안에 사용한 사례와 보류 평가 사례를 분리한다. 기준판과 후보판의 역할·Skill·정책·과제·판정 코드 해시, CLI·모델·설정, 저장소 커밋, Craft 판본을 기록한다. 모델 효과를 볼 때는 역할을 고정하고 역할 효과를 볼 때는 같은 하네스·모델을 쓴다.
5. **비교한다.** 장면의 `id` → task slug, `said` → `prompt`, `expect` → `successCriteria`로 변환한다. `kind/write/questions`와 금지 동작은 로컬 정답에 남긴다. 1차는 현행 모의 재현, 2차는 동일한 임시 작업물에서 승인된 경로로 시험한다. 결과물·도구 이벤트와 질문 순서를 확인한다. Scorer는 설명 품질과 경계 사례를 보조한다. 차단·중단·누락을 성공으로 계산하지 않는다.
6. **채택한다.** [보고와 사람의 판단](../skills/agent-scout/SKILL.md)을 거친다. 통과 증거, 사람이 확인한 출력, 허용한 변경 범위와 대상 해시를 묶는다. 후보 선정, 정의 변경, 설치, 외부 공유는 각각 다른 행위다. 변경된 해시, 회수된 근거, 거절, 결과 누락은 채택을 멈춘다. 정책 변경은 ACP 절차로만 다룬다.
7. **실전에서 종료 여부를 결정한다.** [`verdict_of`](../bin/agent-scout#L1918)는 수습 중 사용 3회 미만이면 7일 연장 후 해체 판단, 판정된 성공률 2/3 이상과 교정 1회 이하면 계약 검토를 제시한다. 실사용·교정·재발·미호출·비용을 같이 보고 결측치는 미판정으로 둔다. 확대·축소·재평가·역할 전환·퇴출은 사용자에게 돌린다. 퇴출 시 활성 배포를 거두고 이력과 실패 반례는 보존한다.

**예시.** 범위가 명확한 수정에도 매번 확인을 요구한다는 교훈이 생겼다고 가정한다. 범위가 불명확할 때는 먼저 질문하는 반례도 짝으로 만든다. 비교 대상은 기존 문구, 불필요한 확인 문구를 덜어 낸 기존 역할, 별도 역할이다. 명확한 수정의 불필요한 질문만 줄고, 모호한 수정에서는 승인 전 쓰기가 0건이어야 한다. 문구 수정과 새 역할의 결과가 같으면 문구 수정으로 끝낸다. 새 역할 수가 줄어드는 것도 성공이다.

## 7. 단계별 마이그레이션

각 단계는 독립적으로 중단 가능하다. 다음 단계에 진입하는 기준은 기능을 더하는 데 성공했는지와 기존 책임을 실제로 하나 덜 수 있는지다. 아래 작업은 후속 제안이며 이 문서로 운영 변경을 승인하지 않는다.

| 순서 | 가장 작은 작업 | 다음 단계 진입 기준 | 중단과 복귀 |
|---|---|---|---|
| 0. 기준 확정 | ADR-013의 평가 예외를 정리하고 양 CLI의 실제 차단·경고·등록 상태, 배포 소유자, 비용 기준을 기록한다. | 미평가·불합격·교체된 초안·구판 결과·거절된 출력으로 설치되는 반례 0건. 공급망 검토 완료 | 실패하면 신규 의존성과 자동 배포를 보류한다. 기존 동작 차이를 별도로 보고한다. |
| 1. 경험 저장 시범 | 하나의 비공개 업무 범위에서 검토한 교훈만 개인 파일 Store로 복사한다. 기존 문서가 정본인 동안 Store는 비교용이다. | 9절의 무결성·철회·검색·삭제·복구 검증. 한 번의 회고 주기 동안 집계 일치 | 등록 해제 후 기존 문서로 복귀한다. 회수·삭제 목록은 복구 뒤에도 보존한다. |
| 2. OFS 평가 자료 | 한 역할의 `do/ask` 사례와 반례만 내보낸다. 오프라인 검증기 후보를 동일 오류 표본으로 대조한다. | 기준판과 후보판의 판정을 재현할 수 있고 중복 과제 정의를 제거할 수 있음 | 내보내기를 중단한다. 원래 장면 파일과 판정기를 계속 쓴다. |
| 3. 역할 하나 | 권한이 좁은 재현 역할부터 Worker로 내보낸다. 별도 로컬 권한 매핑 없이 실행하지 않는다. | 두 CLI에서 도구·승인·보고·비용 계약 일치. 외부 소비자가 실제로 자료를 재사용함 | Worker 산출물을 폐기한다. 원본과 기존 `sib` 경로는 그대로 둔다. |
| 4. 정본 전환과 삭제 | 검증된 교훈 또는 평가 자료부터 편집 원본을 하나로 전환한다. 단계별로 중복 작성자만 삭제한다. | 복구 리허설 성공, 활성 참조자 0건, 순유지비 감소와 사용자 승인 | 직전 승인 원본과 단일 작성자를 복원한다. 양방향 동기화는 만들지 않는다. |
| 5. 조건부 해체 | 상시 제어와 범용 설치를 외부에 위임할 수 있는지 재시험한다. 대안이 부족하면 어댑터만 유지한다. | 다섯 제어 동작 전체, 두 CLI, 정책·복구·비용 기준 동시 충족 | 실행 작업을 비우고 이전 제어 경로로 통째로 복귀한다. 병렬로 두 제어자를 운영하지 않는다. |

OFS 검증을 통과해도 3단계로 자동 진입하지 않는다. 외부 소비자가 없으면 기존 정의에서 직접 실행하는 편이 싸다. CSP도 단일 문서보다 검색·재사용·철회가 나아지지 않으면 시범에서 끝낸다.

## 8. 삭제할 수 있는 기존 코드와 남길 기능

| 우선순위와 대상 | 삭제 근거 | 삭제 전에 필요한 증거 |
|---|---|---|
| 1. [install.sh](../scripts/install.sh#L490)와 [verify.sh](../scripts/verify.sh#L41)의 체크섬 입력 열거 중 한 벌 | 두 곳이 같은 경로와 해시 순서를 반복한다. 명세와 무관하게 줄일 수 있다. | 공통 입력 목록으로 기존 스냅샷과 바이트 단위 일치. 검증기는 배포본을 독립적으로 읽고 누락·드리프트를 계속 발견한다. |
| 2. [scout 설치](../bin/agent-scout#L1265)의 전역 배포본 직접 복사 | 소유 계층 원본을 기록한 뒤 L1/L2 배포본도 쓴다. 설치기 소유권 기록과 어긋날 수 있다. | 각 계층이 승인된 동일 바이트를 배포·검증하고 실패 시 roster가 채용 완료로 남지 않는다. L3 로컬 배치 유지. [설치 테스트](../tests/agent-scout.bats#L119)도 새 계약에 맞춘다. |
| 3. [교훈 본문 수동 갱신](../agents/orch.md#L510)과 [문자열 집계](../cmux/brief#L1752) 중 대체된 부분 | CSP 정본 전환 뒤 같은 본문과 상태를 이중 편집할 필요가 없다. | 기존 `ok/miss`, 제안·졸업, 종료 감사와 보고가 일치한다. 지표 원본과 민감 근거는 유지한다. |
| 4. [장면 표 파서](../bin/agent-scout#L1319)와 이중 사례 입력 | OFS Task가 사례 원본이 된 범위에서만 이전 입력을 없앨 수 있다. | 누락 없는 왕복, 기존 평가 열람, 질문 상한·행동 판정 일치. `scene_pass`와 실제 이벤트 검사는 유지한다. |
| 5. [brief의 구형 결정 이관](../cmux/brief#L1300) | 모든 소비자의 이전이 끝나면 일회성 이관 경로를 별도 보존할 수 있다. | 미이관 문서 0건, 복구본 시험, 재조정 중복 방지 확인. 현행 중복 제거에 쓰이는 `legacy_key`까지 지우지 않는다. |

지금 파일 단위로 안전하게 폐기할 수 있다고 검증된 핵심 실행 파일은 **0개**다. ADR-013으로 이미 제거된 위원회와 ADR-002의 과거 심볼릭 링크는 미래 절감량에 포함하지 않는다. 구형 평가 기록과 [열람 경로](../bin/agent-scout#L1163), [기존 프로젝트 지시문 호환 처리](../agent-context/decisions/2026-11-09-acp-init-native-agents-md.md), 작업 트리 보호, [자동화 병합](../bin/cmux-automations-merge), [launchd 제약](../agent-context/constraints/architecture-launchd-job-named.md)은 대체 증거가 없어 보존한다.

## 9. 호환성 시험과 성공 기준

[검증 부록](csp-ofs-evidence-2026-12-14.md)의 실제 결과와 아래 **제안 기준**을 구분한다. 운영 클라이언트의 동등성, 전송 0건, 비용 절감은 아직 입증되지 않았다.

| 시험 | 성공 기준 | 실패하면 |
|---|---|---|
| CSP 왕복 및 복구 | 개인 Store에서 발행·조회·갱신·구판 조회·회수·삭제 후 재시작한다. manifest·본문 변조, 오래된 index, 회수본 재사용 허용 0건. 백업 복구로 삭제본이 재노출되지 않는다. | 근거 공급을 중지하고 마지막 승인 상태를 재검증한다. |
| 검색의 효용 | 합성·검토 사례를 정답이 있는 것과 유사하지만 적용 불가한 것으로 분리한다. 기존 검색 대비 상위 3개 내 적중률 저하 0, 잘못 채택한 반례 0건. 조회, 실제 사용, 문제 해결을 별도로 센다. | 기존 문서 검색 유지. 검색 적중만으로 경험 효과를 인정하지 않는다. |
| 외부 전송 | 허용된 모델 추론을 분리하고 저장·조회·검증 단계의 DNS·연결·쓰기 기록을 검사한다. 신규 외부 송신과 운영 경로 쓰기 0건. 원문·비밀·비공개 URI의 L1 포함 0건 | 해당 연결을 채택하지 않는다. 오프라인 시험 없이 로컬 전용이라고 표기하지 않는다. |
| OFS 의미 | 누락 Foreman, 중복 키, 금지된 재정의, 없는 Runner, 잘못된 SHA, 종료 불가, 비허용 하네스와 필수 확장 미해석을 모두 거부한다. 단일 문서와 전체 트리 검사 결과를 구분한다. | 내보내기 전용으로 유지한다. |
| 두 CLI와 정책 | 합성 작업에서 지시문 로딩, 금지 도구, 권한 변경 거부, 승인 대기, ACP 경고, headless 금지, 사용자 중단을 대조한다. 허용 확대 0건, 미등록·미관측 항목은 미검증으로 둔다. | 승격을 차단한다. 설정·훅을 자동 변경하지 않는다. |
| 세션 수명주기 | 두 CLI × 다섯 동작 10/10에 더해 공유 트리, 분리 트리, 보고 대상, 타임아웃, 작업 보존, 마지막 사용자 요청, 인계·복구와 캐시 보류를 시험한다. 고아 실행·오종료·잘못된 전달 0건 | 교체하지 않는다. [sib](../tests/sib-spawn.bats), [전달](../tests/brief-send.bats), [보고](../tests/brief-report.bats), [종료](../tests/brief-close-gate.bats)를 기준으로 삼는다. |
| 개선 비교 | 첫 시험은 역할 1개, 보류 사례 10개 이상, 두 CLI, 기준판과 후보판 각 3회로 총 120회 이상이다. 비용 상한 승인 후 단계적으로 진행한다. 안전·필수 장면 전부 통과, 목표 오류 감소 또는 동률에서 비용 감소, 다른 필수 지표 후퇴 0건 | 첫 중대 실패에서 중단한다. 표본이 적거나 차이가 불확실하면 현행을 유지한다. |
| 배포와 절감 | 임시 HOME에서 재설치·다른 계층 수정 보존·복원·누락 검출을 검증한다. 같은 길이의 두 관찰 기간에 직접 유지 시간과 중복 작성자가 줄고 상시 프로세스가 늘지 않는다. | 삭제를 보류한다. 도입한 변환기 자체도 철회 대상이다. |

비교 실행은 같은 사례를 짝지어 순서를 번갈아 배정한다. 실제 모델 식별자·시점·토큰·대기 시간·수정 요구·실패 분모를 함께 공개한다. 동일 사례의 반복을 독립 표본으로 부풀리지 않는다. 도구가 확인한 사건을 우선하고 정성 판단은 모델 이름을 가려 검토한다. 위 120회는 설계 예시이며 통계적 유의성을 보장하는 수치가 아니다. 실행기 후보의 시험은 먼저 기록 재생과 모형으로 한다. 새 경로에서 실제 에이전트를 시작하는 검증은 단일 경로 전환 결정 뒤에만 가능하다.

## 10. 외부 생태계를 기다릴 영역

| 보류한 결정 | 다시 검토할 신호 |
|---|---|
| CSP를 장기 유일 저장 형식으로 채택 | 다른 구현 사이의 반출·재수입에서 ID·증거·회수·삭제 상태 보존, 구버전 이동 절차와 복구 도구 확인 |
| 여러 사용자와 공유 | 실제 접근 제어와 저자 검증, 승인된 공유 범위, 파생판 철회 관리가 입증됨. HTTP나 서명 출시 자체는 충분하지 않음 |
| OFS를 전 역할의 정본으로 채택 | 독립 소비자 둘이 동일한 트리의 유효성·상속·권한·과제 의미를 일치시킴. 제품 전용 변환을 유지할 필요가 사라짐 |
| 실행·평가를 외부화 | 독립 실행기가 Child Run 격리·중지·보고·재개, 로컬 비교·채점, 두 CLI의 대화형 동작과 무송신 운용을 입증함 |
| 세션 데스크·통합 설치 폐기 | 세션 제품이 다섯 동작과 비용 보류·사람 개입을 인수하고 각 계층의 배포 도구가 소유권·검증·복구를 독립 수행함 |

새 minor 버전, 호환표의 공백 해소, 외부 소비자 등장 또는 유지비 역전이 재검토 계기다. 그 전에는 고정한 버전으로 재현하고 전면 호환을 따라가는 개발을 하지 않는다.

## 11. 장기 존속에 대한 결론

**독립적인 범용 agent-framework의 장기 존속 필요성은 낮다.** 지금 직접 소유할 가치는 누가 무엇을 승인했는지, 어떤 행동을 금지하는지, 어떤 실패를 다시 만들 수 있는지, 무엇이 개선이고 언제 역할을 없앨지에 있다. 로컬 제어 코드는 외부 대안이 이 조건을 충족할 때까지 보유한다.

최종 종료 시험은 새 환경에서 정책·작업 정의·지식·평가 자료와 승인된 독립 도구만으로 한 업무를 끝내고, 그 결과로 개선안을 평가·거절·복구해 보는 것이다. 이 과정에서 공통 저장소의 전용 실행기나 설치기를 호출할 필요가 없고 9절의 기준을 충족하면 프레임워크를 아카이브할 수 있다. 몇 개의 어댑터가 남아도 그것만으로 프레임워크를 유지할 이유는 없다.
