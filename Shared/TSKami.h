// Shared/TSKami.h - 卡密验证（aa.jm2.top）
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, TSKamiState) {
    TSKamiStateValid        = 0,  // 验证成功
    TSKamiStateNotActivated = 1,  // 未激活
    TSKamiStateInvalid      = 2,  // 卡密无效
    TSKamiStateNetwork      = 3,  // 网络错误
};

typedef void (^TSKamiBlock)(TSKamiState state, NSString* message);

@interface TSKami : NSObject

+ (instancetype)shared;

/** 设备码（12 位 hex，存 keychain，重装不变） */
- (NSString*)machineCode;

/** 是否已激活（keychain 缓存） */
- (BOOL)isAuthorized;

/** 联网验证卡密，回调主线程 */
- (void)verifyKami:(NSString*)kami completion:(TSKamiBlock)completion;

/** 验证成功后写卡密文件，供 TSManager 封禁上报用 */
- (void)saveKamiFile:(NSString*)kami;

@end
