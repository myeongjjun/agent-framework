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
    assert tl.usage(str(f)) == "2037-11-23  열기 1 · 에이전트가 열어 줌 1 · 다시 봄 1 · pane 으로 감 2 · 저절로 뜸 0, 그중 눌러 감 0"


def test_a_raise_counts_as_used_only_by_a_jump_from_its_own_row_within_the_hour() -> None:
    rows = [{"at": NOON, "what": "raise", "ids": ["a1"]}, {"at": NOON + 5, "what": "go", "ids": ["a2"]},
            {"at": NOON + 10, "what": "raise", "ids": ["a3", "a4"]}, {"at": NOON + 60, "what": "go", "ids": ["a4"]},
            {"at": NOON + 9000, "what": "go", "ids": ["a1"]}]
    assert tl.raises(rows) == {"2037-11-23": [2, 1]}
