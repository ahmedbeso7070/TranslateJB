#import <UIKit/UIKit.h>

@interface RootViewController : UITableViewController
- (void)addURLs:(NSArray<NSURL *> *)urls replace:(BOOL)replace;
@end
