#import <Foundation/Foundation.h>
#import "../hosts/moxi_ink_journal.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const MoxiInkLibraryErrorDomain;
FOUNDATION_EXPORT NSString *const MoxiInkLibraryLegacyIdentifier;

typedef NS_ERROR_ENUM(MoxiInkLibraryErrorDomain, MoxiInkLibraryError) {
    MoxiInkLibraryInvalid = 1,
    MoxiInkLibraryIO,
    MoxiInkLibraryLocked,
    MoxiInkLibraryNoSpace,
    MoxiInkLibraryCorrupt,
    MoxiInkLibraryMissing,
    MoxiInkLibraryRecoveryRequired,
    // Rename succeeded; the new value is visible but its directory sync failed.
    // A nonnull entry/session accompanies this error. Do not create a duplicate.
    MoxiInkLibraryDurabilityUncertain,
};

typedef NS_ENUM(NSInteger, MoxiInkLibrarySelectionState) {
    MoxiInkLibrarySelectionCommitted,
    MoxiInkLibrarySelectionDurabilityUncertain,
};

@interface MoxiInkLibraryEntry : NSObject
@property(nonatomic, readonly, copy) NSString *identifier;
@property(nonatomic, readonly, copy) NSString *displayName;
@property(nonatomic, readonly, copy) NSURL *journalURL;
@property(nonatomic, readonly, getter=isLegacy) BOOL legacy;
// Snapshot from journal stat; refresh after editing to update the picker.
@property(nonatomic, readonly) uint64_t journalBytes;
@property(nonatomic, readonly, copy) NSDate *modified;
@end

@interface MoxiInkLibrarySnapshot : NSObject
@property(nonatomic, readonly, copy) NSArray<MoxiInkLibraryEntry *> *entries;
// Missing manifest defaults to legacy when present. An invalid manifest yields
// nil and an error; explicit activation can replace it without modifying journals.
@property(nonatomic, readonly, nullable, copy) NSString *selectedIdentifier;
@end

// An activation reservation, not a check-then-open probe. Until takeJournal or
// destruction, this session owns the lifetime exclusive journal lock. Take once
// on the recovery worker, then serialize and close that handle there. Discarding
// a session closes it; it does not roll back the remembered selection.
@interface MoxiInkLibrarySession : NSObject
@property(nonatomic, readonly, strong) MoxiInkLibraryEntry *entry;
// Snapshot taken at activation; the adopted journal remains the live authority.
@property(nonatomic, readonly) MoxiInkJournalInfo info;
@property(nonatomic, readonly, getter=isReadOnly) BOOL readOnly;
@property(nonatomic, readonly) MoxiInkLibrarySelectionState selectionState;
- (nullable MoxiInkJournal *)takeJournal;
@end

// One private serial worker performs all filesystem work. Completion callbacks
// use the supplied serial queue (main is suitable). Inject app-owned local URLs:
// root = Application Support/<bundle>/Ink Library; legacy stays beside that root
// at its original Working Drawing.journal path. No global preferences are used.
// The caller gates one switch at a time and drains old writes before activation.
@interface MoxiInkLibrary : NSObject
- (nullable instancetype)initWithRootURL:(NSURL *)rootURL
              legacyJournalURL:(NSURL *)legacyURL
               completionQueue:(dispatch_queue_t)completionQueue NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// Snapshot is returned even when a selection/entry metadata error is reported.
// Listing reads only bounded metadata and journal stat information, never marks.
- (void)refreshWithCompletion:(void (^)(MoxiInkLibrarySnapshot * _Nullable snapshot,
                                       NSError * _Nullable error))completion;

// Creates, syncs, closes and publishes a unique empty journal. Does not select
// it. On a successful result, explicitly activate its identifier. Only complete
// UUID directories are listed: .pending-* imports MUST stay private until fully
// populated, verified, synced and published. This API does not import documents.
- (void)createBlankNamed:(NSString *)displayName
             completion:(void (^)(MoxiInkLibraryEntry * _Nullable entry,
                                   NSError * _Nullable error))completion;

// Runs a synchronous, editor-validated import writer on the library worker with
// an exclusively owned new journal. Append bounded records using the native API;
// do not retain, close or use the handle asynchronously. YES means every intended
// record was accepted. NO removes only this private stage and preserves selection.
// The library also checks the native journal's clean tail before publishing. The
// caller owns payload validation, cancellation/generation checks and bounded work.
- (void)createDrawingNamed:(NSString *)displayName
                   writer:(BOOL (^)(MoxiInkJournal *journal, NSError * _Nullable * _Nullable error))writer
               completion:(void (^)(MoxiInkLibraryEntry * _Nullable entry,
                                     NSError * _Nullable error))completion;

// Opens and verifies one journal with fixed native scratch, holds its lock, then
// atomically remembers selection. Header corruption/missing/locked leave the old
// selection intact. A damaged record tail requires explicit allowReadOnly=YES.
// Open scans file bytes in O(payload) time but retains O(1) payload memory. A
// durability-uncertain error accompanies a valid session after a renamed manifest
// could not be directory-synced. Adopt or release that session deliberately.
- (void)activateIdentifier:(NSString *)identifier
            allowReadOnly:(BOOL)allowReadOnly
               completion:(void (^)(MoxiInkLibrarySession * _Nullable session,
                                     NSError * _Nullable error))completion;

#ifdef MOXI_INK_LIBRARY_TESTING
typedef NS_ENUM(NSInteger, MoxiInkLibraryTestFault) {
    MoxiInkLibraryTestNoFault,
    MoxiInkLibraryTestJournalNoSpace,
    MoxiInkLibraryTestMetadataNoSpace,
    MoxiInkLibraryTestSelectionNoSpace,
    MoxiInkLibraryTestSelectionRenameFailure,
    MoxiInkLibraryTestSelectionSyncFailure,
    MoxiInkLibraryTestPublishSyncFailure,
};
typedef NS_ENUM(NSInteger, MoxiInkLibraryTestCheckpoint) {
    MoxiInkLibraryTestBeforePublish,
    MoxiInkLibraryTestAfterPublish,
    MoxiInkLibraryTestBeforeSelection,
    MoxiInkLibraryTestAfterSelection,
};
// Synchronous test configuration; never call from the library worker.
- (void)testSetFault:(MoxiInkLibraryTestFault)fault;
- (void)testSetCheckpoint:(void (^ _Nullable)(MoxiInkLibraryTestCheckpoint))checkpoint;
#endif
@end

NS_ASSUME_NONNULL_END
