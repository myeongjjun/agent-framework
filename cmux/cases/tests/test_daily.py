"""The daily record of work, waiting and parallel sessions (cases.daily)."""
from __future__ import annotations

import pytest

from cases import daily

DAY = "2037-11-23"
A = daily.bounds(DAY)[0]
H = 3600


def rec(sessions: list[dict], hums: list[float], end: float = A + 24 * H, decisions: list[dict] = (), **more: object) -> dict:
    return daily.record(DAY, end, sessions, more.get("standing", []), hums, list(decisions), 0, 0)


def s(*seg: list, first: float = A - H) -> dict:
    return {"title": "t", "seg": [list(x) for x in seg], "first": first}


def test_a_day_runs_from_five_to_five() -> None:
    assert daily.day_of(A + 23 * H) == DAY
    assert daily.day_of(A - 1) == "2037-11-22"


def test_sums_count_the_users_hours_and_night_work_apart() -> None:
    r = rec([s([A + 4 * H, A + 6 * H, "work"], [A + 6 * H, A + 9 * H, "user"]), s([A + 5 * H, A + 7 * H, "work"], [A + 7 * H, A + 20 * H, "open"], first=A + H)],
            [A + 5 * H, A + 9 * H])
    assert r["sum"] == {"work": 3 * H, "user": 3 * H, "agent": 0, "open": 2 * H}
    assert (r["off_hours_work"], r["wait_share"], r["share"]["open"]) == (H, .5, .25)
    assert r["parallel"] == {"mean": .75, "max": 2, "idle": 2 * H}
    assert (r["blocked"]["median"], r["blocked"]["max_at_once"], r["started"], r["open_max"]) == (3 * H, 1, 1, 2)
    assert r["hours"][10]["work"] == [2, 2]
    assert (r["active"], r["inflight"], r["use"]) == (2, 1.5, .5)  # 1.5 sessions tied up, half of that time at work
    assert r["load"] == {"work": .75, "user": .75, "agent": 0}
    assert r["clock"] == {"many": H, "one": H, "user": 2 * H, "agent": 0, "none": 0}  # adds up to the 4 hours
    assert (r["attention"], r["leverage"], r["solid"]) == (240, 45, True)


def test_attention_is_the_stretches_of_input_not_the_length_of_the_day() -> None:
    assert daily.attention([]) == 0
    assert daily.attention([A, A + 300, A + 600, A + 5 * H]) == 600 + 2 * 120


def test_the_standard_is_one_text_that_changes_with_any_part_of_it(monkeypatch: pytest.MonkeyPatch) -> None:
    now = daily.basis(900, 60, 300)
    assert now == "3/600/120/120/7200/900/60/300"  # a new value here means: every saved day is counted again
    monkeypatch.setattr(daily, "REACH", 300)
    assert daily.basis(900, 60, 300) != now


def test_a_pane_that_only_waits_is_not_work_in_flight() -> None:
    r = rec([s([A, A + 4 * H, "user"]), s([A, A + H, "work"], [A + H, A + 4 * H, "agent"])], [A, A + 4 * H])
    assert (r["active"], r["inflight"], r["use"], r["solid"]) == (1, 1, .25, False)


def test_a_closed_session_waits_for_nobody() -> None:
    seg = [[A, A + 10 * H, "user"]]
    assert daily.without_closed(seg, [(A, "a"), (A + 10 * H, "hum")], [A + H]) == [[A, A + H, "user"]]
    assert daily.without_closed(seg, [(A, "a"), (A + 2 * H, "hum")], [A + H]) == [[A, A + H, "user"], [A + 2 * H, A + 10 * H, "user"]]


def test_waiting_with_an_open_question_is_for_the_user_even_through_the_desk() -> None:
    seg = [[A, A + H, "work"], [A + H, A + 5 * H, "agent"]]
    assert daily.asked(seg, [(A, A + 3 * H)]) == [[A, A + H, "work"], [A + H, A + 3 * H, "user"], [A + 3 * H, A + 5 * H, "agent"]]


def test_a_day_without_the_user_is_all_zero_and_an_answer_is_timed() -> None:
    assert rec([s([A, A + H, "work"])], [])["parallel"] == {"mean": 0, "max": 0, "idle": 0}
    d = rec([], [A], decisions=[{"raised": A - H, "answered": A + H}, {"raised": A + H, "answered": 0}])["decisions"]
    assert d == {"asked": 1, "answered": 1, "median": 2 * H, "longest": 2 * H}


def day(n: int, leverage: float, inflight: float = 4, use: float = .2, **more: object) -> dict:
    return {"day": f"2037-11-{n:02}", "from": 0, "to": 8 * H, "leverage": leverage, "inflight": inflight, "use": use, "output": 5,
            "solid": True, "answers": True, **more}


def verdicts(rec: dict, past: list[dict]) -> list[str]:
    return [daily.compare(rec, past)[k]["verdict"] for k in ("leverage", "inflight", "use")]


def test_compare_judges_each_number_against_the_usual_one() -> None:
    past = [day(n, 1.5) for n in range(1, 6)]
    assert verdicts(day(9, 2, 6, .3), past) == ["good", "good", "good"]
    assert verdicts(day(9, 1, 2, .1), past) == ["bad", "bad", "bad"]
    assert verdicts(day(9, 1.6, 4.5, .22), past) == ["same", "same", "same"]
    assert daily.compare(day(9, 2), past[:2]) is None
    assert daily.compare(day(9, 9, solid=False), past) is None  # a day with little work is not judged
    assert daily.compare(day(9, 2), [*past, day(6, 40, solid=False)])["leverage"]["usual"] == 1.5  # nor does it set the usual
    line = daily.versus(day(9, 2, 6, .3), daily.compare(day(9, 2, 6, .3), past))
    assert line == "평소와 견주면: 레버리지 2.0배 (평소 1.5배, 좋아짐), 내 1시간에 끝낸 일 5.0개 (평소 5.0개, 비슷함), 벌여 놓은 일 6.0개 (평소 4.0개, 좋아짐), 그중 일하는 비율 30% (평소 20%, 좋아짐) · 잘된 날의 레버리지 1.5배"


def test_a_fall_in_use_is_no_verdict_when_the_old_days_read_high() -> None:
    old = [day(n, 1.5, answers=False) for n in range(1, 6)]
    assert verdicts(day(9, 1.5, use=.1), old)[2] == "unsure"
    assert verdicts(day(9, 1.5, use=.4), old)[2] == "good"
