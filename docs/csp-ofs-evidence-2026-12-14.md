# CSP · OFS 검증 기록

[아키텍처 검토 보고서](csp-ofs-architecture-review-2026-12-14.md) | 2026-12-14 | [후속 설치·공급망 검증](csp-ofs-phase-0-2026-12-14.md)

아래 수치는 고정된 공개 소스와 합성 예제를 이용한 관찰이다. 재현용 코드 블록은 독립된 임시 폴더를 전제로 한다. 에이전트, 플러그인, Warp 검증 서버를 실행하지 않았다. 외부 서비스에 기존 코드나 대화 데이터를 제출하지 않았다.

## 1. 범위와 재현 환경

| 자료 | 고정 기준 | 검증 수준 |
|---|---|---|
| L1 | `9d4fa587ceb2eded657102342eb7d02bd14d1814` | 추적 중인 파일, 정책, ADR 13개 색인, 주요 실행 경로와 설치 코드, 역할 frontmatter, scout 테스트 |
| 추가 변경 | `1863e45312b4f6d16743fab68a96f2a887655bb6` | [brief](../cmux/brief)의 `cache_estimate`·`check_recache`와 [전송 테스트](../tests/brief-send.bats) 변경 확인. 전송·보고·종료 테스트는 이 시점에 수행 |
| [CSP](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/README.md) | `2954bbfbefb071050fd2cc52130a6b055a7e7df5` | [명세 검사](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/specification/conformance/check.py), [파일 백엔드](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/backends/file/README.md), SDK 관측. 다른 백엔드와 플러그인은 정적 분석 |
| [OFS](https://github.com/warpdotdev/open-factory-spec/blob/a2e08ab586c0c962b19a74cec89781c8bd6f88fa/SPEC.md) | `a2e08ab586c0c962b19a74cec89781c8bd6f88fa` | Draft 2020-12 스키마 9개와 단일 문서 예제, 의미 차이 반례 |
| [Warp 예제](https://github.com/warpdotdev/warp-factory-examples/blob/3d3bc5df1fe23192b90e1429a8bc4e91252711d4/README.md) | `3d3bc5df1fe23192b90e1429a8bc4e91252711d4` | 제품 예제 폴더의 다섯 종류 문서만 로컬 검사. 제품 서버 검증 미실시 |

대상 폴더를 각각 `local`, `csp`, `ofs`, `examples`라고 부른다. CPython 3.13.18의 별도 가상환경에서 jsonschema 4.26.0, referencing 0.37.0, PyYAML 6.0.4, pydantic 2.14.4, rfc8785 0.1.4, pytest 9.2.0, hypothesis 6.173.3, rfc3339-validator 0.1.4를 사용했다. 프로젝트 전역 설치나 배포용 잠금 파일 변경은 없었다. 이 환경은 공식 패키지 배포물 전체나 공급망을 인증하지 않는다.

### 변경 빈도와 크기

[보고서](csp-ofs-architecture-review-2026-12-14.md)의 10,018줄은 아래 5개 파일만 합한 값이다. 공백과 주석을 포함한다. 최근 100개 커밋의 경로 출현을 집계하고 같은 커밋에서 둘 이상이 바뀌면 전체에서는 한 번만 셌다. 수정 횟수는 유지 시간의 대용 지표다. 삭제 예상량으로 쓰지 않았다.

| 파일 | 줄 수 | 변경 커밋 |
|---|---:|---:|
| [cmux/brief](../cmux/brief) | 6,017 | 22 |
| [bin/agent-scout](../bin/agent-scout) | 2,364 | 12 |
| [bin/sib](../bin/sib) | 870 | 4 |
| [scripts/install.sh](../scripts/install.sh) | 529 | 4 |
| [scripts/verify.sh](../scripts/verify.sh) | 238 | 4 |
| 합계와 중복 제거 커밋 | 10,018 | 35 |

```sh
(
cd local || exit 1
base=9d4fa587ceb2eded657102342eb7d02bd14d1814
for file in cmux/brief bin/agent-scout bin/sib scripts/install.sh scripts/verify.sh; do
  git show "$base:$file" | wc -l
done
git log -100 "$base" --format=%H --name-only |
  awk '/^[0-9a-f]+$/ {c=$0} /^(cmux\/brief|bin\/agent-scout|bin\/sib|scripts\/(verify|install).sh)$/ {print c}' |
  sort -u | wc -l
)
```

## 2. CSP 검증

| 검사 | 결과 | 범위 |
|---|---|---|
| `specification/conformance/check.py` | 431 통과 | 코퍼스 계약과 구조 검사. 전체 구현의 상호 운용성 인증 범위까지 포함하지 않는다. |
| `implementations/backends/file/tests` 최초 | 307 통과, 4 실패 | 임시 환경에 `csp-backend-file` 명령이 없어 [stdio 테스트](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/backends/file/tests/test_stdio.py)에서 `FileNotFoundError` 발생 |
| 동일 테스트 재실행 | 311 통과, 경고 1건 | [공식 진입점](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/backends/file/pyproject.toml)을 임시 환경에 연결했다. [test_source_history](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/backends/file/tests/test_writing.py#L551)에서 상위 상태 미확인 경고 발생 |
| `rpc.discover` | 읽기 8, 쓰기 17 | 두 구성 모두 필수 6개를 포함한다. 쓰기 구성에서 명세의 18개 중 `stores/update`만 빠졌다. |
| 다른 작성자가 판본을 회수 | 재조회 전 사용 가능, 이후 `RevokedError` | 새 FileIndexState 인스턴스에서 회수 상태가 남았음을 확인했다. |

체크아웃에서 모듈을 읽도록 설정했다. 재현 시 [공식 프로젝트 설정](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/implementations/backends/file/pyproject.toml)의 `csp-backend-file = csp_backend_file.cli:main`을 가상환경에 설치하거나 아래와 같이 동일 진입점을 임시 명령으로 제공한다. 이미 구성한 빈 실험 환경에서만 실행한다.

```sh
export PYTHONPATH="$PWD/csp/sdk/src:$PWD/csp/implementations/backends/file/src"
export PATH="$PWD/.venv/bin:$PATH"
printf '#!%s/.venv/bin/python\nfrom csp_backend_file.cli import main\nraise SystemExit(main())\n' "$PWD" > .venv/bin/csp-backend-file
chmod +x .venv/bin/csp-backend-file
python -m pytest -q csp/specification/conformance/check.py
python -m pytest -q csp/implementations/backends/file/tests
mkdir -p empty
for mode in read write; do
  set --
  if [ "$mode" = write ]; then set -- --user-uri work.example/alice; fi
  printf '%s\n' '{"jsonrpc":"2.0","method":"rpc.discover","id":1,"params":{}}' |
    csp-backend-file serve --stdio --root empty "$@" |
    python -c 'import json,sys; m=json.load(sys.stdin)["result"]["methods"]; print(len(m), [i["name"] for i in m])'
done
```

### 별도 작성자의 회수를 독자가 알게 되는 시점

SDK 예제가 임시 Store에 작성한 `retry-helper` 하나만 사용했다. [`for_use()`](https://github.com/craftsharingprotocol/craftsharingprotocol/blob/2954bbfbefb071050fd2cc52130a6b055a7e7df5/sdk/src/csp_sdk/client/client.py#L168)는 클라이언트가 **이미 아는** 상태를 강제한다. 통지나 새 조회가 없을 때 최신 상태를 보장하지 않는다. 아래 코드는 두 번 이름을 출력한 뒤 `RevokedError`를 확인한다.

```python
from dataclasses import replace
from pathlib import Path
from tempfile import TemporaryDirectory
from csp_backend_file.factory import BackendFactory
from csp_sdk.backend import LifecycleChange
from csp_sdk.client import Client
from csp_sdk.client.state import FileIndexState
from csp_sdk.errors import RevokedError
from csp_sdk.examples.create_demo_store import create_demo_store

with TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    store = create_demo_store(root)
    reader = Client(BackendFactory().file(roots=(root,)), FileIndexState(root/"state"),
                    trusted_stores=(store,))
    uri = next(iter(reader.lister.iterate(store))).uri
    writer = BackendFactory().file(roots=(root,), user_uri="example.com/author").operations
    index = writer.fetch(uri).index
    pin = replace(uri, digest=index.default_revision_digest)
    held = reader.fetch_content(pin)
    print("initial", held.for_use().metadata.name)
    writer.revoke(pin, LifecycleChange("test"), index.digest)
    print("before refresh", held.for_use().metadata.name)
    reader.fetch_content(pin)
    try:
        held.for_use()
    except RevokedError:
        print("after refresh: RevokedError")
    else:
        raise AssertionError("revision still usable")
    assert FileIndexState(root/"state").get(store,pin.id).revisions[pin.digest].revoked
```

## 3. OFS와 Warp 제품 형식

OFS 스키마를 로컬 레지스트리로 연결했다. 아래는 **단일 문서 또는 frontmatter**의 통과 수다. 본문 의미, 이름 유일성, 참조 무결성, 실제 실행, YAML 전반의 호환성을 인증하지 않는다. 스키마 9개 중 `common`은 재사용 정의다. 나머지 8종의 공식 단독 예제 각 1개가 통과했다. Blueprint는 Factory 내부 자료라 별도 단독 예제에 넣지 않았다.

| 유형 | 검사 대상 | OFS 0.1 통과 | 해석 |
|---|---:|---:|---|
| Warp `factory.yaml` | 22 | 0 | 모두 `v1alpha1`이다. 메모리에서 버전만 `"0.1"`로 바꿔도 3개 통과. `alias` 등 차이가 남는다. |
| Warp Worker | 59 | 10 | 대문자 `FOREMAN` 등 어휘 차이. [실제 예제](https://github.com/warpdotdev/warp-factory-examples/blob/3d3bc5df1fe23192b90e1429a8bc4e91252711d4/examples/blueprint-human-gate/workers/foreman/worker.md) |
| Warp Scorer | 14 | 0 | 제품의 `selfImprovement` 등 필드가 공개 코어 밖에 있다. |
| Warp Automation | 44 | 44 | 트리거 종류와 실제 이벤트 전달은 미검증 |
| Warp Runner | 22 | 22 | 로컬 실행이나 네트워크 정책 동등성은 미검증 |
| L1 역할 3개 | 3 | 0 | `name` 및 `tools` 또는 `disallowedTools` 제외 시 3개 통과. 이 변환본은 실행 금지 |
| OFS 가이드 | 8 | 8 | 단일 문서 검사기의 양성 대조군 |

아래 코드를 `probe.py`로 임시 저장하고 `python probe.py ofs examples local`로 실행한다. 표의 수치 재현용으로만 작성했다. 병합 키가 있는 입력도 보수적으로 거부하는 간단한 로더라 범용 OFS 해석기로 사용하지 않는다.

```python
from pathlib import Path
import collections, json, re, sys, yaml
from jsonschema import Draft202012Validator as V
from referencing import Registry, Resource

ofs, examples, local = map(Path, sys.argv[1:])
schemas = {p.name: json.loads(p.read_text()) for p in (ofs/"schemas").glob("*.json")}
for s in schemas.values():
    V.check_schema(s)
reg = Registry().with_resources((n, Resource.from_contents(s)) for n,s in schemas.items())
class Strict(yaml.SafeLoader):
    def construct_mapping(self, node, deep=False):
        data = super().construct_mapping(node, deep)
        if len(data) != len(node.value):
            raise ValueError("duplicate or merged keys")
        return data
def read(raw):
    if raw.startswith("---\n"):
        raw = raw.split("\n---",1)[0][4:]
    return yaml.load(raw, Loader=Strict) or {}
def valid(kind, data):
    return V(schemas[kind+".schema.json"], registry=reg).is_valid(data)
resources = {"factory":"factory.yaml", "worker":"workers/*/worker.md",
             "automation":"automations/*/automation.md", "runner":"runners/*.yaml",
             "scorer":"scorers/*/scorer.md"}
for kind, pattern in resources.items():
    rows = [read(p.read_text()) for p in (examples/"examples").glob("*/"+pattern)]
    print(kind, sum(valid(kind,r) for r in rows), len(rows))
    if kind == "factory":
        print(collections.Counter(r["schemaVersion"] for r in rows))
        print("version only",sum(valid(kind,dict(r,schemaVersion="0.1")) for r in rows))
for kind in [*resources,"webhook","benchmark-suite","benchmark-task"]:
    doc = "benchmarks" if kind.startswith("benchmark") else kind+("s" if kind!="factory" else "")
    blocks = re.findall(r"```(?:markdown|yaml)\n(.*?)\n```", (ofs/"docs"/(doc+".md")).read_text(), re.S)
    print("guide",kind,valid(kind,read(blocks[int(kind=="benchmark-task")])))
for name in ("orch","scout-replay","scout-pstack"):
    r = read((local/"agents"/(name+".md")).read_text())
    keys = schemas["worker.schema.json"]["properties"]
    print(name, valid("worker",r), sorted(r.keys()-keys.keys()),
          valid("worker",{k:v for k,v in r.items() if k in keys}))
```

### 검증이 필요한 경계를 드러내는 반례

위 검사 뒤에 이어서 실행할 수 있다. `True`는 스키마가 값을 수용했다는 의미다. 지원하지 않는 하네스나 권한 확장까지 실행해도 된다는 뜻은 아니다.

```python
for h in ("claude-code", "codex", "unknown-example"):
    assert valid("worker", {"harness":{"type":h,"model":"test"}})
assert valid("worker", {"runner":"not-declared"})
assert valid("worker", {"x-local":{"tools":["Read"]}})
assert not valid("worker", {"model":"m","harness":{"type":"codex","model":"m"}})
task = dict(title="example", prompt="ask", successCriteria="one question")
assert valid("benchmark-task", task)
assert not valid("benchmark-task", dict(task, questions=1))
assert valid("benchmark-task", {**task,"x-scene":{"questions":1}})
assert not valid("benchmark-task", dict(task, startingRepoRefs=["github:a/b@abcd"]))
for key in ("model","prompt"):
    change = {"worker":"a",key:"m"}
    suite = dict(name="smoke", worker="a", tasks=["t"],
                 configurations=[dict(name="candidate",workers=[change])])
    assert valid("benchmark-suite", suite) == (key=="model")
```

## 4. 기존 동작의 기준선

| 실행 명령 | 결과 | 증명하지 못하는 것 |
|---|---|---|
| `tests/run.sh tests/agent-scout-scenes.bats tests/agent-scout.bats` | 50/50 | 실모델 동작과 실제 설치 권한. 가짜 좌석과 임시 파일을 쓰는 테스트다. |
| `tests/run.sh tests/brief-send.bats tests/brief-report.bats tests/brief-close-gate.bats` | 55/55 | 실제 두 CLI의 로그인·승인 화면·라이브 전송 동등성. 추가 커밋의 캐시 보류 사례를 포함한다. |

[평가 없는 승인 설치](../tests/agent-scout.bats#L119)와 [통과 후 승인 대기](../tests/agent-scout-scenes.bats#L198)는 각각 기존 구현을 설명한다. ADR과의 일치 여부는 따로 판단했다. [단일 경로 규칙](../agent-context/constraints/architecture-one-agent-control-path.md) 때문에 외부 오케스트레이터를 실행해 병렬 비교하지 않았다. 전체 회귀, 운영 훅 등록, 실전 품질·비용, 외부 전송의 패킷 검사, 독립 구현 간 상호 운용 및 지배 구조 실사는 후속 과제다.
