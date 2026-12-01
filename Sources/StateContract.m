#import "StateContract.h"
#include <math.h>
NSString *TaskDismissalKey(id turn, NSString *status) {
    NSString *text = [turn isKindOfClass:NSString.class] ? turn : @"";
    if ([status isEqual:@"completed"]) return [text stringByAppendingString:@":completed"];
    if ([status isEqual:@"running"]) return [text stringByAppendingString:@":running"];
    return text;
}
static NSTimeInterval EpochSeconds(double value) {
    if (!isfinite(value) || value < 0 || value > 1e20) return 0;
    if (value > 1e17) return value / 1e9;
    if (value > 1e14) return value / 1e6;
    return value > 1e11 ? value / 1000 : value;
}

NSTimeInterval TaskParseTimestamp(id value) {
    if ([value isKindOfClass:NSNumber.class]) {
        if (CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return 0;
        return EpochSeconds([value doubleValue]);
    }
    if (![value isKindOfClass:NSString.class]) return 0;
    NSString *text = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSScanner *scanner = [NSScanner scannerWithString:text];
    double number;
    if ([scanner scanDouble:&number] && scanner.isAtEnd) return EpochSeconds(number);
    text = [text stringByReplacingOccurrencesOfString:@" " withString:@"T"];
    if ([text hasSuffix:@"z"]) text = [[text substringToIndex:text.length-1] stringByAppendingString:@"Z"];
    text = [text stringByReplacingOccurrencesOfString:@"([+-][0-9]{2})([0-9]{2})$" withString:@"$1:$2"
                                              options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
    if ([text containsString:@"T"] && [text rangeOfString:@"(Z|[+-][0-9]{2}:[0-9]{2})$" options:NSRegularExpressionSearch].location == NSNotFound)
        text = [text stringByAppendingString:@"Z"];
    NSISO8601DateFormatter *formatter = NSISO8601DateFormatter.new;
    formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
    NSDate *date = [formatter dateFromString:text];
    if (!date) { formatter.formatOptions = NSISO8601DateFormatWithInternetDateTime; date = [formatter dateFromString:text]; }
    return date ? date.timeIntervalSince1970 : 0;
}
