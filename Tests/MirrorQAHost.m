// Test-only WebKit receiver. Never linked into the shipping application.
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>

static void WriteJSON(id value, NSString *path) {
    [[NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingPrettyPrinted error:NULL]
        writeToFile:path options:NSDataWritingAtomic error:NULL];
}

@interface MirrorQAHost : NSObject <NSApplicationDelegate, WKNavigationDelegate>
@property NSWindow *window;
@property WKWebView *webView;
@property NSString *directory;
@property NSString *lastCommand;
@property NSTimer *timer;
@property NSDictionary *pendingNavigationCommand;
@property NSString *chat;
@property NSString *navigationKey;
@property NSUInteger navigationSerial;
@end

@implementation MirrorQAHost
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    self.directory = NSProcessInfo.processInfo.environment[@"MIRROR_QA_DIRECTORY"];
    if (!self.directory.length) self.directory = [NSTemporaryDirectory() stringByAppendingPathComponent:@"foreman-mirror-qa"];
    [NSFileManager.defaultManager createDirectoryAtPath:self.directory withIntermediateDirectories:YES attributes:nil error:NULL];
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 150, 720, 460)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"Mirror QA Chat A";
    self.chat = @"A";
    self.navigationKey = @"strong|A";
    self.webView = [[WKWebView alloc] initWithFrame:self.window.contentView.bounds];
    self.webView.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    self.webView.navigationDelegate = self;
    [self.window.contentView addSubview:self.webView];
    NSMenu *main = NSMenu.new;
    NSMenuItem *app = NSMenuItem.new; [main addItem:app]; app.submenu = NSMenu.new;
    [app.submenu addItemWithTitle:@"Quit Mirror QA Host" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenuItem *edit = NSMenuItem.new; edit.title = @"Edit"; [main addItem:edit]; edit.submenu = NSMenu.new;
    [edit.submenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    [edit.submenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit.submenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    NSApp.mainMenu = main;
    NSString *htmlPath = [NSBundle.mainBundle pathForResource:@"MirrorQAHost" ofType:@"html"];
    [self.webView loadHTMLString:[NSString stringWithContentsOfFile:htmlPath encoding:NSUTF8StringEncoding error:NULL]
        baseURL:[NSURL URLWithString:@"https://mirror-qa.invalid/chat/A"]];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}
- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    self.navigationSerial++;
    WriteJSON(@{@"pid":@(NSProcessInfo.processInfo.processIdentifier), @"bundle":NSBundle.mainBundle.bundleIdentifier},
        [self.directory stringByAppendingPathComponent:@"host-ready.json"]);
    if (!self.timer) self.timer = [NSTimer scheduledTimerWithTimeInterval:0.015 target:self selector:@selector(checkCommand) userInfo:nil repeats:YES];
    if (self.pendingNavigationCommand) {
        NSDictionary *command=self.pendingNavigationCommand; self.pendingNavigationCommand=nil;
        [self evaluateCommand:command];
    }
}
- (void)evaluateCommand:(NSDictionary *)command {
    NSString *json = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:command options:0 error:NULL] encoding:NSUTF8StringEncoding];
    [self.webView evaluateJavaScript:[NSString stringWithFormat:@"qaCommand(%@)",json] completionHandler:^(id value, NSError *error) {
        NSMutableDictionary *snapshot=[value isKindOfClass:NSDictionary.class] ? [value mutableCopy] : NSMutableDictionary.new;
        snapshot[@"hostNavigationSerial"]=@(self.navigationSerial);
        WriteJSON(@{@"id":command[@"id"], @"value":snapshot, @"error":error.localizedDescription ?: @""},
            [self.directory stringByAppendingPathComponent:@"response.json"]);
    }];
}
- (void)checkCommand {
    NSData *data = [NSData dataWithContentsOfFile:[self.directory stringByAppendingPathComponent:@"command.json"]];
    NSDictionary *command = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (!command || [command[@"id"] isEqual:self.lastCommand]) return;
    self.lastCommand = command[@"id"];
    if ([command[@"action"] isEqual:@"quit"]) { [NSApp terminate:nil]; return; }
    if ([command[@"action"] isEqual:@"setup"]) {
        NSString *chat=command[@"chat"] ?: @"A";
        BOOL weak=[command[@"scope"] isEqual:@"weak"];
        NSString *navigationKey=[NSString stringWithFormat:@"%@|%@",weak ? @"weak" : @"strong",chat];
        self.window.title = weak ? @"Codex" : [@"Mirror QA Chat " stringByAppendingString:chat];
        if (![navigationKey isEqual:self.navigationKey] || [command[@"rebuild"] boolValue]) {
            self.navigationKey=navigationKey;
            self.chat=chat; self.pendingNavigationCommand=command;
            NSString *html=[NSString stringWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"MirrorQAHost" ofType:@"html"] encoding:NSUTF8StringEncoding error:NULL];
            NSString *url=weak ? @"https://mirror-qa.invalid/" : [@"https://mirror-qa.invalid/chat/" stringByAppendingString:chat];
            [self.webView loadHTMLString:html baseURL:[NSURL URLWithString:url]];
            return;
        }
    }
    [self evaluateCommand:command];
}
@end

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    MirrorQAHost *host = MirrorQAHost.new; NSApp.delegate = host; [NSApp run];
} return 0; }
