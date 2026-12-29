// Treat file extensions as hints. Keep the two existing save formats.
@interface CTFileController : NSDocumentController
@end
@implementation CTFileController
- (void)beginOpenPanel:(NSOpenPanel *)panel forTypes:(NSArray<NSString *> *)types completionHandler:(void (^)(NSInteger))completion {
    panel.allowedContentTypes=@[UTTypeData];
    panel.allowsMultipleSelection=YES;
    panel.canChooseDirectories=NO;
    [panel beginWithCompletionHandler:completion];
}
- (NSString *)typeForContentsOfURL:(NSURL *)url error:(NSError **)error {
    if (!url.isFileURL) return [super typeForContentsOfURL:url error:error];
    return CTMarkdownName(nil,url)?@"net.daringfireball.markdown":@"public.plain-text";
}
@end

static BOOL CTLikelyBinary(NSData *data) {
    const unsigned char *p=data.bytes;
    NSUInteger n=MIN(data.length,8192);
    if (n>=2 && ((p[0]==255 && p[1]==254) || (p[0]==254 && p[1]==255))) return NO;
    if (n>=4 && !memcmp(p,"\0\0\xfe\xff",4)) return NO;
    if (n>=5 && (!memcmp(p,"%PDF-",5) || !memcmp(p,"PK\003\004",4) ||
                 !memcmp(p,"\x89PNG",4) || (n>=8 && !memcmp(p,"bplist00",8)))) return YES;
    for (NSUInteger i=0;i<n;i++) if (!p[i]) return YES;
    return NO;
}

static NSArray<NSString *> *CTDroppedPaths(NSPasteboard *pb) {
    NSMutableArray *paths=[NSMutableArray array];
    for (NSURL *url in [pb readObjectsForClasses:@[NSURL.class] options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}]) {
        NSNumber *regular=nil;
        if ([url getResourceValue:&regular forKey:NSURLIsRegularFileKey error:nil] && regular.boolValue)
            [paths addObject:url.path];
    }
    return paths;
}
