"""Source edits and malformed inputs for the group recipe."""
import ast
from pathlib import Path
from compile_view import compile_view, from_call, parse


def compile_call(source):
    return compile_view(from_call(ast.parse(source, mode="eval").body))


def main():
    here = Path(__file__).parent
    calls = parse(here / "group.calls")
    assert calls == parse(here / "group.xml")
    renamed = (here / "group.calls").read_text().replace('"Revert group"', '"Restore drafts"')
    generated = compile_call(renamed)
    assert generated.count('Button("Restore drafts",') == 1
    assert generated.split("var view = ")[1].count("fragment_0") == 2
    for expr in (
        'button("Bad", action="unknown")',
        'label(bind=model.name)',
        'use("missing")',
        'section("one", key="two")',
        'when("expanded")',
        'drafts(include="unregistered")',
    ):
        try:
            compile_call(f'document(section("root", {expr}))')
        except ValueError:
            continue
        raise AssertionError(f"accepted invalid expression {expr}")
    print("PASS equivalent sources, edit-once fragment reuse and six rejected recipes")


if __name__ == "__main__":
    main()
