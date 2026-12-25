"""House rules of Veylan's agents repo that this library keeps, checked on the source."""

import ast
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "src" / "oneroof_graphs"
DIRECT_MODEL_BUILDERS = {
    "init_chat_model",
    "ChatOpenAI",
    "ChatAnthropic",
    "ChatGoogleGenerativeAI",
    "ChatGroq",
}


def _modules() -> list[Path]:
    return sorted(SRC.rglob("*.py"))


def _names(tree: ast.AST) -> set[str]:
    found: set[str] = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Name):
            found.add(node.id)
        elif isinstance(node, ast.Attribute):
            found.add(node.attr)
        elif isinstance(node, ast.alias):
            found.add(node.name.rsplit(".", 1)[-1])
    return found


def test_no_graph_builds_a_chat_model_directly() -> None:
    """Model calls go through one seam (Veylan: ``model_gateway.build_chat_model``), never a client per node."""
    for path in _modules():
        hits = _names(ast.parse(path.read_text())) & DIRECT_MODEL_BUILDERS
        assert not hits, f"{path.relative_to(SRC)} builds a chat model directly: {sorted(hits)}"


def test_imports_are_absolute() -> None:
    for path in _modules():
        for node in ast.walk(ast.parse(path.read_text())):
            if isinstance(node, ast.ImportFrom):
                assert node.level == 0, (
                    f"{path.relative_to(SRC)}:{node.lineno} uses a relative import"
                )


def test_the_library_never_imports_one_roof_app_code() -> None:
    for path in _modules():
        for node in ast.walk(ast.parse(path.read_text())):
            if isinstance(node, ast.ImportFrom) and node.module:
                assert not node.module.startswith("oneroof_orch"), path.relative_to(SRC)
            if isinstance(node, ast.Import):
                assert all(not a.name.startswith("oneroof_orch") for a in node.names), path


def test_tracing_is_never_switched_off_in_the_library() -> None:
    for path in _modules():
        text = path.read_text()
        assert "set_tracing_disabled" not in text, path.relative_to(SRC)
        assert "LANGCHAIN_TRACING_V2" not in text, path.relative_to(SRC)
        assert "LANGSMITH_TRACING" not in text, path.relative_to(SRC)
