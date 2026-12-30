"""Journal capacity presentation only; makes no persistence/free-device claim."""
import recovery as log

comptime KIB = 1024
comptime MIB = KIB*KIB
# Matches MoxiWorkingDrawingLimit; out-of-contract/sentinel values are unknown.
comptime JOURNAL_LIMIT = 128*MIB

def journal_label(remaining: Int, status: Int) -> String:
    if status == log.WAITING:
        return "Journal loading…"
    if status == log.READ_ONLY:
        return "Journal read-only"
    if status != log.READY and status != log.SAVING:
        return "Journal unavailable"
    if remaining < 0 or remaining > JOURNAL_LIMIT:
        return "Journal space unknown"
    if remaining == 0:
        return "Journal full"
    if remaining < KIB:
        return "Journal <1 KiB left"
    if remaining < MIB:
        return String("Journal ", remaining//KIB, " KiB left")
    var tenths = remaining*10//MIB
    if tenths % 10 == 0:
        return String("Journal ", tenths//10, " MiB left")
    return String("Journal ", tenths//10, ".", tenths%10, " MiB left")

@fieldwise_init
struct FileLayout(ImplicitlyCopyable):
    var top: Float32
    var row: Float32
    var gap: Float32
    var height: Float32

def file_layout(paper_top: Float32, bottom: Float32) -> FileLayout:
    var lower = bottom+52
    var upper = paper_top+8
    var gap = Float32(8)
    var row = min(Float32(44), max(Float32(1), (lower-upper-16-4*gap)/5))
    var height = 16+5*row+4*gap
    return FileLayout(max(upper, lower-height), row, gap, height)
