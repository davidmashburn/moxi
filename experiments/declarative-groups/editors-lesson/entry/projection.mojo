from moxi.authoring import Action, Keyed, Pane, UI


def _route_entry[name: StringLiteral, S: ImplicitlyCopyable, C: ImplicitlyCopyable, Child: Pane & Deinitable](
    mut parent: S, mut context: C, key: Int, action: Action[Child, Child.Context],
):
    comptime index = reflect[S].field_index[name]()
    ref collection = rebind[Keyed[Child]](reflect[S].field_ref[index](parent))
    collection.route(rebind[Child.Context](context), key, action)


def keyed_entry[name: StringLiteral, Child: Pane & Deinitable, S: ImplicitlyCopyable, C: ImplicitlyCopyable](
    mut ui: UI[S, C], parent: S, context: C, *, key: Int,
):
    comptime index = reflect[S].field_index[name]()
    comptime assert reflect[S].field_types()[index] == Keyed[Child], "field and child type must match"
    comptime assert Child.Context == C, "child and parent must use the same context"
    ref collection = rebind[Keyed[Child]](reflect[S].field_ref[index](parent))
    for entry in collection.entries:
        if entry.key == key:
            ui.child(entry.value, rebind[Child.Context](context), _route_entry[name, S, C, Child], key=key)
            return
