#import <AppKit/AppKit.h>
// Original artwork in 100-point coordinates, rendered at every macOS density.
static NSColor *gray(double w){return [NSColor colorWithWhite:w alpha:1];}
int main(void){
 for(int dark=0;dark<2;dark++) for(int p=16;p<=512;p=(p==32?128:p*2)) for(int s=1;s<=2;s++) @autoreleasepool {
    int n=p*s;
    NSBitmapImageRep *b=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:n pixelsHigh:n bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:b];
    CGContextScaleCTM(NSGraphicsContext.currentContext.CGContext,n/100.,n/100.);
    NSBezierPath *paper=[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(10,10,80,80) xRadius:19 yRadius:19];
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow=[NSShadow new];shadow.shadowOffset=NSMakeSize(0,-n*.012); shadow.shadowBlurRadius=n*.024; shadow.shadowColor=gray(.28);[shadow set];
    [paper fill];[NSGraphicsContext restoreGraphicsState];
    [paper addClip];
    [[[NSGradient alloc] initWithStartingColor:gray(dark?.055:.91) endingColor:gray(dark?.15:1)] drawInRect:paper.bounds angle:90];
    [gray(dark?.34:.76) setFill];
    for(int y=30;y<=70;y+=20) NSRectFill(NSMakeRect(10,y-.75,80,1.5));
    [[NSColor colorWithRed:1 green:.29 blue:.33 alpha:.76] setFill];NSRectFill(NSMakeRect(29.2,10,1.6,80));
    [gray(dark?.32:.85) setStroke];paper.lineWidth=.85;[paper stroke];
    [[NSColor colorWithRed:dark?1:.92 green:dark?.38:.18 blue:dark?.34:.2 alpha:1] setStroke];
    NSBezierPath *plus=[NSBezierPath bezierPath];plus.lineWidth=n<=32?4:2.6;plus.lineCapStyle=NSLineCapStyleRound;
    [plus moveToPoint:NSMakePoint(69,21)];[plus lineToPoint:NSMakePoint(81,21)];
    [plus moveToPoint:NSMakePoint(75,15)];[plus lineToPoint:NSMakePoint(75,27)];[plus stroke];
    NSGraphicsContext.currentContext=nil;
    NSString *path=[NSString stringWithFormat:@"build/%@.iconset/icon_%dx%d%@.png",dark?@"Dark":@"Light",p,p,s==2?@"@2x":@""];
    if(![[b representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES])return 1;
 }
}
