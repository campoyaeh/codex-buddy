#import <Foundation/Foundation.h>
// Captures a bounded tail in memory; only stable error names and counts can be exported.
@interface BoundedDiagnostics : NSObject
@property(nonatomic, readonly) NSDictionary *summary;
- (void)attachToTask:(NSTask *)task;
- (void)stop;
@end
