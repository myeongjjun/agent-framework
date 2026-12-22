# CSP·OFS 전환 0단계 검증

2026-12-14 · [전환 결정 ADR-014](../agent-context/decisions/2026-12-14-staged-standards-transition.md) · [초기 검토](csp-ofs-architecture-review-2026-12-14.md) · [호환성 실험](csp-ofs-evidence-2026-12-14.md)

**0단계 결과** — 설치 코드가 ADR-013의 재현 평가와 사용자 승인을 각각 확인하도록 고쳤다. 조사한 14개 저장소 중 신규 운영 의존성으로 승인한 항목은 0개다. CSP는 운영 주체와 배포물 검증에 미확인 사항이 남았다. OFS 공개 명세는 Warp 제품을 도입하지 않고도 검토할 수 있다. 다음 단계에서 기존 도구로 합성 자료를 대조할 수 있다. 실데이터 이관, 신규 런타임 도입, 자동 배포는 보류한다.

## 1. 설치 전 검증

[ADR-013](../agent-context/decisions/2026-12-14-agent-scout-without-committee.md)의 승인과 재현 평가 통과를 독립 조건으로 적용했다. [구현](../bin/agent-scout)의 `cmd_evaluate`, `replay_blocker`, `show_report`, `cmd_install`이 검사 대상이다.

| 검사 | 허용 기준 또는 거절 동작 |
|---|---|
| 대상 | 요청으로 만든 역할과 발굴한 역할에 같은 규칙을 적용한다. 완성된 에이전트 카드에만 설치가 가능하다. |
| 재현 | 최신 평가가 `pass`이고 원본 장면과 일치한다. `do`·`ask` 양쪽의 기록을 재채점한다. 사용자 실패 판정이 있으면 차단한다. |
| 동일성 | 평가에 사용한 초안과 장면 파일의 전체 바이트 SHA-256을 기록한다. 해시 없는 과거 평가는 열람 전용이다. 입력을 편집했다면 다시 평가한다. |
| 보고 | `report`와 승인 플래그 없는 `install`의 보고서 출력은 같은 기능이다. 통과한 평가 레코드의 해시만 별도 파일에 남긴다. 새 평가 또는 판정 변경 후에는 다시 출력한다. |
| 승인 | 보고 후 사용자가 동의한 경우에만 `--user-approved`를 사용한다. 거절하면 종료 코드 3과 함께 설치·초안 이관·채용 기록 생성을 중단한다. |
| 배포 | 승인한 바이트를 복사한다. 기존 계층 소유권·L1 공개 범위·L3 프로젝트 전용 경로 검사를 유지한다. |

보고 기록은 명령이 해당 결과를 출력했음을 확인한다. 사람이 실제로 읽었거나 특정인이 승인했다는 전자서명은 아니다. 로컬 파일을 편집할 수 있는 주체를 신뢰하는 기존 운영 모델이 남아 있다. 사람의 동의는 [사용 절차](../skills/agent-scout/SKILL.md)에 따라 확인한다. 기존 역할의 일반 재배포와 다른 저장소의 설치기에 대한 일괄 변경은 없다.

[장면 테스트](../tests/agent-scout-scenes.bats)와 [설치 테스트](../tests/agent-scout.bats)에 실패 판정·구형 승인·미평가·잘못된 역할·초안 변경·장면 변경 및 삭제·보고 누락·재평가·사용자 거절·불완전한 표 반례를 넣었다. 기존 성공 사례는 가짜 재현 좌석으로 실제 평가와 보고를 거친다. 명세 또는 외부 프로젝트를 런타임에 연결하지 않았다.

재현하려면 `tests/run.sh tests/agent-scout.bats tests/agent-scout-scenes.bats tests/test_agent_scout.py`를 실행한다. 거절 시 종료 코드 3, 초안 보존, 원본·배포본·채용 기록 미생성을 확인한다. 성공 시 평가 ID와 승인이 채용 기록에 남아야 한다. 변경 범위 회귀 검사인 `tests/run.sh --changed`도 통과했다.

## 2. 중국 연계 판정 원칙

**세 가지 근거를 구별했다.** 첫째는 운영 법인·지배 관계·계열사, 둘째는 필수 공급자·패키지·빌드 및 데이터 경로, 셋째는 선택적 모델 지원·제품 통합·문서 언급이다. 관계의 범위가 다르므로 별도로 기록했다. 보수적으로 계열사나 선택 모델 연계가 확인된 제품도 신규 의존성에서 제외했다. 미확인은 허용으로 바꾸지 않았다. 홍콩 법인은 별도 표시했고 중국 본토 법인이나 중국 측 지배라는 결론으로 확장하지 않았다.

| 대상 | 확인된 사실 | 결론과 한계 |
|---|---|---|
| ServiceNow · CSP | [공식 발표](https://www.servicenow.com/workflow/news/announcing-craft-sharing-protocol-csp.html)와 [플러그인 메타데이터](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/plugins/csp/.claude-plugin/plugin.json)는 ServiceNow와의 관계를 명시한다. [FY2025 SEC Exhibit 21.1](https://www.sec.gov/Archives/edgar/data/1373715/000137371526000007/now-20251231xex211.htm)에 **ServiceNow Hong Kong Limited**가 기재돼 있다. 별도 ITOM 제품에는 [Alibaba Cloud 통합](https://www.servicenow.com/community/itom-blog/expanding-multi-cloud-visibility-alibaba-cloud-visibility/ba-p/3453980)이 있다. | 모기업 집단의 사업 연계는 확인된다. CSP 권한이 그 법인에 있거나 개인 파일 Store가 중국 서비스로 데이터를 전송한다는 근거는 찾지 못했다. SDK·백엔드 운영 도입 보류. |
| Warp · OFS | [법인 고지](https://www.warp.dev/legal/privacy-policy)는 Denver Technologies, Inc.를 명시한다. [투자 발표](https://www.warp.dev/blog/warp-drive-series-b)는 일부 투자자만 공개한다. [제품 모델 목록](https://docs.warp.dev/agents/inference/model-choice/)에는 DeepSeek·Kimi·GLM 계열 등의 선택지가 있다. [DeepSeek 고지](https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html?locale=zh_CN)는 중국 소재 운영자를 명시한다. [Warp 처리업체 목록](https://www.warp.dev/legal/subprocessors)에 Fireworks.ai는 미국으로 표시된다. | 중국 개발 모델을 제품에서 선택할 수 있다. 모델 출처만으로 중국 내 추론 또는 송신을 단정할 수 없다. [OFS 파일](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/SPEC.md) 자체에는 해당 모델·벤더·원격 실행 의무가 없다. 공개 형식 참고만 진행한다. |
| 독립 프로젝트 | 아래 고정 리비전에서 저장소 소유 계정, 실행 의존성 선언, 서비스 연결, 라이선스와 배포 입력을 검토했다. | 공개 계정과 커밋 서명은 최종 수익 소유자나 자본 구성의 증거가 아니다. 개인 이름·사용 언어·기여자 국적을 판정 근거로 삼지 않았다. |

## 3. 공급망 실측

### CSP와 공식 배포 경로

- GitHub의 커밋 검증 결과와 로컬 Git tree ID가 [CSP](https://github.com/craftsharingprotocol/craftsharingprotocol/commit/2954bbfbefb071050fd2cc52130a6b055a7e7df5), [OFS](https://github.com/warpdotdev/open-factory-spec/commit/a2e08ab586c0c962b19a74cec89781c8bd6f88fa) 각각 일치했다. 두 커밋은 GitHub 기준 `valid`다. [CSP 태그 대비 변경](https://github.com/craftsharingprotocol/craftsharingprotocol/compare/csp--v0.19.0...2954bbfbefb071050fd2cc52130a6b055a7e7df5)은 문서·웹 자산 5개였다. 커밋 확인과 릴리스 바이너리 검증은 서로 다른 단계다.
- [파일 백엔드 lock](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/backends/file/uv.lock)과 [CLI lock](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/clients/cli/uv.lock)에서 각 루트의 일반 의존성만 재귀 순회했다. 플랫폼별 조건부 항목도 포함한 합집합이며 개발·테스트 그룹은 뺐다. 레지스트리는 PyPI, 로컬 구성요소는 같은 체크아웃이다. [빌드 설정](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/backends/file/pyproject.toml)의 hatchling은 버전 고정 없이 요구된다. 기존 lock만으로 격리 빌드까지 재현된다고 볼 수 없다.
- [CLI 설치 스크립트](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/plugins/csp/scripts/install_csp_cli.sh)와 [소스 선택](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/plugins/csp/scripts/cli_source.sh)은 로컬 editable 또는 원격 태그·커밋을 이용한다. 실제 설치 시 전체 의존성이 이번 lock과 같다는 보장은 없다. [동명 PyPI 패키지](https://pypi.org/project/csp/)는 다른 프로젝트다.
- SDK는 [HTTPS 자료 조회](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/sdk/src/csp_sdk/client/downloads.py)와 [stdio 프로세스 실행](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/sdk/src/csp_sdk/client/transport.py) 기능도 갖는다. CLI에는 GitHub 백엔드와 PostHog가 포함된다. [제품 텔레메트리](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/clients/cli/src/csp/workspace/analytics_enablement.py)의 설정 부재 시 기본값은 꺼짐이다. 데이터 송신 여부는 종속성 이름만으로 판단하지 않았다. 무송신 운용은 별도 관측이 필요하다.

| 공식 lock별 집계 | 외부 패키지 | lock 해시 ↔ PyPI 파일 메타데이터 | 선택한 wheel 실물 SHA-256 일치 | 출처 정보 조회 성공 | 해당 버전에서 확인된 활성 PyPI 취약점 항목 |
|---|---:|---:|---:|---:|---:|
| 파일 백엔드 + SDK | 7 | 181/181 | 7/7 | 3/7 | 0 |
| CLI + 두 백엔드 + SDK | 29 | 367/367 | 29/29 | 12/29 | 0 |

두 행의 중복을 제거한 [wheel 검증 목록](csp-ofs-wheel-audit-2026-12-14.csv)에 고유 패키지·버전 32쌍의 파일명, URL, SHA-256과 발행자 정보를 담았다. 32개 모두 선택한 파일의 해시가 일치했다. 발행자 저장소 정보는 13개에서 조회됐고 나머지 19개는 미확인이다. [PyPI JSON API](https://docs.pypi.org/api/json/)에서 버전별 철회 표시도 0건이었다. 이 숫자는 해당 시점 데이터베이스의 관찰치다. 미공개 문제, 네이티브 코드 내부 의존성, 안전한 동작을 보증하지 않는다. [Integrity API](https://docs.pypi.org/api/integrity/)가 제공한 저장소 이름은 발행자 주장으로 기록했다.

| 파일 백엔드의 외부 의존성 | lock 파일 수 | 선택 wheel 내부 라이선스 | 발행자 정보와 확인한 차이 |
|---|---:|---|---|
| [annotated-types 0.8.0](https://pypi.org/project/annotated-types/0.8.0/) | 2 | MIT | 발행 증명 미확인 |
| [pydantic 2.14.1](https://pypi.org/project/pydantic/2.14.1/) | 2 | MIT | `pydantic/pydantic` · `ci.yml` |
| [pydantic-core 2.50.1](https://pypi.org/project/pydantic-core/2.50.1/) | 123 | MIT | 발행 증명 미확인, 네이티브 모듈 포함 |
| [PyYAML 6.0.3](https://pypi.org/project/PyYAML/6.0.3/) | 48 | MIT | 발행 증명 미확인, 네이티브 모듈 포함 |
| [rfc8785 0.1.4](https://pypi.org/project/rfc8785/0.1.4/) | 2 | Apache-2.0 | 발행 증명 미확인 |
| [typing-extensions 4.16.0](https://pypi.org/project/typing-extensions/4.16.0/) | 2 | PSF-2.0 | `python/typing_extensions` · `publish.yml` |
| [typing-inspection 0.4.4](https://pypi.org/project/typing-inspection/0.4.4/) | 2 | MIT | `pydantic/typing-inspection` · `ci.yml` |

파일 백엔드의 7개 wheel은 압축을 풀어 실행하지 않고 METADATA와 파일 목록을 읽었다. 조회된 3개 증명의 subject 파일명과 digest가 실제 바이트와 일치했다. [서명 체인 검증](https://docs.pypi.org/attestations/consuming-attestations/)과 독립 재빌드는 미실시다. 이전 [호환성 테스트](csp-ofs-evidence-2026-12-14.md)의 가상환경과 이번 lock 버전은 다르다. 이전 통과 수를 이 wheel 묶음의 실행 인증에 쓰지 않는다.

### OFS와 외부 구현

[OFS](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/README.md)의 고정 트리는 문서·이미지·JSON Schema가 전부이며 설치 스크립트나 실행 패키지는 없다. 로컬 스키마 검사기와 실제 실행기의 의존성이 새 공급망이다. [Warp 예제](https://github.com/warpdotdev/warp-factory-examples/blob/3d3bc5df1fe23192b90e1429a8bc4e91252711d4/README.md)는 별도 저장소로 관리된다. [검증 프로그램](https://github.com/warpdotdev/warp-factory-examples/blob/3d3bc5df1fe23192b90e1429a8bc4e91252711d4/scripts/validate_factory_files.py)이 서버에 파일을 보내므로 내부 자료로 실행하지 않는다.

아래 표에서 서명은 GitHub가 해당 **커밋**에 반환한 상태다. `unsigned`는 작성자 신원 검증에 이용할 커밋 서명이 없다는 의미다. 악성 여부를 판정하는 값은 아니다. 링크에 전체 리비전을 고정했다. 루트 라이선스 미확인은 통상 파일명 세 가지에서 찾지 못했다는 뜻이다.

| 조사 대상 | 서명 | 실제 확인한 공급 경계와 중국 연계 표시 | 판단 |
|---|---|---|---|
| [CSP](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/README.md) | valid | Apache-2.0. 운영사 계열사와 타 제품 연계는 2절에 기록했다. 파일 백엔드 실행에 특정 중국 서비스가 필요하다는 표시를 찾지 못했다. | 코드 도입 보류 |
| [OFS](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/SPEC.md) | valid | MIT. 정적 자료이며 중국 모델 선택은 Warp 제품의 기능이다. | 형식 참고 |
| [Warp 예제](https://github.com/warpdotdev/warp-factory-examples/blob/3d3bc5df1fe23192b90e1429a8bc4e91252711d4/README.md) | valid | MIT. 네트워크 검증과 제품 버전 결합이 있다. | 공개 예제 대조용 |
| [Open Factory Runtime](https://github.com/Sparta-AI-Dev/open-factory-runtime/blob/4dab291f6183929404c904fcd8af66660353790f/go.mod) | unsigned | Apache-2.0. Go 모듈 18개, [가변 베이스 이미지](https://github.com/Sparta-AI-Dev/open-factory-runtime/blob/4dab291f6183929404c904fcd8af66660353790f/Dockerfile), 별도 모델·인증 경로. 공개 소스에서 직접적인 중국 공급자 표시는 미발견이다. | 서명·빌드·관리 주체 미확인. 실행 보류 |
| [Faber](https://github.com/fabianmagrini/faber/blob/3a218144898c930b6296415be19a2ffa152d7aeb/packages/ofs-compiler/package.json) | unsigned | Apache-2.0. 로컬 컴파일러도 ajv, ajv-formats, yaml, 워크스페이스 패키지를 사용한다. | 미확인. 컴파일러 비교 자료만 유지 |
| [factories](https://github.com/ChaithawatPon/factories/blob/e46c9731185f9ee0210d528df5c96031880a7903/package.json) | valid | MIT. Node 런타임 패키지 의존성은 없다. [정리 스크립트](https://github.com/ChaithawatPon/factories/blob/e46c9731185f9ee0210d528df5c96031880a7903/plugins/factories/skills/storage-chore/scripts/storage_chore.sh#L241)에 Kimi 확장명 문자열이 있다. 해당 줄은 모델 호출 증거가 아니다. | 플러그인 일괄 설치 제외 |
| [Factory Code](https://github.com/alexanderop/factory-code/blob/abc854de519f810b0b3863b78c6d49cc6586e588/package.json) | unsigned | 루트 라이선스 미확인. `pkg.pr.new`의 짧은 리비전으로 UI 패키지를 지정한다. [CLI 직접 실행](https://github.com/alexanderop/factory-code/blob/abc854de519f810b0b3863b78c6d49cc6586e588/server/adapters/agents/cli.ts)도 기존 경로와 충돌한다. | 제외 |
| [craftbench](https://github.com/stephengharland/craftbench/blob/1e9877e926a68de76cd76debb98344efbb140a19/package.json) | unsigned | 루트 라이선스 미확인. 별도 npm 의존성이 없어도 [실제 평가](https://github.com/stephengharland/craftbench/blob/1e9877e926a68de76cd76debb98344efbb140a19/README.md)는 Claude와 CSP 도구를 요구한다. | 평가 설계만 참고 |
| [CraftGraph](https://github.com/johnymontana/craft-sharing-experiments/blob/83c3f1712a601756bdb16fee788f91d0d0fd9c38/pyproject.toml) | unsigned | Apache-2.0. CSP 소스를 별도 커밋에 고정한다. 그래프 엔진·웹 UI까지 추가된다. | 보류 |
| [CSP ServiceNow 백엔드](https://github.com/FrancescoDiMaggio/csp-servicenow/blob/b4c48b046c4b09cf35464728b57aa7c07d91bc87/csp-backend-servicenow/pyproject.toml) | unsigned | 루트 라이선스 미확인. 별도 인스턴스와 SDK short SHA, [앱 패키지](https://github.com/FrancescoDiMaggio/csp-servicenow/blob/b4c48b046c4b09cf35464728b57aa7c07d91bc87/servicenow-csp-datastore/package.json)의 `latest`와 postinstall이 있다. lock 해시 문자열의 문자 일치는 연계 증거에서 제외했다. | 제외 |
| [Agent Orchestrator](https://github.com/OrchestratorInc/agent-orchestrator/blob/fcf6fb4eed5367ded2401284ebde2ef3c7baa8f7/README.md#L97) | valid | Apache-2.0. [Qwen](https://www.alibabacloud.com/help/en/model-studio/qwen-code.md)·DeepSeek 지원, [go.sum](https://github.com/OrchestratorInc/agent-orchestrator/blob/fcf6fb4eed5367ded2401284ebde2ef3c7baa8f7/backend/go.sum#L105)에 PingCAP 항목이 있다. go.sum 등재만으로 최종 바이너리 의존 여부를 확정하지 않았다. | 직접 통합이 있어 제외 |
| [Symphony](https://github.com/openai/symphony/blob/be10a1b79df723d6d7612b5651c8522704dafb2e/elixir/mix.exs) | valid | Apache-2.0. Codex App Server와 작업 추적기에 의존한다. 특정 중국 공급자 표시는 미발견이다. | 두 CLI의 제어 조건 불일치 |
| [chezmoi](https://github.com/twpayne/chezmoi/blob/5baf681051634287d5fcbf60ab3557c4df0a2aa8/go.mod) | unsigned | MIT. [문서 링크](https://github.com/twpayne/chezmoi/blob/5baf681051634287d5fcbf60ab3557c4df0a2aa8/assets/chezmoi.io/docs/links/articles.md.yaml#L418)에 중국 도메인이 있다. 전송 경로와 무관한 인용이다. | 운영 도입 보류 |
| [Inspect](https://github.com/UKGovernmentBEIS/inspect_ai/blob/b0a495330a9284fb6a43ef1924a3351f98c99f13/pyproject.toml) | valid | MIT. [DeepSeek](https://github.com/UKGovernmentBEIS/inspect_ai/blob/b0a495330a9284fb6a43ef1924a3351f98c99f13/src/inspect_ai/model/_providers/deepseek.py#L58), [Moonshot](https://github.com/UKGovernmentBEIS/inspect_ai/blob/b0a495330a9284fb6a43ef1924a3351f98c99f13/src/inspect_ai/model/_providers/moonshot.py#L83) API 어댑터가 실제 포함된다. 항상 호출된다는 의미는 아니다. | 해당 공급자 통합을 포함한 구성 제외 |

**OFR 추가 대조.** [go.mod](https://github.com/Sparta-AI-Dev/open-factory-runtime/blob/4dab291f6183929404c904fcd8af66660353790f/go.mod)의 직접 6개와 간접 12개에 대해 [go.sum](https://github.com/Sparta-AI-Dev/open-factory-runtime/blob/4dab291f6183929404c904fcd8af66660353790f/go.sum)의 모듈·go.mod 체크섬 36개를 [Go 공개 체크섬 데이터베이스](https://sum.golang.org/)의 해당 버전 응답과 대조했다. 36개가 일치했다. 전체 바이너리·도커 이미지 재현, 투명성 로그 서명 검증 또는 모듈 개발사의 지배 구조 확인은 수행하지 않았다.

## 4. 재검증과 승인 경계

1. 위 링크의 커밋과 소유자를 고정한다. [GitHub 커밋 API](https://docs.github.com/en/rest/commits/commits#get-a-commit)의 `commit.verification`과 `tree.sha`를 기록한다. 실제 배포 태그·다운로드 주소·의존성 잠금 파일이 달라지면 재검토한다.
2. 각 아카이브를 실행하지 않고 소스·문서·워크플로·잠금 파일을 읽었다. 확장자와 크기 제한을 적용해 14개 저장소에서 14,397개 파일을 선별했다. 중국 도메인, 미러, 모델, 클라우드, 주요 공급자 표기와 설치 스크립트를 찾아 결과를 맥락별로 확인했다. 바이너리·생성된 URL·코드 전반의 부재 증명이나 전이 의존성 전수 조사에 해당하지 않는다.
3. CSP lock의 각 레지스트리 배포 파일 URL과 SHA-256을 `https://pypi.org/pypi/{name}/{version}/json`의 동일 URL과 대조한다. 순수 Python 또는 CPython 3.13 macOS arm64용 wheel을 버전별 하나씩 읽어 SHA-256을 다시 계산하고 `https://pypi.org/integrity/{name}/{version}/{filename}/provenance`를 대조한다. 부모와 자식 lock은 혼용하지 않는다.
4. 향후 후보 승인에는 실질 지배·관리 권한, 독립 검증된 빌드·서명·배포 경로, 네이티브 의존성, 허용된 데이터 경로에 대한 증거가 더 필요하다. 공개 자료로 판단할 수 없는 소유 관계는 공급자의 공식 확인이 필요하다. 허용 여부가 불명확한 후보를 자동 설치하지 않는다.
5. 두 CLI의 실제 실행 세션에서 차단·경고·중지·보고가 동등하게 작동하는지는 별도 관문이다. 운영 훅을 수정하거나 대화 데이터를 보내지 않았다. 장비별 훅 등록과 데스크 사용량 기준은 공개 L1 문서에서 분리했다.

**0단계 결론** — 설치 조건의 코드 불일치는 해소했다. 공급망과 호스트 강제력의 미확인 사항이 남아서 1단계 운영 도입을 열지 않는다. CSP를 보류해도 기존 로컬 교훈과 검증 사례를 유지할 수 있다. OFS 도입도 소비자가 검증될 때까지 문서 형식 참고로 한정한다.
