#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// AVFAudio reports some failures (a tap format that no longer matches the
/// input hardware, a graph change mid-route-switch) by raising an Objective-C
/// exception. Swift cannot catch those, so they abort the app; this turns one
/// into an NSError instead.
@interface QuillObjCException : NSObject
/// Runs `block`; an NSException it raises becomes an error in the
/// "QuillObjCException" domain whose description is the exception's name and reason.
+ (BOOL)catching:(NS_NOESCAPE void (^)(void))block error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
