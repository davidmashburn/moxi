# Passing an editable document to a reusable editor

## Trial plan

Mount the same editor from the review queue and from a second parent whose Atlas and Beacon notes live in different storage. Keep the editor independent of either screen. Try passing a plain `DraftKey` and passing a document reference typed to its parent. Keep the storage adapters and mounted editor equivalent so that a difference in routing cannot win the comparison by itself.

Exercise delayed edits, switching documents, same-document repinning and the native queue resize. Forward a document choice made for the other parent and a wrong choice from the correct parent. Record which errors compile, which show up in the model and what each parent has to declare. Use the result to decide where a binding earns its type. Human participation stays pending.
