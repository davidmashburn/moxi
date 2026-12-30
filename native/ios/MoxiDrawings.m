#import "MoxiDrawings.h"
#import "MoxiSVGImport.h"
#import "MoxiInkLibrary.h"
#import "../hosts/moxi_app.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

extern int32_t moxi_app_import_kind(const uint8_t *, intptr_t, intptr_t) __attribute__((weak_import));
extern intptr_t moxi_app_prepare_image(intptr_t, intptr_t) __attribute__((weak_import));
extern int32_t moxi_app_import_image(intptr_t context) __attribute__((weak_import));
extern int32_t moxi_app_import_paths(intptr_t context) __attribute__((weak_import));
extern int32_t moxi_app_import_drawing(intptr_t context) __attribute__((weak_import));

typedef struct {
    int fd;
    uint64_t remaining;
    MoxiInkJournal *journal;
    MoxiInkJournalResult result;
    uint64_t limit;
    CFDataRef captured;  // One owned record while copying from the main thread.
} DrawingInput;

intptr_t moxi_host_drawing_read(intptr_t context, void *bytes, intptr_t capacity) {
    DrawingInput *input = (DrawingInput *)context;
    if (capacity <= 0 || !input || !bytes) return -1;
    if (!input->remaining) return 0;
    size_t requested = (size_t)MIN((uint64_t)capacity, input->remaining);
    ssize_t count;
    do { count = read(input->fd, bytes, requested); } while (count < 0 && errno == EINTR);
    if (count <= 0) return -1;
    input->remaining -= (uint64_t)count;
    return count;
}

int32_t moxi_host_drawing_write(intptr_t context, const void *bytes, int32_t count) {
    DrawingInput *input = (DrawingInput *)context;
    if (count <= 0 || !input || !bytes || input->result != MOXI_INK_JOURNAL_OK) return 0;
    if (!input->journal) {
        if (input->captured || count > 16 * 1024 * 1024) return 0;
        input->captured = CFDataCreate(NULL, bytes, count);
        return input->captured != NULL;
    }
    input->result = moxi_ink_journal_stage_append(input->journal, bytes, (uint32_t)count,
                                                    input->limit);
    return input->result == MOXI_INK_JOURNAL_OK;
}

typedef struct {
    void *stage;
    MoxiSvgPage page;
    MoxiSvgPath path;
} SvgCallbacks;

static int beginPage(void *context, double width, double height) {
    SvgCallbacks *callbacks = context;
    return callbacks->page(callbacks->stage, width, height);
}

static int appendPath(void *context, const MoxiSVGImportPath *p) {
    SvgCallbacks *callbacks = context;
    return callbacks->path(callbacks->stage, p->data, (intptr_t)p->length, p->color, p->filled,
                           p->width, p->a, p->b, p->c, p->d, p->e, p->f);
}

int32_t moxi_host_svg_parse(intptr_t context, void *stage, MoxiSvgPage page, MoxiSvgPath path) {
    DrawingInput *input = (DrawingInput *)context;
    if (!input || !stage || !page || !path || !input->remaining ||
        input->remaining > moxi_svg_import_limits().max_bytes) return 0;
    const size_t size = (size_t)input->remaining;
    uint8_t *bytes = malloc(size);
    if (!bytes) return 0;
    while (input->remaining) {
        if (moxi_host_drawing_read(context, bytes + size - input->remaining, (intptr_t)input->remaining) <= 0)
            break;
    }
    SvgCallbacks callbacks = {stage, page, path};
    int32_t accepted = !input->remaining && moxi_svg_import(bytes, size, NULL, &callbacks,
                                                           beginPage, appendPath, NULL, 0);
    free(bytes);
    return accepted;
}

// Classification belongs to the portable document consumer. Do not advance
// the file offset or retry rejected input through another decoder.
static int32_t importKind(int fd, off_t size) {
    uint8_t prefix[256];
    size_t count = (size_t)MIN((off_t)sizeof prefix, size);
    size_t used = 0;
    while (used < count) {
        ssize_t n = pread(fd, prefix + used, count - used, (off_t)used);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return MOXI_IMPORT_REJECT;
        used += (size_t)n;
    }
    return moxi_app_import_kind ? moxi_app_import_kind(prefix, (intptr_t)used, size) : MOXI_IMPORT_REJECT;
}

static BOOL importDrawing(NSURL *source, MoxiInkJournal *journal, uint64_t limit, NSError **error,
                          intptr_t budget, intptr_t *prepared) {
    // Read the chosen file under coordination without ever overwriting it or
    // staging an additional full copy. The writer runs on the library queue.
    BOOL scoped = [source startAccessingSecurityScopedResource];
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    __block BOOL accepted = NO;
    __block NSString *reason = @"The selected file could not be read.";
    [coordinator coordinateReadingItemAtURL:source options:NSFileCoordinatorReadingWithoutChanges
        error:error byAccessor:^(NSURL *url) {
            int fd = open(url.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
            if (fd < 0) return;
            struct stat info;
            if (!fstat(fd, &info) && S_ISREG(info.st_mode) && info.st_size > 0) {
                int32_t kind = importKind(fd, info.st_size);
                if (kind == MOXI_IMPORT_TOO_LARGE) {
                    reason = @"This file exceeds the import size limit.";
                } else if (prepared) {
                    if (kind == MOXI_IMPORT_IMAGE && moxi_app_prepare_image) {
                        DrawingInput input = {fd, (uint64_t)info.st_size, NULL, MOXI_INK_JOURNAL_OK, 0, NULL};
                        *prepared = moxi_app_prepare_image((intptr_t)&input, budget);
                        accepted = *prepared && !input.remaining;
                    }
                } else if (kind == MOXI_IMPORT_EDITABLE || kind == MOXI_IMPORT_PATHS || kind == MOXI_IMPORT_IMAGE) {
                    DrawingInput input = {fd, (uint64_t)info.st_size, journal, MOXI_INK_JOURNAL_OK, limit, NULL};
                    BOOL editable = kind == MOXI_IMPORT_EDITABLE;
                    int32_t (*load)(intptr_t) = kind == MOXI_IMPORT_IMAGE ? moxi_app_import_image :
                        editable ? moxi_app_import_drawing : moxi_app_import_paths;
                    accepted = load && load((intptr_t)&input) && !input.remaining &&
                               input.result == MOXI_INK_JOURNAL_OK;
                    if (input.result == MOXI_INK_JOURNAL_FILE_LIMIT)
                        reason = @"This import exceeds the local drawing limit.";
                    else if (input.result != MOXI_INK_JOURNAL_OK)
                        reason = @"Could not save this drawing. Check available storage.";
                    else if (kind == MOXI_IMPORT_IMAGE)
                        reason = @"This image is damaged or uses an unsupported format or size.";
                    else if (editable)
                        reason = @"The editable drawing is damaged or was changed outside the editor.";
                    else if ((uint64_t)info.st_size > moxi_svg_import_limits().max_bytes)
                        reason = @"Plain SVG files can be up to 32 MiB.";
                    else
                        reason = @"This SVG could not be opened. Use simple filled paths or round strokes. "
                                  "Convert text, effects, compound paths and unsupported arcs first.";
                }
            }
            close(fd);
        }];
    if (scoped) [source stopAccessingSecurityScopedResource];
    if (!accepted && error && !*error)
        *error = [NSError errorWithDomain:MoxiInkLibraryErrorDomain code:MoxiInkLibraryInvalid
                                userInfo:@{NSLocalizedDescriptionKey:reason}];
    return accepted;
}

@interface MoxiDrawingList : UITableViewController
@property(nonatomic, copy) NSArray<MoxiInkLibraryEntry *> *entries;
@property(nonatomic, copy) NSString *current;
@property(nonatomic, copy) void (^choose)(NSString *identifier, NSString *name);
@end

@implementation MoxiDrawingList
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Drawings";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:@"New drawing" style:UIBarButtonItemStylePlain target:self action:@selector(create)];
}
- (void)close { self.choose(nil, nil); }
- (void)create {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"New drawing" message:nil
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"Untitled"; }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"Create" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            NSString *name = [weakAlert.textFields.firstObject.text
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            self.choose(nil, name.length ? name : @"Untitled");
        }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.entries.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"drawing"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"drawing"];
    MoxiInkLibraryEntry *entry = self.entries[indexPath.row];
    cell.textLabel.text = entry.displayName;
    BOOL selected = [entry.identifier isEqualToString:self.current];
    cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    NSString *when = [NSDateFormatter localizedStringFromDate:entry.modified
        dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle];
    NSString *size = [NSByteCountFormatter stringFromByteCount:(int64_t)entry.journalBytes
        countStyle:NSByteCountFormatterCountStyleFile];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@%@ · %@", selected ? @"Open · " : @"", when, size];
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    NSString *identifier = self.entries[path.row].identifier;
    self.choose([identifier isEqualToString:self.current] ? nil : identifier, nil);
}
@end

@interface MoxiDrawings () <UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate>
@end

@implementation MoxiDrawings {
    __weak UIViewController *_owner;
    MoxiInkLibrary *_library;
    uint64_t _limit;
    NSString *_current;
    NSString *_displayName;
    void (^_refresh)(void);
    void (^_reset)(void);
    intptr_t (^_imageBudget)(void);
    BOOL (^_finishImage)(intptr_t, BOOL);
    UIActivityIndicatorView *_spinner;
}

- (instancetype)initWithOwner:(UIViewController *)owner limit:(uint64_t)limit restore:(BOOL)restore create:(BOOL)create refresh:(void (^)(void))refresh reset:(void (^)(void))reset {
    if (!(self = [super init])) return nil;
    _limit = limit;
    _owner = owner;
    _refresh = [refresh copy];
    _reset = [reset copy];
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                      inDomains:NSUserDomainMask].firstObject;
    NSURL *folder = [base URLByAppendingPathComponent:NSBundle.mainBundle.bundleIdentifier isDirectory:YES];
    _library = [[MoxiInkLibrary alloc]
        initWithRootURL:[folder URLByAppendingPathComponent:@"Ink Library" isDirectory:YES]
        legacyJournalURL:[folder URLByAppendingPathComponent:@"Working Drawing.journal"]
        completionQueue:dispatch_get_main_queue()];
    _busy = YES;
    [_library refreshWithCompletion:^(MoxiInkLibrarySnapshot *snapshot, NSError *error) {
        if (!self->_owner) return;
        if (restore && snapshot.selectedIdentifier) [self activate:snapshot.selectedIdentifier];
        else if (create && !snapshot.entries.count && !error) [self create:@"Untitled" source:nil];
        else [self finishWithMessage:@"Open Drawings to select a file. Your existing drawings are unchanged."];
    }];
    return self;
}

- (int32_t)nextSize {
    return _log ? _log.nextSize : (_busy ? MoxiRecoveryWaiting : MoxiRecoveryReadOnly);
}

- (void)finishWithMessage:(NSString *)message {
    _busy = NO;
    _imageBudget = nil;
    _finishImage = nil;
    [_spinner removeFromSuperview];
    _spinner = nil;
    _refresh();
    if (!message || !_owner) return;
    // A small invalid document can be rejected before Files finishes closing.
    UIViewController *picker = _owner.presentedViewController;
    if ([picker isKindOfClass:UIDocumentPickerViewController.class]) {
        [picker dismissViewControllerAnimated:YES completion:^{ [self presentError:message]; }];
    } else {
        [self presentError:message];
    }
}

- (void)presentError:(NSString *)message {
    if (!_owner || _owner.presentedViewController) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Drawings" message:message
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [_owner presentViewController:alert animated:YES completion:nil];
}

- (void)showProgress {
    if (_spinner) return;
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    _spinner.frame = _owner.view.bounds;
    _spinner.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _spinner.backgroundColor = [UIColor.systemBackgroundColor colorWithAlphaComponent:0.5];
    [_owner.view addSubview:_spinner];
    [_spinner startAnimating];
}

- (void)activate:(NSString *)identifier {
    [_library activateIdentifier:identifier allowReadOnly:YES completion:^(MoxiInkLibrarySession *session, NSError *error) {
        if (!self->_owner) return;
        if (!session) {
            [self finishWithMessage:error.localizedDescription ?: @"Unable to open drawing."];
            return;
        }
        self->_current = session.entry.identifier;
        self->_displayName = session.entry.displayName;
        self->_log = [[MoxiRecoveryLog alloc] initWithSession:session limit:self->_limit refresh:self->_refresh];
        self->_reset();
        [self finishWithMessage:error ? @"Drawing opened, but the selection may not be remembered." : nil];
    }];
}

- (void)create:(NSString *)name source:(NSURL *)url {
    void (^completion)(MoxiInkLibraryEntry *, NSError *) = ^(MoxiInkLibraryEntry *entry, NSError *error) {
        if (!self->_owner) return;
        if (entry && !error) [self activate:entry.identifier];
        else [self finishWithMessage:entry ? @"Drawing created. Check Drawings before trying again." :
            (error.localizedDescription ?: @"Unable to create drawing.")];
    };
    if (!url) [_library createBlankNamed:name completion:completion];
    else [_library createDrawingNamed:name writer:^BOOL(MoxiInkJournal *journal, NSError **error) {
        return importDrawing(url, journal, self->_limit, error, 0, NULL);
    } completion:completion];
}

- (void)saveCopyWithReader:(int32_t (^)(intptr_t, BOOL))reader {
    if (_busy || !_owner || _owner.presentedViewController || !reader) return;
    _busy = YES;
    [self showProgress];
    NSString *name = [(_displayName ?: @"Untitled") stringByAppendingString:@" copy"];
    if (name.length > 100) name = @"Drawing copy";
    __block BOOL overLimit = NO;
    [_library createDrawingNamed:name writer:^BOOL(MoxiInkJournal *journal, NSError **error) {
        // Only the library queue waits. Fetch one owned record from the main
        // thread, release it after append, and keep all disk I/O off the UI.
        DrawingInput output = {-1, 0, journal, MOXI_INK_JOURNAL_OK, self->_limit, NULL};
        BOOL first = YES;
        for (;;) {
            @autoreleasepool {
                __block DrawingInput record = {-1, 0, NULL, MOXI_INK_JOURNAL_OK, 0, NULL};
                __block int32_t status = MOXI_COPY_FAILED;
                dispatch_sync(dispatch_get_main_queue(), ^{
                    if (self->_owner) status = reader((intptr_t)&record, first);
                });
                first = NO;
                NSData *data = CFBridgingRelease(record.captured);
                if (status != MOXI_COPY_MORE && status != MOXI_COPY_DONE) return NO;
                if (data && !moxi_host_drawing_write((intptr_t)&output, data.bytes, (int32_t)data.length)) {
                    overLimit = output.result == MOXI_INK_JOURNAL_FILE_LIMIT;
                    return NO;
                }
                if (status == MOXI_COPY_DONE) return YES;
            }
        }
    } completion:^(MoxiInkLibraryEntry *entry, NSError *error) {
        if (!self->_owner) return;
        if (entry && !error) [self activate:entry.identifier];
        else if (overLimit) [self finishWithMessage:@"This copy exceeds the local drawing limit. Keep the original open. Try exporting SVG from Files."];
        else [self finishWithMessage:entry ? @"Check Drawings for the copy before trying again." :
            @"Couldn’t save a copy. Check available storage and drawing size. Your current drawing is still open."];
    }];
}

- (void)chooseImageWithBudget:(intptr_t (^)(void))budget finish:(BOOL (^)(intptr_t, BOOL))finish {
    if (!budget || !finish || _busy || !_owner || _owner.presentedViewController) return;
    _busy = YES;
    _imageBudget = [budget copy];
    _finishImage = [finish copy];
    [self pickTypes:@[UTTypePNG, UTTypeJPEG]];
}

- (void)pickTypes:(NSArray<UTType *> *)types {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:types asCopy:NO];
    picker.delegate = self;
    picker.presentationController.delegate = self;
    [_owner presentViewController:picker animated:YES completion:nil];
}

- (void)showLibraryOrImport:(BOOL)importing {
    if (_busy || !_owner || _owner.presentedViewController || (_log && !_log.canLeave)) return;
    _busy = YES;
    if (importing) {
        [self pickTypes:@[UTTypeSVG, UTTypePNG, UTTypeJPEG]];
        return;
    }
    [_library refreshWithCompletion:^(MoxiInkLibrarySnapshot *snapshot, NSError *error) {
        if (!snapshot) { [self finishWithMessage:error.localizedDescription]; return; }
        MoxiDrawingList *list = [[MoxiDrawingList alloc] initWithStyle:UITableViewStyleInsetGrouped];
        list.entries = [snapshot.entries sortedArrayUsingComparator:^NSComparisonResult(
            MoxiInkLibraryEntry *a, MoxiInkLibraryEntry *b) {
            return [b.modified compare:a.modified];
        }];
        list.current = self->_current;
        list.choose = ^(NSString *identifier, NSString *name) {
            [self->_owner dismissViewControllerAnimated:YES completion:^{
                if (identifier || name) [self showProgress];
                if (identifier) [self activate:identifier];
                else if (name) [self create:name source:nil];
                else [self finishWithMessage:nil];
            }];
        };
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:list];
        nav.presentationController.delegate = self;
        [self->_owner presentViewController:nav animated:YES completion:nil];
    }];
}
- (void)presentationControllerDidDismiss:(UIPresentationController *)controller {
    if (!_spinner) [self finishWithMessage:nil];
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    [self finishWithMessage:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *source = urls.firstObject;
    if (!source) { [self finishWithMessage:nil]; return; }
    [self showProgress];
    if (_finishImage) {
        BOOL (^finish)(intptr_t, BOOL) = _finishImage;
        intptr_t budget = _imageBudget();
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            intptr_t prepared = 0;
            BOOL ok = importDrawing(source, NULL, 0, NULL, budget, &prepared);
            dispatch_async(dispatch_get_main_queue(), ^{
                BOOL added = finish(prepared, ok);
                [self finishWithMessage:added ? nil :
                    @"Cannot add image. Check PNG or JPEG format, size and drawing space."];
            });
        });
        return;
    }
    NSString *name = source.URLByDeletingPathExtension.lastPathComponent;
    [self create:name.length && name.length <= 128 ? name : @"Imported drawing" source:source];
}
@end
