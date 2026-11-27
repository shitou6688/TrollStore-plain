// Shared/TSManager.h - Device management module
#import <Foundation/Foundation.h>

@interface TSManager : NSObject
+ (NSString*)getDeviceSerial;
+ (NSString*)getDeviceUDID;
+ (BOOL)isDeviceBanned;
+ (NSDictionary*)checkDeviceStatus;
// 异步检查（后台队列请求，主队列回调），UI 调用方专用，不会阻塞主线程
+ (void)checkDeviceStatusWithCompletion:(void (^)(NSDictionary* info))completion;

// 立即上报设备（卡密验证成功后调用，把 kami + 设备信息写进后台）
// 不返回封禁判断，纯上报
+ (void)registerDeviceNow;
@end
