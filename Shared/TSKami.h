// Shared/TSKami.h - 卡密验证（aa.jm2.top，应用 10003）
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, TSKamiState) {
    TSKamiStateValid   = 0,  // 验证成功
    TSKamiStateInvalid = 1,  // 卡密无效
    TSKamiStateNetwork = 2,  // 网络错误
};

typedef void (^TSKamiBlock)(TSKamiState state, NSString* message);

@interface TSKami : NSObject

+ (instancetype)shared;

/** 设备码（keychain 持久化，卸载重装不变） */
- (NSString*)machineCode;

/** 是否已激活：读 UserDefaults 的 isActivated（卸载重装后清空，需重新验证） */
- (BOOL)isAuthorized;

/** 联网验证卡密，回调主线程。空卡密直接返回 invalid */
- (void)verifyKami:(NSString*)kami completion:(TSKamiBlock)completion;

/** 清除激活状态（调试用） */
- (void)deactivate;

@end
