#import "AppDelegate.h"
#import "RootViewController.h"
#import "Appearance.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    RootViewController *root = [[RootViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
    self.window.rootViewController = nav;
    TJApplyAppearance(self.window);
    [self.window makeKeyAndVisible];
    return YES;
}

// "Open in TranslateJB" from Filza, Files or a share sheet.
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
    UINavigationController *nav = (UINavigationController *)self.window.rootViewController;
    RootViewController *root = (RootViewController *)nav.viewControllers.firstObject;
    if (![root isKindOfClass:[RootViewController class]] || !url.isFileURL) return NO;
    [root addURLs:@[url] replace:NO];
    return YES;
}

@end
