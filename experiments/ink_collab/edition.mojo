"""Publish one artist's committed colors into a separate, newly created room."""

from std.os.path import exists
from ymo.lifecycle import new_client_id
from live import private_path
from mailbox import Mailbox, create_room
from persistence import Persistence
from replica import LEFT_WING, RIGHT_WING, Replica


def _fresh_writer(source: Replica, avoid: Int = 0) raises -> Int:
    var writer = new_client_id()
    while (writer <= 2 or writer == avoid or writer == source._doc.store.client_id
           or source._doc.state(writer)):
        writer = new_client_id()
    return writer


def fresh_edition(source: Replica) raises -> Replica:
    """Copy only two committed RGBs. The seed is never a local undo step."""
    var writer = _fresh_writer(source)
    var seed = Replica(writer)
    for wing in [LEFT_WING, RIGHT_WING]:
        seed.paint(wing, source.color(wing))
    var edition = Replica(_fresh_writer(source, writer))
    edition.receive(seed.update())
    return edition^


@no_inline
def publish_edition(room: String, svg: String, member: Int, destination: String) raises:
    """Explicit publication only. Caller supplies the trusted fixture and a new path."""
    var old = Mailbox(room, svg, member, read_only=True)
    var local = Persistence(private_path(room, old), svg)
    var saved = local.restore(existing_only=True)
    if saved.connected or saved.b.replica.version(LEFT_WING) or saved.b.replica.version(RIGHT_WING):
        raise Error("Expected a single artist's private session")
    var edition = fresh_edition(saved.a.replica)
    local.check_current()
    # Exclusive mkdir refuses an existing room, including the source.
    create_room(destination, svg)
    var box = Mailbox(destination, svg, member)
    if (box._route.document == old._route.document and box._route.session == old._route.session):
        raise Error("Edition route collides with the original")
    for role in [1, 2]:
        var member_box = Mailbox(destination, svg, role, read_only=True)
        if (member_box.published or member_box._mine == old._mine
                or member_box._mine == old._other or exists(private_path(destination, member_box))):
            raise Error("Expected unused edition mailboxes and private paths")
    # Publish a single shared baseline. Opening the other window remains
    # offline until that artist deliberately chooses Receive or Share.
    box.publish(edition)
