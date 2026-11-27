// Shared/TSKami.h - 卡密验证（aa.jm2.top，应用 10003）
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, TSKamiState) {
    TSKamiStateValid   = 0,  // 验证成功
    TSKamiStateInvalid = 1,  // 卡密无效/被禁用
    TSKamiStateNetwork = 2,  // 网络错误
};

typedef void (^TSKamiBlock)(TSKamiState state, NSString* message);

@interface TSKami : NSObject

+ (instancetype)shared;

/** 设备码（keychain 持久化，卸载重装不变） */
- (NSString*)machineCode;

/** 本地是否有激活记录（仅本地判断，不联网） */
- (BOOL)hasLocalActivation;

/** 已存卡密 */
- (NSString*)savedKami;

/** 联网验证卡密，回调主线程。空卡密直接返回 invalid */
- (void)verifyKami:(NSString*)kami completion:(TSKamiBlock)completion;

/** 用已存卡密静默重验（每次启动都调，检查是否被服务器禁用/删除） */
- (void)revalidateSavedKami:(TSKamiBlock)completion;

/** 清除激活状态 */
- (void)deactivate;

@end
