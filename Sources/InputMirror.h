#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, InputMirrorStyle) {
    InputMirrorStyleGlass = 0,
    // Retired settings IDs 1–3 are reserved.
    InputMirrorStylePrinter = 4,
    InputMirrorStyleKraft = 5,
    InputMirrorStyleBlueprint = 6,
    InputMirrorStyleVinyl = 7,
};

FOUNDATION_EXPORT NSArray<NSString *> *InputMirrorStyleTitles(void);
FOUNDATION_EXPORT NSArray<NSNumber *> *InputMirrorStyleIDs(void);
FOUNDATION_EXPORT InputMirrorStyle IMResolvedMirrorStyle(NSInteger savedID);

FOUNDATION_EXPORT BOOL InputMirrorIsSupportedAIApp(NSString * _Nullable bundleID,
                                                   NSString * _Nullable appName);
FOUNDATION_EXPORT BOOL InputMirrorIsIDEApp(NSString * _Nullable bundleID,
                                           NSString * _Nullable appName);
FOUNDATION_EXPORT BOOL InputMirrorIsAppExcluded(NSString * _Nullable bundleID,
                                                NSString * _Nullable appName,
                                                BOOL excludeIDEs,
                                                NSSet<NSString *> * _Nullable excludedTokens);

FOUNDATION_EXPORT BOOL InputMirrorIsPlaceholderText(NSString * _Nullable text,
                                                    NSString * _Nullable placeholderAttr,
                                                    NSString * _Nullable descriptionAttr,
                                                    NSString * _Nullable titleAttr,
                                                    NSRange selection);

FOUNDATION_EXPORT BOOL InputMirrorIsSecureMetadata(NSString * _Nullable role,
                                                   NSString * _Nullable subrole,
                                                   NSString * _Nullable roleDescription,
                                                   BOOL isProtected);

FOUNDATION_EXPORT BOOL InputMirrorIsEditableMetadata(NSString * _Nullable role,
                                                     NSString * _Nullable subrole,
                                                     NSString * _Nullable roleDescription,
                                                     BOOL isProtected,
                                                     BOOL editableAttr,
                                                     BOOL valueSettable,
                                                     BOOL hasSelectedRange);

FOUNDATION_EXPORT NSRect InputMirrorRestoredFrame(NSRect savedFrame,
                                                  CGDirectDisplayID savedScreenID,
                                                  NSArray<NSScreen *> *screens,
                                                  NSScreen * _Nullable fallbackScreen);

FOUNDATION_EXPORT CGFloat InputMirrorTargetHeightForContentHeight(CGFloat contentHeight);

FOUNDATION_EXPORT NSString *InputMirrorSummaryText(NSString * _Nullable text);

FOUNDATION_EXPORT NSAttributedStringKey const InputMirrorListBulletLevelAttributeName;
FOUNDATION_EXPORT NSAttributedStringKey const InputMirrorListBulletColorAttributeName;
FOUNDATION_EXPORT NSAttributedStringKey const InputMirrorChipColorAttributeName;
FOUNDATION_EXPORT NSAttributedStringKey const InputMirrorChipFillColorAttributeName;

FOUNDATION_EXPORT NSAttributedString *InputMirrorFormatAttributedText(NSString * _Nullable text,
                                                                      NSFont *baseFont,
                                                                      NSColor *textColor,
                                                                      NSColor *accentColor,
                                                                      NSColor *mutedColor,
                                                                      NSColor *codeBgColor,
                                                                      NSRange mirrorSelection,
                                                                      BOOL showMirrorSelection);

typedef struct {
    BOOL active;
    NSRange tokenRange;
    unichar triggerChar;
} InputMirrorSkillTrigger;

typedef NS_ENUM(NSInteger, InputMirrorItemKind) {
    InputMirrorItemKindSkill = 0,
    InputMirrorItemKindSlashCommand,
    InputMirrorItemKindWorkflow,
    InputMirrorItemKindFile,
    InputMirrorItemKindFolder,
    InputMirrorItemKindConversation,
    InputMirrorItemKindMCP,
    InputMirrorItemKindRule,
    InputMirrorItemKindAgent,
    InputMirrorItemKindContext,
    InputMirrorItemKindNativeHandoff,
    InputMirrorItemKindHistoryAction,
};

FOUNDATION_EXPORT const NSTimeInterval InputMirrorHistoryRetentionSeconds;

@interface InputMirrorHistoryEntry : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *text;
@property(nonatomic, copy) NSString *appName;
@property(nonatomic, copy) NSString *bundleID;
@property(nonatomic) NSTimeInterval createdAt;
@property(nonatomic) NSTimeInterval updatedAt;
@property(nonatomic) BOOL wasSent;
@property(nonatomic) BOOL manualRecoveryOnly;
@property(nonatomic, copy) NSString *scopeKey;
@property(nonatomic, copy) NSString *scopeStrength;
@end

@interface InputMirrorSkillItem : NSObject
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSString *displayTitle;
@property(nonatomic, copy) NSString *displayDetail;
@property(nonatomic, copy) NSString *summary;
@property(nonatomic, copy) NSString *insertPrefix;
@property(nonatomic, copy) NSString *sourceLabel;
@property(nonatomic, copy) NSString *categoryKey;
@property(nonatomic, copy) NSString *searchKeywords;
@property(nonatomic, copy) NSString *symbolName;
@property(nonatomic, copy, nullable) NSString *filePath;
@property(nonatomic) double recencyScore;
@property(nonatomic) InputMirrorItemKind itemKind;
@property(nonatomic) BOOL isNativeHandoffAction;
@property(nonatomic) BOOL requiresNativeHandoff;
@property(nonatomic) BOOL autoConfirmOnNativeHandoff;
@end

@interface InputMirrorSyncSegment : NSObject
@property(nonatomic) BOOL isNativeChip;
@property(nonatomic) unichar triggerChar;
@property(nonatomic, copy) NSString *text;
@property(nonatomic) BOOL consumesTrailingSpace;
@end

@interface InputMirrorAttachment : NSObject
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, strong) NSURL *fileURL;
@property(nonatomic, copy) NSString *displayName;
@property(nonatomic, copy) NSString *sizeLabel;
@property(nonatomic) BOOL isImage;
@property(nonatomic) BOOL isTemporaryFile;
@property(nonatomic, strong, nullable) NSImage *thumbnail;
@end

FOUNDATION_EXPORT NSArray<InputMirrorSyncSegment *> *InputMirrorBuildSyncSegments(NSString * _Nullable text,
                                                                                  NSSet<NSString *> * _Nullable confirmedChipTokens);

FOUNDATION_EXPORT InputMirrorSkillTrigger InputMirrorParseSkillTrigger(NSString * _Nullable text,
                                                                       NSRange selection,
                                                                       NSString * _Nullable * _Nullable outQuery);

FOUNDATION_EXPORT NSArray<InputMirrorSkillItem *> *InputMirrorLoadSlashCommandsForApp(NSString * _Nullable bundleID,
                                                                                      NSString * _Nullable appName);

FOUNDATION_EXPORT NSArray<InputMirrorSkillItem *> *InputMirrorLoadSkillsForApp(NSString * _Nullable bundleID,
                                                                               NSString * _Nullable appName,
                                                                               NSString * _Nullable homeDirOverride);

FOUNDATION_EXPORT NSArray<InputMirrorSkillItem *> *InputMirrorLoadSkillsForAppInWorkspace(NSString * _Nullable bundleID,
                                                                                          NSString * _Nullable appName,
                                                                                          NSString * _Nullable workspaceRoot,
                                                                                          NSString * _Nullable homeDirOverride);

FOUNDATION_EXPORT NSString * _Nullable InputMirrorResolveWorkspaceRootForApp(NSString * _Nullable bundleID,
                                                                             NSString * _Nullable appName,
                                                                             NSString * _Nullable homeDirOverride);

FOUNDATION_EXPORT NSArray<InputMirrorSkillItem *> *InputMirrorLoadMentionsForApp(NSString * _Nullable bundleID,
                                                                                 NSString * _Nullable appName,
                                                                                 NSString * _Nullable workspaceRoot);

FOUNDATION_EXPORT NSArray<InputMirrorSkillItem *> *InputMirrorLoadExtraMentionsForApp(NSString * _Nullable bundleID,
                                                                                      NSString * _Nullable appName,
                                                                                      NSString * _Nullable workspaceRoot,
                                                                                      NSString * _Nullable homeDirOverride);

FOUNDATION_EXPORT NSArray<InputMirrorSkillItem *> *InputMirrorLoadConversationMentionsForApp(NSString * _Nullable bundleID,
                                                                                             NSString * _Nullable appName,
                                                                                             NSString * _Nullable homeDirOverride);

FOUNDATION_EXPORT NSArray<InputMirrorSkillItem *> *InputMirrorFilterSkills(NSArray<InputMirrorSkillItem *> *skills,
                                                                           NSString * _Nullable query);

@interface InputMirrorPanel : NSPanel
@end

@interface InputMirrorTextView : NSTextView
@property(nonatomic) BOOL mirrorCaretVisible;
@property(nonatomic) BOOL mirrorCaretBlinkOn;
@property(nonatomic) NSRange mirrorSelectionRange;
@property(nonatomic, strong, nullable) NSColor *mirrorCaretColor;
@property(nonatomic, copy, nullable) NSString *mirrorPlaceholder;
@property(nonatomic, strong, nullable) NSColor *mirrorPlaceholderColor;
@property(nonatomic, readonly) BOOL showingMirrorPlaceholder;
@property(nonatomic, copy, nullable) void (^onSubmit)(void);
@property(nonatomic, copy, nullable) void (^onCancelEdit)(void);
@property(nonatomic, copy, nullable) void (^onCompositionChanged)(void);
@property(nonatomic, copy, nullable) BOOL (^onSkillMenuKeyDown)(NSEvent *event);
@property(nonatomic, copy, nullable) BOOL (^onAtomicChipBackspace)(void);
@property(nonatomic, copy, nullable) void (^onNativeSlashHandoffShortcut)(void);
@property(nonatomic, copy, nullable) void (^onNativeMentionHandoffShortcut)(void);
@property(nonatomic, copy, nullable) void (^onOpenAttachmentPickerShortcut)(void);
@property(nonatomic, copy, nullable) void (^onToggleHistoryShortcut)(void);
@property(nonatomic, copy, nullable) NSMenu * _Nullable (^onBuildHistoryContextMenu)(NSMenu * _Nullable baseMenu);
@property(nonatomic, copy, nullable) BOOL (^onPasteFileURLs)(NSArray<NSURL *> *urls);
@property(nonatomic, copy, nullable) BOOL (^onPasteImage)(NSImage *image);
@property(nonatomic, copy, nullable) void (^onDragHoverChanged)(BOOL hovering);
@end

@interface InputMirrorController : NSObject <NSWindowDelegate, NSTextViewDelegate>
@property(nonatomic, copy, readonly) NSDictionary *axNotificationDiagnostics;
@property(nonatomic, copy) void (^onHistorySaveError)(NSError *error);
@property(nonatomic) BOOL enabled;
@property(nonatomic) BOOL previewMode;
@property(nonatomic) BOOL excludeIDEs;
@property(nonatomic, copy) NSSet<NSString *> *excludedAppTokens;
@property(nonatomic) InputMirrorStyle style;
@property(nonatomic, readonly) BOOL visible;
@property(nonatomic, readonly) BOOL skillMenuVisible;
@property(nonatomic, readonly) NSUInteger visibleSkillMenuRowCount;
@property(nonatomic, readonly) BOOL explicitlyDismissed;
@property(nonatomic, copy, readonly) NSString *activeSkillMenuCategoryKey;
@property(nonatomic, copy, readonly) NSArray<NSString *> *availableSkillMenuCategories;
@property(nonatomic, copy, readonly) NSSet<NSString *> *confirmedChipTokens;
@property(nonatomic, copy, readonly) NSArray<InputMirrorAttachment *> *pendingAttachments;
@property(nonatomic, readonly) BOOL lastNativeHandoffAutoConfirmed;
@property(nonatomic, readonly) BOOL awaitingUserClickAfterJump;
@property(nonatomic, readonly) BOOL hasUnsyncedEdits;
@property(nonatomic, readonly) BOOL historyPanelVisible;
@property(nonatomic, readonly) NSArray<NSValue *> *visibleWindowFrames;
@property(nonatomic, readonly) BOOL hasUnreadArchivedDraft;
@property(nonatomic, copy) NSString *historyStoragePath;
@property(nonatomic, copy, readonly) NSArray<InputMirrorHistoryEntry *> *historyEntries;
@property(nonatomic, copy, readonly) NSArray<InputMirrorHistoryEntry *> *filteredHistoryEntries;
@property(nonatomic, copy, readonly) NSString *activeHistoryFilterKey;
@property(nonatomic, strong, readonly) NSView *historyQuickEntryView;
@property(nonatomic, strong, readonly) InputMirrorPanel *panel;
@property(nonatomic, strong, readonly) InputMirrorTextView *textView;
@property(nonatomic, copy, readonly) NSString *mirroredText;
@property(nonatomic, readonly) NSRange mirroredSelection;
@property(nonatomic, copy, readonly) NSString *targetAppName;
@property(nonatomic, copy, readonly) NSString *targetBundleID;
@property(nonatomic, copy, nullable) NSArray<InputMirrorSkillItem *> *overrideSkillsForTesting;
@property(nonatomic, copy, nullable) NSArray<InputMirrorSkillItem *> *overrideSlashCommandsForTesting;
@property(nonatomic, copy, nullable) NSArray<InputMirrorSkillItem *> *overrideMentionsForTesting;
@property(nonatomic, copy, nullable) NSString *overrideWorkspaceRootForTesting;
@property(nonatomic, copy) NSString *defaultsKeyPrefix;
@property(nonatomic, copy, nullable) void (^onSyncBack)(NSString *text, BOOL shouldSend);
@property(nonatomic, copy, nullable) void (^onSyncAttachmentsBack)(NSArray<InputMirrorAttachment *> *attachments, BOOL shouldSend);
@property(nonatomic, copy, nullable) void (^onNativeSlashHandoff)(NSString *text);
@property(nonatomic, copy, nullable) void (^onNativeMentionHandoff)(NSString *text);
@property(nonatomic, copy, readonly) NSDictionary *syncDiagnostics;

- (instancetype)init;
- (instancetype)initWithDataDirectory:(NSString * _Nullable)dataDirectory;
- (void)showPreviewSample;
- (void)resetSavedPosition;
- (void)toggleHistoryPanel:(id _Nullable)sender;
- (void)showHistoryPanel;
- (void)hideHistoryPanel;
- (void)selectHistoryFilter:(NSString *)filterKey;
- (InputMirrorHistoryEntry * _Nullable)recordHistoryText:(NSString *)text
                                                 appName:(NSString * _Nullable)appName
                                                bundleID:(NSString * _Nullable)bundleID
                                                 wasSent:(BOOL)wasSent
                                               timestamp:(NSTimeInterval)timestamp;
- (BOOL)copyHistoryEntryAtIndex:(NSUInteger)index;
- (BOOL)applyHistoryEntryAtIndex:(NSUInteger)index replaceExisting:(BOOL)replaceExisting;
- (BOOL)removeHistoryEntryWithID:(NSString *)identifier;
- (NSUInteger)pruneExpiredHistoryEntriesWithReferenceTime:(NSTimeInterval)nowEpoch;
- (NSUInteger)clearSentHistoryEntries;
- (NSUInteger)clearHistoryEntriesOlderThanInterval:(NSTimeInterval)ageSeconds referenceTime:(NSTimeInterval)nowEpoch;
- (NSUInteger)clearAllHistoryEntries;
- (BOOL)addAttachmentFromFileURL:(NSURL *)fileURL;
- (BOOL)addAttachmentFromImage:(NSImage *)image suggestedName:(NSString * _Nullable)suggestedName;
- (void)removeAttachmentAtIndex:(NSUInteger)index;
- (void)clearAttachments;
- (void)openAttachmentPicker:(id _Nullable)sender;
- (void)updateMirroredText:(NSString *)text
                 selection:(NSRange)selection
                   appName:(NSString *)appName
                   appIcon:(NSImage * _Nullable)appIcon;
- (void)adjustHeightToFitContentAnimated:(BOOL)animated;
- (void)syncAndSend;
- (void)handoffToNativeSlashMenu;
- (void)handoffToNativeMentionMenu;
- (void)dismissTemporarily;
- (void)suppressAutoPopupUntilNextClick;
- (void)handleExternalMouseClick;
- (void)handleActiveSpaceChange;
- (BOOL)reconcileExternalFocusText:(NSString *)text
                         selection:(NSRange)selection
                          bundleID:(NSString *)bundleID
                           appName:(NSString *)appName
                               pid:(pid_t)pid
                           appIcon:(NSImage * _Nullable)appIcon
                        sameTarget:(BOOL)sameTarget;
- (NSString * _Nullable)savedDraftTextForBundleID:(NSString *)bundleID appName:(NSString *)appName pid:(pid_t)pid;
- (void)stop;
@end

NS_ASSUME_NONNULL_END
