"""Token validation must tolerate small clock steps (see BROKEN.md, intermittent 401s)."""

import time

from app import security


def _token_issued_seconds_ahead(monkeypatch, seconds: int) -> str:
    """Issue a token while the clock reads `seconds` ahead of real time.

    Decoding then happens on the real clock, which is the same as the clock having
    stepped backwards between login and the next request.
    """
    real_time = time.time
    with monkeypatch.context() as m:
        m.setattr(security.time, "time", lambda: real_time() + seconds)
        return security.create_token(42)


def test_fresh_token_survives_clock_stepping_back(monkeypatch):
    token = _token_issued_seconds_ahead(monkeypatch, 3)
    assert security.decode_token(token) == 42


def test_token_issued_far_in_the_future_is_still_rejected(monkeypatch):
    token = _token_issued_seconds_ahead(monkeypatch, 60)
    assert security.decode_token(token) is None
