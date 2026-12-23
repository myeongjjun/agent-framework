"""The daily record of work, waiting and parallel sessions (cases.daily)."""
from __future__ import annotations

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
    assert daily.headline(r) == "오늘 일한 시간 3시간 0분, 사용자를 기다린 시간 3시간 0분(일하거나 기다린 시간의 50%), 평균 동시 작업 0.8"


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


def day(n: int, share: float, par: float, answer: int = 600, answers: bool = True) -> dict:
    return {"day": f"2037-11-{n:02}", "from": 0, "to": 8 * H, "wait_share": share, "parallel": {"mean": par},
            "blocked": {"median": answer}, "answers": answers}


def verdicts(rec: dict, past: list[dict]) -> list[str]:
    return [daily.compare(rec, past)[k]["verdict"] for k in ("wait_share", "parallel", "answer")]


def test_compare_judges_each_number_against_the_usual_one() -> None:
    past = [day(n, .5, 1) for n in range(1, 6)]
    assert verdicts(day(9, .3, 2, 60), past) == ["good", "good", "good"]
    assert verdicts(day(9, .7, .5, 1800), past) == ["bad", "bad", "bad"]
    assert verdicts(day(9, .51, 1.1, 700), past) == ["same", "same", "same"]
    assert daily.compare(day(9, .5, 1), past[:2]) is None
    assert daily.versus(day(9, .3, 2, 60), daily.compare(day(9, .3, 2, 60), past)) == (
        "평소와 견주면: 사용자를 기다린 비율 30% (평소 50%, 좋아짐), 평균 동시 작업 2.0 (평소 1.0, 좋아짐), 답까지 1분 (평소 10분, 좋아짐)")


def test_a_rise_in_waiting_is_no_verdict_when_the_old_days_read_low() -> None:
    old = [day(n, .3, 1, answers=False) for n in range(1, 6)]
    assert verdicts(day(9, .7, 1), old)[0] == "unsure"
    assert verdicts(day(9, .2, 1), old)[0] == "good"
