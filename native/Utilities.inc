#import "core.h"
#import "TextEncoding.h"
static NSString *CTReplacePattern(NSString *s,NSString *pattern,NSString *value) {
    return [s stringByReplacingOccurrencesOfString:pattern withString:value options:NSRegularExpressionSearch range:NSMakeRange(0,s.length)];
}
typedef enum : uint8_t {
    CTJSONValue, CTJSONEnd,
    CTJSONArrayFirst, CTJSONArrayValue, CTJSONArrayEnd,
    CTJSONObjectFirst, CTJSONObjectKey, CTJSONObjectColon, CTJSONObjectValue, CTJSONObjectEnd,
} CTJSONState;

static BOOL CTJSONDigit(unichar c) {
    return c>='0' && c<='9';
}

static NSUInteger CTJSONNumberEnd(NSString *s, NSUInteger pos) {
    NSUInteger end=s.length;
    if ([s characterAtIndex:pos]=='-') pos++;
    if (pos==end || !CTJSONDigit([s characterAtIndex:pos])) return NSNotFound;
    if ([s characterAtIndex:pos++]!='0') {
        while (pos<end && CTJSONDigit([s characterAtIndex:pos])) pos++;
    }
    if (pos<end && [s characterAtIndex:pos]=='.') {
        NSUInteger start=++pos;
        while (pos<end && CTJSONDigit([s characterAtIndex:pos])) pos++;
        if (pos==start) return NSNotFound;
    }
    if (pos<end && ([s characterAtIndex:pos]=='e' || [s characterAtIndex:pos]=='E')) {
        pos++;
        if (pos<end && ([s characterAtIndex:pos]=='+' || [s characterAtIndex:pos]=='-')) pos++;
        NSUInteger start=pos;
        while (pos<end && CTJSONDigit([s characterAtIndex:pos])) pos++;
        if (pos==start) return NSNotFound;
    }
    return pos;
}

static NSUInteger CTJSONStringEnd(NSString *s, NSUInteger pos) {
    NSUInteger end=s.length;
    while (++pos<end) {
        unichar c=[s characterAtIndex:pos];
        if (c=='"') return pos+1;
        if (c<0x20) return NSNotFound;
        if (c!='\\') continue;
        if (++pos==end) return NSNotFound;
        c=[s characterAtIndex:pos];
        if (c=='u') {
            if (end-pos<=4) return NSNotFound;
            for (NSUInteger i=0;i<4;i++) {
                c=[s characterAtIndex:++pos];
                if (!CTJSONDigit(c) && !(c>='a' && c<='f') && !(c>='A' && c<='F')) return NSNotFound;
            }
        } else if (c>127 || !c || !strchr("\"\\/bfnrt",c)) return NSNotFound;
    }
    return NSNotFound;
}

// Validate grammar and copy whole tokens without converting numbers or strings.
static NSString *CTJSON(NSString *s,BOOL pretty) {
    // Match the existing platform parser's nesting limit and bound indentation.
    CTJSONState stack[513]={CTJSONValue};
    NSUInteger depth=0, len=s.length;
    unichar previous=0;
    NSMutableString *out=[NSMutableString stringWithCapacity:len];
    for (NSUInteger i=0;i<len;) {
        unichar c=[s characterAtIndex:i];
        if (c==' ' || c=='\t' || c=='\n' || c=='\r') { i++; continue; }
        CTJSONState state=stack[depth], next=CTJSONEnd;
        NSUInteger end=i+1;
        BOOL open=NO, close=NO;
        if (state==CTJSONEnd) return nil;
        if (c==']' || c=='}') {
            if (c==']' && state!=CTJSONArrayFirst && state!=CTJSONArrayEnd) return nil;
            if (c=='}' && state!=CTJSONObjectFirst && state!=CTJSONObjectEnd) return nil;
            close=YES;
            depth--;
        } else if (state==CTJSONArrayEnd || state==CTJSONObjectEnd) {
            if (c!=',') return nil;
            stack[depth]=state==CTJSONArrayEnd ? CTJSONArrayValue : CTJSONObjectKey;
        } else if (state==CTJSONObjectColon) {
            if (c!=':') return nil;
            stack[depth]=CTJSONObjectValue;
        } else {
            BOOL key=state==CTJSONObjectFirst || state==CTJSONObjectKey;
            if (state==CTJSONArrayFirst || state==CTJSONArrayValue) next=CTJSONArrayEnd;
            else if (state==CTJSONObjectValue) next=CTJSONObjectEnd;
            if (key) {
                if (c!='"') return nil;
                next=CTJSONObjectColon;
            }
            if (c=='"') end=CTJSONStringEnd(s,i);
            else if (c=='[' || c=='{') open=YES;
            else if (c=='-' || CTJSONDigit(c)) end=CTJSONNumberEnd(s,i);
            else {
                NSString *keyword=c=='t' ? @"true" : c=='f' ? @"false" : c=='n' ? @"null" : nil;
                if (!keyword || keyword.length>len-i ||
                    [s compare:keyword options:NSLiteralSearch range:NSMakeRange(i,keyword.length)]!=NSOrderedSame) return nil;
                end=i+keyword.length;
            }
            if (end==NSNotFound) return nil;
            stack[depth]=next;
        }
        if (pretty) {
            BOOL empty=close && (previous=='{' || previous=='[');
            if (!empty && (close || previous=='{' || previous=='[' || previous==',')) {
                [out appendString:@"\n"];
                if (depth) [out appendString:[@"" stringByPaddingToLength:depth*2 withString:@" " startingAtIndex:0]];
            } else if (previous==':') [out appendString:@" "];
        }
        [out appendString:[s substringWithRange:NSMakeRange(i,end-i)]];
        if (open) {
            if (++depth>=sizeof(stack)/sizeof(stack[0])) return nil;
            stack[depth]=c=='[' ? CTJSONArrayFirst : CTJSONObjectFirst;
        }
        i=end;
        previous=c;
    }
    return !depth && stack[0]==CTJSONEnd ? out : nil;
}
static NSRange CTURLExtractionRange(NSString *text, NSTextCheckingResult *match) {
    NSRange suffix=[match rangeAtIndex:1];
    NSUInteger parens=0, brackets=0, end=match.range.location;
    for (NSUInteger i=suffix.location;i<NSMaxRange(suffix);i++) {
        unichar c=[text characterAtIndex:i];
        if (c=='(') parens++;
        else if (c=='[') brackets++;
        else if (c==')') {
            if (!parens) continue;
            parens--;
        } else if (c==']') {
            if (!brackets) continue;
            brackets--;
        } else if (c<128 && strchr(".,;!?:",c)) continue;
        end=i+1;
    }
    return NSMakeRange(match.range.location,end-match.range.location);
}

static NSString *CTUtility(NSString *s,NSInteger op) {
    if (op==12) {
        NSInteger width=[NSUserDefaults.standardUserDefaults integerForKey:CTTabWidthKey];
        if (width!=2 && width!=8) width=4;
        NSString *spaces=[@"" stringByPaddingToLength:width withString:@" " startingAtIndex:0];
        return [s stringByReplacingOccurrencesOfString:spaces withString:@"\t"];
    }
    if (op<3) {
        NSArray *patterns=@[@"(?i)\\b(?:https?://|ftp://|www\\.)([^\\s<>\"\\p{Cc}]+)",
            @"(?i)[\\p{L}0-9._%+-]+@[\\p{L}0-9.-]+\\.[\\p{L}]{2,}",@"[+-]?\\d+(?:[.,]\\d+)?(?:[eE][+-]?\\d+)?"];
        NSRegularExpression *re=[NSRegularExpression regularExpressionWithPattern:patterns[op] options:0 error:nil];
        NSMutableArray *out=[NSMutableArray array];
        [re enumerateMatchesInString:s options:0 range:NSMakeRange(0,s.length)
                         usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
            NSRange range=op==0 ? CTURLExtractionRange(s,m) : m.range;
            if (range.length) [out addObject:[s substringWithRange:range]];
        }];
        return [out componentsJoinedByString:@"\n"];
    }
    if (op==3) {
        s=CTReplacePattern(s,@"(?is)<!--.*?-->|<(script|style)\\b[^>]*>.*?</\\1\\s*>",@"");
        s=CTReplacePattern(s,@"(?i)<(?:br\\b(?:[^>\"']|\"[^\"]*\"|'[^']*')*|/(?:p|div|li|h[1-6]))>",@"\n");
        return CTReplacePattern(s,@"</?[A-Za-z!](?:[^>\"']|\"[^\"]*\"|'[^']*')*>",@"");
    }
    if (op==4) {
        NSData *bytes=[s dataUsingEncoding:NSUTF8StringEncoding];
        CTDocument *doc=ct_document_new(bytes.bytes,bytes.length);
        if (!doc) return s;
        size_t length=0;
        char *buf=ct_plain_markdown(doc,&length);
        NSString *result=buf ? CTUTF8String(buf,length) : nil;
        ct_string_free(buf,length); ct_document_free(doc);
        return result ?: s;
    }
    if (op==5) {
        NSString *en=@"`qwertyuiop[]asdfghjkl;'zxcvbnm,./~QWERTYUIOP{}ASDFGHJKL:\"ZXCVBNM<>?";
        NSString *ru=@"ёйцукенгшщзхъфывапролджэячсмитьбю.ЁЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮ,";
        BOOL reverse=[s rangeOfString:@"[А-Яа-яЁё]" options:NSRegularExpressionSearch].location!=NSNotFound;
        NSString *from=reverse?ru:en,*to=reverse?en:ru;
        // The layout contains ASCII and Cyrillic keys through U+0451. Leave
        // every other UTF-16 unit intact, including both halves of an emoji.
        unichar mapping[0x452]={0};
        for (NSUInteger i=0;i<from.length;i++) mapping[[from characterAtIndex:i]]=[to characterAtIndex:i];
        NSMutableData *data=[NSMutableData dataWithLength:s.length*sizeof(unichar)];
        unichar *units=data.mutableBytes;
        [s getCharacters:units range:NSMakeRange(0,s.length)];
        for (NSUInteger i=0;i<s.length;i++) {
            unichar c=units[i];
            if (c<sizeof(mapping)/sizeof(*mapping) && mapping[c]) units[i]=mapping[c];
        }
        return [NSString stringWithCharacters:units length:s.length];
    }
    if (op==8) {
        BOOL ru=[s rangeOfString:@"[А-Яа-яЁё]" options:NSRegularExpressionSearch].location!=NSNotFound;
        s=CTReplacePattern(s,@"\"([^\"\\r\\n]+)\"",ru?@"«$1»":@"“$1”");
        s=CTReplacePattern(s,@"(?<=\\p{L})'(?=\\p{L})",@"’");
        return CTReplacePattern(s,@"'([^'\\r\\n]+)'",@"‘$1’");
    }
    if (op==9) return CTReplacePattern(s,@"(?m)(?<=\\h)-{1,2}(?=\\h)|(?<!-)--(?!-)",@"—");
    if (op==10) {
        s=CTReplacePattern(s,@"(?iu)\\b(в|во|к|с|со|у|и|а|о|на|по|не|за|из|от|до|для|но|the|of|to|a|an|in) +(?=\\S)",@"$1\u00a0");
        return CTReplacePattern(s,@"(?i)(\\d) +(?=(?:кг|км|мм|см|г|м|kg|km|cm|mm|mg)\\b|[%₽€$])",@"$1\u00a0");
    }
    if (op==11) return CTReplacePattern(s,@"(?<!\\.)\\.{3}(?!\\.)",@"…");
    return CTJSON(s,op==7);
}
