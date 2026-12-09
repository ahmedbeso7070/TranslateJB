#import "Localization.h"

NSNotificationName const TJLanguageChangedNotification = @"TJLanguageChangedNotification";
static NSString *const kLanguageKey = @"tj.language";
static NSString *const kDefaultLanguage = @"ar";

// Every key must exist in both tables (English is the fallback).
static NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *TJTables(void) {
    static NSDictionary *tables;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tables = @{
            @"en": @{
                @"app.title": @"JB Translator",
                @"section.files": @"Files",
                @"section.options": @"Options",
                @"section.log": @"Log",
                @"section.output": @"Output",
                @"files.pick": @"Pick .plist, .strings, .deb, .ipa or .dylib files",
                @"files.clear": @"Clear list",
                @"option.englishOnly": @"English only (no Arabic)",
                @"option.makeTweak": @"Generate a runtime translation tweak (.deb) for ipa/deb/dylib",
                @"option.rootless": @"Rootless layout (/var/jb) instead of roothide",
                @"copy.line": @"Copy line",
                @"hero.subtitle": @"Translate jailbreak files from Chinese to English or Arabic",
                @"output.share": @"Tap to share",
                @"copy.all": @"Copy all",
                @"start": @"Start translation",
                @"start.running": @"Translating...",
                @"log.empty": @"No log yet",
                @"output.hint": @"Translated files appear in Files > On My iPhone > TranslateJB > Translated",
                @"packages.title": @"Installed tweaks",
                @"packages.translateEn": @"Translate to English",
                @"packages.translateAr": @"Translate to Arabic",
                @"packages.delete": @"Remove translation",
                @"packages.done": @"Done. Relaunch the target app to see the translation.",
                @"cancel": @"Cancel",
                @"settings.title": @"Settings",
                @"settings.language": @"Interface language",
                @"settings.theme": @"Appearance",
                @"settings.accent": @"Accent color",
                @"theme.system": @"System",
                @"theme.light": @"Light",
                @"theme.dark": @"Dark",
                @"accent.blue": @"Blue",
                @"accent.green": @"Green",
                @"accent.purple": @"Purple",
                @"accent.orange": @"Orange",
                @"accent.pink": @"Pink",
            },
            @"ar": @{
                @"app.title": @"مترجم الجيلبريك",
                @"section.files": @"الملفات",
                @"section.options": @"الخيارات",
                @"section.log": @"السجل",
                @"section.output": @"المخرجات",
                @"files.pick": @"اختيار ملفات .plist أو .strings أو .deb أو .ipa أو .dylib",
                @"files.clear": @"مسح القائمة",
                @"option.englishOnly": @"الإنجليزية فقط (بدون عربي)",
                @"option.makeTweak": @"إنشاء Tweak ترجمة وقت التشغيل (.deb) لملفات ipa/deb/dylib",
                @"option.rootless": @"تخطيط rootless (‎/var/jb‎) بدل roothide",
                @"copy.line": @"نسخ السطر",
                @"hero.subtitle": @"ترجم ملفات الجيلبريك من الصينية إلى الإنجليزية أو العربية",
                @"output.share": @"اضغط للمشاركة",
                @"copy.all": @"نسخ الكل",
                @"start": @"ابدأ الترجمة",
                @"start.running": @"جارٍ الترجمة...",
                @"log.empty": @"لا يوجد سجل بعد",
                @"output.hint": @"تظهر الملفات المترجمة في تطبيق الملفات: On My iPhone > TranslateJB > Translated",
                @"packages.title": @"التويكات المثبتة",
                @"packages.translateEn": @"ترجمة إلى الإنجليزية",
                @"packages.translateAr": @"ترجمة إلى العربية",
                @"packages.delete": @"حذف الترجمة",
                @"packages.done": @"تم. أعد تشغيل التطبيق المستهدف لرؤية الترجمة.",
                @"cancel": @"إلغاء",
                @"settings.title": @"الإعدادات",
                @"settings.language": @"لغة الواجهة",
                @"settings.theme": @"المظهر",
                @"settings.accent": @"لون التمييز",
                @"theme.system": @"تلقائي (حسب الجهاز)",
                @"theme.light": @"فاتح",
                @"theme.dark": @"داكن",
                @"accent.blue": @"أزرق",
                @"accent.green": @"أخضر",
                @"accent.purple": @"بنفسجي",
                @"accent.orange": @"برتقالي",
                @"accent.pink": @"وردي",
            },
        };
    });
    return tables;
}

NSArray<NSString *> *TJSupportedLanguages(void) {
    return @[@"ar", @"en"];
}

NSString *TJLanguageDisplayName(NSString *code) {
    if ([code isEqualToString:@"ar"]) return @"العربية";
    return @"English";
}

NSString *TJCurrentLanguage(void) {
    NSString *lang = [[NSUserDefaults standardUserDefaults] stringForKey:kLanguageKey];
    return [TJSupportedLanguages() containsObject:lang] ? lang : kDefaultLanguage;
}

void TJSetLanguage(NSString *code) {
    if (![TJSupportedLanguages() containsObject:code]) return;
    [[NSUserDefaults standardUserDefaults] setObject:code forKey:kLanguageKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:TJLanguageChangedNotification object:nil];
}

NSString *TJString(NSString *key) {
    NSString *value = TJTables()[TJCurrentLanguage()][key];
    if (!value) value = TJTables()[@"en"][key];
    return value ?: key;
}
