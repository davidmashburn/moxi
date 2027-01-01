// Duet saves one editable page. The test host substitutes only the destination.
#ifdef INK_REPLAY
#import "tests/duet_probe.m"
#else
#import "../../../native/macos_window.m"
#endif

int32_t duet_save(int32_t artist, const void *bytes, int64_t count) {
    @autoreleasepool {
        if ((artist != 0 && artist != 1) || !bytes || count <= 0) return -1;
        NSString *side = artist == 0 ? @"A" : @"B";
        NSURL *destination;
#ifdef INK_REPLAY
        const char *path = getenv("MOXI_LIFECYCLE_CAPTURE_DIR");
        if (!path || !*path) return -1;
        static unsigned index;
        NSString *name = [NSString stringWithFormat:@"save-%u-%@.ink.svg", index++, side];
        destination = [[NSURL fileURLWithPath:[NSString stringWithUTF8String:path]
                                  isDirectory:YES] URLByAppendingPathComponent:name];
#else
        NSSavePanel *panel = [NSSavePanel savePanel];
        panel.nameFieldStringValue = [NSString stringWithFormat:@"Artist %@.ink.svg", side];
        panel.message = @"Save committed strokes. Private previews and Undo history stay here.";
        if ([panel runModal] != NSModalResponseOK) return 0;
        destination = panel.URL;
#endif
        if (!destination.isFileURL) return -1;
        NSData *data = [NSData dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)count
                                      freeWhenDone:NO];
        return [data writeToURL:destination options:NSDataWritingAtomic error:nil] ? 1 : -1;
    }
}
