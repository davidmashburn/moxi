# Choosing a declarative UI form in Moxi

**Start a screen with direct Mojo calls.** Declare the controls in display order in `render`, use ordinary control flow for optional or repeated children, and extract a function when the same group appears twice. The grouped draft screen keeps the visibility predicate, entry key and child declaration together. A keyed scope gives the pinned and details presentations distinct identities. [Block version](blocks/surface.mojo)

**Use a typed value when a subtree needs to travel.** A toolbar or card that accepts caller-supplied content can store a typed subtree, pass it to a child, or emit it in two places. Keep runtime-length rows in a renderer that iterates the model. A helper function is enough when the only requirement is to emit the same controls again. [Typed group](calls/surface.mojo) · [Card with slots](slots/README.md)

**Use call-shaped data when a recipe needs to be saved, exchanged or reloaded.** Give the recipe a fixed vocabulary and bind its command names to typed Mojo actions. The group experiment compiles both call notation and XML to the same Mojo. Choose tags when an existing producer speaks XML. Supporting HTML layout or Marko templates would require additional semantics beyond these experiments. The live toolbar shows a smaller vocabulary that can actually reload. [Group recipes](README.md) · [Reloadable toolbar](live-toolbar/README.md)

## A draft that moves while an edit is queued

Suppose First is pinned below a list containing First and Second. Typing in the pin queues input for that particular editor. Reverse the rows before delivery. First now occupies row two. Its collection key travels with its value, and its pinned presentation still has the same parent scope and key. Deliver the edit to First. Both copies show the new text and Second keeps its original value.

Now repin to Second before the next queued edit arrives. The pin occupies the same place on screen, but it represents a different draft. Retire First’s pinned editor and reject its pending input. First’s row can stay mounted and keep displaying First. Apply the same rule to document switching. Moving a still-mounted editor across a visual layout can preserve selection and composition when its declaration path stays stable. Opening another document at that location starts a fresh input lifetime. [Queued-edit checks](editors-lesson/lesson_check.mojo) · [Responsive document editor](responsive/README.md)

Keep the single-entry projection experimental. A host-supplied owner closes the wrong-group mistake at the pin call. The tested implementation adds model copies during ordinary renders, and replacing a filtered list’s route introduces repeated scans. [Ownership trial](editors-lesson/owner/README.md)
