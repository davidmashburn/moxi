"""Exercise Ink authorization independently of the document and renderer."""

from moxi import CALLER_AGENT, CALLER_UI, CAPABILITY_REQUIRES_APPROVAL, test_check
from policy import ACCEPT, PAINT, PROPOSE, RELEASE, UNDO, Policy


def _reject_invalid(mut policy: Policy, target: Int, rgb: Int) raises:
    var attempts = policy._bus.total_invocations
    test_check(not policy.allow_paint(target, rgb, False))
    test_check(not policy.allow_paint(target, rgb, True))
    test_check(not policy.allow_proposal(target, rgb))
    test_check(not policy.allow_accept(target, rgb, True))
    test_check(policy._bus.total_invocations == attempts)


def main() raises:
    var policy = Policy()
    _reject_invalid(policy, -1, 0)
    _reject_invalid(policy, 2, 0)
    _reject_invalid(policy, 0, -1)
    _reject_invalid(policy, 1, 0x1000000)

    var sequence = policy._bus.total_invocations
    test_check(not policy.allow_release(-1, False, True))
    test_check(not policy.allow_release(2, True, True))
    test_check(policy._bus.total_invocations == sequence)
    test_check(not policy.allow_release(0, False, False))
    test_check(policy._bus.last_result.status == CAPABILITY_REQUIRES_APPROVAL)
    test_check(policy.allow_release(0, False, True))
    var released = policy._bus.last_invocation
    test_check(released.capability_name == RELEASE and released.caller == CALLER_AGENT)
    test_check(released.arguments == '{"wings":[0]}')
    test_check(released.approval_token != "" and not policy._bus.approval_matches(released))
    test_check(not policy.allow_accept(0, 0, False))
    test_check(not policy.allow_release(0, False, False))
    test_check(policy.allow_release(1, True, True))
    test_check(policy._bus.last_invocation.arguments == '{"wings":[1,0]}')
    test_check(policy._bus.last_invocation.request_id != released.request_id)

    test_check(policy.allow_paint(0, 0, False))
    test_check(policy._bus.last_invocation.caller == CALLER_UI)
    test_check(policy._bus.last_invocation.capability_name == PAINT)
    test_check(not policy.allow_paint(0, 0, True))
    test_check(policy._bus.last_invocation.caller == CALLER_AGENT)
    test_check(policy._bus.last_result.status == CAPABILITY_REQUIRES_APPROVAL)

    test_check(policy.allow_proposal(1, 0xFFFFFF))
    test_check(policy._bus.last_invocation.capability_name == PROPOSE)
    test_check(policy._bus.last_invocation.caller == CALLER_AGENT)
    test_check(policy._bus.last_invocation.arguments == '{"target":1,"rgb":16777215}')
    test_check(not policy.allow_accept(1, 0xFFFFFF, False))
    test_check(policy._bus.last_result.status == CAPABILITY_REQUIRES_APPROVAL)
    test_check(policy.allow_accept(1, 0xFFFFFF, True))
    var accepted = policy._bus.last_invocation
    test_check(accepted.capability_name == ACCEPT)
    test_check(accepted.approval_token != "")
    test_check(not policy._bus.approval_matches(accepted))
    test_check(not policy.allow_accept(1, 0xFFFFFF, False))
    test_check(accepted.request_id != policy._bus.last_invocation.request_id)
    test_check(not policy.allow_paint(1, 0xFFFFFF, True))

    test_check(policy.allow_undo())
    test_check(policy._bus.last_invocation.capability_name == UNDO)
    test_check(policy._bus.last_invocation.caller == CALLER_UI)
    test_check(policy._bus.set_enabled(ACCEPT, False))
    test_check(not policy.allow_accept(0, 0, True))
    test_check(not policy._bus.approval_matches(policy._bus.last_invocation))
    test_check(policy._bus.set_enabled(ACCEPT, True))
    test_check(not policy.allow_accept(0, 0, False))
    test_check(policy.allow_accept(0, 0, True))
    print("Ink policy tests passed")
