// Shared/TSKami.m - 卡密验证（aa.jm2.top，应用 10003）
#import "TSKami.h"
#import "TSManager.h"
#import <Security/Security.h>
#import <UIKit/UIKit.h>

// 卡密服务器
#define KAMI_HOST @"https://aa.jm2.top/api.php"
#define KAMI_APP  @"10003"

// UserDefaults key（卸载重装会被清空 -> 重新要求验证）

// keychain：只存设备码（重装不变，用于绑定设备）
static NSString* const kKCService = @"com.jumo.ts.kami";
static NSString* const kKCMachine = @"machine";

@implementation TSKami
{
    NSString* _machineCode;
}

+ (instancetype)shared
{
    static TSKami* s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [TSKami new]; });
    return s;
}

#pragma mark - keychain（只存设备码）

- (NSString*)kcGet:(NSString*)acct
{
    NSDictionary* q = @{
        (__bridge id)kSecClass:       (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kKCService,
        (__bridge id)kSecAttrAccount: acct,
        (__bridge id)kSecReturnData:  @YES,
        (__bridge id)kSecMatchLimit:  (__bridge id)kSecMatchLimitOne,
    };
    CFTypeRef out = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &out) != errSecSuccess || !out) return nil;
    NSData* d = (__bridge_transfer NSData*)out;
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

- (void)kcSet:(NSString*)v for:(NSString*)acct
{
    if (!v) return;
    NSDictionary* del = @{
        (__bridge id)kSecClass:       (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kKCService,
        (__bridge id)kSecAttrAccount: acct,
    };
    SecItemDelete((__bridge CFDictionaryRef)del);
    NSDictionary* add = @{
        (__bridge id)kSecClass:          (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService:    kKCService,
        (__bridge id)kSecAttrAccount:    acct,
        (__bridge id)kSecValueData:      [v dataUsingEncoding:NSUTF8StringEncoding],
        (__bridge id)kSecAttrAccessible: (__bridge id)kSecAttrAccessibleAfterFirstUnlock,
    };
    SecItemAdd((__bridge CFDictionaryRef)add, NULL);
}

#pragma mark - 设备码（UUID 格式，与后台一致）

- (NSString*)machineCode
{
    if (_machineCode) return _machineCode;

    // 1) 先读 keychain（重装不变）
    NSString* saved = [self kcGet:kKCMachine];
    if (saved.length > 0) {
        _machineCode = saved;
        return saved;
    }

    // 2) 用 identifierForVendor（UUID 格式，和后台记录的 markcode 一致）
    NSString* uuid = nil;
    @try {
        UIDevice* dev = [UIDevice currentDevice];
        NSUUID* idfv = [dev identifierForVendor];
        if (idfv) uuid = [idfv UUIDString];
    } @catch (NSException* e) {
        NSLog(@"[TSKami] identifierForVendor failed: %@", e);
    }

    // 3) 兜底：用序列号或随机 UUID
    if (uuid.length == 0) {
        uuid = [[NSUUID UUID] UUIDString];
        NSLog(@"[TSKami] fallback random UUID");
    }

    [self kcSet:uuid for:kKCMachine];
    _machineCode = uuid;
    NSLog(@"[TSKami] machineCode = %@", uuid);
    return uuid;
}

#pragma mark - 激活状态（App 沙盒文件，卸载必删）

// 激活文件路径：App 沙盒 Documents 下
// 为什么不用 UserDefaults：TrollHelper 被 TrollStore 注册成持久化助手后，
// 容器路径特殊，UserDefaults 可能在卸载重装后残留，导致不需要重新验证。
static NSString* kamiStatePath(void)
{
    NSString* doc = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                         NSUserDomainMask, YES) firstObject];
    if (!doc) doc = NSHomeDirectory();
    return [doc stringByAppendingPathComponent:@".ts_state"];
}

- (BOOL)hasLocalActivation
{
    NSString* path = kamiStatePath();
    NSString* content = [NSString stringWithContentsOfFile:path
                                                 encoding:NSUTF8StringEncoding
                                                    error:nil];
    if (content.length == 0) {
        NSLog(@"[TSKami] no local state file -> NOT activated");
        return NO;
    }
    // 格式: kami|activated
    NSArray<NSString*>* parts = [content componentsSeparatedByString:@"|"];
    if (parts.count < 2 || ![parts[1] isEqualToString:@"activated"]) {
        return NO;
    }
    if (parts[0].length == 0) return NO;
    return YES;
}

- (NSString*)savedKami
{
    NSString* path = kamiStatePath();
    NSString* content = [NSString stringWithContentsOfFile:path
                                                 encoding:NSUTF8StringEncoding
                                                    error:nil];
    if (content.length == 0) return nil;
    NSArray<NSString*>* parts = [content componentsSeparatedByString:@"|"];
    return (parts.count >= 1 && parts[0].length > 0) ? parts[0] : nil;
}

- (void)deactivate
{
    [[NSFileManager defaultManager] removeItemAtPath:kamiStatePath() error:nil];
    NSLog(@"[TSKami] deactivated (state file removed)");
}

// 用已存卡密静默重验：服务器禁用/删除卡密后，重启就会被拦
- (void)revalidateSavedKami:(TSKamiBlock)completion
{
    NSString* saved = [self savedKami];
    if (saved.length == 0) {
        completion(TSKamiStateInvalid, @"未激活");
        return;
    }
    [self verifyKami:saved completion:completion];
}

#pragma mark - 验证

- (void)verifyKami:(NSString*)kami completion:(TSKamiBlock)completion
{
    // 空卡密防护
    NSString* raw = [kami stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (raw.length == 0) {
        completion(TSKamiStateInvalid, @"请输入卡密");
        return;
    }

    NSString* mc = [self machineCode];
    NSString* encKami = [raw stringByAddingPercentEncodingWithAllowedCharacters:
                         [NSCharacterSet URLQueryAllowedCharacterSet]];

    NSString* urlStr = [NSString stringWithFormat:@"%@?api=kmlogon&app=%@&kami=%@&markcode=%@",
        KAMI_HOST, KAMI_APP, encKami, mc];

    NSMutableURLRequest* req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
    req.timeoutInterval = 15.0;
    req.HTTPMethod = @"GET";
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;

    NSLog(@"[TSKami] verify app=%@ markcode=%@", KAMI_APP, mc);

    [[[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData* data, NSURLResponse* resp, NSError* err)
    {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (err || !data) {
                completion(TSKamiStateNetwork, @"网络错误，请重试");
                return;
            }
            NSDictionary* json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if (![json isKindOfClass:[NSDictionary class]]) {
                completion(TSKamiStateNetwork, @"服务器返回异常");
                return;
            }

            NSInteger code = [json[@"code"] integerValue];
            NSLog(@"[TSKami] code=%ld", (long)code);

            if (code == 200) {
                // 激活成功：写 App 沙盒状态文件（卸载必删）+ 写卡密文件（封禁上报用）
                [self saveStateFile:raw];
                [self saveKamiFile:raw];

                // 立即上报设备（把 kami + serial + markcode 写进后台）
                [TSManager registerDeviceNow];

                completion(TSKamiStateValid, @"激活成功");
            } else {
                NSString* msg = json[@"msg"];
                completion(TSKamiStateInvalid, msg.length ? msg : @"卡密无效");
            }
        });
    }] resume];
}

#pragma mark - 写状态文件（App 沙盒，卸载必删）

- (void)saveStateFile:(NSString*)kami
{
    NSString* content = [NSString stringWithFormat:@"%@|activated", kami];
    NSError* err = nil;
    BOOL ok = [content writeToFile:kamiStatePath()
                        atomically:YES
                          encoding:NSUTF8StringEncoding
                             error:&err];
    NSLog(@"[TSKami] state file write %@: %@", ok ? @"OK" : @"FAIL", err);
}

#pragma mark - 写卡密文件（TSManager 封禁上报用）

- (void)saveKamiFile:(NSString*)kami
{
    NSString* content = [NSString stringWithFormat:@"%@|%@", kami, [self machineCode]];
    NSString* path = @"/var/mobile/Library/Caches/jumo_kami.txt";
    [content writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSLog(@"[TSKami] kami file saved");
}

@end
