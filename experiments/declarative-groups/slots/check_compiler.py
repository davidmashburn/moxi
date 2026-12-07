"""Check the slot boundary without generating source files."""
import ast

from compile_card import compile_card
from compile_view import from_call


def generate(source):
    return compile_card(from_call(ast.parse(source, mode="eval").body))


def main():
    defaults = generate("card()")
    assert "Card.save" in defaults and "ui.text_input" in defaults and "No draft" in defaults
    assert "No draft" not in generate('card(slot("empty"))')
    for source in (
        'card(slot("bad"))', 'card(slot("detail"), slot("detail"))',
        'card(slot("empty", editor("Draft")))',
        'card(slot("toolbar", button("Oops", action="missing")))',
    ):
        try:
            generate(source)
        except ValueError:
            continue
        raise AssertionError(source)
    print("PASS slot schema, defaults and overrides")


if __name__ == "__main__":
    main()
