#!/usr/bin/env python3
"""Run one single-threaded computation under the shared seven-slot worktree lock."""

import contextlib
import fcntl
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[4]
OUT = ROOT / "results/link-search/bisect_extreme"
SLOTS = OUT / "slots"


@contextlib.contextmanager
def acquire_slot(deadline=None):
    SLOTS.mkdir(parents=True, exist_ok=True)
    while True:
        if deadline is not None and time.time() >= deadline:
            raise TimeoutError("Computation deadline reached while waiting for a slot")
        for number in range(7):
            lock = (SLOTS / f"{number}.lock").open("a")
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                lock.close()
                continue
            with lock:
                yield lock.fileno()
            return
        time.sleep(0.2)


def run(command, *, deadline=None, check=False, **kwargs):
    with acquire_slot(deadline) as descriptor:
        provided_env = kwargs.pop("env", None)
        env = {**(os.environ if provided_env is None else provided_env), "OMP_NUM_THREADS": "1",
               "OPENBLAS_NUM_THREADS": "1", "MKL_NUM_THREADS": "1"}
        args = ["nice", "-n", "10", *command]
        if deadline is None:
            return subprocess.run(args, env=env, pass_fds=(descriptor,), check=check, **kwargs)
        with subprocess.Popen(args, env=env, pass_fds=(descriptor,),
                              start_new_session=True, **kwargs) as child:
            try:
                code = child.wait(timeout=max(0., deadline - time.time()))
            except subprocess.TimeoutExpired as exc:
                # Own session, so terminating the group also stops any tool
                # children holding this slot.
                with contextlib.suppress(ProcessLookupError):
                    os.killpg(child.pid, signal.SIGTERM)
                try:
                    child.wait(timeout=5.)
                except subprocess.TimeoutExpired:
                    with contextlib.suppress(ProcessLookupError):
                        os.killpg(child.pid, signal.SIGKILL)
                    child.wait()
                raise TimeoutError(f"Computation deadline reached for {command[0]}") from exc
        result = subprocess.CompletedProcess(args, code)
        if check:
            result.check_returncode()
        return result


if __name__ == "__main__":
    sys.exit(run(sys.argv[1:]).returncode)
