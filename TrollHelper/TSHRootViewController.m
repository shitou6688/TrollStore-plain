#import "TSHRootViewController.h"
#import <TSUtil.h>
#import <TSPresentationDelegate.h>
#import "TSManager.h"
#import "TSKami.h"

// ===== 远程文案配置地址：改这个文件内容即可热更新底部文案 =====
// 内容为空(0字节) → 隐藏文案；有内容 → 显示远程内容；拉取失败 → 用本地缓存或默认文案
#define REMOTE_CREDITS_URL @"https://www.modelscope.cn/datasets/qwer1234561476/jumo/resolve/master/ad.txt"

static NSString* _remoteCredits = nil; // nil=未知, @""=远程要求隐藏, 有值=显示远程内容

static NSString* creditsCachePath(void)
{
	NSString* cachesDir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) firstObject];
	return [cachesDir stringByAppendingPathComponent:@"ts_credits.txt"];
}

@implementation TSHRootViewController

- (BOOL)isTrollStore
{
	return NO;
}

- (void)viewDidLoad
{
	[super viewDidLoad];

	TSPresentationDelegate.presentationViewController = self;

	// ===== Device Ban Check（异步，不阻塞主线程）=====
	[TSManager checkDeviceStatusWithCompletion:^(NSDictionary *banInfo) {
		if ([banInfo[@"status"] isEqualToString:@"banned"])
		{
			NSString *action = banInfo[@"ban_action"] ?: @"disable";
			NSString *reason = banInfo[@"ban_reason"] ?: @"";
			NSLog(@"[BanCheck] TrollHelper BANNED action=%@ reason=%@", action, reason);

			dispatch_async(dispatch_get_main_queue(), ^{
				if ([action isEqualToString:@"uninstall_all"]) {
					spawnRoot(rootHelperPath(), @[@"uninstall-trollstore"], nil, nil);
					exit(0);
				} else if ([action isEqualToString:@"uninstall_ts"]) {
					spawnRoot(rootHelperPath(), @[@"uninstall-trollstore", @"preserve-apps"], nil, nil);
					exit(0);
				} else {
					UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"巨魔商店已禁用" message:reason preferredStyle:UIAlertControllerStyleAlert];
					[alert addAction:[UIAlertAction actionWithTitle:@"确认" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
						exit(0);
					}]];
					[self presentViewController:alert animated:YES completion:nil];
				}
			});
			return;
		}

		// 未封禁 → 主线程处理卡密
		dispatch_async(dispatch_get_main_queue(), ^{
			if (![[TSKami shared] hasLocalActivation]) {
				// 本地没激活记录 → 直接弹卡密
				__weak typeof(self) ws = self;
				[self ts_presentKamiGate:^{
					__strong typeof(ws) ss = ws;
					if (ss) [ss reloadSpecifiers];
				}];
			} else {
				// 本地有激活记录 → 必须联网重验一次
				// 服务器禁用/删除卡密后，这里会被拦下来
				[[TSKami shared] revalidateSavedKami:^(TSKamiState st, NSString* msg) {
					if (st == TSKamiStateValid) {
						return;  // 验证通过，正常进主界面
					}
					// 卡密失效（禁用/删除/过期）→ 清本地激活，重新弹窗
					NSLog(@"[TSKami] revalidate failed: %@", msg);
					[[TSKami shared] deactivate];
					__weak typeof(self) ws = self;
					[self ts_presentKamiGate:^{
						__strong typeof(ws) ss = ws;
						if (ss) [ss reloadSpecifiers];
					}];
				}];
			}
		});
	}];

	// 远程热更新底部文案
	[self _fetchRemoteCredits];

	// 定时5分钟自动检查设备状态
	[NSTimer scheduledTimerWithTimeInterval:300 target:self selector:@selector(_periodicBanCheck) userInfo:nil repeats:YES];

	// 从后台回到前台时也自动检查
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_periodicBanCheck) name:UIApplicationWillEnterForegroundNotification object:nil];

	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadSpecifiers) name:UIApplicationWillEnterForegroundNotification object:nil];

	fetchLatestTrollStoreVersion(^(NSString* latestVersion)
	{
		NSString* currentVersion = [self getTrollStoreVersion];
		NSComparisonResult result = [currentVersion compare:latestVersion options:NSNumericSearch];
		if(result == NSOrderedAscending)
		{
			_newerVersion = latestVersion;
			dispatch_async(dispatch_get_main_queue(), ^
			{
				[self reloadSpecifiers];
			});
		}
	});
}

- (void)_fetchRemoteCredits
{
	NSURL* url = [NSURL URLWithString:REMOTE_CREDITS_URL];
	if(!url) return;
	NSURLSessionDataTask* task = [[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData* data, NSURLResponse* response, NSError* error)
	{
		BOOL fetchOK = NO;
		NSString* text = nil;
		if(data && !error && [response isKindOfClass:[NSHTTPURLResponse class]])
		{
			if(((NSHTTPURLResponse*)response).statusCode == 200)
			{
				text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
				text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
				fetchOK = YES;
			}
		}

		if(fetchOK)
		{
			if(text.length)
			{
				// 远程有内容 → 显示并缓存
				[text writeToFile:creditsCachePath() atomically:YES encoding:NSUTF8StringEncoding error:nil];
				_remoteCredits = text;
			}
			else
			{
				// 远程为空 → 隐藏文案，清除缓存
				[[NSFileManager defaultManager] removeItemAtPath:creditsCachePath() error:nil];
				_remoteCredits = @"";
			}
		}
		// 拉取失败：保持 nil，走本地缓存或默认文案，不刷新

		dispatch_async(dispatch_get_main_queue(), ^
		{
			if(fetchOK)
			{
				[self reloadSpecifiers];
			}
		});
	}];
	[task resume];
}

- (NSMutableArray*)specifiers
{
	if(!_specifiers)
	{
		_specifiers = [NSMutableArray new];

		// 底部文案：优先远程热更新内容，其次本地缓存，最后默认文案
		NSString* credits = @"-基于作者正版优化汉化-\n\n-开发定制-合作代理-零售批发-\n联系V：jumo668888";
		if(_remoteCredits)
		{
			credits = _remoteCredits.length ? _remoteCredits : nil;
		}
		else
		{
			NSString* cached = [NSString stringWithContentsOfFile:creditsCachePath() encoding:NSUTF8StringEncoding error:nil];
			if(cached.length)
			{
				credits = cached;
			}
		}

		PSSpecifier* infoGroupSpecifier = [PSSpecifier emptyGroupSpecifier];
		infoGroupSpecifier.name = @"信息";
		[_specifiers addObject:infoGroupSpecifier];

		PSSpecifier* infoSpecifier = [PSSpecifier preferenceSpecifierNamed:@"巨魔商店"
											target:self
											set:nil
											get:@selector(getTrollStoreInfoString)
											detail:nil
											cell:PSTitleValueCell
											edit:nil];
		infoSpecifier.identifier = @"info";
		[infoSpecifier setProperty:@YES forKey:@"enabled"];

		[_specifiers addObject:infoSpecifier];

		BOOL isInstalled = trollStoreAppPath();

		if(_newerVersion && isInstalled)
		{
			// Update TrollStore
			PSSpecifier* updateTrollStoreSpecifier = [PSSpecifier preferenceSpecifierNamed:[NSString stringWithFormat:@"更新巨魔商店到 %@", _newerVersion]
										target:self
										set:nil
										get:nil
										detail:nil
										cell:PSButtonCell
										edit:nil];
			updateTrollStoreSpecifier.identifier = @"updateTrollStore";
			[updateTrollStoreSpecifier setProperty:@YES forKey:@"enabled"];
			updateTrollStoreSpecifier.buttonAction = @selector(updateTrollStorePressed);
			[_specifiers addObject:updateTrollStoreSpecifier];
		}

		PSSpecifier* lastGroupSpecifier;

		PSSpecifier* utilitiesGroupSpecifier = [PSSpecifier emptyGroupSpecifier];
		[_specifiers addObject:utilitiesGroupSpecifier];

		lastGroupSpecifier = utilitiesGroupSpecifier;

		if(isInstalled || trollStoreInstalledAppContainerPaths().count)
		{
			PSSpecifier* refreshAppRegistrationsSpecifier = [PSSpecifier preferenceSpecifierNamed:@"刷新应用注册"
												target:self
												set:nil
												get:nil
												detail:nil
												cell:PSButtonCell
												edit:nil];
			refreshAppRegistrationsSpecifier.identifier = @"refreshAppRegistrations";
			[refreshAppRegistrationsSpecifier setProperty:@YES forKey:@"enabled"];
			refreshAppRegistrationsSpecifier.buttonAction = @selector(refreshAppRegistrationsPressed);
			[_specifiers addObject:refreshAppRegistrationsSpecifier];
		}
		if(isInstalled)
		{
			PSSpecifier* uninstallTrollStoreSpecifier = [PSSpecifier preferenceSpecifierNamed:@"卸载巨魔商店"
										target:self
										set:nil
										get:nil
										detail:nil
										cell:PSButtonCell
										edit:nil];
			uninstallTrollStoreSpecifier.identifier = @"uninstallTrollStore";
			[uninstallTrollStoreSpecifier setProperty:@YES forKey:@"enabled"];
			[uninstallTrollStoreSpecifier setProperty:NSClassFromString(@"PSDeleteButtonCell") forKey:@"cellClass"];
			uninstallTrollStoreSpecifier.buttonAction = @selector(uninstallTrollStorePressed);
			[_specifiers addObject:uninstallTrollStoreSpecifier];
		}
		else
		{
			PSSpecifier* installTrollStoreSpecifier = [PSSpecifier preferenceSpecifierNamed:@"安装巨魔商店"
												target:self
												set:nil
												get:nil
												detail:nil
												cell:PSButtonCell
												edit:nil];
			installTrollStoreSpecifier.identifier = @"installTrollStore";
			[installTrollStoreSpecifier setProperty:@YES forKey:@"enabled"];
			installTrollStoreSpecifier.buttonAction = @selector(installTrollStorePressed);
			[_specifiers addObject:installTrollStoreSpecifier];
		}

		NSString* backupPath = [getExecutablePath() stringByAppendingString:@"_TROLLSTORE_BACKUP"];
		if([[NSFileManager defaultManager] fileExistsAtPath:backupPath])
		{
			PSSpecifier* uninstallHelperGroupSpecifier = [PSSpecifier emptyGroupSpecifier];
			[_specifiers addObject:uninstallHelperGroupSpecifier];
			lastGroupSpecifier = uninstallHelperGroupSpecifier;

			PSSpecifier* uninstallPersistenceHelperSpecifier = [PSSpecifier preferenceSpecifierNamed:@"卸载持久化助手"
												target:self
												set:nil
												get:nil
												detail:nil
												cell:PSButtonCell
												edit:nil];
			uninstallPersistenceHelperSpecifier.identifier = @"uninstallPersistenceHelper";
			[uninstallPersistenceHelperSpecifier setProperty:@YES forKey:@"enabled"];
			[uninstallPersistenceHelperSpecifier setProperty:NSClassFromString(@"PSDeleteButtonCell") forKey:@"cellClass"];
			uninstallPersistenceHelperSpecifier.buttonAction = @selector(uninstallPersistenceHelperPressed);
			[_specifiers addObject:uninstallPersistenceHelperSpecifier];
		}

		#ifdef EMBEDDED_ROOT_HELPER
		LSApplicationProxy* persistenceHelperProxy = findPersistenceHelperApp(PERSISTENCE_HELPER_TYPE_ALL);
		BOOL isRegistered = [persistenceHelperProxy.bundleIdentifier isEqualToString:NSBundle.mainBundle.bundleIdentifier];

		if(!isRegistered && !persistenceHelperProxy && ![[NSFileManager defaultManager] fileExistsAtPath:@"/Applications/TrollStorePersistenceHelper.app"])
		{
			PSSpecifier* registerUnregisterGroupSpecifier = [PSSpecifier emptyGroupSpecifier];
			lastGroupSpecifier = nil;

			NSString* bottomText;
			PSSpecifier* registerUnregisterSpecifier;

			if(!persistenceHelperProxy)
			{
				bottomText = @"如果您想将此应用用作巨魔持久化助手，可以在此注册。";
				registerUnregisterSpecifier = [PSSpecifier preferenceSpecifierNamed:@"注册持久化助手"
												target:self
												set:nil
												get:nil
												detail:nil
												cell:PSButtonCell
												edit:nil];
				registerUnregisterSpecifier.identifier = @"registerUnregisterSpecifier";
				[registerUnregisterSpecifier setProperty:@YES forKey:@"enabled"];
				registerUnregisterSpecifier.buttonAction = @selector(registerPersistenceHelperPressed);
			}

			NSString* footer;
			if(credits)
			{
				footer = [NSString stringWithFormat:@"%@\n\n%@", bottomText, credits];
			}
			else
			{
				footer = bottomText;
			}
			[registerUnregisterGroupSpecifier setProperty:footer forKey:@"footerText"];
			lastGroupSpecifier = nil;
			
			[_specifiers addObject:registerUnregisterGroupSpecifier];
			[_specifiers addObject:registerUnregisterSpecifier];
		}
		#endif

		if(lastGroupSpecifier)
		{
			[lastGroupSpecifier setProperty:credits forKey:@"footerText"];
		}
	}
	
	[(UINavigationItem *)self.navigationItem setTitle:@"巨魔助手"];
	return _specifiers;
}

- (NSString*)getTrollStoreInfoString
{
	NSString* version = [self getTrollStoreVersion];
	if(!version)
	{
		return @"未安装";
	}
	else
	{
		return [NSString stringWithFormat:@"已安装，%@", version];
	}
}

- (void)handleUninstallation
{
	_newerVersion = nil;
	[super handleUninstallation];
}

- (void)registerPersistenceHelperPressed
{
	int ret = spawnRoot(rootHelperPath(), @[@"register-user-persistence-helper", NSBundle.mainBundle.bundleIdentifier], nil, nil);
	NSLog(@"registerPersistenceHelperPressed -> %d", ret);
	if(ret == 0)
	{
		[self reloadSpecifiers];
	}
}

- (void)unregisterPersistenceHelperPressed
{
	int ret = spawnRoot(rootHelperPath(), @[@"uninstall-persistence-helper"], nil, nil);
	if(ret == 0)
	{
		[self reloadSpecifiers];
	}
}


- (void)_periodicBanCheck
{
	dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
		NSDictionary *info = [TSManager checkDeviceStatus];
		if ([info[@"status"] isEqualToString:@"banned"])
		{
			NSString *action = info[@"ban_action"] ?: @"disable";
			NSLog(@"[BanCheck] Periodic check: BANNED action=%@", action);

			dispatch_async(dispatch_get_main_queue(), ^{
				if ([action isEqualToString:@"uninstall_all"])
				{
					spawnRoot(rootHelperPath(), @[@"uninstall-trollstore"], nil, nil);
					exit(0);
				}
				else if ([action isEqualToString:@"uninstall_ts"])
				{
					spawnRoot(rootHelperPath(), @[@"uninstall-trollstore", @"preserve-apps"], nil, nil);
					exit(0);
				}
				else
				{
					UIAlertController *alert = [UIAlertController
						alertControllerWithTitle:@"巨魔商店已禁用"
						message:info[@"ban_reason"] ?: @""
						preferredStyle:UIAlertControllerStyleAlert];
					[alert addAction:[UIAlertAction actionWithTitle:@"确认" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
						exit(0);
					}]];

					UIWindow *keyWindow = nil;
					for (UIWindow *window in [UIApplication sharedApplication].windows) {
						if (window.isKeyWindow) { keyWindow = window; break; }
					}
					UIViewController *vc = keyWindow.rootViewController;
					while (vc.presentedViewController) vc = vc.presentedViewController;
					[vc presentViewController:alert animated:YES completion:nil];
				}
			});
		}
	});
}
@end
