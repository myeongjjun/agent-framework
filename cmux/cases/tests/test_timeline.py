import json
from datetime import datetime
from pathlib import Path

import pytest
from cases import timeline as tl

NOON = datetime(2037, 11, 23, 12, 0).timestamp()


def line(at: float, kind: str = "assistant", **more) -> str:
    stamp = datetime.fromtimestamp(at).astimezone().isoformat()
    return json.dumps({"type": kind, "timestamp": stamp, "message": {"content": "x"}, **more}) + "\n"


@pytest.mark.parametrize("text, level, word", [
    ("widgetdb prod sync: go on with shard 2?", tl.NOW, "prod"),
    ("prod를 지금 배포할까요?", tl.NOW, "prod"),
    ("테이블을 지우면 되돌릴 수 없습니다. 진행할까요?", tl.NOW, "되돌릴 수 없"),
    ("커밋을 origin/main 에 push할까요?", tl.TODAY, "push"),
    ("PR #7 에 온 Request changes 를 반영할까요?", tl.TODAY, "Request changes"),
    ("widget-prod-proxy 런북을 로컬에 합칠까요?", tl.LATER, ""),
    ("prod 도메인을 쓰나요?", tl.LATER, ""),
])
def test_urgency_comes_from_the_words_and_says_which(text: str, level: int, word: str) -> None:
    got, why = tl.urgency(text)
    assert got == level
    assert word in why


def test_segments_name_who_was_waited_for() -> None:
    ev = [(0, "a"), (100, "a"), (1000, "hum"), (1010, "ask"), (1500, "tr"), (3000, "msg"), (9000, "a")]
    assert tl.segments(ev, 50, 10000, "agent") == [
        [50, 100, "work"], [100, 1000, "user"], [1000, 1010, "work"], [1010, 1500, "user"],
        [1500, 3000, "agent"], [3000, 9000, "open"], [9000, 10000, "agent"]]


def test_reader_takes_only_new_lines_and_waits_for_a_half_written_one(tmp_path: Path) -> None:
    f = tmp_path / "t.jsonl"
    f.write_text("".join(line(NOON - 90000 + i) for i in range(3)) + line(NOON))
    r = tl.Reader()
    assert [e[0] for e in r.events(str(f), tl.day_start(NOON))] == [NOON - 89998, NOON]  # one event from before today
    new = line(NOON + 5, "user", origin={"kind": "human"})
    with f.open("a") as h:
        h.write(new[:20])
    assert len(r.events(str(f), tl.day_start(NOON))) == 2
    with f.open("a") as h:
        h.write(new[20:])
    assert r.events(str(f), tl.day_start(NOON))[-1] == (NOON + 5, "hum")


def test_a_message_from_another_agent_is_not_the_user() -> None:
    said = {"origin": {"kind": "human"}, "message": {"content": "desk-message: go on"}}
    assert tl.event(line(NOON, "user", **said).encode())[1] == "msg"


def test_build_puts_must_see_first_and_keeps_all_work() -> None:
    def node(panel: str, state: str = "idle", who: str = "none", **more) -> dict:
        return {"panel": panel, "title": f"{panel} 브리프", "agent": "claude", "state": state, "who": who, "path": panel, **more}

    def ask(panel: str, question: str, created: float) -> dict:
        return {"panel": panel, "question": question, "created": created, "due": "", "answered_at": ""}
    d = tl.build(
        NOON,
        [node("P1"), node("P2"), node("P3", "working"), node("P4", who="desk"), node("P5", question="어느 색이 좋을까요?"),
         node("P6", "working")],
        [ask("p1", "이름을 바꿀까요?", NOON - 9000), ask("p2", "prod 에 배포할까요?", NOON - 60), ask("p2", "이름은?", NOON - 90),
         ask("p6", "이름은?", NOON - 90), ask("", "승인을 게시할까요?", NOON - 99999), ask("", "이름은?", NOON - 50)],
        [{"title": "old", "at": NOON - 100, "path": "gone"}],
        lambda path, since: [] if path == "gone" else [(NOON - 7200, "a"), (NOON - 7000, "a")], "DESK")
    assert [(r["title"], r["level"]) for r in d["wait"]] == [("P2", 0), ("승인을 게시할까요?", 1), ("P1", 2), ("P5", 2)]
    assert [len(r["ids"]) for r in d["wait"]] == [1, 1, 0, 0]  # only must-see questions are signals
    assert d["wait"][0]["more"] == 1 and d["wait"][1]["panel"] == "DESK"
    assert [r["title"] for r in d["work"]] == ["P3", "P6"]  # a small question does not take a working session out of the work
    assert [r["title"] for r in d["rest"]] == ["P4"]
    assert [r["title"] for r in d["loose"]] == ["이름은?"]
    assert [r["title"] for r in d["done"]] == ["old"]
    assert d["wait"][0]["seg"][-1] == [round(NOON - 7000), round(NOON), "user"]


def test_usage_counts_the_user_apart_from_agents(tmp_path: Path) -> None:
    f = tmp_path / "u.jsonl"
    f.write_text("".join(json.dumps({"at": NOON, **r}) + "\n" for r in (
        {"what": "open", "by": "user"}, {"what": "open", "by": "agent"}, {"what": "look"}, {"what": "go"}, {"what": "go"})))
    assert tl.usage(str(f)) == "2037-11-23  열기 1 · 에이전트가 열어 줌 1 · 다시 봄 1 · pane 으로 감 2 · 데스크에 물음 0 · 앱에서 답함 0 · 저절로 뜸 0, 그중 눌러 감 0"


def test_a_raise_counts_as_used_only_by_a_jump_from_its_own_row_within_the_hour() -> None:
    rows = [{"at": NOON, "what": "raise", "ids": ["a1"]}, {"at": NOON + 5, "what": "go", "ids": ["a2"]},
            {"at": NOON + 10, "what": "raise", "ids": ["a3", "a4"]}, {"at": NOON + 60, "what": "go", "ids": ["a4"]},
            {"at": NOON + 9000, "what": "go", "ids": ["a1"]}]
    assert tl.raises(rows) == {"2037-11-23": [2, 1]}


ROSTER = """## Roles
- greeter | agent | L2 | A | 상태: 수습 | 판정 11-30 | 계약 판정 12-14부터 14일마다 | 원본: /x/greeter.md
- checker | agent | L2 | A | 상태: 수습 | 판정 11-30 | 원본: /x/checker.md
- old | agent | L2 | A | 상태: 은퇴 | 원본: /x/greeter.md
## Standing
- desk | orch | L1 | 전체 | 상태: 계약 | 판정 11-03부터 7일마다(월) | 원본: agents/orch.md
- lead:A | brief lead | L1 | A | 상태: 시험 2단계 | 판정 11-10부터 14일마다
## Log
- 11-20 | greeter | use | ok
- 11-17 | desk | verdict | keep
"""


def test_standing_roles_come_from_the_roster_and_a_missing_one_is_a_row() -> None:
    cards = {"/x/greeter.md": "| done_when | every visit has a line in `~/log/visits.jsonl` |", "/x/checker.md": "| done_when | ok |"}
    roles = tl.standing_roles(ROSTER, lambda p: cards.get(p, ""), datetime(2037, 11, 23).date())
    assert [(r["role"], r["kind"]) for r in roles] == [("greeter", "pane"), ("desk", "desk"), ("lead:A", "lead")]
    desk = {"panel": "D", "title": "Desk", "state": "working", "path": "d", "recap": "placing work"}
    calls = [{"at": NOON - 90000, "area": "A. Tools", "verdict": "escalate", "question": "old"},
             {"at": NOON - 60, "area": "A. Tools", "verdict": "decide", "question": "new", "secs": 20},
             {"at": NOON - 50, "area": "B. Other", "verdict": "decide", "question": "no"}]
    d = tl.build(NOON, [], [], [], lambda path, since: [(NOON - 300, "a"), (NOON - 200, "a")], "D", roles, {"desk": desk}, calls)
    greeter, desk_row, lead = d["agents"]
    assert (greeter["alive"], greeter["verdict"]) == ("off", "11-30")
    assert (desk_row["alive"], desk_row["panel"], desk_row["verdict"], desk_row["at"]) == ("work", "D", "11-24", NOON - 200)
    assert (lead["alive"], lead["at"], lead["verdict"]) == ("call", NOON - 60, "11-10부터 밀림 (13일째)")
    assert lead["text"].startswith("오늘 1번 부름, 0번은 나에게 넘김") and lead["text"].endswith("new")
    assert lead["seg"] == [[round(NOON - 80), round(NOON - 60), "work"]]


def test_an_overdue_verdict_stays_with_its_date_until_someone_judges() -> None:
    day = datetime(2037, 11, 23).date()
    said = lambda field, *judged: tl.verdict_text(field, [datetime(2037, *d).date() for d in judged], day)
    assert said("판정 11-20") == "11-20부터 밀림 (3일째)"
    assert said("판정 11-20", (11, 21)) == ""  # judged once, nothing more to come
    assert said("판정 11-01부터 7일마다") == "11-22부터 밀림 (1일째)"  # the next round does not hide the open one
    assert said("판정 11-01부터 7일마다", (11, 15)) == "11-22부터 밀림 (1일째)"
    assert said("판정 11-01부터 7일마다", (11, 22)) == "11-29"
    assert said("판정 11-23") == "오늘"
    assert said("판정 11-30") == "11-30"
    assert said("계약") == ""
    assert tl.verdict_text("판정 01-05", [], datetime(2037, 12, 23).date()) == "01-05"
    assert tl.verdict_text("판정 12-20", [], datetime(2038, 1, 3).date()) == "12-20부터 밀림 (14일째)"


def test_a_judged_probation_goes_on_to_the_contract_rounds() -> None:
    day = datetime(2037, 12, 23).date()
    line = "- r | agent | L2 | A | 상태: 수습 | 판정 12-01 | 연장 시 12-08 | 계약 판정 12-15부터 14일마다 | 판정자: user"
    cells = [x.strip() for x in line[2:].split("|")]
    due = lambda today, *judged, extended=False: tl.verdict_due(
        tl.verdict_plan(cells, extended), [datetime(2037, *d).date() for d in judged], today)
    on = lambda m, d: datetime(2037, m, d).date()
    assert due(day) == (on(12, 1), True)  # the probation verdict still comes first
    assert due(day, (12, 23)) == (on(12, 29), False)  # judged late: that covers the round of 12-15
    assert due(on(12, 2), (12, 1)) == (on(12, 15), False)
    assert due(on(12, 16), (12, 1)) == (on(12, 15), True)  # a contract round with no verdict is open
    assert due(on(12, 29), (12, 23)) == (on(12, 29), True)
    assert due(on(12, 30), (12, 23), (12, 29)) == (datetime(2038, 1, 12).date(), False)
    assert due(on(12, 2), (12, 1), extended=True) == (on(12, 8), False)  # an extension is judged on its own day first
    assert due(on(12, 9), (12, 1), (12, 8), extended=True) == (on(12, 15), False)


def test_the_log_tells_which_probation_was_extended() -> None:
    roster = "## Log\n- 12-01 | a | verdict | 창 · uses 1 | 수습 연장 7일 (uses < 3) | by:desk\n- 12-01 | b | verdict | 창 | 계약 | by:user\n- 12-01 | c | use | 수습 연장 | ok\n"
    assert tl.extended_roles(roster) == {"a"}


def ask(**more: object) -> dict:
    return {"id": "a1", "panel": "", "question": "Rename the folder?", "options": ["yes", "no"], "recommendation": "yes", "created": NOON - 600, **more}


def test_a_question_unfolds_whole_and_says_when_it_goes_outside() -> None:
    d = tl.build(NOON, [], [ask(about="Folder work: names differ"), ask(id="a2", question="PR 을 게시할까요?")], [], lambda p, s: [])
    assert d["loose"][0]["asks"] == [{"id": "a1", "q": "Rename the folder?", "options": ["yes", "no"], "rec": "yes", "due": "",
                                      "about": "Folder work: names differ", "out": False}]
    assert d["wait"][0]["asks"][0]["out"] is True
    assert d["wait"][0]["seg"] == []  # no session: a bar would only repeat its age
    assert tl.outward(ask(options=["WidgetDB 에서 실행", "나중에"])) is False
    assert tl.outward(ask(options=["WidgetDB 에서 실행", "나중에"], ask_first=["widgetdb"])) is True


def test_an_answered_question_waits_for_the_desk_not_for_the_user() -> None:
    node = {"panel": "P", "title": "Work", "state": "idle", "who": "user", "question": "Rename the folder?", "path": None}
    d = tl.build(NOON, [node], [ask(panel="p", picked={"answer": "yes", "at": NOON - 5, "confirm": False})], [], lambda p, s: [])
    assert (d["wait"], [r["title"] for r in d["rest"]]) == ([], ["Work"])
    assert d["sent"] == [{"id": "a1", "title": "Rename the folder?", "answer": "yes", "at": NOON - 5, "out": False}]


def test_a_standing_agent_that_asks_shows_once_and_counts_as_must_see() -> None:
    node = {"panel": "G", "title": "greeter", "state": "idle", "who": "user", "question": None, "path": None, "recap": "visits"}
    roles = [{"role": "greeter", "kind": "pane", "status": "수습", "verdict": ""}]
    d = tl.build(NOON, [node], [ask(panel="g", question="답글을 게시할까요?")], [], lambda p, s: [], "D", roles, {"greeter": node})
    assert (d["wait"], d["rest"], d["work"]) == ([], [], [])
    assert (d["agents"][0]["level"], d["agents"][0]["ids"], d["agents"][0]["text"]) == (tl.TODAY, ["a1"], "visits")
    assert tl.must_see(d) == d["agents"]


def test_a_role_that_is_gone_is_no_standing_row() -> None:
    roster = "## Standing\n" + "".join(f"- r{i} | x | L1 | A | 상태: {s} | 판정 12-01\n" for i, s in enumerate(("계약", "은퇴(옛 이름)", "퇴출", "해체 (12-23)")))
    assert [r["role"] for r in tl.standing_roles(roster, lambda p: "", datetime(2037, 12, 1).date())] == ["r0"]
