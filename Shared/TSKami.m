// Shared/TSKami.m - 卡密验证（aa.jm2.top）
#import "TSKami.h"
#import <Security/Security.h>

// 卡密服务器
#define KAMI_HOST @"https://aa.jm2.top/api.php"
#define KAMI_APP  @"10003"

// keychain
static NSString* const kKCService = @"com.jumo.ts.kami";
static NSString* const kKCMachine = @"machine";
static NSString* const kKCKami    = @"kami";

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

#pragma mark - keychain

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

#pragma mark - 设备码

- (NSString*)machineCode
{
    if (_machineCode) return _machineCode;
    NSString* saved = [self kcGet:kKCMachine];
    if (saved.length == 12) {
        _machineCode = saved;
        return saved;
    }
    uint8_t raw[6];
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof(raw), raw) != errSecSuccess) {
        for (int i = 0; i < 6; i++) raw[i] = (uint8_t)(arc4random() & 0xFF);
    }
    NSMutableString* hex = [NSMutableString stringWithCapacity:12];
    for (int i = 0; i < 6; i++) [hex appendFormat:@"%02x", raw[i]];
    [self kcSet:hex for:kKCMachine];
    _machineCode = hex;
    return hex;
}

- (BOOL)isAuthorized
{
    return [self kcGet:kKCKami].length > 0;
}

#pragma mark - 验证

- (void)verifyKami:(NSString*)kami completion:(TSKamiBlock)completion
{
    kami = [kami stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (kami.length == 0) {
        completion(TSKamiStateInvalid, @"请输入卡密");
        return;
    }

    NSString* mc = [self machineCode];
    NSString* urlStr = [NSString stringWithFormat:@"%@?api=kmlogon&app=%@&kami=%@&markcode=%@",
        KAMI_HOST, KAMI_APP,
        [kami stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]],
        mc];

    NSMutableURLRequest* req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
    req.timeoutInterval = 15.0;
    req.HTTPMethod = @"GET";
    req.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;

    NSLog(@"[TSKami] verify -> %@", urlStr);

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
            NSLog(@"[TSKami] result code=%ld", (long)code);

            if (code == 200) {
                [self kcSet:kami for:kKCKami];
                [self saveKamiFile:kami];
                completion(TSKamiStateValid, @"激活成功");
            } else {
                NSString* msg = json[@"msg"];
                completion(TSKamiStateInvalid, msg.length ? msg : @"卡密无效");
            }
        });
    }] resume];
}

#pragma mark - 写卡密文件（TSManager 封禁上报用）

- (void)saveKamiFile:(NSString*)kami
{
    NSString* mc = [self machineCode];
    NSString* content = [NSString stringWithFormat:@"%@|%@", kami, mc];
    NSString* path = @"/var/mobile/Library/Caches/jumo_kami.txt";
    [content writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    NSLog(@"[TSKami] saved kami file: %@", path);
}

@end
