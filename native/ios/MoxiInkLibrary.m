#import "MoxiInkLibrary.h"

#include <errno.h>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

NSErrorDomain const MoxiInkLibraryErrorDomain = @"org.moxi.ink.library";
NSString *const MoxiInkLibraryLegacyIdentifier = @"legacy";
static NSString *const drawingsName = @"Drawings";
static NSString *const journalName = @"Drawing.journal";
static NSString *const metadataName = @"Document.plist";
static NSString *const selectionName = @"Selection.plist";
static const NSUInteger metadataLimit = 4096;
static const uint32_t maximumRecord = 16 * 1024 * 1024;

@interface MoxiInkLibraryEntry ()
@property(nonatomic, readwrite, copy) NSString *identifier;
@property(nonatomic, readwrite, copy) NSString *displayName;
@property(nonatomic, readwrite, copy) NSURL *journalURL;
@property(nonatomic, readwrite, getter=isLegacy) BOOL legacy;
@property(nonatomic, readwrite) uint64_t journalBytes;
@property(nonatomic, readwrite, copy) NSDate *modified;
@end
@implementation MoxiInkLibraryEntry
@end

@interface MoxiInkLibrarySnapshot ()
@property(nonatomic, readwrite, copy) NSArray<MoxiInkLibraryEntry *> *entries;
@property(nonatomic, readwrite, nullable, copy) NSString *selectedIdentifier;
@end
@implementation MoxiInkLibrarySnapshot
@end

@interface MoxiInkLibrarySession ()
@property(nonatomic, readwrite, strong) MoxiInkLibraryEntry *entry;
@property(nonatomic, readwrite) MoxiInkJournalInfo info;
@property(nonatomic, readwrite) MoxiInkLibrarySelectionState selectionState;
- (instancetype)initWithJournal:(MoxiInkJournal *)journal entry:(MoxiInkLibraryEntry *)entry;
@end
@implementation MoxiInkLibrarySession {
    MoxiInkJournal *_journal;
}
- (instancetype)initWithJournal:(MoxiInkJournal *)journal entry:(MoxiInkLibraryEntry *)entry {
    if (!(self = [super init])) return nil;
    _journal = journal; _entry = entry; _info = moxi_ink_journal_info(journal);
    return self;
}
- (BOOL)isReadOnly { return _info.tail != MOXI_INK_JOURNAL_CLEAN; }
- (MoxiInkJournal *)takeJournal {
    @synchronized (self) {
        MoxiInkJournal *journal = _journal; _journal = NULL; return journal;
    }
}
- (void)dealloc { moxi_ink_journal_close(_journal); }
@end

static NSError *libraryError(MoxiInkLibraryError code, NSString *message, int number) {
    NSMutableDictionary *info = [@{NSLocalizedDescriptionKey: message} mutableCopy];
    if (number) info[NSUnderlyingErrorKey] = [NSError errorWithDomain:NSPOSIXErrorDomain code:number userInfo:nil];
    return [NSError errorWithDomain:MoxiInkLibraryErrorDomain code:code userInfo:info];
}
static NSError *ioError(NSString *message, int number) {
    return libraryError(number == ENOSPC || number == EDQUOT ? MoxiInkLibraryNoSpace :
        MoxiInkLibraryIO, message, number);
}
static BOOL validIdentifier(NSString *identifier) {
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:identifier];
    return uuid && [uuid.UUIDString.lowercaseString isEqualToString:identifier];
}
static BOOL validName(NSString *name) {
    return [name isKindOfClass:NSString.class] && name.length > 0 && name.length <= 128 &&
        [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] <= 512 &&
        [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound &&
        [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
}
static BOOL regularFile(NSURL *url, BOOL allowEmpty, struct stat *stamp, NSError **error) {
    struct stat s;
    if (lstat(url.fileSystemRepresentation, &s)) {
        if (error) *error = errno == ENOENT ? libraryError(MoxiInkLibraryMissing, @"Drawing is missing.", errno) :
            ioError(@"Cannot inspect drawing.", errno);
        return NO;
    }
    if (!S_ISREG(s.st_mode) || (!allowEmpty && s.st_size < 16)) {
        if (error) *error = libraryError(MoxiInkLibraryCorrupt, @"Drawing is not a complete regular journal.", 0);
        return NO;
    }
    if (stamp) *stamp = s;
    return YES;
}
static void fileInfo(MoxiInkLibraryEntry *entry, const struct stat *stamp) {
    entry.journalBytes = (uint64_t)stamp->st_size;
    entry.modified = [NSDate dateWithTimeIntervalSince1970:stamp->st_mtimespec.tv_sec + stamp->st_mtimespec.tv_nsec / 1e9];
}
static BOOL syncDirectory(NSURL *url, NSError **error) {
    int fd = open(url.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) { if (error) *error = ioError(@"Cannot open drawing directory.", errno); return NO; }
    int result; do { result = fsync(fd); } while (result < 0 && errno == EINTR);
    int number = errno; close(fd);
    if (result < 0 && error) *error = ioError(@"Cannot sync drawing directory.", number);
    return result == 0;
}
static NSDictionary *readMetadata(NSURL *url, BOOL missingOK, NSError **error) {
    int fd = open(url.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) {
        if (missingOK && errno == ENOENT) return nil;
        if (error) *error = ioError(@"Cannot read library metadata.", errno);
        return nil;
    }
    struct stat s;
    if (fstat(fd, &s) || !S_ISREG(s.st_mode) || s.st_size <= 0 || s.st_size > (off_t)metadataLimit) {
        close(fd);
        if (error) *error = libraryError(MoxiInkLibraryCorrupt, @"Library metadata is invalid or too large.", 0);
        return nil;
    }
    NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)s.st_size];
    size_t done = 0;
    while (done < data.length) {
        ssize_t n = read(fd, (char *)data.mutableBytes + done, data.length - done);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { close(fd); if (error) *error = ioError(@"Metadata read was interrupted.", n ? errno : EIO); return nil; }
        done += (size_t)n;
    }
    close(fd);
    id result = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil];
    if (![result isKindOfClass:NSDictionary.class] || ![result[@"version"] isEqual:@1]) {
        if (error) *error = libraryError(MoxiInkLibraryCorrupt, @"Library metadata has an unsupported format.", 0);
        return nil;
    }
    return result;
}
static NSError *journalError(MoxiInkJournalResult result) {
    MoxiInkLibraryError code = MoxiInkLibraryIO;
    if (result == MOXI_INK_JOURNAL_LOCKED) code = MoxiInkLibraryLocked;
    else if (result == MOXI_INK_JOURNAL_NO_SPACE) code = MoxiInkLibraryNoSpace;
    else if (result == MOXI_INK_JOURNAL_BAD_HEADER) code = MoxiInkLibraryCorrupt;
    return libraryError(code, @"Cannot open drawing journal.", 0);
}

@implementation MoxiInkLibrary {
    NSURL *_root, *_drawings, *_legacy;
    dispatch_queue_t _queue, _completion;
#ifdef MOXI_INK_LIBRARY_TESTING
    MoxiInkLibraryTestFault _fault;
    void (^_checkpoint)(MoxiInkLibraryTestCheckpoint);
#endif
}
- (instancetype)initWithRootURL:(NSURL *)rootURL legacyJournalURL:(NSURL *)legacyURL
               completionQueue:(dispatch_queue_t)completionQueue {
    if (!(self = [super init])) return nil;
    if (!rootURL.isFileURL || !legacyURL.isFileURL || !completionQueue) return nil;
    _root = [rootURL copy]; _legacy = [legacyURL copy];
    _drawings = [_root URLByAppendingPathComponent:drawingsName isDirectory:YES];
    _queue = dispatch_queue_create("org.moxi.ink.library", DISPATCH_QUEUE_SERIAL);
    _completion = completionQueue;
    return self;
}
- (BOOL)ensureDirectories:(NSError **)error {
    if (!_root.isFileURL || !_legacy.isFileURL || !_completion) {
        if (error) *error = libraryError(MoxiInkLibraryInvalid, @"Library requires local file URLs and a completion queue.", 0);
        return NO;
    }
    for (NSURL *url in @[_root, _drawings]) {
        BOOL created = NO;
        struct stat s;
        if (lstat(url.fileSystemRepresentation, &s)) {
            if (errno != ENOENT) { if (error) *error = ioError(@"Cannot inspect library directory.", errno); return NO; }
            if (![NSFileManager.defaultManager createDirectoryAtURL:url withIntermediateDirectories:YES
                attributes:@{NSFilePosixPermissions:@0700} error:error]) return NO;
            created = YES;
            if (lstat(url.fileSystemRepresentation, &s)) { if (error) *error = ioError(@"Cannot inspect new directory.", errno); return NO; }
        }
        if (!S_ISDIR(s.st_mode)) { if (error) *error = libraryError(MoxiInkLibraryInvalid, @"Library directory is not a local directory.", 0); return NO; }
        if (created && !syncDirectory(url.URLByDeletingLastPathComponent, error)) return NO;
    }
    return YES;
}
- (int)beginOperation:(NSError **)error {
    if (![self ensureDirectories:error]) return -1;
    NSURL *lockURL = [_root URLByAppendingPathComponent:@".library.lock"];
    int fd = open(lockURL.fileSystemRepresentation, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) { if (error) *error = ioError(@"Cannot open library lock.", errno); return -1; }
    struct stat s;
    if (fstat(fd, &s) || !S_ISREG(s.st_mode)) { close(fd); if (error) *error = libraryError(MoxiInkLibraryInvalid, @"Invalid library lock.", 0); return -1; }
    if (flock(fd, LOCK_EX | LOCK_NB)) {
        int number = errno; close(fd);
        if (error) *error = libraryError(MoxiInkLibraryLocked, @"Another library operation is active.", number);
        return -1;
    }
    return fd;
}
- (MoxiInkLibraryEntry *)entryForIdentifier:(NSString *)identifier error:(NSError **)error {
    MoxiInkLibraryEntry *entry = [MoxiInkLibraryEntry new];
    entry.identifier = identifier;
    if ([identifier isEqualToString:MoxiInkLibraryLegacyIdentifier]) {
        entry.displayName = @"Working Drawing"; entry.journalURL = _legacy; entry.legacy = YES;
    } else {
        if (!validIdentifier(identifier)) { if (error) *error = libraryError(MoxiInkLibraryInvalid, @"Invalid drawing identifier.", 0); return nil; }
        NSURL *folder = [_drawings URLByAppendingPathComponent:identifier isDirectory:YES];
        struct stat s;
        if (lstat(folder.fileSystemRepresentation, &s) || !S_ISDIR(s.st_mode)) {
            if (error) *error = libraryError(MoxiInkLibraryMissing, @"Drawing directory is missing or invalid.", 0); return nil;
        }
        NSDictionary *metadata = readMetadata([folder URLByAppendingPathComponent:metadataName], NO, error);
        if (!metadata) return nil;
        if (!validName(metadata[@"name"])) { if (error) *error = libraryError(MoxiInkLibraryCorrupt, @"Drawing name is invalid.", 0); return nil; }
        entry.displayName = metadata[@"name"];
        entry.journalURL = [folder URLByAppendingPathComponent:journalName];
    }
    struct stat stamp;
    if (!regularFile(entry.journalURL, NO, &stamp, error)) return nil;
    fileInfo(entry, &stamp);
    return entry;
}
- (void)refreshWithCompletion:(void (^)(MoxiInkLibrarySnapshot *, NSError *))completion {
    dispatch_async(_queue, ^{ @autoreleasepool {
        NSError *error = nil;
        int lock = [self beginOperation:&error];
        MoxiInkLibrarySnapshot *snapshot = nil;
        if (lock >= 0) {
            NSMutableArray<MoxiInkLibraryEntry *> *entries = [NSMutableArray array];
            NSError *legacyError = nil;
            MoxiInkLibraryEntry *legacy = [self entryForIdentifier:MoxiInkLibraryLegacyIdentifier error:&legacyError];
            if (legacy) [entries addObject:legacy];
            else if (legacyError.code != MoxiInkLibraryMissing) error = legacyError;
            NSError *listingError = nil;
            NSArray<NSURL *> *children = [NSFileManager.defaultManager contentsOfDirectoryAtURL:self->_drawings
                includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:&listingError];
            if (!error) error = listingError;
            for (NSURL *child in children) {
                if (!validIdentifier(child.lastPathComponent)) continue;
                NSError *entryError = nil;
                MoxiInkLibraryEntry *entry = [self entryForIdentifier:child.lastPathComponent error:&entryError];
                if (entry) [entries addObject:entry];
                else if (!error) error = entryError;
            }
            [entries sortUsingComparator:^NSComparisonResult(MoxiInkLibraryEntry *a, MoxiInkLibraryEntry *b) {
                if (a.legacy != b.legacy) return a.legacy ? NSOrderedAscending : NSOrderedDescending;
                NSComparisonResult order = [a.displayName localizedStandardCompare:b.displayName];
                return order == NSOrderedSame ? [a.identifier compare:b.identifier] : order;
            }];
            snapshot = [MoxiInkLibrarySnapshot new]; snapshot.entries = entries;
            NSError *selectionError = nil;
            NSDictionary *selection = readMetadata([self->_root URLByAppendingPathComponent:selectionName], YES, &selectionError);
            if (selection) {
                id selected = selection[@"selected"];
                if (![selected isKindOfClass:NSString.class]) selectionError = libraryError(MoxiInkLibraryCorrupt, @"Selected drawing metadata is invalid.", 0);
                else {
                    for (MoxiInkLibraryEntry *entry in entries)
                        if ([entry.identifier isEqualToString:selected]) snapshot.selectedIdentifier = selected;
                    if (!snapshot.selectedIdentifier) selectionError = libraryError(MoxiInkLibraryMissing, @"Selected drawing is unavailable.", 0);
                }
            } else if (!selectionError && legacy) snapshot.selectedIdentifier = legacy.identifier;
            if (!error) error = selectionError;
            close(lock);
        }
        dispatch_async(self->_completion, ^{ completion(snapshot, error); });
    }});
}
// The temporary sibling is ours alone. Failure before rename preserves the old
// value; failure after rename is a separately reported namespace durability state.
- (BOOL)writeMetadata:(NSDictionary *)metadata toURL:(NSURL *)url selection:(BOOL)selection
          published:(BOOL *)published error:(NSError **)error {
    *published = NO;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:metadata format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    if (!data || data.length > metadataLimit) return NO;
    NSURL *temporary = [url.URLByDeletingLastPathComponent URLByAppendingPathComponent:
        [@".metadata-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    int fd = open(temporary.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) { if (error) *error = ioError(@"Cannot create library metadata.", errno); return NO; }
    BOOL okay = YES; int number = 0;
    size_t done = 0;
    while (done < data.length) {
        size_t amount = data.length - done;
#ifdef MOXI_INK_LIBRARY_TESTING
        BOOL fail = (selection && _fault == MoxiInkLibraryTestSelectionNoSpace) ||
            (!selection && _fault == MoxiInkLibraryTestMetadataNoSpace);
        if (fail && done) { _fault = MoxiInkLibraryTestNoFault; okay = NO; number = ENOSPC; break; }
        if (fail) amount = 1;
#endif
        ssize_t n = write(fd, (const char *)data.bytes + done, amount);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { okay = NO; number = n ? errno : EIO; break; }
        done += (size_t)n;
    }
    if (okay) { int r; do { r = fsync(fd); } while (r < 0 && errno == EINTR); if (r < 0) { okay = NO; number = errno; } }
    close(fd);
    if (okay && selection) {
#ifdef MOXI_INK_LIBRARY_TESTING
        if (_checkpoint) _checkpoint(MoxiInkLibraryTestBeforeSelection);
        if (_fault == MoxiInkLibraryTestSelectionRenameFailure) { _fault = MoxiInkLibraryTestNoFault; okay = NO; number = EIO; }
#endif
    }
    if (okay && rename(temporary.fileSystemRepresentation, url.fileSystemRepresentation)) { okay = NO; number = errno; }
    if (!okay) { unlink(temporary.fileSystemRepresentation); if (error) *error = ioError(@"Cannot publish library metadata.", number); return NO; }
    *published = YES;
#ifdef MOXI_INK_LIBRARY_TESTING
    if (selection && _checkpoint) _checkpoint(MoxiInkLibraryTestAfterSelection);
    if (selection && _fault == MoxiInkLibraryTestSelectionSyncFailure) {
        _fault = MoxiInkLibraryTestNoFault;
        if (error) *error = libraryError(MoxiInkLibraryDurabilityUncertain, @"Selection is visible; directory sync failed.", EIO);
        return NO;
    }
#endif
    NSError *syncError = nil;
    if (!syncDirectory(url.URLByDeletingLastPathComponent, &syncError)) {
        if (error) *error = selection ? libraryError(MoxiInkLibraryDurabilityUncertain,
            @"Selection is visible; directory sync failed.", (int)[syncError.userInfo[NSUnderlyingErrorKey] code]) : syncError;
        return NO;
    }
    return YES;
}
- (void)createBlankNamed:(NSString *)displayName completion:(void (^)(MoxiInkLibraryEntry *, NSError *))completion {
    [self createDrawingNamed:displayName writer:^BOOL(MoxiInkJournal *journal, NSError **error) {
        (void)journal; (void)error; return YES;
    } completion:completion];
}
- (void)createDrawingNamed:(NSString *)displayName
                   writer:(BOOL (^)(MoxiInkJournal *, NSError **))writer
               completion:(void (^)(MoxiInkLibraryEntry *, NSError *))completion {
    NSString *name = [displayName copy];
    BOOL (^write)(MoxiInkJournal *, NSError **) = [writer copy];
    dispatch_async(_queue, ^{ @autoreleasepool {
        NSError *error = nil;
        MoxiInkLibraryEntry *entry = nil;
        int lock = [self beginOperation:&error];
        if (lock >= 0) {
            if (!validName(name)) error = libraryError(MoxiInkLibraryInvalid, @"Drawing name must contain 1 to 128 characters.", 0);
            else {
                NSString *identifier = NSUUID.UUID.UUIDString.lowercaseString;
                NSURL *stage = [self->_drawings URLByAppendingPathComponent:[@".pending-" stringByAppendingString:identifier] isDirectory:YES];
                NSURL *final = [self->_drawings URLByAppendingPathComponent:identifier isDirectory:YES];
                BOOL made = mkdir(stage.fileSystemRepresentation, 0700) == 0;
                if (!made) error = ioError(@"Cannot create private drawing stage.", errno);
                if (made) {
                    NSURL *journalURL = [stage URLByAppendingPathComponent:journalName];
                    MoxiInkJournal *journal = NULL;
                    MoxiInkJournalResult result;
#ifdef MOXI_INK_LIBRARY_TESTING
                    if (self->_fault == MoxiInkLibraryTestJournalNoSpace) { self->_fault = MoxiInkLibraryTestNoFault; result = MOXI_INK_JOURNAL_NO_SPACE; }
                    else
#endif
                    result = moxi_ink_journal_open(journalURL.fileSystemRepresentation, maximumRecord, &journal);
                    BOOL metadataPublished = NO;
                    BOOL ready = result == MOXI_INK_JOURNAL_OK;
                    if (!ready) error = journalError(result);
                    if (ready) {
                        ready = write(journal, &error);
                        if (error) ready = NO;
                        if (!ready && !error) error = libraryError(MoxiInkLibraryInvalid, @"Drawing import was cancelled or rejected.", 0);
                        if (ready && moxi_ink_journal_info(journal).tail != MOXI_INK_JOURNAL_CLEAN) {
                            ready = NO;
                            error = libraryError(MoxiInkLibraryRecoveryRequired, @"Imported journal did not complete cleanly.", 0);
                        }
                        if (ready) {
                            result = moxi_ink_journal_prepare_publication(journal);
                            ready = result == MOXI_INK_JOURNAL_OK;
                            if (!ready) error = libraryError(result == MOXI_INK_JOURNAL_NO_SPACE ?
                                MoxiInkLibraryNoSpace : MoxiInkLibraryIO, @"Cannot finish saving the drawing.", 0);
                        }
                    }
                    moxi_ink_journal_close(journal);
                    struct stat createdStamp;
                    if (ready) ready = regularFile(journalURL, NO, &createdStamp, &error);
                    if (ready) ready = [self writeMetadata:@{@"version":@1, @"name":name}
                        toURL:[stage URLByAppendingPathComponent:metadataName] selection:NO published:&metadataPublished error:&error];
#ifdef MOXI_INK_LIBRARY_TESTING
                    if (ready && self->_checkpoint) self->_checkpoint(MoxiInkLibraryTestBeforePublish);
#endif
                    BOOL published = NO;
                    if (ready) {
                        // Never replace an existing drawing, even on an identifier
                        // collision. Available on iOS 10+ / macOS 10.12+.
                        if (renamex_np(stage.fileSystemRepresentation, final.fileSystemRepresentation, RENAME_EXCL)) error = ioError(@"Cannot publish drawing.", errno);
                        else published = YES;
                    }
                    if (published) {
#ifdef MOXI_INK_LIBRARY_TESTING
                        if (self->_checkpoint) self->_checkpoint(MoxiInkLibraryTestAfterPublish);
                        if (self->_fault == MoxiInkLibraryTestPublishSyncFailure) {
                            self->_fault = MoxiInkLibraryTestNoFault;
                            error = libraryError(MoxiInkLibraryDurabilityUncertain, @"Drawing is visible; directory sync failed.", EIO);
                        } else
#endif
                        if (!syncDirectory(self->_drawings, nil)) error = libraryError(MoxiInkLibraryDurabilityUncertain, @"Drawing is visible; directory sync failed.", errno);
                        entry = [MoxiInkLibraryEntry new];
                        entry.identifier = identifier; entry.displayName = name;
                        entry.journalURL = [final URLByAppendingPathComponent:journalName];
                        fileInfo(entry, &createdStamp);
                    } else [NSFileManager.defaultManager removeItemAtURL:stage error:nil];
                }
            }
            close(lock);
        }
        dispatch_async(self->_completion, ^{ completion(entry, error); });
    }});
}
- (void)activateIdentifier:(NSString *)identifier allowReadOnly:(BOOL)allowReadOnly
               completion:(void (^)(MoxiInkLibrarySession *, NSError *))completion {
    NSString *copy = [identifier copy];
    dispatch_async(_queue, ^{ @autoreleasepool {
        NSError *error = nil;
        MoxiInkLibrarySession *session = nil;
        int lock = [self beginOperation:&error];
        if (lock >= 0) {
            MoxiInkLibraryEntry *entry = [self entryForIdentifier:copy error:&error];
            if (entry) {
                MoxiInkJournal *journal = NULL;
                MoxiInkJournalResult result = moxi_ink_journal_open(entry.journalURL.fileSystemRepresentation, maximumRecord, &journal);
                if (result != MOXI_INK_JOURNAL_OK) error = journalError(result);
                else if (!allowReadOnly && moxi_ink_journal_info(journal).tail != MOXI_INK_JOURNAL_CLEAN)
                    error = libraryError(MoxiInkLibraryRecoveryRequired, @"Drawing has a damaged tail; explicit read-only recovery is required.", 0);
                else {
                    BOOL published = NO;
                    BOOL saved = [self writeMetadata:@{@"version":@1, @"selected":copy}
                        toURL:[self->_root URLByAppendingPathComponent:selectionName] selection:YES published:&published error:&error];
                    if (saved || published) {
                        session = [[MoxiInkLibrarySession alloc] initWithJournal:journal entry:entry]; journal = NULL;
                        session.selectionState = saved ? MoxiInkLibrarySelectionCommitted : MoxiInkLibrarySelectionDurabilityUncertain;
                    }
                }
                moxi_ink_journal_close(journal);
            }
            close(lock);
        }
        dispatch_async(self->_completion, ^{ completion(session, error); });
    }});
}
#ifdef MOXI_INK_LIBRARY_TESTING
- (void)testSetFault:(MoxiInkLibraryTestFault)fault { dispatch_sync(_queue, ^{ self->_fault = fault; }); }
- (void)testSetCheckpoint:(void (^)(MoxiInkLibraryTestCheckpoint))checkpoint {
    dispatch_sync(_queue, ^{ self->_checkpoint = [checkpoint copy]; });
}
#endif
@end
