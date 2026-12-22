"""User-initiated file export for portable iOS hosts and test presenters."""

from std.ffi import external_call

comptime FILE_EXPORT_IDLE = 0
comptime FILE_EXPORT_PENDING = 1
comptime FILE_EXPORT_SAVED = 2
comptime FILE_EXPORT_CANCELLED = 3
comptime FILE_EXPORT_FAILED = 4


def offer_hosted_file_export(
    filename: String, content_type: String, contents: String
) -> Bool:
    """Queue UTF-8 bytes for a host-mediated save. False when the host is busy."""
    var native_name = filename
    var native_type = content_type
    var native_body = contents
    var queued = external_call["moxi_host_offer_file_export", Int32](
        native_name.as_c_string_span().ptr(),
        native_type.as_c_string_span().ptr(),
        native_body.as_c_string_span().ptr(),
        Int32(native_body.byte_length()),
    )
    return queued == 0


def hosted_file_export_status() -> Int32:
    return external_call["moxi_host_file_export_status", Int32]()


def acknowledge_hosted_file_export():
    external_call["moxi_host_ack_file_export", NoneType]()