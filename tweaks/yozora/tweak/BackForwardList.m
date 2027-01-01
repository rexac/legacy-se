// SPDX-License-Identifier: GPL-3.0-only
#import "BackForwardList.h"
#import <objc/runtime.h>

// Keep the host's list object alive across engine switches. Its getters use
// the committed Yozora slots only while the corresponding page is attached.
static char historyKey;

@interface LSHistoryItem : NSObject
@property(nonatomic, copy) NSURL *initialURL;
@property(nonatomic, copy) NSURL *URL;
@property(nonatomic, copy) NSString *title;
// MobileSafari reads these per-entry values when moving between pages.
// The bookmark identifier occupies 32 bits on both iOS 9 and 10.
@property(nonatomic, getter=safari_bookmarkID, setter=safari_setBookmarkID:) uint32_t bookmarkID;
@property(nonatomic, copy, getter=safari_sharedLinkUniqueIdentifier, setter=safari_setSharedLinkUniqueIdentifier:) NSString *sharedLinkIdentifier;
@property(nonatomic, strong, getter=safari_quickLookDocument, setter=safari_setQuickLookDocument:) id quickLookDocument;
@property(nonatomic, getter=safari_navigationSnapshotRequiresBars, setter=safari_setNavigationSnapshotRequiresBars:) BOOL snapshotRequiresBars;
// iOS 10 SafariServices stores its own security metadata on each history entry.
@property(nonatomic, strong, getter=_sf_securityInfo, setter=_sf_setSecurityInfo:) id securityInfo;
@end
@implementation LSHistoryItem
@end

// Alook bridges backList and forwardList to [WKBackForwardListItem] when
// saving a tab. Keep the proxy's own storage and WebKit snapshot guards.
@interface LSAlookHistoryItem : LSHistoryItem
@end

@implementation LSAlookHistoryItem
- (BOOL)isKindOfClass:(Class)cls {
    return cls == WKBackForwardListItem.class || [super isKindOfClass:cls];
}
@end

@interface LSHistory : NSObject
@property(nonatomic, strong) NSMutableArray<LSHistoryItem *> *items;
@property(nonatomic) NSUInteger current;
@end

@implementation LSHistory
- (LSHistoryItem *)itemAtIndex:(NSInteger)offset {
    if (offset < -(NSInteger)_current || offset >= (NSInteger)_items.count - (NSInteger)_current) return nil;
    return _items[(NSInteger)_current + offset];
}
- (LSHistoryItem *)currentItem { return [self itemAtIndex:0]; }
- (LSHistoryItem *)backItem { return [self itemAtIndex:-1]; }
- (LSHistoryItem *)forwardItem { return [self itemAtIndex:1]; }
- (NSArray *)backList { return [_items subarrayWithRange:NSMakeRange(0, _current)]; }
- (NSArray *)forwardList {
    if (!_items.count) return @[];
    NSUInteger first = _current + 1;
    return [_items subarrayWithRange:NSMakeRange(first, _items.count - first)];
}
@end

static LSHistory *History(WKBackForwardList *list) {
    LSHistory *history = objc_getAssociatedObject(list, &historyKey);
    return history.items.count ? history : nil;
}

BOOL LSWaitingForCommit(UIView *view) {
    if (![view isKindOfClass:WKWebView.class]) return NO;
    LSHistory *history = objc_getAssociatedObject(((WKWebView *)view).backForwardList, &historyKey);
    return history && !history.items.count;
}

void LSAttachHistory(WKWebView *view, LSEngineView *page) {
    LSHistory *history = [LSHistory new];
    history.items = [NSMutableArray array];
    objc_setAssociatedObject(view.backForwardList, &historyKey, history, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL alook = [NSBundle.mainBundle.bundleIdentifier isEqual:@"com.ld.TakeBrowser"];
    Class itemClass = alook ? LSAlookHistoryItem.class : LSHistoryItem.class;
    __weak LSEngineView *pending = page;
    // Keep the previous document and its history visible until WebCore commits.
    page.hidden = YES;
    page.historyCommitted = ^(NSUInteger index, NSUInteger count, BOOL traversal, NSURL *initial, NSURL *url) {
        NSMutableArray *items = history.items;
        if (!traversal) {
            NSUInteger keep = items.count ? history.current + 1 : 0;
            [items removeObjectsInRange:NSMakeRange(keep, items.count - keep)];
            if (items.count == count) [items removeObjectAtIndex:0];
            LSHistoryItem *item = [itemClass new];
            item.initialURL = initial;
            [items addObject:item];
        }
        if (index >= items.count) return;
        history.current = index;
        history.currentItem.URL = url;
        pending.hidden = NO;
    };
    page.historyTitleChanged = ^(NSString *title) { history.currentItem.title = title; };
}

void LSDetachHistory(WKWebView *view) {
    objc_setAssociatedObject(view.backForwardList, &historyKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Safari asks WebKit to cache the outgoing page during address-bar navigation.
// Only native items own the WebPageProxy state used by the snapshot cache.
static void InstallSnapshotHandlers(void) {
    SEL save = NSSelectorFromString(@"_saveBackForwardSnapshotForItem:");
    Method writer = class_getInstanceMethod(WKWebView.class, save);
    if (writer) {
        IMP original = method_getImplementation(writer);
        method_setImplementation(writer, imp_implementationWithBlock(^(WKWebView *view, id item) {
            if ([item isKindOfClass:LSHistoryItem.class]) return;
            ((void (*)(id, SEL, id))original)(view, save, item);
        }));
    }
    SEL read = NSSelectorFromString(@"_snapshotLayerContentsForBackForwardListItem:");
    Method reader = class_getInstanceMethod(WKWebView.class, read);
    if (reader) {
        IMP original = method_getImplementation(reader);
        method_setImplementation(reader, imp_implementationWithBlock(^id(WKWebView *view, id item) {
            if ([item isKindOfClass:LSHistoryItem.class]) return nil;
            return ((id (*)(id, SEL, id))original)(view, read, item);
        }));
    }
}

void LSInstallHistory(WKNavigation *(^visit)(WKWebView *, int)) {
    InstallSnapshotHandlers();
    for (NSString *name in @[@"currentItem", @"backItem", @"forwardItem", @"backList", @"forwardList"]) {
        SEL selector = NSSelectorFromString(name);
        Method method = class_getInstanceMethod(WKBackForwardList.class, selector);
        IMP original = method_getImplementation(method);
        IMP adapted = class_getMethodImplementation(LSHistory.class, selector);
        method_setImplementation(method, imp_implementationWithBlock(^id(WKBackForwardList *list) {
            LSHistory *history = History(list);
            if (history) return ((id (*)(id, SEL))adapted)(history, selector);
            return ((id (*)(id, SEL))original)(list, selector);
        }));
    }
    SEL item = @selector(itemAtIndex:);
    Method lookup = class_getInstanceMethod(WKBackForwardList.class, item);
    IMP originalLookup = method_getImplementation(lookup);
    method_setImplementation(lookup, imp_implementationWithBlock(^id(WKBackForwardList *list, NSInteger offset) {
        LSHistory *history = History(list);
        if (history) return [history itemAtIndex:offset];
        return ((id (*)(id, SEL, NSInteger))originalLookup)(list, item, offset);
    }));
    SEL go = @selector(goToBackForwardListItem:);
    Method method = class_getInstanceMethod(WKWebView.class, go);
    IMP original = method_getImplementation(method);
    method_setImplementation(method, imp_implementationWithBlock(^WKNavigation *(WKWebView *view, id target) {
        LSHistory *history = History(view.backForwardList);
        if (!history) {
            if ([target isKindOfClass:LSHistoryItem.class]) return nil;
            if (LSWaitingForCommit(view)) [view stopLoading];
            return ((id (*)(id, SEL, id))original)(view, go, target);
        }
        NSUInteger index = [history.items indexOfObjectIdenticalTo:target];
        if (index == NSNotFound) return nil;
        return visit(view, (int)index - (int)history.current);
    }));
}
