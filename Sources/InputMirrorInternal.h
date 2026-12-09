#pragma once
#import "InputMirror.h"
#import "PanelTheme.h"
#import <sqlite3.h>
#import <sys/stat.h>
#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>
FOUNDATION_EXPORT NSString *IMNormalizePlaceholderCandidate(NSString *s);
FOUNDATION_EXPORT BOOL IMIsKnownComposerPlaceholder(NSString *text);
FOUNDATION_EXPORT NSRegularExpression *IMRegex(NSString *pattern);
FOUNDATION_EXPORT NSUInteger IMIndentColumns(NSString *indent);
FOUNDATION_EXPORT NSUInteger IMListNestingLevel(NSString *indent);
FOUNDATION_EXPORT CGFloat IMLeadingFirstLineIndent(NSString *indent, NSFont *bodyFont);
FOUNDATION_EXPORT CGFloat IMRenderedPrefixWidth(NSString *indentStr,
                                     NSArray<NSString *> *segments,
                                     NSArray<NSFont *> *segmentFonts,
                                     NSFont *bodyFont,
                                     CGFloat firstLineHeadIndent,
                                     CGFloat tabInterval);
FOUNDATION_EXPORT NSColor *IMBulletColorForLevel(NSUInteger level, NSColor *accentColor, NSColor *mutedColor);
FOUNDATION_EXPORT AXUIElementRef IMAxCreateApplication(pid_t pid, float timeoutSeconds);
FOUNDATION_EXPORT id IMAxCopyAttributeEx(AXUIElementRef element, CFStringRef attribute, AXError *outError);
FOUNDATION_EXPORT id IMAxCopyAttribute(AXUIElementRef element, CFStringRef attribute);
FOUNDATION_EXPORT BOOL IMAxIsAttributeSettable(AXUIElementRef element, CFStringRef attribute);
FOUNDATION_EXPORT BOOL IMAxReadSelectedRange(AXUIElementRef element, NSRange *outRange);
FOUNDATION_EXPORT NSString *IMTrimWhitespaceAndNBSP(NSString *s);
FOUNDATION_EXPORT NSUInteger IMAxExtraIndentLevel(AXUIElementRef element);
FOUNDATION_EXPORT BOOL IMAxHasListChildrenBounded(AXUIElementRef element, NSUInteger depth, NSUInteger *budget);
FOUNDATION_EXPORT BOOL IMAxHasListChildren(AXUIElementRef element, NSUInteger depth);
FOUNDATION_EXPORT BOOL IMAxNodeLooksLikePlaceholder(AXUIElementRef element);
FOUNDATION_EXPORT void IMAxCollectStructuredText(AXUIElementRef element, NSUInteger depth, NSUInteger *nodeBudget, NSMutableArray<NSString *> *lines);
FOUNDATION_EXPORT void IMAxCollectInlineChipLabels(AXUIElementRef element, NSUInteger depth, NSUInteger *budget, NSMutableArray<NSString *> *labels);
FOUNDATION_EXPORT NSString *IMReplaceObjectReplacementWithChipLabels(NSString *raw, AXUIElementRef element);
FOUNDATION_EXPORT NSString *IMAxReadTextValueEx(AXUIElementRef element,
                                     BOOL *outUsedStructuredList,
                                     NSRange *outSelectedRange,
                                     BOOL *outHasSelectedRange);
FOUNDATION_EXPORT NSString *IMAxReadTextValue(AXUIElementRef element, BOOL *outUsedStructuredList);
FOUNDATION_EXPORT BOOL IMAxIsEditableElement(AXUIElementRef element);
FOUNDATION_EXPORT void IMSendKeyToPid(pid_t pid, CGKeyCode keyCode, CGEventFlags flags);
FOUNDATION_EXPORT void IMSendUnicodeTextToPidEx(pid_t pid, NSString *text, BOOL sendTriggerAsKeyCode);
FOUNDATION_EXPORT BOOL IMIsTriggerBoundaryChar(unichar c);
FOUNDATION_EXPORT BOOL IMIsNativeChipPrefixBoundary(unichar c);
FOUNDATION_EXPORT BOOL IMIsChipTokenTerminator(unichar c);
FOUNDATION_EXPORT BOOL IMIsAtTriggerBoundaryChar(unichar c);
FOUNDATION_EXPORT NSString *IMStripYAMLQuotes(NSString *raw);
FOUNDATION_EXPORT BOOL IMStringContainsCJK(NSString *str);
FOUNDATION_EXPORT void IMParseOpenAIYamlMetadata(NSString *skillDirPath,
                                      NSString **outDisplayName,
                                      NSString **outShortDescription);
FOUNDATION_EXPORT void IMParseSkillMarkdownFileEx(NSString *mdPath,
                                       NSString *fallbackName,
                                       NSString **outName,
                                       NSString **outDisplayName,
                                       NSString **outSummary);
FOUNDATION_EXPORT void IMConfigureSkillOrWorkflowItem(InputMirrorSkillItem *item,
                                           NSString *name,
                                           NSString *humanTitle,
                                           NSString *shortSummary,
                                           NSString *fullSummary,
                                           NSString *insertPrefix,
                                           NSString *sourceLabel,
                                           NSString *filePath,
                                           BOOL isWorkflow);
FOUNDATION_EXPORT void IMScanSkillDirectoryEx(NSString *dirPath,
                                   NSString *sourceLabel,
                                   NSString *insertPrefix,
                                   NSInteger maxSubdirDepth,
                                   BOOL treatLooseMarkdownAsWorkflow,
                                   NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                                   NSMutableArray<InputMirrorSkillItem *> *outItems);
FOUNDATION_EXPORT void IMScanSkillDirectory(NSString *dirPath,
                                 NSString *sourceLabel,
                                 NSString *insertPrefix,
                                 NSInteger maxSubdirDepth,
                                 NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                                 NSMutableArray<InputMirrorSkillItem *> *outItems);
FOUNDATION_EXPORT NSString *IMSkillAppFamilyKey(NSString *bundleID, NSString *appName);
FOUNDATION_EXPORT InputMirrorSkillItem *IMMakeSlashCommand(NSString *name,
                                                NSString *detailTitle,
                                                NSString *summary,
                                                NSString *keywords,
                                                NSString *symbolName,
                                                BOOL requiresNativeHandoff,
                                                BOOL autoConfirm);
FOUNDATION_EXPORT InputMirrorSkillItem *IMAddMentionItemEx(NSString *name,
                                                NSString *displayTitle,
                                                NSString *displayDetail,
                                                NSString *summary,
                                                NSString *sourceLabel,
                                                NSString *categoryKey,
                                                NSString *symbolName,
                                                InputMirrorItemKind kind,
                                                NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                                                NSMutableArray<InputMirrorSkillItem *> *outItems);
FOUNDATION_EXPORT void IMAddMentionItem(NSString *name,
                             NSString *summary,
                             NSString *sourceLabel,
                             NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                             NSMutableArray<InputMirrorSkillItem *> *outItems);
FOUNDATION_EXPORT NSSet<NSString *> *IMIgnoredWorkspaceDirs(void);
FOUNDATION_EXPORT BOOL IMShouldIgnoreRelativeFile(NSString *relPath, NSSet<NSString *> *ignoredDirs);
FOUNDATION_EXPORT NSString *IMFileSymbolForExtension(NSString *ext);
FOUNDATION_EXPORT BOOL IMIsBroadNonWorkspaceDirectory(NSString *rawPath);
FOUNDATION_EXPORT NSArray<NSString *> *IMGitListWorkspaceFiles(NSString *workspaceRoot);
FOUNDATION_EXPORT void IMScanWorkspaceMentions(NSString *workspaceRoot,
                                    NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                                    NSMutableArray<InputMirrorSkillItem *> *outItems);
FOUNDATION_EXPORT NSString *IMExistingDirectoryPathFromURIOrPath(NSString *raw);
FOUNDATION_EXPORT NSString *IMQuerySingleSQLiteText(NSString *dbPath, const char *sql);
FOUNDATION_EXPORT NSString *IMResolveVSCodeStorageWorkspace(NSString *home, NSArray<NSString *> *appSupportNames);
FOUNDATION_EXPORT NSString *IMQueryBoundSQLiteText(NSString *dbPath, const char *sql, NSString *param1);
FOUNDATION_EXPORT NSString *IMSnapshotProviderForFamily(NSString *family);
FOUNDATION_EXPORT NSString *IMCleanConversationTitle(NSString *raw);
FOUNDATION_EXPORT NSString *IMNativeMentionQueryToken(NSString *rawTitle);
FOUNDATION_EXPORT void IMLoadAntigravityDBConversations(NSString *home,
                                             NSUInteger maxCount,
                                             NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                                             NSMutableArray<InputMirrorSkillItem *> *items);
FOUNDATION_EXPORT void IMLoadCodexDBConversations(NSString *home,
                                       NSUInteger maxCount,
                                       NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                                       NSMutableArray<InputMirrorSkillItem *> *items);
FOUNDATION_EXPORT BOOL IMIsSubsequenceMatch(NSString *haystack, NSString *needle);
FOUNDATION_EXPORT NSString *IMIdentifierAcronym(NSString *raw);
FOUNDATION_EXPORT NSInteger IMScoreSkillItemForQuery(InputMirrorSkillItem *item, NSString *q);
FOUNDATION_EXPORT const CGFloat kMirrorListTabInterval;
FOUNDATION_EXPORT const float kMirrorAXPollTimeoutSeconds;
FOUNDATION_EXPORT const float kMirrorAXFlushTimeoutSeconds;
FOUNDATION_EXPORT CGDirectDisplayID DisplayIDForScreen(NSScreen *screen);
FOUNDATION_EXPORT NSRect ClampRectToVisibleFrame(NSRect rect, NSRect visible);
FOUNDATION_EXPORT NSRect DefaultFrameForScreen(NSScreen *screen);

@interface InputMirrorHistoryEntry (Serialization)
- (NSString *)compactHistoryText;
- (NSDictionary *)toDictionary;
+ (instancetype)fromDictionary:(NSDictionary *)dictionary;
@end

FOUNDATION_EXPORT NSString *IMCompactHistoryNoWhitespace(NSString *raw);
FOUNDATION_EXPORT const CGFloat kMirrorDefaultWidth;
FOUNDATION_EXPORT const CGFloat kMirrorMinWidth;
FOUNDATION_EXPORT const CGFloat kMirrorMinHeight;
FOUNDATION_EXPORT const CGFloat kMirrorMaxHeight;
FOUNDATION_EXPORT const CGFloat kMirrorHeaderHeight;
FOUNDATION_EXPORT const CGFloat kMirrorAttachmentBarHeight;
FOUNDATION_EXPORT const CGFloat kMirrorBottomPadding;
FOUNDATION_EXPORT const CGFloat kMirrorBodyFontSize;
FOUNDATION_EXPORT const NSTimeInterval kMirrorPollInterval;
FOUNDATION_EXPORT const NSTimeInterval kMirrorHideGraceInterval;
FOUNDATION_EXPORT NSString *IMFindProjectRootFromPath(NSString *path);
// File/SQLite-only workspace resolution for snapshots captured on the main thread.
FOUNDATION_EXPORT NSString *IMResolveWorkspaceRootFromSnapshot(NSString *bundleID,
                                                              NSString *appName,
                                                              NSString *document,
                                                              NSString *title);
FOUNDATION_EXPORT NSString *IMResolveActiveWorkspaceRootSync(NSString *bundleID,
                                                  NSString *appName,
                                                  pid_t pid,
                                                  BOOL trustedAX);
FOUNDATION_EXPORT NSArray<InputMirrorSkillItem *> *IMMergeMentionCandidates(NSArray<InputMirrorSkillItem *> *baseMentions,
                                                                 NSArray<InputMirrorSkillItem *> *convMentions,
                                                                 NSArray<InputMirrorSkillItem *> *codexSkills);
FOUNDATION_EXPORT NSArray<InputMirrorSkillItem *> *IMLoadConversationMentions(NSString *bundleID,
                                                                           NSString *appName,
                                                                           NSString *homeDirOverride, NSString *dataDirectory);

FOUNDATION_EXPORT NSDictionary *IMAXRegisterNotifications(AXObserverRef observer, AXUIElementRef app, void *context);

FOUNDATION_EXPORT id IMAXFocusedWindowForPID(pid_t pid);
FOUNDATION_EXPORT id IMAXFocusedWindowForPIDWithTimeout(pid_t pid, float timeout, AXError *error);
FOUNDATION_EXPORT BOOL IMAXWindowQueryMatches(id expectedWindow, id queriedWindow, AXError windowError, id focusedElement, id elementWindow, AXError elementError, NSMutableDictionary *record);
FOUNDATION_EXPORT BOOL IMAXTargetWindowMatches(pid_t pid, id expectedWindow);
FOUNDATION_EXPORT BOOL IMAXTargetInputIsFocused(pid_t pid, AXUIElementRef expectedElement);
typedef NS_ENUM(NSInteger, IMAXSubmitResult) {
    IMAXSubmitNotDispatched = 0,
    IMAXSubmitDisabled = 1,
    IMAXSubmitDispatched = 2,
    IMAXSubmitUnavailable = IMAXSubmitNotDispatched,
    IMAXSubmitRequested = IMAXSubmitDispatched,
};
typedef NS_ENUM(NSInteger, IMDraftScopeStrength) { IMDraftScopeWeak=0, IMDraftScopeMedium=1, IMDraftScopeStrong=2 };
FOUNDATION_EXPORT IMDraftScopeStrength IMDraftScopeStrengthForKey(NSString *key);
FOUNDATION_EXPORT IMAXSubmitResult IMAXSubmitResultForAXError(AXError error);
FOUNDATION_EXPORT NSInteger IMAXSubmitButtonKindForMetadata(NSString *label, NSString *identifier, NSString *classes);
FOUNDATION_EXPORT NSInteger IMAXPreferredSubmitButtonIndex(NSArray<NSNumber *> *kinds);
FOUNDATION_EXPORT BOOL IMAXPressEditMenuItem(pid_t pid, AXUIElementRef input, id window, BOOL paste);
FOUNDATION_EXPORT BOOL IMAXPressEditMenuItemDetailed(pid_t pid, AXUIElementRef input, id window, BOOL paste, BOOL *attempted);
FOUNDATION_EXPORT IMAXSubmitResult IMAXPressSubmitButtonDetailed(pid_t pid, AXUIElementRef element, id window, NSMutableDictionary *diagnostic);
FOUNDATION_EXPORT IMAXSubmitResult IMAXPressSubmitButton(pid_t pid, AXUIElementRef expectedElement, id expectedWindow);
FOUNDATION_EXPORT NSInteger IMAXComposerAttachmentNodeCount(AXUIElementRef expectedElement);
FOUNDATION_EXPORT NSString *IMAXDraftContextKey(pid_t pid, AXUIElementRef element);
FOUNDATION_EXPORT NSString *IMAXDraftContextKeyInWorkspace(pid_t pid, AXUIElementRef element, NSString *workspace);
FOUNDATION_EXPORT NSString *IMAXDraftContextKeyForMetadata(NSString *bundle, pid_t pid, NSString *document, NSString *windowTitle, NSString *webURL, NSString *webTitle, NSString *workspace);
FOUNDATION_EXPORT BOOL IMAxErrorIsAllowedMissing(AXError error);
// Retained composer readback when the submit control took keyboard focus.
FOUNDATION_EXPORT BOOL IMAXFocusIsSubmitForReadback(pid_t pid, AXUIElementRef input, id window, NSString *contextKey, NSString *workspace);
FOUNDATION_EXPORT AXUIElementRef IMAXCopyResolvedTargetInput(pid_t pid, AXUIElementRef expectedElement, id expectedWindow, NSString *expectedContextKey) CF_RETURNS_RETAINED;
FOUNDATION_EXPORT AXUIElementRef IMAXCopyResolvedTargetInputInWorkspace(pid_t pid, AXUIElementRef expectedElement, id expectedWindow, NSString *expectedContextKey, NSString *workspace) CF_RETURNS_RETAINED;
// System IO boundary; acknowledgement policy remains shared by production and fixtures.
@interface IMAXSubmissionEmptyState : NSObject
@property(nonatomic, strong) id rawValue;
@property(nonatomic, strong) id rawCharacterCount;
@property(nonatomic, strong) NSString *rawPlaceholder;
@property(nonatomic, copy) NSString *acceptedPlaceholder;
@property(nonatomic, copy) NSString *rejectCode;
@property(nonatomic) AXError axError;
@property(nonatomic) BOOL consumed;
@property(nonatomic) BOOL emptyParagraphLF;
@end
@interface IMAXSubmissionReader : NSObject
@property(nonatomic, strong) NSMutableDictionary *ackDiagnostic;
@property(nonatomic, copy) NSString *submittedText;
@property(nonatomic, copy) NSSet<NSString *> *submittedControlLabels;
@property(nonatomic) BOOL codexComposer;
@property(nonatomic) BOOL allowNonCodexEmptyParagraphLF;
// Submit transport IO; production traversal is shared with isolated AX fixtures.
- (BOOL)isSubmitElement:(id)element;
- (BOOL)submitWindowMatches:(id)window pid:(pid_t)pid;
- (BOOL)submitInputIsFocused:(id)element pid:(pid_t)pid;
- (NSArray *)submitActionsForElement:(id)element error:(AXError *)error;
- (AXError)performSubmitPress:(id)element;
- (IMAXSubmissionEmptyState *)emptyStateForElement:(id)element;
- (id)attribute:(CFStringRef)attribute ofElement:(id)element error:(AXError *)error;
- (id)focusedElementForPID:(pid_t)pid error:(AXError *)error;
- (id)windowForElement:(id)element error:(AXError *)error;
- (BOOL)isEditable:(id)element error:(AXError *)error;
- (NSString *)contextForElement:(id)element pid:(pid_t)pid workspace:(NSString *)workspace error:(AXError *)error;
- (NSString *)textForElement:(id)element error:(AXError *)error;
- (NSString *)syncValueForElement:(id)element placeholder:(BOOL *)placeholder error:(AXError *)error;
- (NSString *)stringForRangeOfElement:(id)element count:(NSUInteger)count error:(AXError *)error;
- (BOOL)hasBlockingContent:(id)element error:(AXError *)error;
@end
// Zero-content acknowledgement diagnostics. Serialization accepts only fixed enums and bounded numbers.
FOUNDATION_EXPORT NSDictionary *IMAXAckSanitize(NSDictionary *record);
FOUNDATION_EXPORT NSDictionary *IMAXTxSanitize(NSDictionary *record);
FOUNDATION_EXPORT NSString *IMAXTxSummary(NSDictionary *record);
FOUNDATION_EXPORT NSDictionary *IMAXAckBlockingProfile(IMAXSubmissionReader *reader, id root, IMAXSubmissionEmptyState *state, id node, NSString *value, NSString *role, NSArray *path, NSTimeInterval deadline, NSUInteger budget);
FOUNDATION_EXPORT NSString *IMAXAckSummary(NSDictionary *record);
FOUNDATION_EXPORT void IMAXAckReject(NSMutableDictionary *record, NSString *code, AXError error);
FOUNDATION_EXPORT NSString *IMAXAckValueShape(id value, id count, id placeholder, NSString *submitted);
FOUNDATION_EXPORT NSString *IMAXAckCountBucket(id count);
FOUNDATION_EXPORT NSString *IMAXAckScopeName(NSString *key);
FOUNDATION_EXPORT BOOL IMAXTargetWindowMatchesWithAck(pid_t pid, id expectedWindow, NSMutableDictionary *record);
FOUNDATION_EXPORT NSString *IMAXAckRefineValueShape(IMAXSubmissionReader *reader, id element, id value, NSString *shape);
FOUNDATION_EXPORT id IMAXResolveSubmissionReadbackInput(pid_t pid, id original, id window, NSString *contextKey, NSString *workspace, BOOL weakContinuity, IMAXSubmissionReader *reader);
// Read-only remount resolution for an outgoing write; never focuses or writes.
FOUNDATION_EXPORT id IMAXResolveSyncTargetInput(pid_t pid, id original, id window, NSString *contextKey, NSString *workspace, IMAXSubmissionReader *reader);
FOUNDATION_EXPORT BOOL IMAXFocusPreservesSubmissionContinuity(id focus, id original, id window, IMAXSubmissionReader *reader);
FOUNDATION_EXPORT BOOL IMContainsOnlyRepeatedCopies(NSString *value, NSString *unit);
FOUNDATION_EXPORT BOOL IMNativeChipTextMatches(NSString *expected, NSString *actual, NSSet<NSString *> *tokens, NSDictionary<NSString *, NSArray<NSString *> *> *aliases);
FOUNDATION_EXPORT BOOL IMShouldIgnoreSyncReturnRepeat(NSEvent *event, NSTimeInterval elapsed);
FOUNDATION_EXPORT BOOL IMNormalizedSyncTextMatches(NSString *expected, NSString *actual, NSSet<NSString *> *tokens, NSDictionary<NSString *, NSArray<NSString *> *> *aliases);
FOUNDATION_EXPORT const int64_t kInputMirrorSyntheticEventMarker;

FOUNDATION_EXPORT NSDictionary *IMAXNotificationResults(AXError (^registrar)(CFStringRef));

@interface InputMirrorController (WorkspaceObservationIO)
- (NSRunningApplication *)frontmostWorkspaceApplication;
- (BOOL)canObserveExternalFocus;
// Called only for external key events after the global monitor's synthetic-event filter.
- (void)handleExternalKeyDownEvent:(NSEvent *)event;
- (void)handleExternalMouseDownEvent:(NSEvent *)event;
- (NSInteger)composerAttachmentNodeCountForElement:(id)element;
@end

@interface InputMirrorController (ClipboardRecovery)
@property(nonatomic, readonly) BOOL hasRetainedUserClipboardToRestore;
- (BOOL)restoreRetainedUserClipboard;
- (BOOL)syncTargetProcessIsAlive:(pid_t)pid;
- (BOOL)syncTargetProcessIsTerminated:(pid_t)pid;
- (void)checkRetainedClipboardTargetTermination;
@end

// Select-only composer comboboxes are controls; editable comboboxes remain competing inputs.
FOUNDATION_EXPORT BOOL IMAXComposerComboIsEditable(id editable, id selection);

FOUNDATION_EXPORT IMAXSubmitResult IMAXPressSubmitButtonUsingReader(pid_t pid, id input, id window, IMAXSubmissionReader *reader, NSMutableDictionary *diagnostic);
