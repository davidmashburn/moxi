#import <UIKit/UIKit.h>

#import "MoxiAppViewController.h"

@interface MoxiAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation MoxiAppDelegate
@end

@interface MoxiSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation MoxiSceneDelegate

- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)connectionOptions {
    (void)session;
    (void)connectionOptions;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [[MoxiAppViewController alloc] init];
    [self.window makeKeyAndVisible];
}

- (void)sceneDidBecomeActive:(UIScene *)scene {
    [(MoxiAppViewController *)self.window.rootViewController setHostActive:YES];
}

- (void)sceneWillResignActive:(UIScene *)scene {
    [(MoxiAppViewController *)self.window.rootViewController setHostActive:NO];
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(MoxiAppDelegate.class));
    }
}
