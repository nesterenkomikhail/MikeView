// MikeView for macOS. Cocoa UI over the portable scanner and renderer.
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import "Core.h"
#include <sys/stat.h>
#include <errno.h>
#include <unistd.h>

static BOOL russian;
#define T(en,ru) (russian ? @ru : @en)
static NSString *str(const char *x) {
    if (!x) return @"";
    return [[NSFileManager defaultManager] stringWithFileSystemRepresentation:x length:strlen(x)]
        ?: [NSString stringWithUTF8String:x] ?: @"�";
}
static NSString *pathOf(Node *v) {
    char *p=nodePath(v); NSString *value=str(p); free(p); return value;
}
static NSString *amount(uint64_t bytes) {
    return [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile];
}
static NSString *volumeSummary(NSString *path) {
    NSURL *volume=nil;
    [[NSURL fileURLWithPath:path isDirectory:YES] getResourceValue:&volume forKey:NSURLVolumeURLKey error:NULL];
    NSString *root=volume.path?:@"/";
    if([root isEqual:@"/System/Volumes/Data"] && ![path hasPrefix:root])root=@"/";
    NSDictionary *d=[NSFileManager.defaultManager attributesOfFileSystemForPath:path error:NULL];
    uint64_t total=[d[NSFileSystemSize] unsignedLongLongValue], available=[d[NSFileSystemFreeSize] unsignedLongLongValue];
    BOOL known=d[NSFileSystemSize]&&d[NSFileSystemFreeSize]&&total&&available<=total;
    return [NSString stringWithFormat:@"%@    %@ %@    %@ %@",root,
            T("Used:","Занято:"),known?amount(total-available):@"—",
            T("Free:","Свободно:"),known?amount(available):@"—"];
}
static NSString *number(uint64_t n) {
    return [NSNumberFormatter localizedStringFromNumber:@(n) numberStyle:NSNumberFormatterDecimalStyle];
}
static NSString *kindName(int k) {
    if(k<0)return T("Folder","Папка");
    return @[T("Video","Видео"),T("Images","Изображения"),T("Audio","Аудио"),
             T("Documents","Документы"),T("Other","Прочее"),T("Archives and disk images","Архивы и образы"),
             T("Applications","Программы"),T("Libraries","Библиотеки"),T("Source code","Исходный код"),
             T("System and temporary files","Служебные файлы")][k];
}
static NSString *reasonName(int k) {
    return @[T("Access denied","Нет доступа"),T("Item in use","Объект занят"),
             T("Path not found or changed","Путь не найден или изменился"),T("Path too long","Слишком длинный путь"),
             T("Depth limit","Глубина вложения"),T("Read error","Ошибка чтения"),
             T("Symbolic link","Символическая ссылка"),T("Separate volume","Другой том"),
             T("Special file or device","Служебный объект или устройство"),
             T("Cloud placeholder","Облачный объект"),T("Duplicate Data volume path","Повторный путь к тому Data")][k];
}
static NSString *reasonDetail(Skip s) {
    return s.error ? [NSString stringWithFormat:@"%@ · %s (%d)",reasonName(s.reason),strerror(s.error),s.error] : reasonName(s.reason);
}
static NSColor *colorFor(int k) {
    uint32_t c=k<0?0x54b8f5:shades[k];
    return [NSColor colorWithSRGBRed:(c>>16)/255. green:((c>>8)&255)/255. blue:(c&255)/255. alpha:1];
}
static void copyText(NSString *s) {
    if(!s.length)return;
    NSPasteboard *p=[NSPasteboard generalPasteboard];
    [p clearContents]; [p setString:s forType:NSPasteboardTypeString];
}
static void warn(NSString *title,NSString *details) {
    NSAlert *a=[NSAlert new];a.messageText=title;a.informativeText=details;[a runModal];
}
static NSURL *finderURL(Node *v) {
    if(!v)return nil;
    char *path=nodePath(v); if(!path)return nil;
    struct stat st;
    NSURL *url=lstat(path,&st)==0?[NSURL fileURLWithFileSystemRepresentation:path isDirectory:S_ISDIR(st.st_mode) relativeToURL:nil]:nil;
    free(path);return url;
}
static void reveal(Node *v){
    if(!v)return;
    NSURL *url=finderURL(v);
    if(url)[[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[url]];
    else warn(T("File unavailable. Refresh the scan.","Файл недоступен. Обновите карту."),pathOf(v));
}
static NSMenuItem *item(NSMenu *menu,NSString *name,id target,SEL action,NSString *key) {
    NSMenuItem *i=[menu addItemWithTitle:name action:action keyEquivalent:key];i.target=target;return i;
}
static NSMenu *submenu(NSMenu *menu,NSString *title) {
    NSMenu *sub=[[NSMenu alloc] initWithTitle:title];
    item(menu,title,nil,NULL,@"").submenu=sub; return sub;
}
static NSButton *button(NSString *text,id target,SEL selector) {
    NSButton *b=[NSButton buttonWithTitle:text target:target action:selector];
    b.bezelStyle=NSBezelStyleRounded;return b;
}
static NSTextField *label(NSString *text,CGFloat size,NSFontWeight weight) {
    NSTextField *f=[NSTextField labelWithString:text];
    f.font=[NSFont systemFontOfSize:size weight:weight]; f.lineBreakMode=NSLineBreakByTruncatingMiddle;
    return f;
}
static NSImage *dot(int k){
    return [NSImage imageWithSize:NSMakeSize(14,14) flipped:NO drawingHandler:^BOOL(NSRect r){
        [colorFor(k) setFill];[[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(r,1,1)] fill];return YES;
    }];
}
static NSTableColumn *column(NSTableView *table,NSString *key,NSString *title,CGFloat w) {
    NSTableColumn *c=[[NSTableColumn alloc] initWithIdentifier:key];c.title=title;c.width=w;c.minWidth=80;
    c.resizingMask=NSTableColumnUserResizingMask;[table addTableColumn:c];return c;
}
static NSScrollView *scrollTable(NSTableView *t,id target,NSRect frame) {
    NSScrollView *s=[[NSScrollView alloc] initWithFrame:frame];
    s.hasVerticalScroller=YES;s.hasHorizontalScroller=YES;s.autoresizingMask=NSViewHeightSizable|NSViewWidthSizable;
    t.delegate=target;t.dataSource=target;t.rowHeight=27;t.usesAlternatingRowBackgroundColors=YES;
    t.columnAutoresizingStyle=NSTableViewLastColumnOnlyAutoresizingStyle;
    t.allowsColumnReordering=NO;t.style=NSTableViewStyleFullWidth;s.documentView=t;
    return s;
}
static NSTextField *cell(NSTableView *table,NSTableColumn *col,NSString *text) {
    NSTextField *v=[table makeViewWithIdentifier:col.identifier owner:nil];
    if(!v){v=label(@"",13,NSFontWeightRegular);v.identifier=col.identifier;}
    v.stringValue=text;v.toolTip=text;v.textColor=NSColor.labelColor;
    return v;
}

@interface Result : NSObject { @public Scan scan; }
@end
@implementation Result
- (void)dealloc{freeScan(&scan);}
@end

@interface Report : NSObject <NSTableViewDataSource,NSTableViewDelegate>
- (void)show:(Result *)value parent:(NSWindow *)window;
@end
@implementation Report {
    Result *data; NSPanel *panel; NSTableView *table; NSPopUpButton *reasons;
    NSTextField *detail;
    NSMutableArray<NSNumber *> *rows;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t{return rows.count;}
- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)col row:(NSInteger)i {
    Skip s=data->scan.skips[rows[i].unsignedIntegerValue];
    return cell(t,col,[col.identifier isEqual:@"reason"]?reasonDetail(s):str(s.path));
}
- (void)tableViewSelectionDidChange:(NSNotification *)n {[self updateDetail];}
- (void)updateDetail {
    NSInteger i=table.selectedRow;
    if(i<0||i>=(NSInteger)rows.count){detail.stringValue=@"";return;}
    Skip s=data->scan.skips[rows[i].unsignedIntegerValue];
    detail.stringValue=[NSString stringWithFormat:@"%@\n%@",str(s.path),reasonDetail(s)];
}
- (void)refilter:(id)sender {
    NSInteger k=reasons.selectedItem.tag;
    [table deselectAll:nil]; [rows removeAllObjects];
    for(size_t i=0;i<data->scan.skipped;i++)if(k<0||data->scan.skips[i].reason==k)[rows addObject:@(i)];
    [table reloadData];
    if(rows.count){[table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];[table scrollRowToVisible:0];}
    [self updateDetail];
}
- (void)copyPath:(id)sender {
    if(table.selectedRow>=0)copyText(str(data->scan.skips[rows[table.selectedRow].unsignedIntegerValue].path));
}
- (void)copyAll:(id)sender {
    NSMutableString *s=[NSMutableString string];
    for(NSNumber *i in rows){
        Skip line=data->scan.skips[i.unsignedIntegerValue];
        [s appendFormat:@"%@\t%@\n",str(line.path),reasonDetail(line)];
    }
    copyText(s);
}
- (void)done:(id)sender{[panel.sheetParent endSheet:panel];}
- (void)show:(Result *)value parent:(NSWindow *)window {
    data=value;rows=[NSMutableArray array];
    panel=[[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,800,510)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    panel.title=T("Skipped items","Пропущенные объекты");panel.contentMinSize=NSMakeSize(650,420);
    NSView *root=panel.contentView;
    reasons=[[NSPopUpButton alloc] initWithFrame:NSMakeRect(14,467,470,29) pullsDown:NO];
    reasons.autoresizingMask=NSViewMinYMargin|NSViewWidthSizable;
    [reasons addItemWithTitle:[NSString stringWithFormat:@"%@   ·   %@",T("All reasons","Все причины"),number(data->scan.skipped)]];
    reasons.lastItem.tag=-1;
    for(int k=0;k<REASONS;k++)if(data->scan.counts[k]){
        [reasons addItemWithTitle:[NSString stringWithFormat:@"%@   ·   %@",reasonName(k),number(data->scan.counts[k])]];
        reasons.lastItem.tag=k;
    }
    reasons.target=self;reasons.action=@selector(refilter:);[root addSubview:reasons];
    table=[NSTableView new];column(table,@"reason",T("Reason","Причина"),220);
    column(table,@"path",T("Full path","Полный путь"),550).resizingMask=NSTableColumnAutoresizingMask|NSTableColumnUserResizingMask;
    [root addSubview:scrollTable(table,self,NSMakeRect(0,112,800,345))];
    detail=[NSTextField wrappingLabelWithString:@""];detail.selectable=YES;
    detail.lineBreakMode=NSLineBreakByCharWrapping;detail.frame=NSMakeRect(18,45,764,59);
    detail.autoresizingMask=NSViewWidthSizable;[root addSubview:detail];
    NSButton *copy=button(T("Copy path","Копировать путь"),self,@selector(copyPath:));
    copy.frame=NSMakeRect(12,9,175,32);[root addSubview:copy];
    NSButton *all=button(T("Copy list","Копировать список"),self,@selector(copyAll:));
    all.frame=NSMakeRect(191,9,190,32);[root addSubview:all];
    NSButton *ok=button(T("Done","Готово"),self,@selector(done:));ok.frame=NSMakeRect(669,9,118,32);
    ok.autoresizingMask=NSViewMinXMargin;ok.keyEquivalent=@"\r";[root addSubview:ok];
    [self refilter:nil];
    [window beginSheet:panel completionHandler:^(NSModalResponse result){
        self->table.dataSource=nil;self->table.delegate=nil;self->data=nil;self->panel=nil;
    }];
}
@end

@class Canvas;
@interface App : NSObject <NSApplicationDelegate,NSTableViewDataSource,NSTableViewDelegate,NSWindowDelegate,NSMenuItemValidation>
- (void)zoom:(Node *)v;
- (void)start:(NSString *)path;
- (void)selectNode:(Node *)v;
- (void)up:(id)sender;
- (void)open:(id)sender;
- (void)cancel:(id)sender;
- (void)toggleList:(id)sender;
- (void)copyPath:(id)sender;
- (void)showInFinder:(id)sender;
- (void)zoomSelection:(id)sender;
- (void)report:(id)sender;
- (void)information:(id)sender;
- (void)smokeTest;
@end

@interface Canvas : NSView
@property(nonatomic,weak) App *owner;
@property int relief,filter;
@property BOOL colors,labels;
@property(readonly) size_t tileCount;
- (void)displayFolder:(Node *)v;
- (void)clearHover;
- (Node *)hit:(NSPoint)p bounds:(NSRect *)r;
@end

@implementation Canvas {
    Node *folder,*hover;
    Map map;
    NSTrackingArea *tracking;
    NSPoint cursor;
    NSRect highlight;
    NSImage *image;
    NSMutableArray<NSValue *> *badges;
    NSMutableArray<NSValue *> *parents;
    BOOL dirty;
}
- (BOOL)isFlipped{return YES;}
- (BOOL)acceptsFirstResponder{return YES;}
- (BOOL)acceptsFirstMouse:(NSEvent *)event{return YES;}
- (void)dealloc{freeMap(&map);}
- (size_t)tileCount{return map.used;}
- (void)displayFolder:(Node *)v {
    folder=v;hover=NULL;dirty=YES;image=nil;[badges removeAllObjects];[parents removeAllObjects];
    freeMap(&map);[self setNeedsDisplay:YES];
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if(tracking)[self removeTrackingArea:tracking];
    tracking=[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited|
              NSTrackingMouseMoved|NSTrackingActiveInKeyWindow|NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:tracking];
}
- (void)clearHover{hover=NULL;[self setNeedsDisplay:YES];}
- (void)mouseExited:(NSEvent *)e{[self clearHover];}
- (NSRect)box:(Box)b {
    CGFloat sx=self.bounds.size.width/map.w,sy=self.bounds.size.height/map.h;
    return NSMakeRect(b.x*sx,b.y*sy,b.w*sx,b.h*sy);
}
- (Node *)hit:(NSPoint)p bounds:(NSRect *)r {
    if(!map.w||!map.h||!NSPointInRect(p,self.bounds))return NULL;
    for(NSUInteger i=0;i<badges.count;i++){
        NSRect b=badges[i].rectValue;
        if(NSPointInRect(p,b)){if(r)*r=b;return parents[i].pointerValue;}
    }
    Tile *t=tileAt(&map,(int)(p.x*map.w/self.bounds.size.width),(int)(p.y*map.h/self.bounds.size.height));
    if(!t)return NULL;
    if(r)*r=[self box:t->box];return t->node;
}
- (void)mouseMoved:(NSEvent *)e{
    cursor=[self convertPoint:e.locationInWindow fromView:nil];
    hover=[self hit:cursor bounds:&highlight];
    if(hover)[self.owner selectNode:hover];
    [self setNeedsDisplay:YES];
}
- (void)mouseDown:(NSEvent *)e {
    NSPoint p=[self convertPoint:e.locationInWindow fromView:nil];Node *v=[self hit:p bounds:NULL];
    if(!v)return;
    [self.owner selectNode:v];[self clearHover];
    if((v->kind<0&&!v->package)||(e.modifierFlags&NSEventModifierFlagCommand))
        [self.owner zoom:v->kind<0?v:v->parent];
    else reveal(v);
}
- (void)rightMouseDown:(NSEvent *)e {
    Node *v=[self hit:[self convertPoint:e.locationInWindow fromView:nil] bounds:NULL];
    if(!v)return;
    [self.owner selectNode:v];[self clearHover];
    NSMenu *m=[[NSMenu alloc] initWithTitle:@""];
    item(m,T("Show in Finder","Показать в Finder"),self.owner,@selector(showInFinder:),@"");
    item(m,T("Zoom to folder","Перейти в папку на карте"),self.owner,@selector(zoomSelection:),@"");
    item(m,T("Copy path","Копировать путь"),self.owner,@selector(copyPath:),@"");
    [NSMenu popUpContextMenu:m withEvent:e forView:self];
}
- (void)drawTip {
    if(!hover)return;
    NSRect bounds=self.bounds;
    [[NSColor colorWithWhite:1 alpha:.93] setStroke];
    NSBezierPath *line=[NSBezierPath bezierPathWithRect:NSInsetRect(highlight,0.5,0.5)];
    line.lineWidth=1.6;[line stroke];
    NSMutableParagraphStyle *ps=[NSMutableParagraphStyle new];ps.lineBreakMode=NSLineBreakByCharWrapping;
    ps.lineSpacing=2;
    NSDictionary *attrs=@{NSFontAttributeName:[NSFont systemFontOfSize:13 weight:NSFontWeightMedium],
         NSForegroundColorAttributeName:NSColor.whiteColor, NSParagraphStyleAttributeName:ps};
    NSString *path=pathOf(hover);int k=hover->package?PROGRAM:hover->kind;
    NSString *size=[NSString stringWithFormat:@"%@   ·   %@   ·   %@ %@",kindName(k),amount(hover->bytes),
                     number(hover->bytes),T("bytes","байт")];
    NSDictionary *sub=@{NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium],
                        NSForegroundColorAttributeName:[NSColor colorWithWhite:.88 alpha:1]};
    CGFloat avail=MIN(bounds.size.width-44,570);
    CGFloat w=MIN(avail,ceil(MAX([size sizeWithAttributes:sub].width+17,[path sizeWithAttributes:attrs].width))+2);
    CGFloat ph=ceil([path boundingRectWithSize:NSMakeSize(w,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading attributes:attrs].size.height);
    ph=MIN(ph,bounds.size.height-66);CGFloat tw=w+28,th=ph+48;
    CGFloat x=cursor.x+16,y=cursor.y+22;
    if(x+tw>NSMaxX(bounds)-7)x=cursor.x-tw-12;
    if(y+th>NSMaxY(bounds)-7)y=cursor.y-th-10;
    x=MAX(7,MIN(x,NSMaxX(bounds)-tw-7));y=MAX(7,MIN(y,NSMaxY(bounds)-th-7));
    NSRect box=NSMakeRect(floor(x),floor(y),tw,th);
    NSBezierPath *bubble=[NSBezierPath bezierPathWithRoundedRect:box xRadius:10 yRadius:10];
    [[NSColor colorWithSRGBRed:.045 green:.067 blue:.106 alpha:.97] setFill];[bubble fill];
    [[NSColor colorWithWhite:1 alpha:.30] setStroke];[bubble stroke];
    [path drawWithRect:NSMakeRect(x+14,y+11,w,ph+2) options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading attributes:attrs];
    [colorFor(k) setFill];[[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x+14,y+ph+23,9,9)] fill];
    [size drawInRect:NSMakeRect(x+30,y+ph+19,w-14,18) withAttributes:sub];
}
- (void)drawRect:(NSRect)rect {
    NSRect b=self.bounds;
    [[NSColor colorWithSRGBRed:9/255. green:20/255. blue:38/255. alpha:1] setFill];NSRectFill(b);
    if(b.size.width<1||b.size.height<1)return;
    if(!folder||!folder->bytes){
        NSString *s=folder?T("No files with a nonzero size. Press Tab for the list.","Нет файлов с ненулевым размером. Нажмите Tab для просмотра списка."):
                          T("Choose a folder with ⌘O or drop one here.","Выберите папку с помощью ⌘O или перетащите её сюда.");
        NSDictionary *attrs=@{NSFontAttributeName:[NSFont systemFontOfSize:15],NSForegroundColorAttributeName:NSColor.whiteColor};
        [s drawAtPoint:NSMakePoint(MAX(10,(b.size.width-[s sizeWithAttributes:attrs].width)/2),NSMidY(b)) withAttributes:attrs];return;
    }
    CGFloat scale=MIN(self.window.backingScaleFactor?:1,sqrt(4800000.0/(b.size.width*b.size.height)));
    int w=MAX(1,(int)round(b.size.width*scale)),h=MAX(1,(int)round(b.size.height*scale));
    if(dirty||(!self.inLiveResize&&(map.w!=w||map.h!=h))){
        dirty=NO;image=nil;hover=NULL;
        if(renderMap(&map,folder,w,h,_relief,_filter,_colors)){
            NSData *pixels=[NSData dataWithBytes:map.pixels length:(size_t)w*h*4];
            CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
            CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            CGImageRef ref=CGImageCreate(w,h,8,32,w*4,space,kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,
                provider,NULL,false,kCGRenderingIntentDefault);
            if(ref){image=[[NSImage alloc] initWithCGImage:ref size:b.size];CGImageRelease(ref);}
            CGColorSpaceRelease(space);CGDataProviderRelease(provider);
            free(map.pixels);map.pixels=NULL;
        }
    }
    if(!image){
        [T("Unable to draw this map. Press Tab to see the list.","Не удалось построить карту. Нажмите Tab для просмотра списка.")
            drawAtPoint:NSMakePoint(20,25) withAttributes:@{NSForegroundColorAttributeName:NSColor.whiteColor}];return;
    }
    [image drawInRect:b fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1 respectFlipped:YES hints:nil];
    badges=[NSMutableArray array];parents=[NSMutableArray array];
    if(_labels){
        NSMutableParagraphStyle *ps=[NSMutableParagraphStyle new];ps.lineBreakMode=NSLineBreakByTruncatingMiddle;
        NSDictionary *attrs=@{NSFontAttributeName:[NSFont systemFontOfSize:12 weight:NSFontWeightSemibold],
           NSForegroundColorAttributeName:NSColor.whiteColor,NSParagraphStyleAttributeName:ps};
        for(size_t i=0;i<map.areaCount;i++){
            Tile t=map.areas[i];NSRect r=[self box:t.box];
            if(r.size.width<74||r.size.height<43)continue;
            NSString *name=str(t.node->name);
            CGFloat width=MIN(r.size.width-12,ceil([name sizeWithAttributes:attrs].width)+18);
            NSRect tag=NSMakeRect(floor(r.origin.x)+6,floor(r.origin.y)+6,width,22);
            [[NSColor colorWithSRGBRed:.03 green:.05 blue:.08 alpha:.78] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:tag xRadius:6 yRadius:6] fill];
            [name drawInRect:NSInsetRect(tag,8,3) withAttributes:attrs];
            [badges addObject:[NSValue valueWithRect:tag]];[parents addObject:[NSValue valueWithPointer:t.node]];
        }
    }
    if(hover)[self drawTip];
}
- (void)viewDidEndLiveResize{[super viewDidEndLiveResize];[self setNeedsDisplay:YES];}
@end

@interface DropArea : NSView
@property(nonatomic,weak) App *owner;
@end
@implementation DropArea
- (NSArray *)folders:(id<NSDraggingInfo>)sender {
    return [sender.draggingPasteboard readObjectsForClasses:@[NSURL.class]
        options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}]?:@[];
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    return [self folders:sender].count==1?NSDragOperationCopy:NSDragOperationNone;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSURL *url=[self folders:sender].firstObject;BOOL dir=NO;
    if(url&&[NSFileManager.defaultManager fileExistsAtPath:url.path isDirectory:&dir]&&dir){
        [self.owner start:url.path];return YES;
    }
    return NO;
}
@end

@implementation App {
    NSWindow *window;
    Canvas *canvas;
    NSScrollView *list;
    NSTableView *table;
    NSButton *back,*choose,*info,*cancelButton;
    NSTextField *pathField,*progressText,*summary;
    NSSegmentedControl *mode;
    NSView *progress;
    NSProgressIndicator *spinner;
    NSTimer *timer;
    Result *current,*working;
    Node *folder,*selection;
    NSString *lastPath,*pending;
    BOOL isList,testing;
    NSMenuItem *skipsMenu;
    id monitor;
}
- (Node *)selected {
    if(isList){
        NSInteger i=table.selectedRow;
        if(!folder||i<0||(unsigned)i>=folder->n)return NULL;
        return folder->child[i];
    }
    return selection;
}
- (void)selectNode:(Node *)v{selection=v;}
- (void)selectHighlight:(NSMenuItem *)i{
    canvas.filter=(int)i.tag;canvas.colors=YES;[canvas displayFolder:folder];
}
- (void)changeRelief:(NSMenuItem *)i{canvas.relief=(int)i.tag;[canvas displayFolder:folder];}
- (void)toggleLabels:(id)sender{canvas.labels=!canvas.labels;[canvas setNeedsDisplay:YES];}
- (void)toggleColors:(id)sender{canvas.colors=!canvas.colors;canvas.filter=-1;[canvas displayFolder:folder];}
- (void)appearance:(NSMenuItem *)sender{
    NSApp.appearance=sender.tag==0?nil:[NSAppearance appearanceNamed:sender.tag==1?NSAppearanceNameAqua:NSAppearanceNameDarkAqua];
}
- (void)language:(NSMenuItem *)i{
    russian=i.tag==1;
    [[NSUserDefaults standardUserDefaults] setObject:(russian?@"ru":@"en") forKey:@"Interface"];
    [self menus];[self localize];[self refresh];[canvas setNeedsDisplay:YES];
}
- (void)selectView:(NSMenuItem *)i{isList=i.tag==1;[self refresh];}
- (void)toggleList:(id)sender{isList=(sender==mode)?(mode.selectedSegment==1):!isList;[self refresh];}
- (void)root:(id)sender{if(current)[self zoom:current->scan.root];}
- (void)up:(id)sender{if(folder&&folder->parent)[self zoom:folder->parent];}
- (void)zoomSelection:(id)sender {
    Node *v=[self selected];if(v)[self zoom:v->kind<0?v:v->parent];
}
- (void)copyPath:(id)sender{Node *v=[self selected];if(v)copyText(pathOf(v));}
- (void)showInFinder:(id)sender{reveal([self selected]);}
- (void)activateRow:(id)sender{
    Node *v=[self selected];if(!v)return;
    if(v->kind<0&&!v->package)[self zoom:v];else reveal(v);
}
- (void)refreshScan:(id)sender{if(lastPath)[self start:lastPath];}
- (void)disk:(NSMenuItem *)i{[self start:i.representedObject];}
- (void)open:(id)sender{
    NSOpenPanel *p=NSOpenPanel.openPanel;
    p.canChooseDirectories=YES;p.canChooseFiles=NO;p.allowsMultipleSelection=NO;p.canCreateDirectories=NO;
    p.prompt=T("Scan","Сканировать");
    [p beginSheetModalForWindow:window completionHandler:^(NSModalResponse response){
        if(response==NSModalResponseOK)[self start:p.URL.path];
    }];
}
- (void)report:(id)sender {
    if(!current)return;
    if(!current->scan.skipped){warn(T("Nothing skipped","Пропусков нет"),lastPath);return;}
    [[Report new] show:current parent:window];
}
- (void)information:(id)sender {
    if(!current)return;
    NSDictionary *d=[NSFileManager.defaultManager attributesOfFileSystemForPath:lastPath error:NULL];
    Scan *s=&current->scan;NSAlert *a=[NSAlert new];
    a.messageText=T("Drive information","Сведения о диске");
    a.informativeText=[NSString stringWithFormat:@"%@\n\n%@    %@\n%@    %@\n%@    %@\n%@    %@\n%@    %@",
        lastPath,T("Capacity","Ёмкость"),d?amount([d[NSFileSystemSize] unsignedLongLongValue]):@"—",
        T("Free space","Свободно"),d?amount([d[NSFileSystemFreeSize] unsignedLongLongValue]):@"—",
        T("Scanned","Просканировано"),amount(s->root->bytes),
        T("Files","Файлов"),number(s->files),T("Folders","Папок"),number(s->folders)];
    [a addButtonWithTitle:@"OK"];
    [a addButtonWithTitle:[NSString stringWithFormat:@"%@  %@  ›",T("Skipped","Пропущено"),number(s->skipped)]];
    if([a runModal]==NSAlertSecondButtonReturn)[self report:nil];
}
- (void)help:(id)sender{
    warn(T("Using MikeView","Как пользоваться MikeView"),
      T("Hover over a file for its path and size. Click once to select it in Finder. Click a folder label to zoom in, or Command-click a file to explore its folder. Right-click for more actions.\n\nTab switches between Map and List. Use ⌘↑ to go up, ⌘O to open a folder, ⌘R to rescan, and Esc to stop.\n\nFile → Skipped shows full paths and reasons. Areas reflect logical sizes. Each hard link counts separately.",
        "Наведите курсор на файл, чтобы увидеть его путь и размер. Один щелчок выделит файл в Finder. Нажмите на название папки или щёлкните по файлу с зажатой ⌘, чтобы приблизить папку. Правая кнопка открывает меню.\n\nTab переключает карту и список. ⌘↑ — вверх, ⌘O — открыть папку, ⌘R — обновить, Esc — остановить.\n\nФайл → Пропущено показывает полные пути и причины пропусков. Площадь соответствует логическому размеру. Жёсткие ссылки считаются отдельно."));
}
- (BOOL)validateMenuItem:(NSMenuItem *)i {
    SEL a=i.action;
    if(a==@selector(selectHighlight:))i.state=i.tag==canvas.filter;
    if(a==@selector(changeRelief:))i.state=i.tag==canvas.relief;
    if(a==@selector(toggleColors:))i.state=canvas.colors;
    if(a==@selector(toggleLabels:))i.state=canvas.labels;
    if(a==@selector(language:))i.state=i.tag==russian;
    if(a==@selector(selectView:))i.state=i.tag==isList;
    if(a==@selector(appearance:)){
        NSInteger currentTheme=NSApp.appearance==nil?0:([NSApp.appearance.name isEqual:NSAppearanceNameAqua]?1:2);
        i.state=i.tag==currentTheme;
    }
    if(a==@selector(cancel:))return working!=nil;
    if(a==@selector(open:)||a==@selector(disk:)||a==@selector(help:)||a==@selector(language:)||a==@selector(appearance:))return YES;
    if(a==@selector(refreshScan:))return lastPath!=nil&&!working;
    if(!folder||working)return NO;
    if(a==@selector(up:)||a==@selector(root:))return folder->parent!=NULL;
    if(a==@selector(showInFinder:)||a==@selector(copyPath:)||a==@selector(zoomSelection:))return [self selected]!=NULL;
    return YES;
}
- (void)menus {
    NSMenu *bar=[NSMenu new],*app=submenu(bar,@"MikeView");
    item(app,T("About MikeView","О программе MikeView"),NSApp,@selector(orderFrontStandardAboutPanel:),@"");
    [app addItem:NSMenuItem.separatorItem];
    item(app,T("Hide MikeView","Скрыть MikeView"),NSApp,@selector(hide:),@"h");
    item(app,T("Quit MikeView","Завершить MikeView"),NSApp,@selector(terminate:),@"q");
    NSMenu *file=submenu(bar,T("File","Файл"));
    item(file,T("Open Folder…","Открыть папку…"),self,@selector(open:),@"o");
    NSMenu *disks=submenu(file,T("Scan Volume","Сканировать диск"));
    item(disks,T("Startup Disk","Загрузочный диск"),self,@selector(disk:),@"").representedObject=@"/";
    NSArray *urls=[NSFileManager.defaultManager mountedVolumeURLsIncludingResourceValuesForKeys:nil options:NSVolumeEnumerationSkipHiddenVolumes];
    for(NSURL *url in urls)if(![url.path isEqual:@"/"]&&[url.path hasPrefix:@"/Volumes/"]){
        item(disks,url.lastPathComponent,self,@selector(disk:),@"").representedObject=url.path;
    }
    item(file,T("Refresh","Обновить"),self,@selector(refreshScan:),@"r");
    item(file,T("Stop Scan","Остановить сканирование"),self,@selector(cancel:),@".");
    [file addItem:NSMenuItem.separatorItem];
    item(file,T("Show in Finder","Показать в Finder"),self,@selector(showInFinder:),@"j");
    item(file,T("Copy Path","Копировать путь"),self,@selector(copyPath:),@"c");
    [file addItem:NSMenuItem.separatorItem];
    item(file,T("Drive Information…","Сведения о диске…"),self,@selector(information:),@"i");
    skipsMenu=item(file,T("Skipped…","Пропущено…"),self,@selector(report:),@"");
    item(file,T("Close","Закрыть"),window,@selector(performClose:),@"w");
    NSMenu *view=submenu(bar,T("View","Вид"));
    item(view,T("Map","Карта"),self,@selector(selectView:),@"1").tag=0;
    item(view,T("List","Список"),self,@selector(selectView:),@"2").tag=1;
    [view addItem:NSMenuItem.separatorItem];
    item(view,T("Folder Labels","Названия папок"),self,@selector(toggleLabels:),@"");
    item(view,T("Colors by File Type","Цвета по типу файлов"),self,@selector(toggleColors:),@"");
    NSMenu *highlight=submenu(view,T("Highlight by Type","Выделить по типу"));
    item(highlight,T("All Types","Все типы"),self,@selector(selectHighlight:),@"0").tag=-1;
    [highlight addItem:NSMenuItem.separatorItem];
    for(int k=0;k<KINDS;++k){
        NSMenuItem *i=item(highlight,kindName(k),self,@selector(selectHighlight:),@"");i.image=dot(k);i.tag=k;
    }
    NSMenu *relief=submenu(view,T("Relief","Рельеф"));
    NSArray *levels=@[T("Flat","Без рельефа"),T("Soft","Слабый"),T("Normal","Обычный"),T("Strong","Сильный")];
    for(int k=0;k<4;k++)item(relief,levels[k],self,@selector(changeRelief:),@"").tag=k;
    NSMenu *theme=submenu(view,T("Appearance","Оформление"));
    NSArray *themes=@[T("System","Системное"),T("Light","Светлое"),T("Dark","Тёмное")];
    for(int k=0;k<3;k++)item(theme,themes[k],self,@selector(appearance:),@"").tag=k;
    NSMenu *language=submenu(view,T("Language","Язык"));
    item(language,@"English",self,@selector(language:),@"").tag=0;
    item(language,@"Русский",self,@selector(language:),@"").tag=1;
    NSMenu *go=submenu(bar,T("Go","Переход"));
    item(go,T("Enclosing Folder","На уровень вверх"),self,@selector(up:),[NSString stringWithFormat:@"%C",(unichar)NSUpArrowFunctionKey]);
    item(go,T("Scan Root","К корню сканирования"),self,@selector(root:),@"/");
    item(go,T("Zoom to Folder","Открыть папку на карте"),self,@selector(zoomSelection:),@"");
    NSMenu *help=submenu(bar,T("Help","Справка"));
    item(help,T("Using MikeView","Как пользоваться MikeView"),self,@selector(help:),@"?");
    NSApp.mainMenu=bar;
}
- (void)localize {
    [mode setLabel:T("Map","Карта") forSegment:0];[mode setLabel:T("List","Список") forSegment:1];
    choose.toolTip=T("Open a folder or volume (⌘O)","Открыть папку или диск (⌘O)");
    back.toolTip=T("Go up (⌘↑)","На уровень вверх (⌘↑)");
    info.toolTip=T("Drive information and skipped items (⌘I)","Сведения о диске и пропусках (⌘I)");
    cancelButton.title=T("Stop","Остановить");
    table.tableColumns[0].title=T("Name","Имя");table.tableColumns[1].title=T("Size","Размер");
    table.tableColumns[2].title=T("Type","Тип");table.tableColumns[3].title=T("Full path","Полный путь");
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t{return folder?folder->n:0;}
- (NSView *)tableView:(NSTableView *)t viewForTableColumn:(NSTableColumn *)col row:(NSInteger)i {
    if(!folder||i<0||(unsigned)i>=folder->n)return nil;
    Node *v=folder->child[i];int k=v->package?PROGRAM:v->kind;
    NSString *key=col.identifier;
    if([key isEqual:@"name"])return cell(t,col,str(v->name));
    if([key isEqual:@"bytes"]){NSTextField *f=cell(t,col,amount(v->bytes));f.alignment=NSTextAlignmentRight;return f;}
    if([key isEqual:@"type"]){
        NSTextField *f=cell(t,col,kindName(k));
        NSMutableAttributedString *s=[[NSMutableAttributedString alloc] initWithString:[@"●  " stringByAppendingString:kindName(k)]];
        [s addAttribute:NSForegroundColorAttributeName value:colorFor(k) range:NSMakeRange(0,1)];
        f.attributedStringValue=s;return f;
    }
    return cell(t,col,pathOf(v));
}
- (void)refresh {
    mode.selectedSegment=isList?1:0; mode.enabled=folder&&!working;
    info.enabled=current!=nil&&!working;
    back.enabled=folder&&folder->parent&&!working;
    list.hidden=!isList||working!=nil;canvas.hidden=isList||working!=nil;
    progress.hidden=working==nil;
    NSString *path=working?pending:(folder?pathOf(folder):nil);
    pathField.stringValue=path?:@"MikeView";pathField.toolTip=path;
    summary.stringValue=(!working&&folder&&lastPath)?volumeSummary(lastPath):@"";
    summary.toolTip=summary.stringValue;
    if(working)return;
    skipsMenu.title=[NSString stringWithFormat:@"%@ (%@)…",T("Skipped","Пропущено"),number(current?current->scan.skipped:0)];
    [table reloadData];
    [window makeFirstResponder:isList?(NSView *)table:canvas];
}
- (void)zoom:(Node *)v {
    if(!v||v->kind>=0||working)return;
    selection=NULL;folder=v;[table deselectAll:nil];[canvas displayFolder:v];[self refresh];
    if(v->n)[table scrollRowToVisible:0];
}
- (void)cancel:(id)sender{
    if(!working)return;
    working->scan.cancelled=true;working=nil;pending=nil;
    [timer invalidate];timer=nil;[spinner stopAnimation:nil];[self refresh];
}
- (void)tick:(id)sender{
    if(!working)return;
    Scan *s=&working->scan;
    progressText.stringValue=[NSString stringWithFormat:@"%@   ·   %@ %@   ·   %@",
        T("Scanning","Сканирование"),number(s->files),T("files","файлов"),amount(s->bytes)];
}
- (void)start:(NSString *)path {
    if(!path.length)return;
    [self cancel:nil];
    Result *task=[Result new];working=task;pending=path;
    [canvas clearHover];[self refresh];[self tick:nil];[spinner startAnimation:nil];
    timer=[NSTimer scheduledTimerWithTimeInterval:.20 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        @autoreleasepool {
            scanTree(&task->scan,path.fileSystemRepresentation);
            dispatch_async(dispatch_get_main_queue(),^{
                if(self->working!=task)return;
                [self->timer invalidate];self->timer=nil;[self->spinner stopAnimation:nil];
                self->working=nil;self->pending=nil;
                if(task->scan.failed||!task->scan.root){
                    [self refresh];warn(T("Could not scan this folder","Не удалось прочитать папку"),
                       [NSString stringWithFormat:@"%@\n%s",path,strerror(task->scan.failed)]);return;
                }
                [self->canvas displayFolder:NULL];self->folder=NULL;self->selection=NULL;
                self->current=task;self->lastPath=path;[self zoom:task->scan.root];
            });
        }
    });
}
- (NSButton *)icon:(NSString *)symbol action:(SEL)action x:(CGFloat)x {
    NSButton *b=[NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:symbol] target:self action:action];
    b.bordered=NO;b.frame=NSMakeRect(x,10,32,32);return b;
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
    NSString *language=[NSUserDefaults.standardUserDefaults stringForKey:@"Interface"]?:@"en";
    russian=[language hasPrefix:@"ru"];
    testing=[NSProcessInfo.processInfo.arguments containsObject:@"--smoke-test"];
    if(testing)russian=NO;
    CGFloat w=1060,h=690;
    NSRect screen=NSScreen.mainScreen.visibleFrame;
    if(screen.size.width>0){w=MAX(660,MIN(w,screen.size.width-60));h=MAX(420,MIN(h,screen.size.height-90));}
    window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,w,h)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    window.delegate=self;window.releasedWhenClosed=NO;window.title=@"MikeView 1.1";window.contentMinSize=NSMakeSize(660,420);
    window.acceptsMouseMovedEvents=YES;
    DropArea *root=[[DropArea alloc] initWithFrame:NSMakeRect(0,0,w,h)];root.owner=self;
    [root registerForDraggedTypes:@[NSPasteboardTypeFileURL]];window.contentView=root;
    NSVisualEffectView *bar=[[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0,h-52,w,52)];
    bar.material=NSVisualEffectMaterialHeaderView;bar.blendingMode=NSVisualEffectBlendingModeBehindWindow;
    bar.autoresizingMask=NSViewWidthSizable|NSViewMinYMargin;[root addSubview:bar];
    NSImageView *portrait=[NSImageView imageViewWithImage:NSApp.applicationIconImage];
    portrait.frame=NSMakeRect(14,9,34,34);portrait.imageScaling=NSImageScaleProportionallyUpOrDown;
    portrait.wantsLayer=YES;portrait.layer.cornerRadius=9;portrait.layer.masksToBounds=YES;[bar addSubview:portrait];
    choose=[self icon:@"folder" action:@selector(open:) x:57];[bar addSubview:choose];
    back=[self icon:@"chevron.up" action:@selector(up:) x:91];[bar addSubview:back];
    summary=label(@"",13,NSFontWeightSemibold);
    summary.frame=NSMakeRect(135,26,w-348,20);summary.autoresizingMask=NSViewWidthSizable;
    [bar addSubview:summary];
    pathField=label(@"MikeView",12,NSFontWeightRegular);
    pathField.textColor=NSColor.secondaryLabelColor;
    pathField.frame=NSMakeRect(135,6,w-348,18);pathField.autoresizingMask=NSViewWidthSizable;
    [bar addSubview:pathField];
    mode=[NSSegmentedControl segmentedControlWithLabels:@[@"Map",@"List"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(toggleList:)];
    mode.frame=NSMakeRect(w-202,11,149,30);mode.autoresizingMask=NSViewMinXMargin;
    [mode setWidth:70 forSegment:0];[mode setWidth:70 forSegment:1];[bar addSubview:mode];
    info=[self icon:@"info.circle" action:@selector(information:) x:w-45];info.autoresizingMask=NSViewMinXMargin;[bar addSubview:info];
    NSRect frame=NSMakeRect(0,0,w,h-52);
    canvas=[[Canvas alloc] initWithFrame:frame];canvas.owner=self;canvas.relief=2;canvas.colors=YES;canvas.labels=YES;canvas.filter=-1;
    canvas.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;[root addSubview:canvas];
    table=[NSTableView new];table.target=self;table.doubleAction=@selector(activateRow:);
    column(table,@"name",@"Name",260);column(table,@"bytes",@"Size",114);column(table,@"type",@"Type",165);
    column(table,@"path",@"Path",450).resizingMask=NSTableColumnAutoresizingMask|NSTableColumnUserResizingMask;
    list=scrollTable(table,self,frame);[root addSubview:list];
    progress=[[NSView alloc] initWithFrame:frame];progress.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    [root addSubview:progress];
    spinner=[[NSProgressIndicator alloc] initWithFrame:NSMakeRect(w/2-16,NSMidY(frame)+20,32,32)];
    spinner.style=NSProgressIndicatorStyleSpinning;spinner.indeterminate=YES;[progress addSubview:spinner];
    progressText=label(@"",16,NSFontWeightMedium);progressText.frame=NSMakeRect(5,NSMidY(frame)-22,w-10,23);
    progressText.alignment=NSTextAlignmentCenter;[progress addSubview:progressText];
    cancelButton=button(@"Stop",self,@selector(cancel:));cancelButton.frame=NSMakeRect(w/2-78,NSMidY(frame)-78,156,32);
    [progress addSubview:cancelButton];
    for(NSView *part in progress.subviews)
        part.autoresizingMask=NSViewMinXMargin|NSViewMaxXMargin|NSViewMinYMargin|NSViewMaxYMargin;
    progressText.autoresizingMask=NSViewWidthSizable|NSViewMinYMargin|NSViewMaxYMargin;
    [self menus];[self localize];[self refresh];[window center];
    [window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];
    __weak App *weak=self;
    monitor=[NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e){
        App *a=weak;
        if(!a||e.window!=a->window||a->window.attachedSheet)return e;
        if(e.keyCode==53&&a->working){[a cancel:nil];return nil;}
        if(!a->folder||a->working||(e.modifierFlags&(NSEventModifierFlagOption|NSEventModifierFlagCommand|NSEventModifierFlagControl)))return e;
        if(e.keyCode==48){[a toggleList:nil];return nil;}
        if(e.keyCode==51){[a up:nil];return nil;}
        if(e.keyCode==36||e.keyCode==76){[a activateRow:nil];return nil;}
        if(e.keyCode==122){[a help:nil];return nil;}
        return e;
    }];
    if(testing){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,30*NSEC_PER_SEC),dispatch_get_global_queue(QOS_CLASS_DEFAULT,0),^{
            fputs("AppKit smoke test timed out\n",stderr);exit(27);
        });
        [self performSelector:@selector(smokeTest) withObject:nil afterDelay:.25];
    }
    else [self start:@"/"];
}
- (void)windowDidResignKey:(NSNotification *)n{[canvas clearHover];}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app{return YES;}
- (void)applicationWillTerminate:(NSNotification *)n{if(working)working->scan.cancelled=true;if(monitor)[NSEvent removeMonitor:monitor];}
- (void)smokeTest {
    // This mode is only used by the macOS build. No personal directories are scanned.
    NSString *dir=NSProcessInfo.processInfo.environment[@"MIKEVIEW_FIXTURE"];
    if(!dir.length)exit(21);
    current=[Result new];scanTree(&current->scan,dir.fileSystemRepresentation);
    if(current->scan.failed||current->scan.files<3||!current->scan.skipped)exit(22);
    lastPath=dir;[self zoom:current->scan.root];[canvas display];
    if(canvas.tileCount<3)exit(23);
    if(![summary.stringValue containsString:@"Used:"]||![summary.stringValue containsString:@"Free:"]||
       [summary.stringValue containsString:@"—"])exit(27);
    russian=YES;[self refresh];
    if(![summary.stringValue containsString:@"Занято:"]||![summary.stringValue containsString:@"Свободно:"])exit(28);
    russian=NO;[self refresh];
    NSPoint pos=NSMakePoint(38,60);
    Node *node=[canvas hit:pos bounds:NULL];
    if(!node||!finderURL(node)||![finderURL(node).path isEqual:pathOf(node)])exit(24);
    [self toggleList:nil];
    if(table.numberOfRows!=(NSInteger)folder->n||list.hidden)exit(25);
    [self toggleList:nil];[canvas display];
    NSBitmapImageRep *rep=[window.contentView bitmapImageRepForCachingDisplayInRect:window.contentView.bounds];
    [window.contentView cacheDisplayInRect:window.contentView.bounds toBitmapImageRep:rep];
    NSString *preview=NSProcessInfo.processInfo.environment[@"MIKEVIEW_PREVIEW"];
    if(preview.length)[[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:preview atomically:YES];
    printf("PASS: AppKit window, treemap, file hit, Finder URL, list, map switch, %zu visible items\n",canvas.tileCount);
    [self report:nil];
    if(!window.attachedSheet)exit(26);
    printf("PASS: skipped-items sheet\n");fflush(stdout);exit(0);
}
@end

int main(int argc,const char *argv[]){
    @autoreleasepool {
        NSApplication *application=NSApplication.sharedApplication;
        [application setActivationPolicy:NSApplicationActivationPolicyRegular];
        __attribute__((objc_precise_lifetime)) App *delegate=[App new];application.delegate=delegate;
        [application run];
        (void)delegate;
    }
    return 0;
}
