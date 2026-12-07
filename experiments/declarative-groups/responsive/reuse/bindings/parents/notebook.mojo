from moxi.authoring import Screen, UI
from workspace import DraftKey
from review_surface import declare_notebook


struct Notebook(Screen):
    var pages: List[String]
    var opened: DraftKey

    def __init__(out self):
        self.pages = ["Notebook Atlas.", "Notebook Beacon."]
        self.opened = DraftKey.BEACON

    def __init__(out self, *, copy: Self):
        self.pages = copy.pages.copy()
        self.opened = copy.opened

    def note(self, key: DraftKey) -> String:
        return self.pages[key.value]

    def save(mut self, var key: DraftKey, value: String):
        self.pages[key.value] = value

    def render(self, mut ui: UI[Self]):
        declare_notebook(ui, self)


comptime PAGE = "notebook-page"


def page_caption(role: String, key: DraftKey) -> String:
    return "Atlas page" if key == DraftKey.ATLAS else "Beacon page"
