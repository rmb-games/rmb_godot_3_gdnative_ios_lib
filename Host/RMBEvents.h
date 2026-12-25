#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// For hosts with their own app/scene or notification delegates. Call on the main thread.
@interface RMBEvents : NSObject
+ (void)openURL:(NSURL *)url;
+ (void)apnsToken:(NSData *)token;
+ (void)apnsError:(NSError *)error;
+ (void)received:(NSDictionary *)message;
+ (void)tapped:(NSDictionary *)message;
+ (void)messagingToken:(NSString *)token;
+ (void)logLine:(NSString *)line;
@end
NS_ASSUME_NONNULL_END
