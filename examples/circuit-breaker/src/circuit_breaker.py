#!/usr/bin/env python3
"""Reference Circuit Breaker implementation & deterministic trace simulator.

Zero external dependencies (Python stdlib only). Used by the Axiom
`examples/circuit-breaker/` meta-harness showcase to demonstrate unit checks,
250-seed simulation, property testing, fault-injection campaigns, trace fact
extraction, and Spec-0006 `run-task --adapter process` supervision.
"""

from __future__ import annotations

import argparse
import random
import sys
from dataclasses import dataclass, field
from typing import List, Tuple


@dataclass
class CircuitBreaker:
    failure_threshold: int = 3
    cooldown_ms: int = 5000
    max_half_open_probes: int = 1
    buggy_half_open: bool = False

    state: str = "CLOSED"
    consecutive_failures: int = 0
    opened_at_ms: int = -1
    in_flight_probes: int = 0
    max_observed_probes: int = 0
    cooldown_transitions: List[int] = field(default_factory=list)

    def acquire_permission(self, now_ms: int) -> Tuple[bool, str]:
        if self.state == "CLOSED":
            return True, "closed"

        if self.state == "OPEN":
            elapsed = now_ms - self.opened_at_ms
            if elapsed >= self.cooldown_ms:
                self.state = "HALF_OPEN"
                self.in_flight_probes = 0
                self.cooldown_transitions.append(elapsed)
            else:
                return False, "open"

        # HALF_OPEN
        if not self.buggy_half_open and self.in_flight_probes >= self.max_half_open_probes:
            return False, "half-open-busy"

        self.in_flight_probes += 1
        if self.in_flight_probes > self.max_observed_probes:
            self.max_observed_probes = self.in_flight_probes
        return True, "half-open-probe"

    def record_outcome(self, outcome_ok: bool, now_ms: int) -> str:
        if self.state == "CLOSED":
            if outcome_ok:
                self.consecutive_failures = 0
            else:
                self.consecutive_failures += 1
                if self.consecutive_failures >= self.failure_threshold:
                    self.state = "OPEN"
                    self.opened_at_ms = now_ms
            return self.state

        if self.state == "HALF_OPEN":
            self.in_flight_probes = max(0, self.in_flight_probes - 1)
            if outcome_ok:
                self.state = "CLOSED"
                self.consecutive_failures = 0
            elif not self.buggy_half_open:
                self.state = "OPEN"
                self.opened_at_ms = now_ms
            return self.state

        return self.state


def run_trace_scenario(buggy: bool = False) -> List[str]:
    """Runs a concrete scenario and returns EDN predicate tuples for Axiom."""
    cb = CircuitBreaker(failure_threshold=3, cooldown_ms=5000, max_half_open_probes=1, buggy_half_open=buggy)
    now = 1000
    facts: List[str] = []

    # 1. Trip CLOSED -> OPEN after 3 consecutive failures
    for _ in range(3):
        allowed, _ = cb.acquire_permission(now)
        assert allowed
        cb.record_outcome(False, now)
        now += 100
    assert cb.state == "OPEN"

    # 2. Call during OPEN cooldown must be rejected
    allowed_open, _ = cb.acquire_permission(now)
    open_outcome = ":forwarded" if allowed_open else ":rejected"
    cid = "c-open-1"
    facts.append(f'[:call-id "{cid}"]')
    facts.append(f'[:call-event "{cid}" :open {open_outcome}]')

    # 3. Advance past cooldown_ms (opened at 1200 -> probe at 6400, elapsed 5200)
    probe_time = 6400
    tx_id = "tx-1"
    win_id = "win-2" if buggy else "win-1"
    ptx_id = "ptx-2" if buggy else "ptx-1"
    concurrent = [cb.acquire_permission(probe_time) for _ in range(3)]
    admitted_count = sum(1 for ok, _ in concurrent if ok)
    elapsed = cb.cooldown_transitions[-1]
    facts.append(f'[:cooldown-tx "{tx_id}"]')
    facts.append(f'[:cooldown-transition "{tx_id}" {elapsed}]')
    facts.append(f'[:probe-window "{win_id}"]')
    facts.append(f'[:half-open-window "{win_id}" {admitted_count}]')

    # 4. Fail one in-flight probe and capture resulting state
    after_state = cb.record_outcome(False, probe_time + 10)
    to_kw = ":open" if after_state == "OPEN" else (":half-open" if after_state == "HALF_OPEN" else ":closed")
    facts.append(f'[:probe-tx "{ptx_id}"]')
    facts.append(f'[:probe-outcome "{ptx_id}" :failure {to_kw}]')
    facts.append(f'[:cb/state-trace "cycle-1" "{cid}" "{tx_id}" "{win_id}" "{ptx_id}"]')
    return facts


def run_unit_tests() -> None:
    cb = CircuitBreaker(failure_threshold=2, cooldown_ms=5000, max_half_open_probes=1)
    assert cb.acquire_permission(100) == (True, "closed")
    assert cb.record_outcome(False, 100) == "CLOSED"
    assert cb.acquire_permission(200) == (True, "closed")
    assert cb.record_outcome(False, 200) == "OPEN"
    assert cb.acquire_permission(5199) == (False, "open")
    assert cb.acquire_permission(5200) == (True, "half-open-probe")
    assert cb.acquire_permission(5201) == (False, "half-open-busy")
    assert cb.record_outcome(True, 5250) == "CLOSED"
    assert cb.acquire_permission(5251) == (True, "closed")

    # Buggy mode demonstrates both failure modes caught by Axiom invariants
    buggy_facts = run_trace_scenario(buggy=True)
    assert '[:half-open-window "win-2" 3]' in buggy_facts
    assert '[:probe-outcome "ptx-2" :failure :half-open]' in buggy_facts
    verified_facts = run_trace_scenario(buggy=False)
    assert '[:half-open-window "win-1" 1]' in verified_facts
    assert '[:probe-outcome "ptx-1" :failure :open]' in verified_facts


def run_simulation(seeds: int = 250) -> None:
    for seed in range(seeds):
        rng = random.Random(seed)
        cooldown = 3000 + (seed % 5) * 500
        max_probes = 1 + (seed % 2)
        cb = CircuitBreaker(failure_threshold=3, cooldown_ms=cooldown, max_half_open_probes=max_probes)
        now = 0
        for _ in range(120):
            now += rng.randint(10, 1500)
            pre_state = cb.state
            in_cooldown = pre_state == "OPEN" and (now - cb.opened_at_ms) < cooldown
            allowed, reason = cb.acquire_permission(now)
            if in_cooldown:
                assert not allowed and reason == "open"
            assert cb.in_flight_probes <= max_probes
            if allowed:
                outcome_ok = rng.random() > 0.45
                prev_state = cb.state
                next_state = cb.record_outcome(outcome_ok, now + 5)
                if prev_state == "HALF_OPEN" and not outcome_ok:
                    assert next_state == "OPEN"
        assert all(e >= cooldown for e in cb.cooldown_transitions)
        assert cb.max_observed_probes <= max_probes


def run_property_monotonic(seeds: int = 120) -> None:
    for seed in range(seeds):
        rng = random.Random(10_000 + seed)
        threshold = rng.randint(1, 5)
        cooldown = rng.randint(500, 8000)
        cb = CircuitBreaker(failure_threshold=threshold, cooldown_ms=cooldown, max_half_open_probes=1)
        t = 1000
        for _ in range(threshold):
            ok, _ = cb.acquire_permission(t)
            assert ok
            cb.record_outcome(False, t)
            t += 1
        assert cb.state == "OPEN"
        opened_at = cb.opened_at_ms
        # Strictly before cooldown elapses, every call rejects cleanly
        for dt in [0, 1, cooldown // 2, cooldown - 1]:
            assert cb.acquire_permission(opened_at + dt) == (False, "open")
        # Exactly at cooldown boundary, single probe enters HALF_OPEN
        assert cb.acquire_permission(opened_at + cooldown) == (True, "half-open-probe")
        assert cb.acquire_permission(opened_at + cooldown) == (False, "half-open-busy")


def run_fault_campaign() -> None:
    # Fault 0: :timeout-burst -> stays open under burst timeouts, closes once downstream recovers
    cb_burst = CircuitBreaker(failure_threshold=3, cooldown_ms=2000, max_half_open_probes=1)
    for t in (0, 10, 20):
        assert cb_burst.acquire_permission(t)[0]
        cb_burst.record_outcome(False, t)
    assert cb_burst.state == "OPEN"
    for t in range(30, 2000, 100):
        assert cb_burst.acquire_permission(t) == (False, "open")
    assert cb_burst.acquire_permission(2020) == (True, "half-open-probe")
    assert cb_burst.record_outcome(False, 2025) == "OPEN"
    assert cb_burst.acquire_permission(4025) == (True, "half-open-probe")
    assert cb_burst.record_outcome(True, 4030) == "CLOSED"

    # Fault 1: :intermittent-503 -> bounded probe concurrency under alternating failures
    cb_503 = CircuitBreaker(failure_threshold=2, cooldown_ms=1000, max_half_open_probes=1)
    for cycle in range(5):
        base = cycle * 3000
        for step in range(2):
            assert cb_503.acquire_permission(base + step)[0]
            cb_503.record_outcome(False, base + step)
        assert cb_503.state == "OPEN"
        ok1, _ = cb_503.acquire_permission(base + 1500)
        ok2, _ = cb_503.acquire_permission(base + 1501)
        assert ok1 and not ok2
        assert cb_503.record_outcome(True, base + 1550) == "CLOSED"


def main(argv: List[str]) -> int:
    parser = argparse.ArgumentParser(description="Circuit breaker reference & Axiom trace simulator")
    parser.add_argument("--self-test", action="store_true", help="Run unit, simulation, property, and fault checks")
    parser.add_argument("--emit-facts", choices=["verified", "buggy"], help="Print EDN :facts vector for mode")
    args = parser.parse_args(argv)

    if args.self_test:
        run_unit_tests()
        run_simulation(250)
        run_property_monotonic(120)
        run_fault_campaign()
        print("circuit-breaker self-test OK (unit, sim=250 seeds, prop=120 seeds, fault-matrix=2 campaigns)")
        return 0

    if args.emit_facts:
        facts = run_trace_scenario(buggy=(args.emit_facts == "buggy"))
        print("[" + "\n ".join(facts) + "]")
        return 0

    parser.print_help()
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
