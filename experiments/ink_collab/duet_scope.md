# How long does a Duet review identify a gesture?

Run `experiments/ink_collab/duet_scope.sh` with Mojo and the sibling ymo
checkout. The trial holds a synthetic Accept event outside Duet. Today's
synchronous host has no delayed helper or cross-opening event queue.

Two fresh drawings each allocate writer 11, clock 0 and the same ticket.
The first reflection starts at x=377. The replacement starts at x=309.
Both allocated ticket 3. Delivering the old event to the replacement
approved 309. Checking the opening ID rejected it before the host issued
an approval.

Disabling Apply clears an existing preview. Read and Propose can still
create another while Apply is disabled. Enabling Apply leaves that ticket
intact. A delayed gesture from that interval passed the opening and ticket
checks alone. A host policy revision rejected it.
A fresh review survives an unrelated peer edit and commits once on retry.

For delayed work, keep opening, artist, source ID, request identity and
relevant permission revision in host state. Recheck before exposing the
result and again on Accept. This trial exercises only the latter boundary.
