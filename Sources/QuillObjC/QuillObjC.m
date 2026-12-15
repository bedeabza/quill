#import "QuillObjC.h"

@implementation QuillObjCException

+ (BOOL)catching:(NS_NOESCAPE void (^)(void))block error:(NSError **)error {
    @try {
        block();
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            NSString *description = [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason ?: @"no reason"];
            *error = [NSError errorWithDomain:@"QuillObjCException" code:1 userInfo:@{
                NSLocalizedDescriptionKey: description,
                @"name": exception.name,
            }];
        }
        return NO;
    }
}

@end
