#import <AppKit/AppKit.h>
static void label(NSString *text, CGFloat y, CGFloat size, double weight, NSColor *color) {
    NSDictionary *attrs=@{NSFontAttributeName:[NSFont systemFontOfSize:size weight:weight],NSForegroundColorAttributeName:color};
    [text drawAtPoint:NSMakePoint(225-[text sizeWithAttributes:attrs].width/2,y) withAttributes:attrs];
}
int main(int argc, char **argv){@autoreleasepool{
if (argc != 2) return 2;
NSBitmapImageRep *b=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:1520 pixelsHigh:840 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
b.size=NSMakeSize(760,420); NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:b];
[[NSColor colorWithWhite:.965 alpha:1]setFill];NSRectFill(NSMakeRect(0,0,760,420));
[[NSColor colorWithWhite:.89 alpha:1]setFill];for(int y=16;y<420;y+=28)NSRectFill(NSMakeRect(0,y,760,.55));
NSColor *red=[NSColor colorWithRed:.94 green:.25 blue:.26 alpha:1];
[[red colorWithAlphaComponent:.48]setFill];NSRectFill(NSMakeRect(22,0,1.3,360));
label(@"BetterTextEdit",270,26,NSFontWeightBold,[NSColor colorWithWhite:.1 alpha:1]);
label(@"Drag BetterTextEdit to Applications",244,14,NSFontWeightRegular,[NSColor colorWithWhite:.31 alpha:1]);
[red setStroke];NSBezierPath *a=[NSBezierPath bezierPath];a.lineWidth=4;a.lineCapStyle=NSLineCapStyleRound;a.lineJoinStyle=NSLineJoinStyleRound;
[a moveToPoint:NSMakePoint(199,172)];[a lineToPoint:NSMakePoint(251,172)];[a moveToPoint:NSMakePoint(238,185)];[a lineToPoint:NSMakePoint(251,172)];[a lineToPoint:NSMakePoint(238,159)];[a stroke];
label([NSString stringWithFormat:@"%@    /    Apple silicon    /    macOS 26+", @(argv[1])],26,12,NSFontWeightMedium,[NSColor colorWithWhite:.37 alpha:1]);
NSGraphicsContext.currentContext=nil; [b.TIFFRepresentation writeToFile:@"build/publish/install.tiff" atomically:YES];
}}
