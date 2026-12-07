#pragma once
#import "InputMirror.h"
#import "InputMirrorTheme.h"
#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>
// Pure editor/model helpers. No external observation or transport dependency.
FOUNDATION_EXPORT NSRegularExpression *IMRegex(NSString *pattern);
FOUNDATION_EXPORT NSUInteger IMIndentColumns(NSString *indent);
FOUNDATION_EXPORT NSUInteger IMListNestingLevel(NSString *indent);
FOUNDATION_EXPORT NSString *IMTrimWhitespaceAndNBSP(NSString *text);
FOUNDATION_EXPORT const CGFloat kMirrorBodyFontSize;
FOUNDATION_EXPORT NSArray<NSURL *> *IMExtractDroppedOrPastedFileURLs(NSPasteboard *board);
FOUNDATION_EXPORT NSDictionary *IMInputEventSanitize(NSDictionary *record);
FOUNDATION_EXPORT NSString *IMInputKeyClass(NSEvent *event);
@interface IMInputEventJournal : NSObject
@property(nonatomic, copy, readonly) NSArray<NSDictionary *> *records;
- (void)append:(NSDictionary *)record;
@end
@interface IMTypingOverlay : NSView
@property InputMirrorStyle style;
@property NSRect caret;
@property CFTimeInterval started;
@property CGFloat duration;
@property (strong) NSTimer *frameTimer;
- (void)cancel;
- (void)startAtCaret:(NSRect)caret inView:(NSView *)view style:(InputMirrorStyle)style;
@end

@interface InputMirrorTextView ()
@property(nonatomic) BOOL performingMirrorPaste;
@property(nonatomic, copy) void (^onUserClipboardWrite)(void);
@property(nonatomic) BOOL committingComposition;
@property(nonatomic) NSTimeInterval lastPasteKeyTime;
@property(nonatomic, copy) BOOL (^onRecoverUnverified)(void);
@property InputMirrorStyle motionStyle;
@property (strong) IMTypingOverlay *typingOverlay;

- (void)applyUndoableReplacementInRange:(NSRange)range withString:(NSString *)replacement newSelection:(NSRange)newSel;
@property(nonatomic, copy) void (^onInputDiagnostic)(NSDictionary *record);
@property(nonatomic) NSRange pendingFormattingRange;
@property(nonatomic) BOOL hasPendingFormattingRange;
- (NSRange)consumeFormattingRange;
- (void)resetFormattingRange;
- (BOOL)typingMotionEnabled;
- (NSRect)mirrorCaretRectAtIndex:(NSUInteger)index;
- (void)playTypingMotionAtIndex:(NSUInteger)index;
- (BOOL)handleSmartListNewline;
- (BOOL)handleSmartListIndent:(BOOL)outdent;
- (BOOL)handleSmartListBackspace;
@end


FOUNDATION_EXPORT void IMApplyEditorFormatting(InputMirrorTextView *view, NSString *text,
    NSFont *font, NSColor *textColor, NSColor *accent, NSColor *muted, NSColor *code,
    NSRange selection, BOOL showSelection, BOOL replaceString);

FOUNDATION_EXPORT NSUInteger IMInsertionEnd(NSString *old, NSString *text, NSRange selection);
