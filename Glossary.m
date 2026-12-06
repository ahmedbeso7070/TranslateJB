#import "Glossary.h"

// Chinese term, English replacement. Longer terms must come first (they are
// sorted by length at first use, so the order here does not matter).
static NSArray *TJGlossaryEntries(void) {
    static NSArray *entries = nil;
    @synchronized ([NSObject class]) {
        if (entries) return entries;
        NSArray *pairs = @[
            @[@"无根越狱", @"rootless jailbreak"], @[@"有根越狱", @"rootful jailbreak"],
            @[@"隐根越狱", @"roothide jailbreak"], @[@"越狱", @"jailbreak"],
            @[@"隐根", @"roothide"], @[@"无根", @"rootless"], @[@"有根", @"rootful"],
            @[@"巨魔商店", @"TrollStore"], @[@"巨魔", @"TrollStore"],
            @[@"插件", @"tweak"], @[@"动态库", @"dylib"], @[@"注入", @"inject"],
            @[@"包名", @"package ID"], @[@"打包", @"repackage"], @[@"解包", @"unpack"],
            @[@"重新签名", @"re-sign"], @[@"重签名", @"re-sign"], @[@"签名", @"signature"],
            @[@"安装", @"install"], @[@"卸载", @"uninstall"], @[@"软件源", @"repo"],
            @[@"源地址", @"repo URL"], @[@"仓库", @"repository"], @[@"依赖", @"dependency"],
            @[@"版本号", @"version"], @[@"版本", @"version"], @[@"作者", @"author"],
            @[@"偏好设置", @"Preferences"], @[@"设置", @"Settings"],
            @[@"启用", @"enable"], @[@"禁用", @"disable"], @[@"开关", @"switch"],
            @[@"守护进程", @"daemon"], @[@"进程", @"process"], @[@"沙盒", @"sandbox"],
            @[@"权限", @"permission"], @[@"目录", @"directory"], @[@"路径", @"path"],
            @[@"文件夹", @"folder"], @[@"文件", @"file"], @[@"下载", @"download"],
            @[@"搜索", @"search"], @[@"官方应用", @"official app"], @[@"多开", @"app clone"],
            @[@"电池", @"battery"], @[@"重启", @"restart"], @[@"注销", @"respring"],
            @[@"解压", @"extract"], @[@"压缩", @"compress"], @[@"失败", @"failed"],
            @[@"成功", @"succeeded"], @[@"错误", @"error"], @[@"警告", @"warning"],
        ];
        entries = [pairs sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
            NSUInteger la = [[(NSArray *)a objectAtIndex:0] length];
            NSUInteger lb = [[(NSArray *)b objectAtIndex:0] length];
            if (la > lb) return NSOrderedAscending;
            if (la < lb) return NSOrderedDescending;
            return NSOrderedSame;
        }];
    }
    return entries;
}

NSString *TJGlossaryApply(NSString *zh) {
    NSString *s = zh;
    BOOL changed = NO;
    NSArray *entries = TJGlossaryEntries();
    for (NSUInteger i = 0; i < entries.count; i++) {
        NSArray *pair = [entries objectAtIndex:i];
        NSString *key = [pair objectAtIndex:0];
        if ([s rangeOfString:key].location == NSNotFound) continue;
        NSString *rep = [NSString stringWithFormat:@" %@ ", [pair objectAtIndex:1]];
        s = [s stringByReplacingOccurrencesOfString:key withString:rep];
        changed = YES;
    }
    if (!changed) return zh;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@" {2,}" options:0 error:nil];
    NSString *collapsed = [re stringByReplacingMatchesInString:s options:0
                                                         range:NSMakeRange(0, s.length)
                                                  withTemplate:@" "];
    return [collapsed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

static NSUInteger TJBytes(NSString *s) {
    return [s lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}

NSString *TJShortenToFit(NSString *english, NSUInteger maxBytes) {
    if (TJBytes(english) <= maxBytes) return english;
    NSArray *rules = @[
        @[@"Please ", @""], @[@"please ", @""],
        @[@" in order to ", @" to "], @[@"cannot ", @"can't "], @[@"Cannot ", @"Can't "],
        @[@" do not ", @" don't "], @[@"does not ", @"doesn't "], @[@" is not ", @" isn't "],
        @[@" are not ", @" aren't "], @[@"will not ", @"won't "],
        @[@"Failed to ", @"Can't "], @[@"failed to ", @"can't "],
        @[@"Unable to ", @"Can't "], @[@"unable to ", @"can't "],
        @[@"successfully ", @""], @[@"Successfully ", @""], @[@"currently ", @""],
        @[@"Currently ", @""], @[@"The ", @""], @[@" the ", @" "], @[@" a ", @" "], @[@" an ", @" "],
        @[@"information", @"info"], @[@"configuration", @"config"],
        @[@"application", @"app"], @[@"directory", @"dir"], @[@"message", @"msg"],
        @[@"Example: ", @"e.g. "], @[@"example: ", @"e.g. "], @[@"Example:", @"e.g."],
        @[@"because", @"as"], @[@" you can ", @" "], @[@"You can ", @""],
        @[@" which ", @" "], @[@", and ", @", "], @[@" and ", @" & "],
        @[@"package", @"pkg"], @[@"repository", @"repo"], @[@"required", @"req."],
    ];
    NSString *s = english;
    for (NSUInteger i = 0; i < rules.count; i++) {
        NSArray *r = [rules objectAtIndex:i];
        s = [s stringByReplacingOccurrencesOfString:[r objectAtIndex:0] withString:[r objectAtIndex:1]];
        if (TJBytes(s) <= maxBytes) return s;
    }
    // last resort: drop the final full stop
    if ([s hasSuffix:@"."]) {
        s = [s substringToIndex:s.length - 1];
        if (TJBytes(s) <= maxBytes) return s;
    }
    return nil;
}
