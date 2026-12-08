from moxi.authoring import Action, Keyed, Pane, UI


def _route_entry[name: StringLiteral, S: ImplicitlyCopyable & Deinitable, C: ImplicitlyCopyable & Deinitable, Child: Pane & Deinitable](
    mut parent: S, mut context: C, key: Int, action: Action[Child, Child.Context],
):
    comptime index = reflect[S].field_index[name]()
    ref collection = rebind[Keyed[Child]](reflect[S].field_ref[index](parent))
    collection.route(rebind[Child.Context](context), key, action)


def keyed_entry[name: StringLiteral, Child: Pane & Deinitable, S: ImplicitlyCopyable & Deinitable, C: ImplicitlyCopyable & Deinitable](
    mut ui: UI[S, C], *, key: Int,
):
    comptime index = reflect[S].field_index[name]()
    comptime assert reflect[S].field_types()[index] == Keyed[Child], "field and child type must match"
    comptime assert Child.Context == C, "child and parent must use the same context"
    ref collection = rebind[Keyed[Child]](reflect[S].field_ref[index](ui._owner))
    for entry in collection.entries:
        if entry.key == key:
            var child = entry.value
            var context = rebind[Child.Context](ui._context)
            ui.child(child, context, _route_entry[name, S, C, Child], key=key)
            return
