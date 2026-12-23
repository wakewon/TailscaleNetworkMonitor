// 在菜单栏显示当前的 Tailscale 连接走哪种路径，以及连着几台设备。
//
// 数据来自本机 Tailscale 的 LocalAPI，只读，不产生网络流量：
//   - 定时读 /status，显示的内容只以它为准；
//   - 同时订阅 /watch-ipn-bus，会话建立或断开时立刻重读，不用等下一次定时。
//     订阅失败只会让反应变慢，不影响结果。

#import <Cocoa/Cocoa.h>
#import "MonitorUI.h"
#import <netinet/in.h>
#import <netinet/tcp.h>
#import <sys/socket.h>

static const double kActiveInterval = 3;    // 有会话时的刷新间隔（秒）
static const double kIdleInterval = 15;     // 没有会话时的刷新间隔
static const double kEventDelay = 0.2;      // 收到事件后稍等一下，合并连续的几个事件
static const time_t kSessionLifetime = 180; // WireGuard 会话在最后一次握手后的有效期

// watch-ipn-bus 的订阅位：NotifyInitialState | NotifyPeerWireGuardState
static NSString *const kBusPath = @"watch-ipn-bus?mask=262146";

typedef NS_ENUM(NSInteger, Path) { PathDirect, PathPeerRelay, PathDERP, PathCount };

static NSString *PathName(Path path) {
    return @[ @"直连", @"UDP 中继", @"DERP 中继" ][path];
}

@interface Peer : NSObject
@property NSString *name, *address;
@property Path path;
@end
@implementation Peer
@end

#pragma mark - LocalAPI

/// 对 LocalAPI 发起 GET，在主队列上逐段回调响应正文，结束时回调 nil。连不上则返回 nil，不回调。
/// 用 HTTP/1.0 是为了让响应不分块，读到 EOF 就是全部内容。
static dispatch_source_t LocalAPIGet(NSString *path, void (^onBody)(NSData *chunk)) {
    // ipnport 是一个符号链接，目标就是端口号；token 文件以端口号结尾。
    // 可以用环境变量换一个目录，方便对着模拟的 LocalAPI 测试。
    NSString *dir = NSProcessInfo.processInfo.environment[@"TAILSCALE_DIR"] ?: @"/Library/Tailscale";
    NSString *port = [NSFileManager.defaultManager
        destinationOfSymbolicLinkAtPath:[dir stringByAppendingPathComponent:@"ipnport"] error:nil];
    NSString *token = nil;
    // 优先用只读 token。较早的 Tailscale 没有它，只有管理员可读的读写 token。
    for (NSString *prefix in @[ @"sameuserproof-ro-", @"sameuserproof-" ]) {
        if (token || !port) break;
        token = [NSString stringWithContentsOfFile:[NSString stringWithFormat:@"%@/%@%@", dir, prefix, port]
                                          encoding:NSUTF8StringEncoding error:nil];
    }
    if (!token) return nil;

    struct sockaddr_in addr = {
        .sin_len = sizeof addr, .sin_family = AF_INET,
        .sin_port = htons(port.intValue), .sin_addr.s_addr = htonl(INADDR_LOOPBACK),
    };
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return nil;
    setsockopt(fd, IPPROTO_TCP, TCP_CONNECTIONTIMEOUT, &(int){1}, sizeof(int));

    token = [token stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSData *credential = [[@":" stringByAppendingString:token] dataUsingEncoding:NSUTF8StringEncoding];
    const char *request = [NSString stringWithFormat:@"GET /localapi/v0/%@ HTTP/1.0\r\n"
                                                     @"Host: local-tailscaled.sock\r\n"
                                                     @"Authorization: Basic %@\r\n\r\n",
                                                     path, [credential base64EncodedStringWithOptions:0]].UTF8String;
    if (connect(fd, (struct sockaddr *)&addr, sizeof addr) != 0 ||
        write(fd, request, strlen(request)) != (ssize_t)strlen(request)) {
        close(fd);
        return nil;
    }
    fcntl(fd, F_SETFL, O_NONBLOCK);

    __block NSMutableData *head = NSMutableData.data; // 收完响应头后置为 nil
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0, dispatch_get_main_queue());
    dispatch_source_set_cancel_handler(source, ^{ close(fd); });
    dispatch_source_set_event_handler(source, ^{ @autoreleasepool {
        char buffer[16384];
        ssize_t n = read(fd, buffer, sizeof buffer);
        if (n < 0 && (errno == EAGAIN || errno == EINTR)) return;
        BOOL ended = n <= 0;
        NSData *body = ended ? nil : [NSData dataWithBytes:buffer length:n];
        if (!ended && head) {
            [head appendData:body];
            NSRange end = [head rangeOfData:[NSData dataWithBytes:"\r\n\r\n" length:4] options:0
                                      range:NSMakeRange(0, head.length)];
            if (end.location == NSNotFound) return;
            ended = head.length < 12 || memcmp((char *)head.bytes + 8, " 200", 4) != 0; // "HTTP/1.0 200 OK"
            body = [head subdataWithRange:NSMakeRange(NSMaxRange(end), head.length - NSMaxRange(end))];
            head = nil;
        }
        if (ended) dispatch_source_cancel(source);
        onBody(ended ? nil : body);
    }});
    dispatch_resume(source);
    return source;
}

static NSDictionary *ParseJSON(const void *bytes, NSUInteger length) {
    if (!length) return nil;
    NSData *data = [NSData dataWithBytesNoCopy:(void *)bytes length:length freeWhenDone:NO];
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [object isKindOfClass:NSDictionary.class] ? object : nil;
}

/// 解析 "2026-01-02T15:04:05.123456+08:00"。NSISO8601DateFormatter 只认三位小数，这里的位数不固定。
static time_t ParseTime(NSString *string) {
    struct tm tm = {0};
    const char *rest = strptime(string.UTF8String ?: "", "%Y-%m-%dT%H:%M:%S", &tm);
    if (!rest) return 0;
    rest += strspn(rest, ".0123456789");
    int hours = 0, minutes = 0;
    if (sscanf(rest, "%3d:%2d", &hours, &minutes) == 2 && hours < 0) minutes = -minutes; // "Z" 不匹配，即零偏移
    return timegm(&tm) - (hours * 60 + minutes) * 60;
}

/// 从 /status 的结果里取出正在通信的设备。路径的判定与 `tailscale status` 一致，
/// 但多要求 WireGuard 会话有效：对方不可达时 Tailscale 仍会标成 active，看上去像是走 DERP。
static NSArray<Peer *> *ConnectedPeers(NSDictionary *status, BOOL *anySession) {
    NSMutableArray<Peer *> *result = NSMutableArray.array;
    NSDictionary *all = status[@"Peer"];
    if (![status[@"BackendState"] isEqual:@"Running"] || ![all isKindOfClass:NSDictionary.class]) return result;

    time_t now = time(NULL);
    for (NSDictionary *info in all.allValues) {
        if (now - ParseTime(info[@"LastHandshake"]) > kSessionLifetime) continue;
        *anySession = YES;
        if (![info[@"Active"] boolValue]) continue;

        // Relay 是对方的归属 DERP，直连时也有值，所以最后才看它。
        Peer *peer = Peer.new;
        NSString *direct = info[@"CurAddr"], *peerRelay = info[@"PeerRelay"];
        peer.path = direct.length ? PathDirect : peerRelay.length ? PathPeerRelay : PathDERP;
        peer.address = direct.length ? direct : peerRelay.length ? peerRelay : info[@"Relay"];
        NSString *dnsName = [info[@"DNSName"] componentsSeparatedByString:@"."].firstObject;
        peer.name = dnsName.length ? dnsName : info[@"HostName"];
        [result addObject:peer];
    }
    [result sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"path" ascending:YES],
                                    [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES] ]];
    return result;
}

#pragma mark - 图标

typedef struct { NSInteger of[PathCount], total; } Counts;

static const CGFloat kGlyphSize = 18;

/// 依次排出每种路径的图标，总数多于一台时在图标后面写上台数。返回总宽度，draw 为 NO 时只量不画。
static CGFloat LayOut(Counts counts, BOOL draw) {
    if (!counts.total) {
        if (draw) [RouteController drawGlyph:PathCount x:0];
        return kGlyphSize;
    }
    NSDictionary *style = @{ NSFontAttributeName : [NSFont systemFontOfSize:13 weight:NSFontWeightMedium] };
    CGFloat x = 0;
    for (Path path = 0; path < PathCount; path++) {
        if (!counts.of[path]) continue;
        if (x) x += 8;
        if (draw) [RouteController drawGlyph:path x:x];
        x += kGlyphSize;
        if (counts.total < 2) continue;
        NSString *number = @(counts.of[path]).stringValue;
        NSSize size = [number sizeWithAttributes:style];
        if (draw) [number drawAtPoint:NSMakePoint(x + 3, (kGlyphSize - size.height) / 2) withAttributes:style];
        x += 3 + ceil(size.width);
    }
    return x;
}

static NSImage *MakeImage(Counts counts) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(LayOut(counts, NO), kGlyphSize) flipped:NO
                             drawingHandler:^BOOL(__unused NSRect rect) { LayOut(counts, YES); return YES; }];
    image.template = YES; // 由系统按菜单栏的深浅着色
    return image;
}

#pragma mark - 菜单栏

@interface Monitor : NSObject <NSMenuDelegate, NSApplicationDelegate>
@end

@implementation Monitor {
    NSStatusItem *_item;
    RouteController *_routes;
    NSArray<Peer *> *_peers;
    NSString *_message; // 没有设备可列时的说明
    Counts _shown;
    dispatch_source_t _timer, _request, _bus;
    double _requestStarted;
    double _due; // 下一次刷新的时间
}

- (void)start {
    _routes = RouteController.new;
    __weak Monitor *monitor = self;
    _routes.visibilityChanged = ^{ [monitor updateVisibility]; };
    // 从启动起复用同一个状态项，方便系统和菜单栏管理器记住它。
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _item.autosaveName = @"NetworkPath";
    _item.menu = NSMenu.new;
    _item.menu.delegate = self;
    _item.menu.autoenablesItems = NO;
    _item.button.accessibilityIdentifier = @"NetworkPath";
    [self displayMessage:@"正在读取 Tailscale 状态…" counts:(Counts){0}];

    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_timer, ^{ @autoreleasepool { [self refresh]; } });
    [self refresh];
    dispatch_resume(_timer);
}

/// 最迟在 seconds 秒后刷新；已经排了更早的就不动。
- (void)refreshWithin:(double)seconds {
    double now = NSProcessInfo.processInfo.systemUptime;
    if (_due > now && _due <= now + seconds) return;
    _due = now + seconds;
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, seconds * NSEC_PER_SEC),
                              DISPATCH_TIME_FOREVER, seconds * 0.2 * NSEC_PER_SEC);
}

- (void)refresh {
    _due = 0;
    [self refreshWithin:kIdleInterval]; // 先排好下一次，这次就算没有回应也不会停住
    if (!_bus) [self openBus];

    if (_request) {
        dispatch_source_cancel(_request);
        // 事件可能提前触发重读，仅在上次请求真正超时时清空活动。
        if (NSProcessInfo.processInfo.systemUptime - _requestStarted >= kIdleInterval) [self showStatus:nil];
    }
    NSMutableData *response = NSMutableData.data;
    _requestStarted = NSProcessInfo.processInfo.systemUptime;
    _request = LocalAPIGet(@"status", ^(NSData *chunk) {
        if (chunk) {
            [response appendData:chunk];
        } else {
            self->_request = nil;
            [self showStatus:ParseJSON(response.bytes, response.length)];
        }
    });
    if (!_request) [self showStatus:nil]; // Tailscale 没有运行
}

- (void)openBus {
    NSMutableData *pending = NSMutableData.data;
    __block BOOL working = NO;
    _bus = LocalAPIGet(kBusPath, ^(NSData *chunk) {
        if (!chunk) {
            self->_bus = nil;
            if (working) [self refreshWithin:1]; // Tailscale 退出或重启了
            return;
        }
        // 每行一条 JSON 通知
        [pending appendData:chunk];
        const char *start = pending.bytes, *line = start, *newline;
        while ((newline = memchr(line, '\n', start + pending.length - line))) {
            NSDictionary *notify = ParseJSON(line, newline - line);
            working |= notify != nil;
            if (notify[@"PeerState"] || [notify[@"State"] isKindOfClass:NSNumber.class]) {
                [self refreshWithin:kEventDelay];
            }
            line = newline + 1;
        }
        [pending replaceBytesInRange:NSMakeRange(0, line - start) withBytes:NULL length:0];
    });
}

- (void)showStatus:(NSDictionary *)status {
    // 会话还有效时，流量恢复不会再触发事件，所以要保持较快的刷新；
    // 会话都失效后，新连接必须重新握手，会有事件通知。
    BOOL anySession = NO;
    _peers = ConnectedPeers(status, &anySession);
    if (anySession) [self refreshWithin:kActiveInterval];

    Counts counts = { .total = _peers.count };
    for (Peer *peer in _peers) counts.of[peer.path]++;
    NSString *message = nil;
    if (!counts.total) {
        NSString *state = status[@"BackendState"];
        if ([state isEqual:@"Running"]) message = @"暂无活跃连接";
        else if ([state isEqual:@"Stopped"]) message = @"Tailscale 已断开";
        else if ([state isEqual:@"NeedsLogin"]) message = @"Tailscale 需要登录";
        else if (state.length) message = [@"Tailscale · " stringByAppendingString:state];
        else message = @"无法读取 Tailscale 状态";
    }
    // 即使计数相同，也要让实时活动判断持续时间和刷新有效期。
    [_routes updateDirect:counts.of[PathDirect] relay:counts.of[PathPeerRelay]
                     derp:counts.of[PathDERP] message:message];
    [self displayMessage:message counts:counts];
}

- (void)displayMessage:(NSString *)message counts:(Counts)counts {
    if ((_message == message || [_message isEqual:message]) && !memcmp(&counts, &_shown, sizeof counts)) return;
    _message = message;
    _shown = counts;

    NSMutableArray *summary = NSMutableArray.array;
    for (Path path = 0; path < PathCount; path++) {
        if (counts.of[path]) [summary addObject:[NSString stringWithFormat:@"%@ %ld 台", PathName(path), counts.of[path]]];
    }
    NSString *detail = message ?: [summary componentsJoinedByString:@"，"];
    _item.button.toolTip = [NSString stringWithFormat:@"Tailscale 路径监控 · %@", detail];
    _item.button.accessibilityLabel = _item.button.toolTip;
    NSImage *image = MakeImage(counts);
    image.accessibilityDescription = _item.button.toolTip;
    _item.button.image = image;
    [self updateVisibility];
}

- (void)updateVisibility {
    _item.visible = _shown.total > 0 || _routes.showIdle;
}

- (void)showSettings:(id)sender {
    [_routes showSettings];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSAppleEventDescriptor *event = NSAppleEventManager.sharedAppleEventManager.currentAppleEvent;
    if ([event paramDescriptorForKeyword:keyAEPropData].enumCodeValue == keyAELaunchedAsLogInItem ||
        [NSProcessInfo.processInfo.arguments containsObject:@"--background"]) return;
    [_routes showSettings];
}

// 即使菜单栏被折叠或空闲时已隐藏，也能从访达或 Spotlight 重新打开设置。
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    [_routes showSettings];
    return NO;
}

- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    for (NSURL *url in urls) {
        if ([url.scheme isEqual:@"tnm-route"] && [url.host isEqual:@"settings"]) [_routes showSettings];
    }
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    dispatch_source_cancel(_timer);
    if (_bus) dispatch_source_cancel(_bus);
    if (_request) dispatch_source_cancel(_request);
    [_routes finish:^{ [sender replyToApplicationShouldTerminate:YES]; }];
    return NSTerminateLater;
}

/// 打开菜单时才生成内容：每台设备一行，写明路径和地址。
- (void)menuNeedsUpdate:(NSMenu *)menu {
    [menu removeAllItems];
    if (_message) {
        NSMenuItem *row = [menu addItemWithTitle:@"Tailscale 路径监控" action:nil keyEquivalent:@""];
        row.subtitle = _message;
    }
    for (Peer *peer in _peers) {
        NSMenuItem *row = [menu addItemWithTitle:peer.name ?: @"?" action:nil keyEquivalent:@""];
        row.subtitle = [NSString stringWithFormat:@"%@ · %@", PathName(peer.path), peer.address];
    }
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"设置…" action:@selector(showSettings:) keyEquivalent:@","].target = self;
    [menu addItemWithTitle:@"退出" action:@selector(terminate:) keyEquivalent:@"q"];
}

@end

int main(void) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        Monitor *monitor = Monitor.new;
        [NSApplication sharedApplication];
        NSApp.delegate = monitor;
        [monitor start];
        [NSApp run];
    }
}
