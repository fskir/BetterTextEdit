#include <ApplicationServices/ApplicationServices.h>
#include <stdio.h>
#include <stdlib.h>

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    AXUIElementRef app = AXUIElementCreateApplication((pid_t)strtol(argv[1], NULL, 10));
    CFTypeRef focus = NULL, result = NULL;
    AXError error = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute, &focus);
    CFRelease(app);
    if (error != kAXErrorSuccess || !focus) return 1;
    CFRange range = CFRangeMake(0, 1);
    AXValueRef parameter = AXValueCreate(kAXValueCFRangeType, &range);
    error = AXUIElementCopyParameterizedAttributeValue((AXUIElementRef)focus,
        kAXBoundsForRangeParameterizedAttribute, parameter, &result);
    CFRelease(parameter);
    CFRelease(focus);
    CGRect rect;
    if (error != kAXErrorSuccess || !result) {
        fprintf(stderr, "AXBoundsForRange: %d\n", error);
        return 1;
    }
    Boolean ok = AXValueGetValue((AXValueRef)result, kAXValueCGRectType, &rect);
    CFRelease(result);
    if (!ok) return 1;
    printf("%.3f %.3f\n", rect.size.width, rect.size.height);
    return 0;
}
