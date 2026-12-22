enum EventSource:
    case window
    case scheduler


def print_source(source: EventSource):
    match source:
        case .window:
            print("window")
        case .scheduler:
            print("scheduler")


def main():
    print_source(EventSource.window)
    print_source(EventSource.scheduler)
