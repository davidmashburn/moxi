# Binding a review editor to one document

## Trial plan

Start with a keyed `ui.child` on the existing Atlas and Beacon review queue. Keep the presentation key separate so two editors can show Atlas at once. Queue an edit to the pinned Atlas field, advance to Beacon and deliver it. Verify both documents, then remove and recreate the same Atlas pin and try delivering its old input.

Try supplying the correct read and a conflicting child routing key. If it compiles, compare a screen-local one-key function with a typed one-key binding. Count the independent document choices at each authoring site. Attempt the same mistake on each surface, check what happens when the one supplied key itself is wrong, and run the working variants through the existing native queue check.
