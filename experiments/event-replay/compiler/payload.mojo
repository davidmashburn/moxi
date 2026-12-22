union EventPayload:
    case resize(Float32, Float32)
    case completion(Int, Int, String, Int, Int, Int)


def print_payload(target: Int, action_id: Int, payload: EventPayload):
    match payload:
        case .resize(width, height):
            print("resize", target, action_id, width, height)
        # BEGIN COMPLETION ARM
        case .completion(task_id, status, value, request_key, generation, scope):
            print(
                "completion", target, action_id, task_id, status, value, request_key,
                generation, scope,
            )
        # END COMPLETION ARM


def main():
    print_payload(11, -1, EventPayload.resize(640.5, 480.25))
    print_payload(12, 21, EventPayload.completion(31, 2, "ready", 41, 4, 51))
