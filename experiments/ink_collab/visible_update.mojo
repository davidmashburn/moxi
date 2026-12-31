"""Fail closed when exporting a complete, trusted two-wing ymo map."""

from ymo.any import _from_hex, _read_any, any_at, any_int
from ymo.binary import Reader, bytes_equal
from ymo.delete_set import DeleteSet, delete_sets_equal
from ymo.doc import decode_update
from ymo.lifecycle import new_client_id
from replica import Replica, _FILLS, _key, LEFT_WING, RIGHT_WING


comptime _DELETED = 1
comptime _ANY = 8


def _complete(replica: Replica) raises:
    ref store = replica._doc.store
    if (replica._doc.kind != "map" or store.root != _FILLS
            or store.pending or store.pending_deletes.clients):
        raise Error("Expected a complete Ink map")


@no_inline
def _source_deletes(source: Replica) raises -> DeleteSet:
    _complete(source)
    ref store = source._doc.store
    var expected = DeleteSet()
    var left = _key(LEFT_WING)
    var right = _key(RIGHT_WING)
    var integer = any_int(0).tag
    for i in range(len(store.client_ids)):
        var client = store.client_ids[i]
        var clock = 0
        var start = 0
        for item in store.blocks[i]:
            if (item.client != client or item.clock != clock or item.length <= 0
                    or item.parent != _FILLS or item.parent_client >= 0 or not item.has_parent_sub
                    or (item.parent_sub != left and item.parent_sub != right)):
                raise Error("Unexpected Ink key or clock")
            if item.kind == _ANY:
                # Undo retention can combine many old RGBs in one deleted block.
                var reader = Reader(_from_hex(item.payload))
                for _ in range(item.length):
                    var value = _read_any(reader)
                    if value.tag != integer or not 0 <= value.number <= 0xFFFFFF:
                        raise Error("Unexpected Ink value")
                if reader.remaining():
                    raise Error("Trailing Ink values")
            elif item.kind != _DELETED or not item.deleted:
                raise Error("Unexpected Ink content")
            # All clocks between successive winners must be deleted.
            if not item.deleted:
                if item.length != 1 or item.right_client >= 0:
                    raise Error("Unexpected live Ink history")
                if start < clock:
                    expected.add(client, start, clock - start)
                start = clock + 1
            clock += item.length
        if start < clock:
            expected.add(client, start, clock - start)
    return expected^


@no_inline
def _audit(source: Replica, wire: List[UInt8], expected: DeleteSet) raises:
    # Check the outgoing bytes themselves. A reader that runs GC can hide
    # retained payloads, even when all versions and colors appear correct.
    var update = decode_update(wire)
    var actual = DeleteSet()
    for span in update.deletes:
        actual.add(span.client, span.clock, span.length)
    if not delete_sets_equal(expected, actual):
        raise Error("Changed Ink delete set")
    var left = source.version(LEFT_WING)
    var right = source.version(RIGHT_WING)
    var live = 0
    var i = 0
    for client in source._doc.store._encode_clients():
        var clock = 0
        while i < len(update.blocks) and update.blocks[i].client == client:
            ref item = update.blocks[i]
            if item.clock != clock or item.length <= 0:
                raise Error("Incomplete Ink clocks")
            if not item.has_parent_sub or item.parent_client >= 0:
                raise Error("Unexpected Ink block")
            if ((item.origin_client >= 0 and item.origin_clock >= source._doc.state(item.origin_client))
                    or (item.right_origin_client >= 0 and
                        item.right_origin_clock >= source._doc.state(item.right_origin_client))):
                raise Error("Missing Ink predecessor")
            if item.origin_client < 0 and item.right_origin_client < 0:
                if (item.parent != _FILLS or (item.parent_sub != _key(LEFT_WING)
                        and item.parent_sub != _key(RIGHT_WING))):
                    raise Error("Unexpected Ink key")
            if item.kind != _DELETED:
                if item.kind != _ANY or item.length != 1:
                    raise Error("Unexpected Ink payload")
                var id = String(client, "/", clock)
                var wing = LEFT_WING if id == left else RIGHT_WING
                var value = any_at(item.payload, 0)
                if ((id != left and id != right) or value.tag != any_int(0).tag
                        or value.number != source.color(wing)):
                    raise Error("Unpublished Ink value")
                live += 1
            clock += item.length
            i += 1
        if clock != source._doc.state(client):
            raise Error("Wrong Ink state clock")
    if i != len(update.blocks) or live != source._doc.map_size():
        raise Error("Unexpected Ink entries")


@no_inline
def visible_update(source: Replica) raises -> List[UInt8]:
    var expected = _source_deletes(source)
    var writer = new_client_id()
    while writer <= 2 or writer == source._doc.store.client_id or source._doc.state(writer):
        writer = new_client_id()
    var scratch = Replica(writer)
    scratch.receive(source.update())
    _complete(scratch)
    if not bytes_equal(source.state_vector(), scratch.state_vector()):
        raise Error("Changed Ink clocks")
    for wing in [LEFT_WING, RIGHT_WING]:
        if source.version(wing) != scratch.version(wing) or source.color(wing) != scratch.color(wing):
            raise Error("Changed Ink winner")
    var wire = scratch.update()
    _audit(source, wire, expected)
    return wire^
