"""crewbench · scoring guard (ONR-99 review R1 #3): an empty or misnamed hidden suite is a grading failure."""
import sys
import tempfile
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from run import GradingError, score  # noqa: E402

VISIBLE = "def test_ok():\n    assert True\n"


def make(tmp: Path, hidden: dict[str, str]) -> tuple[Path, Path]:
    repo, task = tmp / "repo", tmp / "task"
    (repo / "tests").mkdir(parents=True)
    (repo / "tests" / "test_visible.py").write_text(VISIBLE)
    (task / "hidden").mkdir(parents=True)
    for name, body in hidden.items():
        (task / "hidden" / name).write_text(body)
    return repo, task


@pytest.mark.parametrize("hidden", [{}, {"hidden_misnamed.py": VISIBLE}, {"test_other.py": VISIBLE}])
def test_empty_or_misnamed_hidden_suite_fails_grading(hidden):
    with tempfile.TemporaryDirectory(dir=Path(__file__).parent) as d:
        repo, task = make(Path(d), hidden)
        with pytest.raises(GradingError):
            score(repo, task, Path(d), "x")


def test_hidden_suite_counts_only_hidden_tests():
    with tempfile.TemporaryDirectory(dir=Path(__file__).parent) as d:
        repo, task = make(Path(d), {"test_hidden_a.py": "def test_h1():\n    assert True\n\ndef test_h2():\n    assert False\n"})
        s = score(repo, task, Path(d), "x")
        assert (s["hidden"]["passed"], s["hidden"]["total"]) == (1, 2)
        assert (s["visible"]["passed"], s["visible"]["total"]) == (1, 1)
